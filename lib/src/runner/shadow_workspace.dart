// Isolated shadow overlay workspace for Dart standalone packages and
// Dart 3.5+ pub workspaces (`resolution: workspace`). Writes instrumented
// sources, `_mutator_runtime`, test coverage wrappers, and rewritten
// `.dart_tool/package_config.json` under `.mutator/work/<runId>/` without
// modifying the user's working tree.

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../core/paths.dart';
import '../core/runner_contract.dart';
import '../core/span_editor.dart';
import '../core/types.dart';
import '../instrument/instrument.dart';
import '../typecheck/checker.dart';
import 'runtime_package.dart';

int _runCounter = 0;

const Set<String> _ignoredTopLevelDirs = <String>{
  '.git',
  '.dart_tool',
  '.mutator',
};

final List<RegExp> _defaultIgnoredSourcePatterns = <RegExp>[
  RegExp(r'\.g\.dart$'),
  RegExp(r'\.freezed\.dart$'),
  RegExp(r'\.gr\.dart$'),
  RegExp(r'\.mocks\.dart$'),
  RegExp(r'\.pb\.dart$'),
  RegExp(r'\.pbenum\.dart$'),
  RegExp(r'\.pbjson\.dart$'),
];

/// Canonicalizes [inputPath] by resolving symlinks on the longest existing
/// prefix so macOS `/var` vs `/private/var` aliases stay consistent.
String canonicalizeWorkspacePath(String inputPath) {
  final normalized = p.normalize(p.absolute(inputPath));
  final type = FileSystemEntity.typeSync(normalized);
  if (type != FileSystemEntityType.notFound) {
    try {
      if (type == FileSystemEntityType.directory) {
        return p.normalize(Directory(normalized).resolveSymbolicLinksSync());
      }
      return p.normalize(File(normalized).resolveSymbolicLinksSync());
    } on FileSystemException {
      return normalized;
    }
  }
  var dir = p.dirname(normalized);
  final tail = <String>[p.basename(normalized)];
  while (dir != p.dirname(dir)) {
    if (Directory(dir).existsSync()) {
      try {
        final resolvedDir = Directory(dir).resolveSymbolicLinksSync();
        return p.normalize(p.joinAll(<String>[resolvedDir, ...tail.reversed]));
      } on FileSystemException {
        return normalized;
      }
    }
    tail.add(p.basename(dir));
    dir = p.dirname(dir);
  }
  return normalized;
}

/// Detected package and workspace metadata for a Dart or Flutter target.
@immutable
final class WorkspaceLayout {
  const WorkspaceLayout({
    required this.packageRoot,
    required this.workspaceRoot,
    required this.packageName,
    required this.isPubWorkspace,
    required this.isFlutter,
    required this.packageConfigPath,
    this.flutterRoot,
  });

  final String packageRoot;
  final String workspaceRoot;
  final String packageName;
  final bool isPubWorkspace;
  final bool isFlutter;
  final String packageConfigPath;
  final String? flutterRoot;

  /// Detects standalone or Dart 3.5+ pub workspace layout starting at [root].
  static WorkspaceLayout detect(String root) {
    final pkgRoot = canonicalizeWorkspacePath(root);
    final pubspecFile = File(p.join(pkgRoot, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      throw RunnerSetupError('Missing pubspec.yaml in $pkgRoot');
    }

    final YamlMap pubspec;
    try {
      final parsed = loadYaml(pubspecFile.readAsStringSync());
      if (parsed is! YamlMap) {
        throw RunnerSetupError('Invalid pubspec.yaml in $pkgRoot');
      }
      pubspec = parsed;
    } on YamlException catch (error) {
      throw RunnerSetupError('Invalid pubspec.yaml in $pkgRoot: $error');
    }

    final rawName = pubspec['name'];
    if (rawName is! String || rawName.isEmpty) {
      throw RunnerSetupError('Missing package name in ${pubspecFile.path}');
    }

    final isWorkspaceMember = pubspec['resolution'] == 'workspace';
    final workspaceRoot = _findWorkspaceRoot(
      pkgRoot,
      isWorkspaceMember: isWorkspaceMember,
    );
    final pkgConfigPath = p.join(
      workspaceRoot,
      '.dart_tool',
      'package_config.json',
    );
    if (!File(pkgConfigPath).existsSync()) {
      throw RunnerSetupError(
        'Missing $pkgConfigPath. Run `dart pub get` first.',
      );
    }

    final flutterInfo = _detectFlutter(pubspec, pkgConfigPath);
    return WorkspaceLayout(
      packageRoot: pkgRoot,
      workspaceRoot: workspaceRoot,
      packageName: rawName,
      isPubWorkspace: workspaceRoot != pkgRoot,
      isFlutter: flutterInfo.isFlutter,
      packageConfigPath: pkgConfigPath,
      flutterRoot: flutterInfo.flutterRoot,
    );
  }
}

/// Isolated shadow overlay workspace containing instrumented sources,
/// `_mutator_runtime`, wrapped test entrypoints, and rewritten `package_config.json`.
final class ShadowWorkspace {
  ShadowWorkspace._({
    required this.layout,
    required this.runId,
    required this.shadowRoot,
    required this.shadowWorkspaceDir,
    required this.shadowPackageDir,
    required this.runtimeDir,
    required this.packageConfigPath,
    required Map<String, InstrumentResult> instrumented,
    required List<Mutant> mutants,
    required Map<String, String> compileErrors,
    required List<String> testFiles,
    required Map<String, String> testFileMap,
  }) : instrumented = Map<String, InstrumentResult>.unmodifiable(instrumented),
       mutants = List<Mutant>.unmodifiable(mutants),
       compileErrors = Map<String, String>.unmodifiable(compileErrors),
       testFiles = List<String>.unmodifiable(testFiles),
       testFileMap = Map<String, String>.unmodifiable(testFileMap);

  final WorkspaceLayout layout;
  final String runId;
  final String shadowRoot;
  final String shadowWorkspaceDir;
  final String shadowPackageDir;
  final String runtimeDir;
  final String packageConfigPath;
  final Map<String, InstrumentResult> instrumented;
  final List<Mutant> mutants;
  final Map<String, String> compileErrors;

  /// Canonical original test file paths (relative keys live in [testFileMap]).
  final List<String> testFiles;

  /// Relative POSIX test path -> original absolute test file path.
  final Map<String, String> testFileMap;

  bool _disposed = false;

  /// Creates an isolated shadow overlay workspace under
  /// `<packageRoot>/.mutator/work/<runId>/`.
  static Future<ShadowWorkspace> create({
    required String root,
    List<String>? sourceFiles,
    List<String>? testFiles,
    InstrumentOptions? instrumentOptions,
    String? runId,
    bool wrapTests = true,
    bool filterCompileErrors = true,
  }) async {
    final layout = WorkspaceLayout.detect(root);
    final pkgRoot = layout.packageRoot;
    final id =
        runId ??
        'run_${DateTime.now().microsecondsSinceEpoch}_${++_runCounter}';
    if (id.isEmpty ||
        id == '.' ||
        id == '..' ||
        RegExp(r'[/\\:\x00]').hasMatch(id)) {
      throw ArgumentError.value(id, 'runId', 'expected a single path segment');
    }
    final shadowRoot = p.join(pkgRoot, '.mutator', 'work', id);
    final shadowWsDir = p.join(shadowRoot, 'ws');
    final relPkg = p.relative(pkgRoot, from: layout.workspaceRoot);
    final shadowPkgDir = relPkg == '.'
        ? shadowWsDir
        : p.normalize(p.join(shadowWsDir, relPkg));

    final discoveredSources =
        (sourceFiles == null
                ? discoverSourceFiles(pkgRoot)
                : sourceFiles
                      .map((String f) => _resolveUnder(pkgRoot, f))
                      .toList())
            .toSet()
            .toList()
          ..sort();

    final discoveredTests =
        (testFiles == null
                ? discoverTestFiles(pkgRoot)
                : testFiles
                      .map((String f) => _resolveUnder(pkgRoot, f))
                      .toList())
            .toSet()
            .toList()
          ..sort();

    final instrumented = <String, InstrumentResult>{};
    final allMutants = <Mutant>[];
    final sourceAbsByRel = <String, String>{};

    for (final absSource in discoveredSources) {
      final rel = relativePath(pkgRoot, absSource);
      sourceAbsByRel[rel] = absSource;
      final sourceText = File(absSource).readAsStringSync();
      final opts = _withIdentity(instrumentOptions, rel);
      final result = instrument(absSource, sourceText, opts);
      instrumented[rel] = result;
      allMutants.addAll(result.mutants);
    }

    final compileErrors = <String, String>{};
    if (filterCompileErrors &&
        allMutants.any((Mutant m) => m.ignored == null)) {
      final placed = <TypecheckMutant>[
        for (final entry in instrumented.entries)
          for (final m in entry.value.mutants)
            if (m.ignored == null)
              TypecheckMutant(
                key: m.key,
                file: sourceAbsByRel[entry.key]!,
                range: m.range,
                replacement: m.replacement,
              ),
      ];
      if (placed.isNotEmpty) {
        final checker = DartTypeChecker(root: pkgRoot);
        try {
          compileErrors.addAll(await checker.check(placed));
        } finally {
          await checker.close();
        }
      }
    }

    final badKeys = compileErrors.keys.toSet();
    final bridgedSources = <String, String>{};
    for (final entry in instrumented.entries) {
      final rel = entry.key;
      final absSource = sourceAbsByRel[rel]!;
      final result = entry.value;
      final activeCount = result.mutants
          .where((Mutant m) => m.ignored == null && !badKeys.contains(m.key))
          .length;
      if (activeCount == 0) {
        continue;
      }
      final stripped = badKeys.isEmpty
          ? result.code
          : stripMutantsFromInstrumentedSource(absSource, result.code, badKeys);
      bridgedSources[rel] = bridgeInstrumentedSource(absSource, stripped);
    }

    // Also inspect part-of relationships so part files don't declare duplicate
    // imports or fail when their owning library had 0 mutants.
    _ensureLibraryImportsForInstrumentedParts(
      pkgRoot: pkgRoot,
      instrumented: instrumented,
      bridgedSources: bridgedSources,
      badKeys: badKeys,
    );

    final owned = Directory(shadowRoot);
    owned.parent.createSync(recursive: true);
    final claim = File('$shadowRoot.lock')..createSync(exclusive: true);
    try {
      if (FileSystemEntity.typeSync(shadowRoot, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw FileSystemException(
          'Shadow workspace already exists',
          shadowRoot,
        );
      }
      owned.createSync();
    } finally {
      claim.deleteSync();
    }
    try {
      final runtimeDir = writeRuntimePackage(shadowRoot).path;
      final testRelSet = <String>{
        for (final absTest in discoveredTests) relativePath(pkgRoot, absTest),
      };
      final testFileMap = <String, String>{
        for (final absTest in discoveredTests)
          relativePath(pkgRoot, absTest): absTest,
      };

      _mirrorWorkspaceBoundary(
        workspaceRoot: layout.workspaceRoot,
        packageRoot: pkgRoot,
        shadowWorkspaceDir: shadowWsDir,
        shadowPackageDir: shadowPkgDir,
        bridgedSources: bridgedSources,
        testFiles: testRelSet,
        wrapTests: wrapTests,
      );

      // Ensure pubspec.lock is strictly newer than all pubspec.yaml files
      // (including _mutator_runtime/pubspec.yaml and copied shadow pubspecs)
      // and older than package_config.json so `dart test`'s
      // `isResolutionUpToDate` fast-path keeps `_mutator_runtime` without
      // modifying the user's tree. Shadow copies may get a fresh mtime on
      // platforms where `File.copySync` does not preserve timestamps (Linux).
      final srcLock = File(p.join(layout.workspaceRoot, 'pubspec.lock'));
      var lockMtime = srcLock.existsSync()
          ? srcLock.lastModifiedSync()
          : DateTime.now();
      for (final yamlPath in <String>{
        p.join(layout.workspaceRoot, 'pubspec.yaml'),
        p.join(pkgRoot, 'pubspec.yaml'),
        p.join(shadowWsDir, 'pubspec.yaml'),
        p.join(shadowPkgDir, 'pubspec.yaml'),
      }) {
        final yamlFile = File(yamlPath);
        if (yamlFile.existsSync()) {
          final ym = yamlFile.lastModifiedSync();
          if (!lockMtime.isAfter(ym)) {
            lockMtime = ym.add(const Duration(seconds: 1));
          }
        }
      }
      if (srcLock.existsSync()) {
        final shadowLock = File(p.join(shadowWsDir, 'pubspec.lock'));
        if (FileSystemEntity.typeSync(shadowLock.path, followLinks: false) ==
            FileSystemEntityType.link) {
          Link(shadowLock.path).deleteSync();
        }
        srcLock.copySync(shadowLock.path);
        shadowLock.setLastModifiedSync(lockMtime);
      }
      final rtPubspec = File(p.join(runtimeDir, 'pubspec.yaml'));
      if (rtPubspec.existsSync()) {
        rtPubspec.setLastModifiedSync(
          lockMtime.subtract(const Duration(seconds: 5)),
        );
      }

      final outConfigPath = _writeShadowPackageConfig(
        layout: layout,
        shadowWorkspaceDir: shadowWsDir,
        shadowPackageDir: shadowPkgDir,
        runtimeDir: runtimeDir,
      );

      if (layout.isPubWorkspace) {
        final pubRefDir = Directory(p.join(shadowPkgDir, '.dart_tool', 'pub'))
          ..createSync(recursive: true);
        final relWs = p.posix.relative(
          toPosixPath(shadowWsDir),
          from: toPosixPath(pubRefDir.path),
        );
        File(p.join(pubRefDir.path, 'workspace_ref.json')).writeAsStringSync(
          jsonEncode(<String, Object?>{'workspaceRoot': relWs}),
        );
      }

      return ShadowWorkspace._(
        layout: layout,
        runId: id,
        shadowRoot: shadowRoot,
        shadowWorkspaceDir: shadowWsDir,
        shadowPackageDir: shadowPkgDir,
        runtimeDir: runtimeDir,
        packageConfigPath: outConfigPath,
        instrumented: instrumented,
        mutants: allMutants,
        compileErrors: compileErrors,
        testFiles: discoveredTests,
        testFileMap: testFileMap,
      );
    } catch (_) {
      final dir = Directory(shadowRoot);
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup on failed setup.
        }
      }
      rethrow;
    }
  }

  /// Resolves a project-relative POSIX path or original absolute path to its
  /// mirrored location inside [shadowPackageDir].
  String shadowPathFor(String path) {
    final rel = p.isAbsolute(path)
        ? relativePath(layout.packageRoot, canonicalizeWorkspacePath(path))
        : normalizeRelativePath(path);
    return p.normalize(
      p.joinAll(<String>[shadowPackageDir, ...rel.split('/')]),
    );
  }

  /// Removes the isolated shadow workspace directory.
  void disposeSync() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final dir = Directory(shadowRoot);
    if (dir.existsSync()) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Best-effort cleanup when OS holds a transient handle.
      }
    }
  }

  /// Async wrapper around [disposeSync].
  Future<void> dispose() async {
    disposeSync();
  }
}

/// Discovers Dart source files under `<root>/lib`, skipping codegen outputs.
List<String> discoverSourceFiles(String packageRoot) {
  final libDir = Directory(p.join(packageRoot, 'lib'));
  if (!libDir.existsSync()) {
    return const <String>[];
  }
  final out = <String>[];
  for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    if (_defaultIgnoredSourcePatterns.any(
      (RegExp re) => re.hasMatch(entity.path),
    )) {
      continue;
    }
    out.add(p.normalize(entity.path));
  }
  out.sort();
  return out;
}

/// Discovers `*_test.dart` files under `<root>/test`.
List<String> discoverTestFiles(String packageRoot) {
  final testDir = Directory(p.join(packageRoot, 'test'));
  if (!testDir.existsSync()) {
    return const <String>[];
  }
  final out = <String>[];
  for (final entity in testDir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('_test.dart')) {
      continue;
    }
    final rel = relativePath(packageRoot, entity.path);
    if (rel.contains('/.mutator_batch/') || rel.endsWith('.orig.dart')) {
      continue;
    }
    out.add(p.normalize(entity.path));
  }
  out.sort();
  return out;
}

/// Rewrites [rawConfigJson] so [packageName] points to [shadowPackageDir],
/// all other relative `rootUri` entries are resolved against
/// [originalDartToolDir], and `_mutator_runtime` points to [runtimeDir].
String rewritePackageConfigJson({
  required String rawConfigJson,
  required String packageName,
  required String originalDartToolDir,
  required String shadowPackageDir,
  required String runtimeDir,
  String? shadowDartToolDir,
}) {
  final decoded = jsonDecode(rawConfigJson);
  if (decoded is! Map<String, Object?>) {
    throw const RunnerSetupError(
      'Invalid package_config.json: expected object',
    );
  }
  final rawPackages = decoded['packages'];
  if (rawPackages is! List<Object?>) {
    throw const RunnerSetupError(
      'Invalid package_config.json: missing packages array',
    );
  }

  final originalDartToolUri = Uri.directory(p.normalize(originalDartToolDir));
  final String shadowPackageUri;
  if (shadowDartToolDir != null) {
    final rel = p.posix.relative(
      toPosixPath(p.normalize(shadowPackageDir)),
      from: toPosixPath(p.normalize(shadowDartToolDir)),
    );
    shadowPackageUri = rel == '..' ? '../' : rel;
  } else {
    shadowPackageUri = _stripTrailingSlash(
      Uri.directory(p.normalize(shadowPackageDir)).toString(),
    );
  }
  final runtimeUri = _stripTrailingSlash(
    Uri.directory(p.normalize(runtimeDir)).toString(),
  );

  final rewrittenPackages = <Map<String, Object?>>[];
  var remappedTarget = false;
  for (final entry in rawPackages) {
    if (entry is! Map<String, Object?>) {
      continue;
    }
    final name = entry['name'];
    if (name == mutatorRuntimePackageName) {
      continue;
    }
    final copy = Map<String, Object?>.of(entry);
    final rawRootUri = copy['rootUri'];
    if (name == packageName) {
      copy['rootUri'] = shadowPackageUri;
      remappedTarget = true;
    } else if (rawRootUri is String && !rawRootUri.startsWith('file://')) {
      final resolved = originalDartToolUri.resolve(rawRootUri);
      copy['rootUri'] = _stripTrailingSlash(resolved.toString());
    }
    rewrittenPackages.add(copy);
  }

  if (!remappedTarget) {
    rewrittenPackages.add(<String, Object?>{
      'name': packageName,
      'rootUri': shadowPackageUri,
      'packageUri': 'lib/',
      'languageVersion': '3.0',
    });
  }

  rewrittenPackages.add(<String, Object?>{
    'name': mutatorRuntimePackageName,
    'rootUri': runtimeUri,
    'packageUri': 'lib/',
    'languageVersion': '3.0',
  });

  final updated = Map<String, Object?>.of(decoded)
    ..['packages'] = rewrittenPackages;
  return const JsonEncoder.withIndent('  ').convert(updated);
}

final RegExp _runtimeHeaderStartPattern = RegExp(
  r'var __mS = <String, Object\?>\{',
);
final RegExp _keysLinePattern = RegExp(r"'keys': (\[.*?\])");
final RegExp _runtimeHeaderEndPattern = RegExp(
  r'T __mW<T>\(T original, List<Object\?>\? pairs\) \{[\s\S]*?\n\}',
);

/// Bridges an `instrument()`-produced Dart file so its `__mA`/`__mC`/`__mH`/
/// `__mCov`/`__mW` calls route through `package:_mutator_runtime/runtime.dart`.
String bridgeInstrumentedSource(
  String file,
  String instrumentedCode, {
  bool addImport = true,
  String? moduleSuffix,
}) {
  final startMatch = _runtimeHeaderStartPattern.firstMatch(instrumentedCode);
  if (startMatch == null) {
    return instrumentedCode;
  }
  final endMatch = _runtimeHeaderEndPattern.firstMatch(
    instrumentedCode.substring(startMatch.start),
  );
  if (endMatch == null) {
    return instrumentedCode;
  }
  final headerStart = startMatch.start;
  final headerEnd = startMatch.start + endMatch.end;
  final headerText = instrumentedCode.substring(headerStart, headerEnd);
  final keysMatch = _keysLinePattern.firstMatch(headerText);
  final keysJson = keysMatch?.group(1) ?? '[]';

  final suffix = moduleSuffix ?? '';
  final modName = '__mMod$suffix';
  final bridgeHeader = suffix.isEmpty
      ? '''
final $modName = __mutator_rt.registerModule(const <String>$keysJson);
dynamic __mStepValue;
String? get __mA => __mutator_rt.mutatorActive;
bool get __mC => __mutator_rt.mutatorCollect;
bool __mH() => __mutator_rt.mutatorHit();
Object? __mCov(List<int> ids) => $modName.cov(ids);
T __mW<T>(T original, List<Object?>? pairs) { if (pairs != null) $modName.weak(original, pairs); return original; }'''
      : '''
final $modName = __mutator_rt.registerModule(const <String>$keysJson);''';

  var updated = instrumentedCode.replaceRange(
    headerStart,
    headerEnd,
    bridgeHeader,
  );
  if (suffix.isNotEmpty) {
    updated = updated
        .replaceAll('__mCov(', '__mCov$suffix(')
        .replaceAll('__mW(', '__mW$suffix(');
    updated = updated.replaceFirst(
      'final $modName = __mutator_rt.registerModule(const <String>$keysJson);',
      'final $modName = __mutator_rt.registerModule(const <String>$keysJson);\n'
          'Object? __mCov$suffix(List<int> ids) => $modName.cov(ids);\n'
          'T __mW$suffix<T>(T original, List<Object?>? pairs) { if (pairs != null) $modName.weak(original, pairs); return original; }',
    );
  }

  if (!addImport) {
    return updated;
  }
  return _insertRuntimeImport(file, updated);
}

String _insertRuntimeImport(String file, String source) {
  final parsed = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  );
  final unit = parsed.unit;
  if (unit.directives.any((Directive d) => d is PartOfDirective)) {
    return source;
  }
  final runtimeUri = 'package:$mutatorRuntimePackageName/runtime.dart';
  if (unit.directives.whereType<ImportDirective>().any(
    (ImportDirective d) => d.uri.stringValue == runtimeUri,
  )) {
    return source;
  }
  const importLine =
      "import 'package:$mutatorRuntimePackageName/runtime.dart' as __mutator_rt;";

  Directive? anchor;
  for (final directive in unit.directives) {
    if (directive is LibraryDirective ||
        directive is ImportDirective ||
        directive is ExportDirective) {
      anchor = directive;
    }
  }
  if (anchor != null) {
    final insertAt = anchor.end;
    return '${source.substring(0, insertAt)}\n$importLine${source.substring(insertAt)}';
  }
  var offset = 0;
  if (source.startsWith('#!')) {
    offset = _lineEnd(source, 0);
  }
  if (source.substring(offset).startsWith('// @dart=')) {
    offset = _lineEnd(source, offset);
  }
  return '${source.substring(0, offset)}$importLine\n${source.substring(offset)}';
}

void _ensureLibraryImportsForInstrumentedParts({
  required String pkgRoot,
  required Map<String, InstrumentResult> instrumented,
  required Map<String, String> bridgedSources,
  required Set<String> badKeys,
}) {
  final partTargets = <String, List<String>>{};
  for (final rel in bridgedSources.keys.toList()) {
    final abs = p.joinAll(<String>[pkgRoot, ...rel.split('/')]);
    final parsed = parseString(
      content: File(abs).readAsStringSync(),
      path: abs,
      throwIfDiagnostics: false,
    );
    final partOf = parsed.unit.directives
        .whereType<PartOfDirective>()
        .firstOrNull;
    if (partOf == null) {
      continue;
    }
    final uri = partOf.uri?.stringValue;
    if (uri == null || uri.isEmpty) {
      continue;
    }
    final libraryAbs = p.normalize(p.join(p.dirname(abs), uri));
    final libraryRel = relativePath(pkgRoot, libraryAbs);
    partTargets.putIfAbsent(libraryRel, () => <String>[]).add(rel);
  }

  var partIndex = 0;
  for (final entry in partTargets.entries) {
    final libraryRel = entry.key;
    final libraryAbs = p.joinAll(<String>[pkgRoot, ...libraryRel.split('/')]);
    if (!File(libraryAbs).existsSync()) {
      continue;
    }
    final libHadMutants = bridgedSources.containsKey(libraryRel);
    var libText =
        bridgedSources[libraryRel] ?? File(libraryAbs).readAsStringSync();
    libText = _insertRuntimeImport(libraryAbs, libText);
    if (!libHadMutants) {
      // Provide shared __mA / __mC / __mH / __mStepValue once in the library.
      final parsed = parseString(
        content: libText,
        path: libraryAbs,
        throwIfDiagnostics: false,
      );
      final insertAt = parsed.unit.directives.isNotEmpty
          ? parsed.unit.directives.last.end
          : 0;
      const sharedBridge = '''

dynamic __mStepValue;
String? get __mA => __mutator_rt.mutatorActive;
bool get __mC => __mutator_rt.mutatorCollect;
bool __mH() => __mutator_rt.mutatorHit();
''';
      libText =
          '${libText.substring(0, insertAt)}$sharedBridge${libText.substring(insertAt)}';
    }
    bridgedSources[libraryRel] = libText;

    for (final partRel in entry.value) {
      final partAbs = p.joinAll(<String>[pkgRoot, ...partRel.split('/')]);
      final res = instrumented[partRel]!;
      final stripped = badKeys.isEmpty
          ? res.code
          : stripMutantsFromInstrumentedSource(partAbs, res.code, badKeys);
      bridgedSources[partRel] = bridgeInstrumentedSource(
        partAbs,
        stripped,
        addImport: false,
        moduleSuffix: '_part_${++partIndex}',
      );
    }
  }
}

/// Removes schemata branches and weak probes belonging to [keysToStrip] (such
/// as compile-error mutants) while preserving surrounding placed mutants.
String stripMutantsFromInstrumentedSource(
  String file,
  String code,
  Set<String> keysToStrip,
) {
  if (keysToStrip.isEmpty) {
    return code;
  }
  final keysMatch = _keysLinePattern.firstMatch(code);
  final List<String> allKeys;
  if (keysMatch != null) {
    final raw = jsonDecode(keysMatch.group(1)!) as List<Object?>;
    allKeys = raw.cast<String>();
  } else {
    allKeys = const <String>[];
  }

  // Unwrapping a stripped outer placement can reveal a nested placement in
  // the restored original expression; repeat until every strippable branch is
  // gone.
  var current = code;
  for (var pass = 0; pass < 64; pass++) {
    final parsed = parseString(
      content: current,
      path: file,
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty) {
      return current;
    }
    final editor = SpanEditor(current);
    parsed.unit.visitChildren(
      _StripMutantVisitor(
        keysToStrip: keysToStrip,
        allKeys: allKeys,
        editor: editor,
      ),
    );
    final next = editor.toString();
    if (next == current) {
      return current;
    }
    current = next;
  }
  return current;
}

final class _StripMutantVisitor extends RecursiveAstVisitor<void> {
  _StripMutantVisitor({
    required this.keysToStrip,
    required this.allKeys,
    required this.editor,
  });

  final Set<String> keysToStrip;
  final List<String> allKeys;
  final SpanEditor editor;

  String? _matchedActiveKey(Expression cond) {
    if (cond is! BinaryExpression || cond.operator.lexeme != '&&') {
      return null;
    }
    final left = cond.leftOperand;
    if (left is! BinaryExpression || left.operator.lexeme != '==') {
      return null;
    }
    final ident = left.leftOperand;
    final literal = left.rightOperand;
    if (ident is! SimpleIdentifier ||
        ident.name != '__mA' ||
        literal is! SimpleStringLiteral) {
      return null;
    }
    final key = literal.value;
    return keysToStrip.contains(key) ? key : null;
  }

  @override
  void visitParenthesizedExpression(ParenthesizedExpression node) {
    final keys = _branchKeys(node.expression);
    if (keys.isNotEmpty && keys.every(keysToStrip.contains)) {
      final original = _fallbackOriginal(node.expression);
      if (original != null) {
        editor.overwrite(node.offset, node.end, original);
        return;
      }
    }
    final inner = node.expression;
    if (inner is ConditionalExpression &&
        _matchedActiveKey(inner.condition) != null) {
      editor.overwrite(node.offset, inner.elseExpression.offset, '');
      editor.overwrite(inner.elseExpression.end, node.end, '');
      inner.elseExpression.accept(this);
      return;
    }
    super.visitParenthesizedExpression(node);
  }

  List<String> _branchKeys(Expression expression) {
    final keys = <String>[];
    Expression current = expression;
    while (true) {
      while (current is ParenthesizedExpression) {
        current = current.expression;
      }
      if (current is! ConditionalExpression) {
        return keys;
      }
      final key = _matchedActiveKey(current.condition);
      if (key == null) {
        return keys;
      }
      keys.add(key);
      current = current.elseExpression;
    }
  }

  String? _fallbackOriginal(Expression expression) {
    Expression current = expression;
    while (true) {
      while (current is ParenthesizedExpression) {
        current = current.expression;
      }
      if (current is ConditionalExpression &&
          _matchedActiveKey(current.condition) != null) {
        current = current.elseExpression;
        continue;
      }
      if (current is! PropertyAccess || current.propertyName.name != r'$2') {
        return null;
      }
      final target = current.target;
      if (target is! RecordLiteral || target.fields.length != 2) {
        return null;
      }
      final field = target.fields[1];
      final original = field is ParenthesizedExpression
          ? field.expression
          : field;
      return original.toSource();
    }
  }

  @override
  void visitIfStatement(IfStatement node) {
    if (node.elseStatement != null &&
        _matchedActiveKey(node.expression) != null) {
      editor.overwrite(node.offset, node.elseStatement!.offset, '');
      node.elseStatement!.accept(this);
      return;
    }
    super.visitIfStatement(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == '__mW' &&
        node.argumentList.arguments.length == 2 &&
        allKeys.isNotEmpty) {
      final pairsArg = node.argumentList.arguments[1];
      if (pairsArg is ListLiteral) {
        final elems = pairsArg.elements;
        for (var i = 0; i + 1 < elems.length; i += 2) {
          final idExpr = elems[i];
          if (idExpr is IntegerLiteral && idExpr.value != null) {
            final idx = idExpr.value!;
            if (idx >= 0 &&
                idx < allKeys.length &&
                keysToStrip.contains(allKeys[idx])) {
              final origArg = node.argumentList.arguments[0];
              editor.overwrite(
                elems[i + 1].offset,
                elems[i + 1].end,
                origArg.toSource(),
              );
            }
          }
        }
        return;
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// Generates a shadow test wrapper delegating to [origImportName] while
/// registering `tearDownAll(_mutator_rt.printCoverageReport)` for coverage
/// collection. Returns `null` if [source] is not a wrappable test entrypoint.
String? generateShadowTestWrapper({
  required String filePath,
  required String source,
  required String origImportName,
}) {
  final parsed = parseString(
    content: source,
    path: filePath,
    throwIfDiagnostics: false,
  );
  if (parsed.errors.isNotEmpty) {
    return null;
  }
  final unit = parsed.unit;
  if (unit.directives.any((Directive d) => d is PartOfDirective)) {
    return null;
  }
  final mainDecl = unit.declarations
      .whereType<FunctionDeclaration>()
      .where((FunctionDeclaration d) => d.name.lexeme == 'main')
      .firstOrNull;
  if (mainDecl == null) {
    return null;
  }

  final params =
      mainDecl.functionExpression.parameters?.parameters ??
      const <FormalParameter>[];
  final hasRequiredParams = params.any((FormalParameter p) => p.isRequired);
  final usesFlutterTest = unit.directives.whereType<ImportDirective>().any(
    (ImportDirective d) =>
        d.uri.stringValue == 'package:flutter_test/flutter_test.dart',
  );
  final testImport = usesFlutterTest
      ? 'package:flutter_test/flutter_test.dart'
      : 'package:test/test.dart';
  final signature = hasRequiredParams ? 'List<String> args' : '';
  final callArgs = hasRequiredParams ? 'args' : '';

  return '''
// Generated by mutator_dart shadow workspace
import 'package:$mutatorRuntimePackageName/runtime.dart' as _mutator_rt;
import '$testImport' show tearDownAll;
import '${dartImportPath(origImportName)}' as _mutator_orig;

Future<void> main($signature) async {
  if (_mutator_rt.mutatorCollect) {
    tearDownAll(_mutator_rt.printCoverageReport);
  }
  await (_mutator_orig.main($callArgs) as dynamic);
}
''';
}

String _findWorkspaceRoot(String pkgRoot, {required bool isWorkspaceMember}) {
  final hasLocalConfig = File(
    p.join(pkgRoot, '.dart_tool', 'package_config.json'),
  ).existsSync();
  if (!isWorkspaceMember && hasLocalConfig) {
    return pkgRoot;
  }

  var current = pkgRoot;
  while (true) {
    final parent = p.dirname(current);
    if (parent == current) {
      return pkgRoot;
    }
    current = parent;
    final candidateConfig = p.join(
      current,
      '.dart_tool',
      'package_config.json',
    );
    if (File(candidateConfig).existsSync()) {
      if (!isWorkspaceMember) {
        return current;
      }
      final ancestorPubspec = File(p.join(current, 'pubspec.yaml'));
      if (ancestorPubspec.existsSync()) {
        try {
          final parsed = loadYaml(ancestorPubspec.readAsStringSync());
          if (parsed is YamlMap && parsed.containsKey('workspace')) {
            return current;
          }
        } on YamlException {
          // Fall through and return ancestor with package_config.json.
        }
      }
      return current;
    }
  }
}

({bool isFlutter, String? flutterRoot}) _detectFlutter(
  YamlMap pubspec,
  String packageConfigPath,
) {
  var isFlutter = pubspec.containsKey('flutter');
  if (!isFlutter) {
    for (final section in const <String>['dependencies', 'dev_dependencies']) {
      final deps = pubspec[section];
      if (deps is YamlMap && deps.containsKey('flutter')) {
        isFlutter = true;
        break;
      }
    }
  }

  String? flutterRoot;
  try {
    final decoded = jsonDecode(File(packageConfigPath).readAsStringSync());
    if (decoded is Map<String, Object?>) {
      final rawRoot = decoded['flutterRoot'];
      if (rawRoot is String && rawRoot.isNotEmpty) {
        flutterRoot = rawRoot;
        isFlutter = true;
      }
      final packages = decoded['packages'];
      if (packages is List<Object?>) {
        for (final pkg in packages) {
          if (pkg is! Map<String, Object?>) {
            continue;
          }
          final name = pkg['name'];
          if (name == 'flutter' || name == 'sky_engine') {
            isFlutter = true;
            if (flutterRoot == null &&
                name == 'flutter' &&
                pkg['rootUri'] is String) {
              final uri = Uri.directory(p.dirname(packageConfigPath))
                  .resolve(pkg['rootUri']! as String);
              if (uri.scheme == 'file') {
                flutterRoot = p.normalize(p.join(uri.toFilePath(), '..', '..'));
              }
            }
          }
        }
      }
    }
  } on Object {
    // Ignore malformed package_config; pubspec inspection already ran.
  }

  return (isFlutter: isFlutter, flutterRoot: flutterRoot);
}

void _mirrorWorkspaceBoundary({
  required String workspaceRoot,
  required String packageRoot,
  required String shadowWorkspaceDir,
  required String shadowPackageDir,
  required Map<String, String> bridgedSources,
  required Set<String> testFiles,
  required bool wrapTests,
}) {
  if (workspaceRoot == packageRoot) {
    _mirrorPackageDir(
      packageRoot: packageRoot,
      shadowPackageDir: shadowPackageDir,
      bridgedSources: bridgedSources,
      testFiles: testFiles,
      wrapTests: wrapTests,
    );
    return;
  }

  final relSegments = p.split(p.relative(packageRoot, from: workspaceRoot));
  var srcCursor = workspaceRoot;
  var dstCursor = shadowWorkspaceDir;
  for (final segment in relSegments) {
    Directory(dstCursor).createSync(recursive: true);
    for (final entity in Directory(srcCursor).listSync(followLinks: false)) {
      final base = p.basename(entity.path);
      if (_ignoredTopLevelDirs.contains(base) || base == segment) {
        continue;
      }
      Link(p.join(dstCursor, base)).createSync(entity.path);
    }
    srcCursor = p.join(srcCursor, segment);
    dstCursor = p.join(dstCursor, segment);
  }

  _mirrorPackageDir(
    packageRoot: packageRoot,
    shadowPackageDir: shadowPackageDir,
    bridgedSources: bridgedSources,
    testFiles: testFiles,
    wrapTests: wrapTests,
  );
}

void _mirrorPackageDir({
  required String packageRoot,
  required String shadowPackageDir,
  required Map<String, String> bridgedSources,
  required Set<String> testFiles,
  required bool wrapTests,
}) {
  Directory(shadowPackageDir).createSync(recursive: true);

  // Collect relative directories containing files we need to write (mutated
  // sources or wrapped tests) so other directories can be symlinked directly.
  final materializedDirs = <String>{};
  void markParents(String relFile) {
    var dir = p.posix.dirname(relFile);
    while (dir != '.' && dir.isNotEmpty) {
      materializedDirs.add(dir);
      dir = p.posix.dirname(dir);
    }
  }

  for (final rel in bridgedSources.keys) {
    markParents(rel);
  }
  if (wrapTests) {
    for (final rel in testFiles) {
      markParents(rel);
    }
  }

  void copyOrLinkDir(String srcDir, String dstDir, String relPrefix) {
    Directory(dstDir).createSync(recursive: true);
    for (final entity in Directory(srcDir).listSync(followLinks: false)) {
      final base = p.basename(entity.path);
      if (relPrefix.isEmpty && _ignoredTopLevelDirs.contains(base)) {
        continue;
      }
      final rel = relPrefix.isEmpty ? base : '$relPrefix/$base';
      final dstPath = p.join(dstDir, base);

      if (entity is Directory) {
        if (materializedDirs.contains(rel) ||
            rel.startsWith('test/fixtures/')) {
          copyOrLinkDir(entity.path, dstPath, rel);
        } else {
          Link(dstPath).createSync(entity.path);
        }
        continue;
      }

      if (entity is File) {
        final bridged = bridgedSources[rel];
        if (bridged != null) {
          File(dstPath).writeAsStringSync(bridged);
          continue;
        }
        final isFixtureTest = rel.startsWith('test/fixtures/');
        if (wrapTests && testFiles.contains(rel) && !isFixtureTest) {
          final source = entity.readAsStringSync();
          final origName = '${p.basenameWithoutExtension(base)}.orig.dart';
          final wrapper = generateShadowTestWrapper(
            filePath: entity.path,
            source: source,
            origImportName: origName,
          );
          if (wrapper != null) {
            File(p.join(dstDir, origName)).writeAsStringSync(source);
            File(dstPath).writeAsStringSync(wrapper);
            continue;
          }
        }
        entity.copySync(dstPath);
        continue;
      }

      Link(dstPath).createSync(entity.path);
    }
  }

  copyOrLinkDir(packageRoot, shadowPackageDir, '');
}

String _writeShadowPackageConfig({
  required WorkspaceLayout layout,
  required String shadowWorkspaceDir,
  required String shadowPackageDir,
  required String runtimeDir,
}) {
  final dstDartToolDir = Directory(p.join(shadowWorkspaceDir, '.dart_tool'))
    ..createSync(recursive: true);
  final srcDartToolDir = p.join(layout.workspaceRoot, '.dart_tool');

  for (final aux in const <String>[
    'hooks_runner',
    'native_assets.yaml',
    'package_graph.json',
  ]) {
    final srcAux = p.join(srcDartToolDir, aux);
    if (FileSystemEntity.typeSync(srcAux) != FileSystemEntityType.notFound) {
      Link(p.join(dstDartToolDir.path, aux)).createSync(srcAux);
    }
  }

  final rewritten = rewritePackageConfigJson(
    rawConfigJson: File(layout.packageConfigPath).readAsStringSync(),
    packageName: layout.packageName,
    originalDartToolDir: srcDartToolDir,
    shadowPackageDir: shadowPackageDir,
    runtimeDir: runtimeDir,
    shadowDartToolDir: dstDartToolDir.path,
  );
  final outPath = p.join(dstDartToolDir.path, 'package_config.json');
  final outFile = File(outPath)..writeAsStringSync(rewritten);
  final lockFile = File(p.join(shadowWorkspaceDir, 'pubspec.lock'));
  if (lockFile.existsSync()) {
    final lockMtime = lockFile.lastModifiedSync();
    if (!outFile.lastModifiedSync().isAfter(lockMtime)) {
      outFile.setLastModifiedSync(lockMtime.add(const Duration(seconds: 1)));
    }
  }
  return outPath;
}

InstrumentOptions _withIdentity(InstrumentOptions? options, String rel) {
  if (options == null) {
    return InstrumentOptions(identity: rel);
  }
  return InstrumentOptions(
    ranges: options.ranges,
    excludedMutators: options.excludedMutators,
    mutators: options.mutators,
    weak: options.weak,
    subsumeCoarse: options.subsumeCoarse,
    minimalRelational: options.minimalRelational,
    skipHangs: options.skipHangs,
    enabledMutators: options.enabledMutators,
    ignorers: options.ignorers,
    arid: options.arid,
    identity: options.identity ?? rel,
  );
}

String _resolveUnder(String root, String file) {
  final abs = p.isAbsolute(file) ? file : p.join(root, file);
  return canonicalizeWorkspacePath(abs);
}

String _stripTrailingSlash(String uri) =>
    uri.endsWith('/') ? uri.substring(0, uri.length - 1) : uri;

int _lineEnd(String source, int start) {
  final nl = source.indexOf('\n', start);
  return nl < 0 ? source.length : nl + 1;
}

/// Encodes a relative filesystem path for a generated single-quoted import.
String dartImportPath(String path) =>
    Uri(pathSegments: path.split('/'))
        .toString()
        .replaceAll("'", '%27')
        .replaceAll(r'$', '%24');
