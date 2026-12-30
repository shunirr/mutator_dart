// Concrete `Session` implementation running `dart test --reporter=json`
// (and `flutter test --machine` with optional single-invocation Flutter batch
// execution) inside an isolated `ShadowWorkspace` with `ProcessGuard` and
// `RunClock` enforcement.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../ast/facts.dart';
import '../core/classify.dart';
import '../core/hash.dart';
import '../core/paths.dart';
import '../core/runner_contract.dart';
import '../core/types.dart';
import '../exec/run_clock.dart';
import '../impact/local_imports.dart';
import 'process_guard.dart';
import 'runtime_package.dart';
import 'shadow_workspace.dart';

/// Parsed per-test outcome from a Dart/Flutter NDJSON test stream.
@immutable
final class ParsedTestOutcome {
  ParsedTestOutcome({
    required this.id,
    required this.suitePath,
    required this.failed,
    required this.durationMs,
    required List<String> messages,
  }) : messages = List<String>.unmodifiable(messages);

  final String id;
  final String suitePath;
  final bool failed;
  final double durationMs;
  final List<String> messages;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParsedTestOutcome &&
          other.id == id &&
          other.suitePath == suitePath &&
          other.failed == failed &&
          other.durationMs == durationMs &&
          _listEquals(other.messages, messages);

  @override
  int get hashCode =>
      Object.hash(id, suitePath, failed, durationMs, Object.hashAll(messages));
}

const _batchTeardownMarker = '__mutator_batch_teardown_complete__';

/// Incremental NDJSON parser for `dart test -r json` and `flutter test --machine`.
// mutator-critical
final class DartTestJsonParser {
  DartTestJsonParser({
    String Function(String suitePath)? normalizeSuitePath,
    this._onSuiteLoaded,
    this._onSuiteFinished,
    this._onTestDone,
  }) : _normalizeSuitePath = normalizeSuitePath ?? normalizeRelativePath;

  final String Function(String suitePath) _normalizeSuitePath;
  final void Function(String suitePath)? _onSuiteLoaded;
  final void Function(String suitePath)? _onSuiteFinished;
  final void Function(ParsedTestOutcome outcome)? _onTestDone;

  final String Function(String id) _distinct = numberDuplicates();
  final Map<int, String> _suites = <int, String>{};
  final Map<int, _ActiveTest> _tests = <int, _ActiveTest>{};
  final Map<int, int> _suiteExpectedTests = <int, int>{};
  final Map<int, int> _suiteCompletedTests = <int, int>{};
  final Set<int> _batchTeardowns = {};
  final Set<String> _completedBatches = {};
  final Set<int> _finishedSuites = <int>{};

  final List<ParsedTestOutcome> outcomes = <ParsedTestOutcome>[];
  final List<FileErrorReport> fileErrors = <FileErrorReport>[];
  final List<String> unhandledErrors = <String>[];
  final List<String> nonJsonLines = <String>[];
  final Set<String> skippedIds = <String>{};
  final Map<String, TestLocation> index = <String, TestLocation>{};

  final Map<String, List<String>> coverage = <String, List<String>>{};
  final Map<String, List<String>> infected = <String, List<String>>{};
  final Set<String> staticKeys = <String>{};
  final Map<String, Set<String>> staticByFile = <String, Set<String>>{};
  final Map<String, int> hits = <String, int>{};

  bool? doneSuccess;
  int? _allSuitesCount;

  /// Parses all [lines] and returns `this` for fluent usage.
  DartTestJsonParser feedAll(Iterable<String> lines) {
    for (final line in lines) {
      feedLine(line);
    }
    return this;
  }

  /// Parses one NDJSON line from the test runner stream.
  void feedLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) {
      return;
    }
    if (!trimmed.startsWith('{')) {
      nonJsonLines.add(trimmed);
      return;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      nonJsonLines.add(trimmed);
      return;
    }
    if (decoded is! Map<String, Object?>) {
      return;
    }
    final type = decoded['type'];
    if (type is! String) {
      return;
    }
    switch (type) {
      case 'suite':
        _handleSuite(decoded);
      case 'group':
        _handleGroup(decoded);
      case 'allSuites':
        _allSuitesCount = (decoded['count'] as num?)?.toInt();
      case 'testStart':
        _handleTestStart(decoded);
      case 'print':
        _handlePrint(decoded);
      case 'error':
        _handleError(decoded);
      case 'testDone':
        _handleTestDone(decoded);
      case 'done':
        doneSuccess = decoded['success'] as bool?;
    }
  }

  /// Total suite count announced by `allSuites`, if seen.
  int? get allSuitesCount => _allSuitesCount;

  /// Converts parsed events into a [RunReport] consumed by [classifyRun].
  RunReport toRunReport({
    required Set<String> selectedIds,
    bool wholeFileFallback = false,
    List<String> extraRunErrors = const <String>[],
  }) {
    final effectiveSelected = Set<String>.of(selectedIds);
    final tests = <RunTestReport>[];
    for (final outcome in outcomes) {
      final unselected = !selectedIds.contains(outcome.id);
      if (wholeFileFallback && unselected && outcome.failed) {
        effectiveSelected.add(outcome.id);
      }
      final fileOnly = wholeFileFallback && unselected
          ? outcome.suitePath
          : null;
      tests.add(
        RunTestReport(
          id: outcome.id,
          fileOnly: fileOnly,
          failed: outcome.failed,
          messages: outcome.messages,
        ),
      );
    }

    return RunReport(
      tests: tests,
      fileErrors: fileErrors,
      runErrors: <String>[...unhandledErrors, ...extraRunErrors],
      selected: effectiveSelected,
    );
  }

  /// Converts parsed events from a baseline dry run into a [DryRunResult].
  DryRunResult toDryRunResult({
    required String packageRoot,
    required Map<String, String> testFingerprints,
    Map<String, List<String>> deps = const <String, List<String>>{},
  }) {
    final tests = <TestInfo>[];
    final failed = <String>[];
    final failures = <String, String>{};
    final builtIndex = Map<String, TestLocation>.of(index);

    for (final fileError in fileErrors) {
      if (!failed.contains(fileError.file)) {
        failed.add(fileError.file);
      }
      failures.putIfAbsent(fileError.file, () => fileError.message);
    }

    for (final outcome in outcomes) {
      final moduleAbs = p.normalize(
        p.joinAll(<String>[packageRoot, ...outcome.suitePath.split('/')]),
      );
      builtIndex.putIfAbsent(
        outcome.id,
        () => TestLocation(moduleId: moduleAbs, taskId: outcome.id),
      );
      final fileFingerprint = testFingerprints[outcome.suitePath] ?? '';
      tests.add(
        TestInfo(
          id: outcome.id,
          fingerprint: hash('$fileFingerprint\u0000${outcome.id}'),
          durationMs: outcome.durationMs,
        ),
      );
      if (outcome.failed) {
        failed.add(outcome.id);
        if (outcome.messages.isNotEmpty) {
          failures[outcome.id] = outcome.messages.first;
        }
      }
    }

    for (final err in unhandledErrors) {
      final id = err.split('\n').first;
      failed.add(id);
      failures.putIfAbsent(id, () => err);
    }

    return DryRunResult(
      tests: tests,
      coverage: coverage,
      staticKeys: staticKeys,
      failed: failed,
      failures: failures.isEmpty ? null : failures,
      hits: hits,
      index: builtIndex,
      staticByFile: staticByFile,
      deps: deps,
      infected: infected.isEmpty ? null : infected,
    );
  }

  void _handleSuite(Map<String, Object?> event) {
    final suite = event['suite'];
    if (suite is! Map<String, Object?>) {
      return;
    }
    final id = (suite['id'] as num?)?.toInt();
    if (id == null) {
      return;
    }
    final rawPath = suite['path'] as String? ?? '';
    _suites[id] = _normalizeSuitePath(rawPath);
  }

  void _handleGroup(Map<String, Object?> event) {
    final group = event['group'];
    if (group is! Map<String, Object?>) {
      return;
    }
    if (group['parentID'] != null) {
      return;
    }
    final suiteId = (group['suiteID'] as num?)?.toInt();
    final testCount = (group['testCount'] as num?)?.toInt();
    if (suiteId != null && testCount != null) {
      _suiteExpectedTests[suiteId] = testCount;
    }
  }

  void _handleTestStart(Map<String, Object?> event) {
    final test = event['test'];
    if (test is! Map<String, Object?>) {
      return;
    }
    final id = (test['id'] as num?)?.toInt();
    final suiteId = (test['suiteID'] as num?)?.toInt();
    final name = test['name'] as String?;
    if (id == null || suiteId == null || name == null) {
      return;
    }
    final groupIds = test['groupIDs'] as List<Object?>? ?? const <Object?>[];
    final time = (event['time'] as num?)?.toDouble() ?? 0.0;
    final metadata = test['metadata'] as Map<String, Object?>?;
    final metaSkip = metadata?['skip'] == true;
    final isLoading = groupIds.isEmpty && name.startsWith('loading ');
    final isScaffold = name == '(setUpAll)' || name == '(tearDownAll)';

    _tests[id] = _ActiveTest(
      id: id,
      suiteId: suiteId,
      rawName: name,
      startTime: time,
      isLoading: isLoading,
      isScaffold: isScaffold,
      metaSkip: metaSkip,
    );
  }

  void _handlePrint(Map<String, Object?> event) {
    final message = event['message'];
    if (message == _batchTeardownMarker) {
      final id = (event['testID'] as num?)?.toInt();
      if (id != null) _batchTeardowns.add(id);
      return;
    }
    if (message is! String || !message.startsWith(mutatorCoverageMarker)) {
      return;
    }
    final testId = (event['testID'] as num?)?.toInt();
    final active = testId == null ? null : _tests[testId];
    final suitePath = active == null ? null : _suites[active.suiteId];
    if (suitePath == null) {
      return;
    }
    final rawJson = message.substring(mutatorCoverageMarker.length);
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException {
      return;
    }
    if (decoded is! Map<String, Object?>) {
      return;
    }
    _mergeCoveragePayload(suitePath, decoded);
  }

  void _handleError(Map<String, Object?> event) {
    final error = (event['error'] as String?) ?? '';
    final stack = (event['stackTrace'] as String?) ?? '';
    final message = stack.isEmpty ? error : '$error\n$stack';
    final testId = (event['testID'] as num?)?.toInt();
    final active = testId == null ? null : _tests[testId];
    if (active != null) {
      active.errors.add(message);
    } else if (message.isNotEmpty) {
      unhandledErrors.add(message);
    }
  }

  void _handleTestDone(Map<String, Object?> event) {
    final testId = (event['testID'] as num?)?.toInt();
    if (testId == null) {
      return;
    }
    final active = _tests[testId];
    if (active == null) {
      return;
    }
    final suitePath = _suites[active.suiteId] ?? '';
    final result = (event['result'] as String?) ?? 'error';
    final hidden = event['hidden'] == true;
    final skipped = event['skipped'] == true || active.metaSkip;
    final time = (event['time'] as num?)?.toDouble() ?? active.startTime;

    if (active.isLoading) {
      if (result == 'success') {
        _onSuiteLoaded?.call(suitePath);
      } else {
        final msg = active.errors.isEmpty
            ? 'Failed to load $suitePath'
            : active.errors.join('\n');
        fileErrors.add(FileErrorReport(file: suitePath, message: msg));
      }
      return;
    }

    if (_batchTeardowns.remove(testId) &&
        result == 'success' &&
        !skipped &&
        (hidden || active.isScaffold)) {
      _completedBatches.add(suitePath);
    }
    if (hidden || active.isScaffold) {
      if (result != 'success') {
        final msg = active.errors.isEmpty
            ? '${active.rawName} failed in $suitePath'
            : active.errors.join('\n');
        fileErrors.add(FileErrorReport(file: suitePath, message: msg));
      }
      return;
    }

    final completed = (_suiteCompletedTests[active.suiteId] ?? 0) + 1;
    _suiteCompletedTests[active.suiteId] = completed;
    final expected = _suiteExpectedTests[active.suiteId];
    if (expected != null &&
        completed >= expected &&
        _finishedSuites.add(active.suiteId)) {
      _onSuiteFinished?.call(suitePath);
    }

    if (skipped) {
      skippedIds.add('$suitePath#${active.rawName}');
      return;
    }

    final canonicalId = _distinct('$suitePath#${active.rawName}');
    final durationMs = math.max(0.0, time - active.startTime);
    final failed = result != 'success';
    final outcome = ParsedTestOutcome(
      id: canonicalId,
      suitePath: suitePath,
      failed: failed,
      durationMs: durationMs,
      messages: active.errors,
    );
    outcomes.add(outcome);
    _onTestDone?.call(outcome);
  }

  void _mergeCoveragePayload(String suitePath, Map<String, Object?> payload) {
    void mergeBucket(
      Object? rawSection,
      Set<String>? staticTarget,
      Map<String, Set<String>>? staticByFileTarget,
      Map<String, List<String>> perTestTarget,
    ) {
      if (rawSection is! Map<String, Object?>) {
        return;
      }
      final rawStatic = rawSection['static'];
      if (rawStatic is List<Object?>) {
        for (final key in rawStatic) {
          if (key is! String) {
            continue;
          }
          staticTarget?.add(key);
          if (staticByFileTarget != null) {
            (staticByFileTarget[suitePath] ??= <String>{}).add(key);
          }
        }
      }
      final rawPerTest = rawSection['perTest'];
      if (rawPerTest is Map<String, Object?>) {
        for (final entry in rawPerTest.entries) {
          final testId = '$suitePath#${entry.key}';
          final keys = entry.value;
          if (keys is! List<Object?>) {
            continue;
          }
          for (final key in keys) {
            if (key is! String) {
              continue;
            }
            final list = perTestTarget[key] ??= <String>[];
            if (!list.contains(testId)) {
              list.add(testId);
            }
          }
        }
      }
    }

    mergeBucket(payload['cov'], staticKeys, staticByFile, coverage);
    mergeBucket(payload['inf'], null, null, infected);

    final rawHits = payload['hits'];
    if (rawHits is Map<String, Object?>) {
      for (final entry in rawHits.entries) {
        final count = (entry.value as num?)?.toInt() ?? 0;
        if (count > 0) {
          hits[entry.key] = (hits[entry.key] ?? 0) + count;
        }
      }
    }
  }
}

/// Builds the CLI executable and argument list for `dart test` or
/// `flutter test`.
({String executable, List<String> arguments}) buildTestCommand({
  required bool isFlutter,
  required List<String> suiteArgs,
  String? dartExecutable,
  String? flutterExecutable,
  int? concurrency,
  String? nameFilter,
  bool earlyExit = false,
}) {
  if (isFlutter) {
    return (
      executable: flutterExecutable ?? 'flutter',
      arguments: <String>[
        'test',
        '--machine',
        '--no-pub',
        if (concurrency != null) '--concurrency=$concurrency',
        if (nameFilter != null) ...<String>['--name', nameFilter],
        ...suiteArgs,
      ],
    );
  }
  return (
    executable: dartExecutable ?? _defaultDartExecutable(),
    arguments: <String>[
      'test',
      '--reporter=json',
      if (earlyExit) '--fail-fast',
      if (concurrency != null) '--concurrency=$concurrency',
      if (nameFilter != null) ...<String>['--name', nameFilter],
      ...suiteArgs,
    ],
  );
}

/// Builds the subprocess environment map with runtime switching variables and
/// optional `--old_gen_heap_size=<mb>` VM memory cap.
Map<String, String> buildTestEnvironment({
  Map<String, String>? baseEnv,
  String? activeKey,
  required bool collect,
  int? hitLimit,
  int? maxHeapMb,
}) {
  final env = Map<String, String>.of(baseEnv ?? Platform.environment);
  env['MUTATOR_ACTIVE'] = activeKey ?? '';
  env['MUTATOR_COLLECT'] = collect ? 'true' : 'false';
  if (hitLimit != null) {
    env['MUTATOR_HIT_LIMIT'] = '$hitLimit';
  } else {
    env.remove('MUTATOR_HIT_LIMIT');
  }
  if (maxHeapMb != null && maxHeapMb > 0) {
    final flag = '--old_gen_heap_size=$maxHeapMb';
    final existing = env['DART_VM_OPTIONS']?.trim() ?? '';
    if (existing.isEmpty) {
      env['DART_VM_OPTIONS'] = flag;
    } else if (!existing.contains('--old_gen_heap_size=')) {
      env['DART_VM_OPTIONS'] = '$existing $flag';
    }
  }
  return env;
}

/// Builds an anchored `--name` regex matching [testIds], or returns `null`
/// when all known tests in the referenced suites are selected.
String? buildNameFilterPattern(
  List<String> testIds,
  Map<String, List<String>>? knownTestsBySuite,
) {
  if (testIds.isEmpty) {
    return null;
  }
  final selectedBySuite = <String, Set<String>>{};
  final names = <String>{};
  for (final id in testIds) {
    final hashIndex = id.indexOf('#');
    if (hashIndex < 0) {
      continue;
    }
    final suite = id.substring(0, hashIndex);
    final rawName = _stripDuplicateSuffix(id.substring(hashIndex + 1));
    if (rawName.isEmpty) {
      continue;
    }
    names.add(rawName);
    (selectedBySuite[suite] ??= <String>{}).add(rawName);
  }
  if (names.isEmpty) {
    return null;
  }
  if (knownTestsBySuite != null) {
    var allCovered = true;
    for (final entry in selectedBySuite.entries) {
      final known = knownTestsBySuite[entry.key];
      if (known == null || known.any((String n) => !entry.value.contains(n))) {
        allCovered = false;
        break;
      }
    }
    if (allCovered) {
      return null;
    }
  }
  final escaped = names.map(RegExp.escape).toList()..sort();
  return '^(?:${escaped.join('|')})\$';
}

String _dartString(String value) => jsonEncode(value).replaceAll(r'$', r'\$');

/// Generates a single-invocation Flutter batch test file under
/// `test/.mutator_batch/` running each mutant's covering suites inside isolated
/// `group('__mutator_batch:<key>', ...)` blocks.
String generateFlutterBatchTestSource({
  required String mutantKey,
  required List<String> suiteImports,
  required int? hitLimit,
  bool isFlutter = true,
}) {
  final testImport = isFlutter
      ? 'package:flutter_test/flutter_test.dart'
      : 'package:test/test.dart';
  final imports = StringBuffer()
    ..writeln("import 'package:_mutator_runtime/runtime.dart' as _mutator_rt;")
    ..writeln("import '$testImport';");
  for (var i = 0; i < suiteImports.length; i++) {
    imports.writeln(
      "import '${dartImportPath(suiteImports[i])}' as _suite_$i;",
    );
  }
  final calls = StringBuffer();
  for (var i = 0; i < suiteImports.length; i++) {
    calls.writeln("      group('suite_$i', _suite_$i.main);");
  }
  final limitArg = hitLimit == null ? '' : ', hitLimit: $hitLimit';
  return '''
$imports
void main() {
  tearDownAll(() => print('$_batchTeardownMarker'));
  group(${_dartString('__mutator_batch:$mutantKey')}, () {
    setUp(() {
      _mutator_rt.resetMutatorState(
        active: ${_dartString(mutantKey)},
        collect: false$limitArg,
      );
    });
    tearDown(() {
      _mutator_rt.resetMutatorState(collect: false);
    });
$calls
  });
}
''';
}

/// [Session] implementation driving `dart test --reporter=json` and
/// `flutter test --machine` inside an isolated [ShadowWorkspace].
final class DartTestSession implements Session {
  DartTestSession._({
    required this.workspace,
    required this.maxWorkers,
    required this.maxHeapMb,
    required this.earlyExit,
    required this.killMatrix,
    required this.flutterBatch,
    required this.isFlutter,
    required this.dartExecutable,
    required this.flutterExecutable,
    required this.mutatorDir,
    this.stopProcessRecording,
  });

  final ShadowWorkspace workspace;
  final int? maxWorkers;
  final int? maxHeapMb;
  final bool earlyExit;
  final bool killMatrix;
  final bool flutterBatch;
  final bool isFlutter;
  final String? dartExecutable;
  final String? flutterExecutable;
  final String mutatorDir;
  final void Function()? stopProcessRecording;

  final _entryForSuite = <String, String>{};
  final _suiteForEntry = <String, String>{};
  Directory? _entryDir;
  final Set<GuardedProcess> _activeProcesses = <GuardedProcess>{};
  final Map<String, TestLocation> _testIndex = <String, TestLocation>{};
  final Map<String, List<String>> _knownTestsBySuite = <String, List<String>>{};
  bool _closed = false;

  /// Creates and initializes a [DartTestSession] for [root].
  static Future<DartTestSession> create({
    required String root,
    List<String>? sourceFiles,
    List<String>? testFiles,
    InstrumentOptions? instrumentOptions,
    int? maxWorkers,
    int? maxHeapMb,
    bool earlyExit = true,
    bool killMatrix = false,
    bool flutterBatch = false,
    bool? isFlutter,
    String? dartExecutable,
    String? flutterExecutable,
    String? runId,
    bool reapOrphansOnStart = true,
    bool recordActiveProcesses = false,
    bool filterCompileErrors = true,
  }) async {
    final layout = WorkspaceLayout.detect(root);
    final mutatorDir = p.join(layout.packageRoot, '.mutator');
    if (reapOrphansOnStart) {
      reapOrphans(mutatorDir);
    }

    final workspace = await ShadowWorkspace.create(
      root: layout.packageRoot,
      sourceFiles: sourceFiles,
      testFiles: testFiles,
      instrumentOptions: instrumentOptions,
      runId: runId,
      filterCompileErrors: filterCompileErrors,
    );

    final resolvedFlutterExe =
        flutterExecutable ?? _discoverFlutterExecutable(layout);
    final session = DartTestSession._(
      workspace: workspace,
      maxWorkers: maxWorkers,
      maxHeapMb: maxHeapMb,
      earlyExit: killMatrix ? false : earlyExit,
      killMatrix: killMatrix,
      flutterBatch: flutterBatch,
      isFlutter: isFlutter ?? layout.isFlutter,
      dartExecutable: dartExecutable,
      flutterExecutable: resolvedFlutterExe,
      mutatorDir: mutatorDir,
      stopProcessRecording: recordActiveProcesses
          ? recordProcesses(mutatorDir)
          : null,
    );
    return session;
  }

  @override
  List<Mutant> mutants() => workspace.mutants;

  @override
  Future<List<String>> testFiles() async => workspace.testFiles;

  @override
  Future<List<String>?> relatedTestFiles(List<String> sources) async => null;

  @override
  bool excludesTestFile(String file) => false;

  @override
  List<String> configFiles() {
    final candidates = <String>[
      p.join(workspace.layout.packageRoot, 'pubspec.yaml'),
      p.join(workspace.layout.packageRoot, 'pubspec.lock'),
      p.join(workspace.layout.packageRoot, 'dart_test.yaml'),
      p.join(workspace.layout.packageRoot, 'analysis_options.yaml'),
      if (workspace.layout.isPubWorkspace) ...<String>[
        p.join(workspace.layout.workspaceRoot, 'pubspec.yaml'),
        p.join(workspace.layout.workspaceRoot, 'pubspec.lock'),
        p.join(workspace.layout.workspaceRoot, 'analysis_options.yaml'),
      ],
    ];
    return <String>[
      for (final path in candidates)
        if (File(path).existsSync()) path,
    ];
  }

  @override
  void useTestIndex(Map<String, TestLocation> index) {
    _testIndex
      ..clear()
      ..addAll(index);
    _knownTestsBySuite.clear();
    for (final id in index.keys) {
      final hashIndex = id.indexOf('#');
      if (hashIndex < 0) {
        continue;
      }
      final suite = id.substring(0, hashIndex);
      final name = _stripDuplicateSuffix(id.substring(hashIndex + 1));
      final list = _knownTestsBySuite[suite] ??= <String>[];
      if (!list.contains(name)) {
        list.add(name);
      }
    }
  }

  @override
  Future<DryRunResult> dryRun([List<String>? files]) async {
    _ensureOpen();
    final targetFiles = _resolveSuiteArgs(files);
    if (targetFiles.isEmpty) {
      return DryRunResult.empty();
    }

    final pkgRoot = workspace.layout.packageRoot;
    final imports = LocalImports(
      pkgRoot,
      targetFiles,
      configPath: workspace.layout.packageConfigPath,
    );
    final fingerprints = <String, String>{};
    final deps = <String, List<String>>{};
    for (final relSuite in targetFiles) {
      final absPath =
          workspace.testFileMap[relSuite] ??
          p.joinAll(<String>[pkgRoot, ...relSuite.split('/')]);
      if (File(absPath).existsSync()) {
        final content = File(absPath).readAsStringSync();
        fingerprints[relSuite] = hash(content);
        deps[relSuite] = _scanLocalDeps(imports, relSuite, content);
      }
    }

    final parser = DartTestJsonParser(normalizeSuitePath: _normalizeSuitePath);
    final command = buildTestCommand(
      isFlutter: isFlutter,
      suiteArgs: targetFiles.map(_runnerEntry).toList(),
      dartExecutable: dartExecutable,
      flutterExecutable: flutterExecutable,
      concurrency: _effectiveConcurrency(targetFiles.length),
    );
    final env = buildTestEnvironment(collect: true, maxHeapMb: maxHeapMb);

    final proc = await GuardedProcess.start(
      command.executable,
      command.arguments,
      workingDirectory: workspace.shadowPackageDir,
      environment: env,
      registry: _activeProcesses,
    );

    final stderrBuffer = StringBuffer();
    final stdoutDone = proc.process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(parser.feedLine)
        .asFuture<void>();
    final stderrDone = proc.process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stderrBuffer.write)
        .asFuture<void>();

    final exitCode = await proc.process.exitCode;
    await stdoutDone;
    await stderrDone;

    if (exitCode != 0 &&
        parser.outcomes.every((ParsedTestOutcome o) => !o.failed) &&
        parser.fileErrors.isEmpty &&
        parser.unhandledErrors.isEmpty) {
      final msg = _formatProcessFailure(
        exitCode,
        stderrBuffer.toString(),
        parser.nonJsonLines,
      );
      parser.unhandledErrors.add(msg);
    }

    final result = parser.toDryRunResult(
      packageRoot: pkgRoot,
      testFingerprints: fingerprints,
      deps: deps,
    );
    useTestIndex(result.index);
    return result;
  }

  @override
  Future<MutantRunResult> runMutant(
    String key,
    List<String> testIds,
    RunMutantOptions options,
  ) async {
    _ensureOpen();
    final stopwatch = Stopwatch()..start();
    final suiteArgs = _suitesForTests(testIds, isStatic: options.isStatic);
    if (suiteArgs.isEmpty) {
      return MutantRunResult(
        status: MutantStatus.survived,
        killedBy: const <String>[],
        durationMs: 0,
      );
    }

    final effectiveEarlyExit = !killMatrix && (options.earlyExit ?? earlyExit);
    final nameFilter = options.isStatic
        ? null
        : buildNameFilterPattern(testIds, _knownTestsBySuite);

    late final RunClock clock;
    late final GuardedProcess proc;
    var earlyExited = false;
    var timedOut = false;

    final parser = DartTestJsonParser(
      normalizeSuitePath: _normalizeSuitePath,
      onSuiteLoaded: (String suitePath) => clock.loaded(suitePath),
      onSuiteFinished: (String suitePath) => clock.finished(suitePath),
      onTestDone: (ParsedTestOutcome outcome) {
        clock.progress();
        if (outcome.failed &&
            effectiveEarlyExit &&
            !earlyExited &&
            (options.isStatic || testIds.contains(outcome.id))) {
          earlyExited = true;
          proc.killTree();
        }
      },
    );

    clock = RunClock(
      RunClockOptions(
        timeoutMs: options.timeoutMs,
        stallMs: options.stallMs,
        countLoading: options.isStatic,
        files: suiteArgs.length,
      ),
    );

    final command = buildTestCommand(
      isFlutter: isFlutter,
      suiteArgs: suiteArgs.map(_runnerEntry).toList(),
      dartExecutable: dartExecutable,
      flutterExecutable: flutterExecutable,
      concurrency: _effectiveConcurrency(suiteArgs.length),
      nameFilter: nameFilter,
      earlyExit: effectiveEarlyExit && options.isStatic,
    );
    final env = buildTestEnvironment(
      activeKey: key,
      collect: false,
      hitLimit: options.hitLimit,
      maxHeapMb: maxHeapMb,
    );

    proc = await GuardedProcess.start(
      command.executable,
      command.arguments,
      workingDirectory: workspace.shadowPackageDir,
      environment: env,
      registry: _activeProcesses,
    );

    final stderrBuffer = StringBuffer();
    final stdoutDone = proc.process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
          if (!earlyExited) parser.feedLine(line);
        })
        .asFuture<void>();
    final stderrDone = proc.process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(stderrBuffer.write)
        .asFuture<void>();

    final exitFuture = Future.wait<void>(<Future<void>>[
      proc.process.exitCode.then((_) {}),
      stdoutDone,
      stderrDone,
    ]);

    await Future.any<void>(<Future<void>>[
      exitFuture,
      clock.expired.then((_) {
        timedOut = true;
        proc.killTree();
      }),
    ]);

    if (timedOut) {
      await exitFuture
          .timeout(const Duration(seconds: 2))
          .catchError((Object _) => const <void>[]);
      clock.stop();
      stopwatch.stop();
      return MutantRunResult(
        status: MutantStatus.timeout,
        killedBy: const <String>[],
        durationMs: stopwatch.elapsedMicroseconds / 1000.0,
        timeoutCause: TimeoutCause.time,
      );
    }

    clock.stop();
    final exitCode = await proc.process.exitCode;
    stopwatch.stop();
    final durationMs = stopwatch.elapsedMicroseconds / 1000.0;

    final extraErrors = <String>[];
    if (!earlyExited &&
        exitCode != 0 &&
        parser.outcomes.every((ParsedTestOutcome o) => !o.failed) &&
        parser.fileErrors.isEmpty &&
        parser.unhandledErrors.isEmpty) {
      extraErrors.add(
        _formatProcessFailure(
          exitCode,
          stderrBuffer.toString(),
          parser.nonJsonLines,
        ),
      );
    }

    final report = parser.toRunReport(
      selectedIds: testIds.toSet(),
      wholeFileFallback: options.isStatic,
      extraRunErrors: extraErrors,
    );
    return classifyRun(report).toRunResult(durationMs);
  }

  /// Runs multiple mutants in a single `flutter test --machine` (or `dart test`)
  /// invocation using generated per-mutant test shims under
  /// `test/.mutator_batch/` to amortize Flutter engine boot overhead.
  Future<Map<String, MutantRunResult>> runFlutterBatch(
    Map<String, List<String>> mutantTests,
    RunMutantOptions options,
  ) async {
    _ensureOpen();
    if (mutantTests.isEmpty) {
      return const <String, MutantRunResult>{};
    }

    final batchDir = Directory(
      p.join(workspace.shadowPackageDir, 'test', '.mutator_batch'),
    )..createSync(recursive: true);

    try {
      final batchFiles = <String>[];
      final suitesByKey = <String, List<String>>{};
      final suiteToKey = <String, String>{};
      var idx = 0;

      for (final entry in mutantTests.entries) {
        final key = entry.key;
        final suites = _suitesForTests(entry.value, isStatic: options.isStatic);
        suitesByKey[key] = suites;
        if (suites.isEmpty) {
          continue;
        }
        final batchRel = 'test/.mutator_batch/batch_${idx++}_test.dart';
        final batchAbs = p.join(
          workspace.shadowPackageDir,
          batchRel.replaceAll('/', Platform.pathSeparator),
        );
        final imports = suites.map((suite) {
          final original = p.posix.setExtension(suite, '.orig.dart');
          final target =
              File(p.join(workspace.shadowPackageDir, original)).existsSync()
              ? original
              : suite;
          return p.posix.relative(target, from: 'test/.mutator_batch');
        }).toList();
        File(batchAbs).writeAsStringSync(
          generateFlutterBatchTestSource(
            mutantKey: key,
            suiteImports: imports,
            hitLimit: options.hitLimit,
            isFlutter: isFlutter,
          ),
        );
        batchFiles.add(batchRel);
        suiteToKey[batchRel] = key;
      }

      if (batchFiles.isEmpty) {
        return <String, MutantRunResult>{
          for (final key in mutantTests.keys)
            key: MutantRunResult(
              status: MutantStatus.survived,
              killedBy: const <String>[],
              durationMs: 0,
            ),
        };
      }

      final stopwatch = Stopwatch()..start();
      final parser = DartTestJsonParser(
        normalizeSuitePath: _normalizeSuitePath,
      );
      final command = buildTestCommand(
        isFlutter: isFlutter,
        suiteArgs: batchFiles,
        dartExecutable: dartExecutable,
        flutterExecutable: flutterExecutable,
        concurrency: _effectiveConcurrency(batchFiles.length),
      );
      final env = buildTestEnvironment(collect: false, maxHeapMb: maxHeapMb);
      final proc = await GuardedProcess.start(
        command.executable,
        command.arguments,
        workingDirectory: workspace.shadowPackageDir,
        environment: env,
        registry: _activeProcesses,
      );

      final stderrBuffer = StringBuffer();
      final stdoutDone = proc.process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(parser.feedLine)
          .asFuture<void>();
      final stderrDone = proc.process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen(stderrBuffer.write)
          .asFuture<void>();

      var timedOut = false;
      final timer = Timer(Duration(milliseconds: options.timeoutMs.ceil()), () {
        timedOut = true;
        proc.killTree();
      });
      final exitCode = await proc.process.exitCode;
      timer.cancel();
      await Future.wait<void>(<Future<void>>[stdoutDone, stderrDone])
          .timeout(const Duration(seconds: 2), onTimeout: () => const <void>[]);
      stopwatch.stop();
      final totalMs = stopwatch.elapsedMicroseconds / 1000.0;

      final results = <String, MutantRunResult>{};
      final outcomesByKey = <String, List<ParsedTestOutcome>>{};
      for (final outcome in parser.outcomes) {
        final key = suiteToKey[outcome.suitePath];
        if (key != null) {
          (outcomesByKey[key] ??= <ParsedTestOutcome>[]).add(outcome);
        }
      }
      // Ordinary test counts do not include nested suite teardown.
      final finished = {
        for (final path in parser._completedBatches) ?suiteToKey[path],
      };
      final keysWithFileErrors = {
        for (final error in parser.fileErrors) ?suiteToKey[error.file],
      };

      for (final entry in mutantTests.entries) {
        final key = entry.key;
        if ((timedOut && !finished.contains(key)) ||
            keysWithFileErrors.contains(key)) {
          results[key] = await runMutant(key, entry.value, options);
          continue;
        }
        final tests = outcomesByKey[key] ?? const <ParsedTestOutcome>[];
        final prefix = '__mutator_batch:$key ';
        final selected = <String>{};
        final reports = <RunTestReport>[];
        for (final t in tests) {
          final rawName = t.id.substring(t.id.indexOf('#') + 1);
          final stripped = rawName.startsWith(prefix)
              ? rawName.substring(prefix.length)
              : rawName;
          final marker = RegExp(r'^suite_(\d+) ').firstMatch(stripped);
          if (marker == null) continue;
          final suite = suitesByKey[key]![int.parse(marker[1]!)];
          final normalizedId = '$suite#${stripped.substring(marker.end)}';
          if (options.isStatic || entry.value.contains(normalizedId)) {
            selected.add(normalizedId);
          }
          reports.add(
            RunTestReport(
              id: normalizedId,
              failed: t.failed,
              messages: t.messages,
            ),
          );
        }
        final extraErrors = <String>[
          if (!timedOut &&
              exitCode != 0 &&
              tests.isEmpty &&
              parser.doneSuccess == null)
            _formatProcessFailure(
              exitCode,
              stderrBuffer.toString(),
              parser.nonJsonLines,
            ),
        ];
        final report = RunReport(
          tests: reports,
          fileErrors: const [],
          runErrors: <String>[...parser.unhandledErrors, ...extraErrors],
          selected: selected,
        );
        results[key] = classifyRun(report).toRunResult(totalMs);
      }
      return results;
    } finally {
      if (batchDir.existsSync()) {
        try {
          batchDir.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup.
        }
      }
    }
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    for (final proc in _activeProcesses.toList()) {
      proc.killTree();
    }
    _activeProcesses.clear();
    stopProcessRecording?.call();
    await workspace.dispose();
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('DartTestSession has been closed.');
    }
  }

  int? _effectiveConcurrency(int fileCount) {
    if (maxWorkers == null) {
      return null;
    }
    if (fileCount <= 1) {
      return 1;
    }
    return math.max(1, math.min(maxWorkers!, fileCount));
  }

  List<String> _resolveSuiteArgs(List<String>? files) {
    if (files == null) {
      return workspace.testFileMap.keys.toList()..sort();
    }
    final pkgRoot = workspace.layout.packageRoot;
    final out = <String>{};
    for (final file in files) {
      final rel = p.isAbsolute(file)
          ? relativePath(pkgRoot, canonicalizeWorkspacePath(file))
          : normalizeRelativePath(file);
      if (rel.isNotEmpty) {
        out.add(rel);
      }
    }
    return out.toList()..sort();
  }

  List<String> _suitesForTests(List<String> testIds, {required bool isStatic}) {
    final suites = <String>{};
    for (final id in testIds) {
      final file = testFileOf(id);
      if (file.isNotEmpty) {
        suites.add(normalizeRelativePath(file));
        continue;
      }
      final loc = _testIndex[id];
      if (loc != null) {
        suites.add(
          relativePath(
            workspace.layout.packageRoot,
            canonicalizeWorkspacePath(loc.moduleId),
          ),
        );
      }
    }
    if (suites.isEmpty && isStatic) {
      suites.addAll(workspace.testFileMap.keys);
    }
    return suites.toList()..sort();
  }

  String _runnerEntry(String suite) {
    if (!suite.contains("'") && !suite.contains(r'$')) return suite;
    // package:test interpolates the entry URI in its generated bootstrap.
    return _entryForSuite.putIfAbsent(suite, () {
      final root = workspace.shadowPackageDir;
      final dir = _entryDir ??= Directory(p.join(root, 'test'))
          .createTempSync('.mutator_entries_');
      final entry = File(
        p.join(dir.path, 'suite_${_suiteForEntry.length}_test.dart'),
      );
      final target = relativePath(dir.path, p.join(root, suite));
      entry.writeAsStringSync(
        "import '${dartImportPath(target)}' as suite;\n"
        'Future<void> main() async {\n'
        '  final dynamic entry = suite.main;\n'
        '  await (entry is Function(List<String>) ? entry(<String>[]) : entry());\n'
        '}\n',
      );
      final rel = relativePath(root, entry.path);
      _suiteForEntry[rel] = suite;
      return rel;
    });
  }

  String _normalizeSuitePath(String rawPath) {
    final rel = _relativeSuitePath(rawPath);
    return _suiteForEntry[rel] ?? rel;
  }

  String _relativeSuitePath(String rawPath) {
    if (rawPath.isEmpty) {
      return '';
    }
    if (p.isAbsolute(rawPath)) {
      final canonical = canonicalizeWorkspacePath(rawPath);
      if (p.isWithin(workspace.shadowPackageDir, canonical)) {
        return relativePath(workspace.shadowPackageDir, canonical);
      }
      if (p.isWithin(workspace.layout.packageRoot, canonical)) {
        return relativePath(workspace.layout.packageRoot, canonical);
      }
    }
    return normalizeRelativePath(rawPath);
  }
}

List<String> _scanLocalDeps(
  LocalImports imports,
  String suite,
  String content,
) {
  final deps = <String>{};
  void visit(String file, String source) {
    for (final uri in scanImports(file, source).loads) {
      final rel = imports.resolve(file, uri);
      if (rel == null || rel == suite || deps.contains(rel)) continue;
      final target = File(p.join(imports.root, rel));
      if (!target.existsSync()) continue;
      deps.add(rel);
      visit(rel, target.readAsStringSync());
    }
  }

  visit(suite, content);
  return deps.toList()..sort();
}

String? _discoverFlutterExecutable(WorkspaceLayout layout) {
  final root = layout.flutterRoot;
  if (root != null) {
    final exe = p.join(
      root,
      'bin',
      Platform.isWindows ? 'flutter.bat' : 'flutter',
    );
    if (File(exe).existsSync()) {
      return exe;
    }
  }
  return null;
}

String _defaultDartExecutable() {
  final exe = Platform.resolvedExecutable;
  final base = p.basenameWithoutExtension(exe).toLowerCase();
  if (base == 'dart') {
    return exe;
  }
  return 'dart';
}

String _stripDuplicateSuffix(String name) {
  final match = RegExp(r'^(.+)#(\d+)$').firstMatch(name);
  if (match == null) {
    return name;
  }
  return match.group(1)!;
}

String _formatProcessFailure(
  int exitCode,
  String stderrText,
  List<String> nonJsonLines,
) {
  final detail = stderrText.trim().isNotEmpty
      ? stderrText.trim()
      : nonJsonLines.join('\n').trim();
  if (detail.isEmpty) {
    return 'test runner exited with code $exitCode';
  }
  return 'test runner exited with code $exitCode: $detail';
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

final class _ActiveTest {
  _ActiveTest({
    required this.id,
    required this.suiteId,
    required this.rawName,
    required this.startTime,
    required this.isLoading,
    required this.isScaffold,
    required this.metaSkip,
  });

  final int id;
  final int suiteId;
  final String rawName;
  final double startTime;
  final bool isLoading;
  final bool isScaffold;
  final bool metaSkip;
  final List<String> errors = <String>[];
}
