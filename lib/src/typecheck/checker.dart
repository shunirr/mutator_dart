// Static type checker powered by package:analyzer's AnalysisContextCollection
// and OverlayResourceProvider.

import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/analysis_context.dart';
import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/error/error.dart' show DiagnosticSeverity;
import 'package:analyzer/file_system/file_system.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'diagnostic_diff.dart';
import 'equivalence.dart';

export 'diagnostic_diff.dart'
    show
        TypecheckMutant,
        applyTypecheckMutant,
        checkEach,
        checkEachAsync,
        firstNewError;
export 'equivalence.dart' show provenEquivalent;

/// Directory search recorded as part of [TypecheckInputs] for cache invalidation.
@immutable
final class TypecheckSearch {
  TypecheckSearch({
    required this.directory,
    List<String>? extensions,
    List<String>? excludes,
    List<String>? includes,
    this.depth,
  }) : extensions = extensions == null
           ? null
           : List<String>.unmodifiable(extensions),
       excludes = excludes == null ? null : List<String>.unmodifiable(excludes),
       includes = includes == null ? null : List<String>.unmodifiable(includes);

  final String directory;
  final List<String>? extensions;
  final List<String>? excludes;
  final List<String>? includes;
  final int? depth;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TypecheckSearch &&
          other.directory == directory &&
          _nullableListEquals(other.extensions, extensions) &&
          _nullableListEquals(other.excludes, excludes) &&
          _nullableListEquals(other.includes, includes) &&
          other.depth == depth;

  @override
  int get hashCode => Object.hash(
    directory,
    extensions == null ? 0 : Object.hashAll(extensions!),
    excludes == null ? 0 : Object.hashAll(excludes!),
    includes == null ? 0 : Object.hashAll(includes!),
    depth,
  );
}

/// Files and resolution directories consulted by the type checker (absolute paths).
@immutable
final class TypecheckInputs {
  TypecheckInputs({
    required List<String> files,
    required List<String> directories,
    required List<String> directoryChecks,
    List<TypecheckSearch> searches = const <TypecheckSearch>[],
  }) : files = List<String>.unmodifiable(files),
       directories = List<String>.unmodifiable(directories),
       directoryChecks = List<String>.unmodifiable(directoryChecks),
       searches = List<TypecheckSearch>.unmodifiable(searches);

  final List<String> files;
  final List<String> directories;
  final List<String> directoryChecks;
  final List<TypecheckSearch> searches;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TypecheckInputs &&
          _listEquals(other.files, files) &&
          _listEquals(other.directories, directories) &&
          _listEquals(other.directoryChecks, directoryChecks) &&
          _listEquals(other.searches, searches);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(files),
    Object.hashAll(directories),
    Object.hashAll(directoryChecks),
    Object.hashAll(searches),
  );
}

/// Abstract static type checker contract mirroring `packages/typecheck/src/types.ts`.
abstract interface class TypeChecker {
  /// SDK / analyzer version string used for cache invalidation.
  String get version;

  /// Files and directories consulted during type checking (absolute paths).
  TypecheckInputs get inputs;

  /// Mutants that introduce new compile-time errors: `key -> first new error`.
  Future<Map<String, String>> check(Iterable<TypecheckMutant> mutants);

  /// Mutants proven equivalent from the original source's static types.
  Future<Map<String, String>> equivalent(Iterable<TypecheckMutant> mutants);

  /// Releases analyzer contexts and associated resources.
  Future<void> close();
}

/// Discovers the enclosing pub workspace root for [packageRoot] if
/// `pubspec.yaml` declares `resolution: workspace` or if the nearest
/// `.dart_tool/package_config.json` lives in an ancestor workspace directory.
///
/// Returns the canonicalized workspace root path, or canonicalized
/// [packageRoot] for standalone packages.
String discoverWorkspaceRoot(
  String packageRoot, {
  Set<String>? consultedFiles,
}) {
  final start = canonicalizePath(packageRoot);
  final pubspecPath = p.join(start, 'pubspec.yaml');
  final pubspecFile = io.File(pubspecPath);
  final hasLocalPackageConfig = io.File(
    p.join(start, '.dart_tool', 'package_config.json'),
  ).existsSync();

  var isWorkspaceMember = false;
  if (pubspecFile.existsSync()) {
    consultedFiles?.add(pubspecPath);
    try {
      final parsed = loadYaml(pubspecFile.readAsStringSync());
      if (parsed is YamlMap && parsed['resolution'] == 'workspace') {
        isWorkspaceMember = true;
      }
    } on YamlException {
      // Ignore malformed pubspec; fall back to package_config search.
    }
  }

  if (pubspecFile.existsSync() && !isWorkspaceMember) {
    if (hasLocalPackageConfig) {
      consultedFiles?.add(p.join(start, '.dart_tool', 'package_config.json'));
    }
    return start;
  }

  var current = start;
  while (true) {
    final parent = p.dirname(current);
    if (parent == current) {
      return start;
    }
    current = parent;
    final ancestorConfig = p.join(current, '.dart_tool', 'package_config.json');
    final ancestorPubspec = p.join(current, 'pubspec.yaml');
    if (io.File(ancestorPubspec).existsSync()) {
      consultedFiles?.add(ancestorPubspec);
    }
    if (io.File(ancestorConfig).existsSync()) {
      consultedFiles?.add(ancestorConfig);
      return current;
    }
  }
}

/// Discovers Flutter's embedded Dart SDK from `.dart_tool/package_config.json`
/// when present, so `package:analyzer` resolves `dart:ui` cleanly.
///
/// Returns an explicit [explicitSdkPath] if given, otherwise inspects
/// `package_config.json` under [packageRoot] (or [workspaceRoot]) for:
/// 1. Top-level `flutterRoot` -> `<flutterRoot>/bin/cache/dart-sdk`
/// 2. `sky_engine` package `rootUri` -> `<sky_engine>/../../dart-sdk`
/// 3. `flutter` package `rootUri` -> `<flutter>/../../bin/cache/dart-sdk`
///
/// Returns `null` when no valid embedded Flutter Dart SDK is detected, allowing
/// `AnalysisContextCollection` to use the default Dart SDK.
String? discoverSdkPath(
  String packageRoot, {
  String? workspaceRoot,
  String? explicitSdkPath,
  Set<String>? consultedFiles,
}) {
  if (explicitSdkPath != null && explicitSdkPath.isNotEmpty) {
    return canonicalizePath(explicitSdkPath);
  }

  final resolvedWorkspace =
      workspaceRoot ??
      discoverWorkspaceRoot(packageRoot, consultedFiles: consultedFiles);

  final candidates = <String>[
    p.join(canonicalizePath(packageRoot), '.dart_tool', 'package_config.json'),
    if (resolvedWorkspace != canonicalizePath(packageRoot))
      p.join(resolvedWorkspace, '.dart_tool', 'package_config.json'),
  ];

  for (final configPath in candidates) {
    final configFile = io.File(configPath);
    if (!configFile.existsSync()) {
      continue;
    }
    consultedFiles?.add(configPath);
    final sdk = _extractFlutterDartSdkFromPackageConfig(configFile);
    if (sdk != null) {
      return sdk;
    }
  }
  return null;
}

String? _extractFlutterDartSdkFromPackageConfig(io.File configFile) {
  final Object? decoded;
  try {
    decoded = jsonDecode(configFile.readAsStringSync());
  } on FormatException {
    return null;
  } on io.FileSystemException {
    return null;
  }
  if (decoded is! Map<String, Object?>) {
    return null;
  }

  final configDirUri = Uri.directory(p.dirname(configFile.path));

  // 1. Top-level `flutterRoot` emitted by Flutter tools.
  final flutterRootRaw = decoded['flutterRoot'];
  if (flutterRootRaw is String && flutterRootRaw.isNotEmpty) {
    final flutterRootPath = _resolveFileUriOrPath(configDirUri, flutterRootRaw);
    if (flutterRootPath != null) {
      final candidate = p.normalize(
        p.join(flutterRootPath, 'bin', 'cache', 'dart-sdk'),
      );
      if (_isValidDartSdk(candidate)) {
        return candidate;
      }
    }
  }

  // 2. `sky_engine` or `flutter` package entries.
  final packages = decoded['packages'];
  if (packages is! List<Object?>) {
    return null;
  }

  String? flutterPkgCandidate;
  for (final entry in packages) {
    if (entry is! Map<String, Object?>) {
      continue;
    }
    final name = entry['name'];
    final rootUri = entry['rootUri'];
    if (name is! String || rootUri is! String) {
      continue;
    }
    if (name == 'sky_engine') {
      final skyEngineDir = _resolveFileUriOrPath(configDirUri, rootUri);
      if (skyEngineDir != null) {
        final candidate = p.normalize(
          p.join(skyEngineDir, '..', '..', 'dart-sdk'),
        );
        if (_isValidDartSdk(candidate)) {
          return candidate;
        }
      }
    } else if (name == 'flutter') {
      final flutterPkgDir = _resolveFileUriOrPath(configDirUri, rootUri);
      if (flutterPkgDir != null) {
        final candidate = p.normalize(
          p.join(flutterPkgDir, '..', '..', 'bin', 'cache', 'dart-sdk'),
        );
        if (_isValidDartSdk(candidate)) {
          flutterPkgCandidate = candidate;
        }
      }
    }
  }
  return flutterPkgCandidate;
}

String? _resolveFileUriOrPath(Uri baseDirUri, String raw) {
  try {
    final parsed = Uri.parse(raw);
    if (parsed.hasScheme) {
      if (parsed.scheme == 'file') {
        return p.normalize(parsed.toFilePath());
      }
      return null;
    }
    final resolved = baseDirUri.resolveUri(parsed);
    if (resolved.scheme == 'file') {
      return p.normalize(resolved.toFilePath());
    }
    return null;
  } on FormatException {
    return null;
  } on UnsupportedError {
    return null;
  }
}

bool _isValidDartSdk(String sdkPath) =>
    io.File(p.join(sdkPath, 'lib', 'core', 'core.dart')).existsSync();

/// Canonicalizes [inputPath] to an absolute, normalized path, resolving symlinks
/// on the longest existing prefix so macOS `/var` vs `/private/var` aliases and
/// `/./` segments always resolve identically.
String canonicalizePath(String inputPath) {
  final normalized = p.normalize(p.absolute(inputPath));
  final type = io.FileSystemEntity.typeSync(normalized);
  if (type != io.FileSystemEntityType.notFound) {
    try {
      if (type == io.FileSystemEntityType.directory) {
        return p.normalize(io.Directory(normalized).resolveSymbolicLinksSync());
      }
      return p.normalize(io.File(normalized).resolveSymbolicLinksSync());
    } on io.FileSystemException {
      return normalized;
    }
  }

  // Resolve symlinks on the nearest existing ancestor for non-existent paths.
  var dir = p.dirname(normalized);
  final tail = <String>[p.basename(normalized)];
  while (dir != p.dirname(dir)) {
    if (io.Directory(dir).existsSync()) {
      try {
        final resolvedDir = io.Directory(dir).resolveSymbolicLinksSync();
        return p.normalize(p.joinAll(<String>[resolvedDir, ...tail.reversed]));
      } on io.FileSystemException {
        return normalized;
      }
    }
    tail.add(p.basename(dir));
    dir = p.dirname(dir);
  }
  return normalized;
}

/// Formats an analyzer [Diagnostic] as `<lower_case_code> <message>` with source
/// positions omitted so baseline/mutant multiset diffing is position-independent.
String formatAnalyzerDiagnostic(Diagnostic diagnostic) {
  final code = diagnostic.diagnosticCode.lowerCaseName;
  final message = diagnostic.problemMessage.messageText(includeUrl: false);
  return '$code $message';
}

/// Incremental static type checker for Dart and Flutter packages backed by
/// `package:analyzer`'s [AnalysisContextCollection] and [OverlayResourceProvider].
final class DartTypeChecker implements TypeChecker {
  /// Creates a [DartTypeChecker] rooted at [root] (a standalone Dart package,
  /// a pub workspace root, or a pub workspace member package).
  DartTypeChecker({
    required String root,
    String? sdkPath,
    List<String>? includedPaths,
    ResourceProvider? baseProvider,
  }) : root = canonicalizePath(root) {
    final consulted = <String>{};
    workspaceRoot = discoverWorkspaceRoot(this.root, consultedFiles: consulted);
    resolvedSdkPath = discoverSdkPath(
      this.root,
      workspaceRoot: workspaceRoot,
      explicitSdkPath: sdkPath,
      consultedFiles: consulted,
    );

    _recorder = _RecordingResourceProvider(
      baseProvider ?? PhysicalResourceProvider.INSTANCE,
    );
    for (final file in consulted) {
      _recorder.recordFile(file);
    }
    _recordKnownConfigFiles();

    _overlayProvider = OverlayResourceProvider(_recorder);

    final paths = (includedPaths == null || includedPaths.isEmpty)
        ? <String>[this.root]
        : includedPaths.map(canonicalizePath).toList(growable: false);
    _collection = AnalysisContextCollection(
      includedPaths: paths,
      resourceProvider: _overlayProvider,
      sdkPath: resolvedSdkPath,
    );
    _sdkVersion = _readSdkVersion(resolvedSdkPath);
  }

  /// Canonicalized project root passed to this checker.
  final String root;

  /// Canonicalized workspace root (equals [root] for standalone packages).
  late final String workspaceRoot;

  /// Explicit or discovered Flutter embedded Dart SDK path, or `null` when
  /// using the default running Dart SDK.
  late final String? resolvedSdkPath;

  late final _RecordingResourceProvider _recorder;
  late final OverlayResourceProvider _overlayProvider;
  late final AnalysisContextCollection _collection;
  late final String _sdkVersion;

  final Map<String, List<String>> _baselineCache = <String, List<String>>{};
  String? _activeOverlay;
  int _overlayStamp = DateTime.now().millisecondsSinceEpoch + 1000000;
  Future<void> _pending = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  bool _closed = false;

  /// Currently overlaid file path, or `null` when no overlay is active.
  /// Guaranteed to be `null` upon normal return or exception unwind from [check].
  String? get activeOverlay => _activeOverlay;

  /// Exposes the underlying [OverlayResourceProvider] for invariant verification.
  @visibleForTesting
  OverlayResourceProvider get overlayProvider => _overlayProvider;

  @override
  String get version => _sdkVersion;

  @override
  TypecheckInputs get inputs => _recorder.snapshot();

  @override
  Future<Map<String, String>> check(Iterable<TypecheckMutant> mutants) {
    _ensureOpen();
    return _serialize(() {
      _ensureOpen();
      return checkEachAsync(
        mutants,
        _readOriginalFile,
        _diagnoseWithOverlay,
        canonicalize: canonicalizePath,
      );
    });
  }

  @override
  Future<Map<String, String>> equivalent(Iterable<TypecheckMutant> mutants) =>
      _serialize(() async {
        _ensureOpen();
        await _clearActiveOverlay();

        final byFile = <String, List<TypecheckMutant>>{};
        for (final mutant in mutants) {
          final file = canonicalizePath(mutant.file);
          byFile.putIfAbsent(file, () => <TypecheckMutant>[]).add(mutant);
        }

        final result = <String, String>{};
        for (final entry in byFile.entries) {
          final file = entry.key;
          final context = _contextForOrNull(file);
          if (context == null) {
            continue;
          }
          _recorder.recordFile(file);
          final resolved = await context.currentSession.getResolvedUnit(file);
          if (resolved is! ResolvedUnitResult) {
            continue;
          }
          result.addAll(provenEquivalent(entry.value, resolved));
        }
        return result;
      });

  @override
  Future<void> close() => _serialize(() async {
    if (_closed) {
      return;
    }
    await _clearActiveOverlay();
    _closed = true;
    await _collection.dispose();
  });

  void _ensureOpen() {
    if (_closed) {
      throw StateError('DartTypeChecker has been closed.');
    }
  }

  String _readOriginalFile(String canonicalFile) {
    _recorder.recordFile(canonicalFile);
    return _recorder.getFile(canonicalFile).readAsStringSync();
  }

  Future<List<String>> _diagnoseWithOverlay(
    String canonicalFile,
    String? mutatedContent,
  ) async {
    if (mutatedContent == null) {
      // Restore overlay if this file is currently active, otherwise return
      // cached or fresh baseline compile-time errors.
      if (_activeOverlay == canonicalFile) {
        await _clearActiveOverlay();
        return const <String>[];
      }
      final cached = _baselineCache[canonicalFile];
      if (cached != null) {
        return cached;
      }
      await _clearActiveOverlay();
      final baseline = await _collectErrors(canonicalFile);
      _baselineCache[canonicalFile] = baseline;
      return baseline;
    }

    if (_activeOverlay != null && _activeOverlay != canonicalFile) {
      await _clearActiveOverlay();
    }

    final context = _collection.contextFor(canonicalFile);
    _overlayStamp++;
    _overlayProvider.setOverlay(
      canonicalFile,
      content: mutatedContent,
      modificationStamp: _overlayStamp,
    );
    _activeOverlay = canonicalFile;
    context.changeFile(canonicalFile);
    await context.applyPendingFileChanges();
    return _collectErrors(canonicalFile);
  }

  Future<void> _clearActiveOverlay() async {
    final path = _activeOverlay;
    if (path == null) {
      return;
    }
    _activeOverlay = null;
    _overlayProvider.removeOverlay(path);
    final context = _contextForOrNull(path);
    if (context != null) {
      context.changeFile(path);
      await context.applyPendingFileChanges();
    }
  }

  Future<List<String>> _collectErrors(String canonicalFile) async {
    _recorder.recordFile(canonicalFile);
    final context = _collection.contextFor(canonicalFile);
    final errorsResult = await context.currentSession.getErrors(canonicalFile);
    if (errorsResult is DisposedAnalysisContextResult) {
      throw StateError('AnalysisContext was disposed for $canonicalFile');
    }
    if (errorsResult is! ErrorsResult) {
      return const <String>[];
    }
    return errorsResult.diagnostics
        .where(
          (Diagnostic d) =>
              d.diagnosticCode.severity == DiagnosticSeverity.ERROR,
        )
        .map(formatAnalyzerDiagnostic)
        .toList(growable: false);
  }

  AnalysisContext? _contextForOrNull(String canonicalFile) {
    try {
      return _collection.contextFor(canonicalFile);
    } on StateError {
      return null;
    }
  }

  void _recordKnownConfigFiles() {
    for (final dir in <String>{root, workspaceRoot}) {
      for (final rel in const <String>[
        'pubspec.yaml',
        'analysis_options.yaml',
        '.dart_tool/package_config.json',
      ]) {
        final candidate = p.normalize(p.join(dir, rel));
        if (io.File(candidate).existsSync()) {
          _recorder.recordFile(candidate);
        }
      }
    }
  }

  static String _readSdkVersion(String? sdkPath) {
    if (sdkPath != null) {
      final versionFile = io.File(p.join(sdkPath, 'version'));
      if (versionFile.existsSync()) {
        final text = versionFile.readAsStringSync().trim();
        if (text.isNotEmpty) {
          return text;
        }
      }
    }
    final raw = io.Platform.version;
    final space = raw.indexOf(' ');
    return space > 0 ? raw.substring(0, space) : raw;
  }
}

/// [ResourceProvider] wrapper that records consulted files and directories
/// into [TypecheckInputs] without modifying filesystem behaviour.
final class _RecordingResourceProvider implements ResourceProvider {
  _RecordingResourceProvider(this._delegate);

  final ResourceProvider _delegate;
  final Set<String> _files = <String>{};
  final Set<String> _directories = <String>{};
  final Set<String> _directoryChecks = <String>{};

  void recordFile(String path) => _files.add(p.normalize(path));

  void recordDirectory(String path) => _directories.add(p.normalize(path));

  void recordDirectoryCheck(String path) =>
      _directoryChecks.add(p.normalize(path));

  TypecheckInputs snapshot() => TypecheckInputs(
    files: _files.toList(growable: false)..sort(),
    directories: _directories.toList(growable: false)..sort(),
    directoryChecks: _directoryChecks.toList(growable: false)..sort(),
  );

  @override
  p.Context get pathContext => _delegate.pathContext;

  @override
  File getFile(String path) => _RecordingFile(this, _delegate.getFile(path));

  @override
  Folder getFolder(String path) =>
      _RecordingFolder(this, _delegate.getFolder(path));

  @override
  Link getLink(String path) => _delegate.getLink(path);

  @override
  Resource getResource(String path) {
    final resource = _delegate.getResource(path);
    return _wrap(resource);
  }

  @override
  Folder? getStateLocation(String pluginId) =>
      _delegate.getStateLocation(pluginId);

  Resource _wrap(Resource resource) {
    if (resource is Folder) {
      return _RecordingFolder(this, resource);
    }
    if (resource is File) {
      return _RecordingFile(this, resource);
    }
    return resource;
  }
}

abstract class _RecordingResource implements Resource {
  _RecordingResource(this._recorder, this._inner);

  final _RecordingResourceProvider _recorder;
  final Resource _inner;

  @override
  ResourceProvider get provider => _recorder;

  @override
  Folder get parent => _RecordingFolder(_recorder, _inner.parent);

  @override
  String get path => _inner.path;

  @override
  String get shortName => _inner.shortName;

  @override
  void delete() => _inner.delete();

  @override
  bool isOrContains(String path) => _inner.isOrContains(path);

  @override
  Resource resolveSymbolicLinksSync() =>
      _recorder._wrap(_inner.resolveSymbolicLinksSync());

  @override
  Uri toUri() => _inner.toUri();

  @override
  ResourceWatcher watch() => _inner.watch();

  @override
  int get hashCode => path.hashCode;

  @override
  bool operator ==(Object other) =>
      runtimeType == other.runtimeType &&
      path == (other as _RecordingResource).path;

  @override
  String toString() => path;
}

final class _RecordingFile extends _RecordingResource implements File {
  _RecordingFile(super.recorder, File super.inner);

  File get _file => _inner as File;

  @override
  bool get exists {
    _recorder.recordFile(path);
    return _file.exists;
  }

  @override
  int get lengthSync {
    _recorder.recordFile(path);
    return _file.lengthSync;
  }

  @override
  int get modificationStamp {
    _recorder.recordFile(path);
    return _file.modificationStamp;
  }

  @override
  File copyTo(Folder parentFolder) =>
      _RecordingFile(_recorder, _file.copyTo(parentFolder));

  @override
  Uint8List readAsBytesSync() {
    _recorder.recordFile(path);
    return _file.readAsBytesSync();
  }

  @override
  String readAsStringSync() {
    _recorder.recordFile(path);
    return _file.readAsStringSync();
  }

  @override
  File renameSync(String newPath) =>
      _RecordingFile(_recorder, _file.renameSync(newPath));

  @override
  void writeAsBytesSync(List<int> bytes) => _file.writeAsBytesSync(bytes);

  @override
  void writeAsStringSync(String content) => _file.writeAsStringSync(content);
}

final class _RecordingFolder extends _RecordingResource implements Folder {
  _RecordingFolder(super.recorder, Folder super.inner);

  Folder get _folder => _inner as Folder;

  @override
  bool get exists {
    _recorder.recordDirectoryCheck(path);
    return _folder.exists;
  }

  @override
  bool get isRoot => _folder.isRoot;

  @override
  String canonicalizePath(String relPath) => _folder.canonicalizePath(relPath);

  @override
  bool contains(String path) => _folder.contains(path);

  @override
  Folder copyTo(Folder parentFolder) =>
      _RecordingFolder(_recorder, _folder.copyTo(parentFolder));

  @override
  void create() => _folder.create();

  @override
  Resource getChild(String relPath) =>
      _recorder._wrap(_folder.getChild(relPath));

  @Deprecated('Use getFile instead.')
  @override
  File getChildAssumingFile(String relPath) => getFile(relPath);

  @Deprecated('Use getFolder instead.')
  @override
  Folder getChildAssumingFolder(String relPath) => getFolder(relPath);

  @override
  List<Resource> getChildren() {
    _recorder.recordDirectory(path);
    return _folder.getChildren().map(_recorder._wrap).toList(growable: false);
  }

  @override
  File getFile(String relPath) =>
      _RecordingFile(_recorder, _folder.getFile(relPath));

  @override
  Folder getFolder(String relPath) =>
      _RecordingFolder(_recorder, _folder.getFolder(relPath));
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
  return _listEquals(a, b);
}
