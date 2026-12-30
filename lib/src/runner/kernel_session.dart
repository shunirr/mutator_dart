// High-speed kernel-isolate runner session (`--runner dart-kernel`).
//
// The session creates an isolated shadow overlay workspace, rewrites the
// instrumented libraries to delegate runtime switching and coverage to a
// generated `_mutator_runtime` package, compiles the generated test harness
// once with `dart compile kernel`, and runs each mutant by spawning a fresh
// Dart isolate from the single `.dill` snapshot (`Isolate.spawnUri`).
// Wall-clock and stall timeouts kill the isolate with `Isolate.immediate`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../core/classify.dart';
import '../core/hash.dart';
import '../core/paths.dart';
import '../core/runner_contract.dart';
import '../core/types.dart';
import '../exec/run_clock.dart';
import '../instrument/instrument.dart';
import '../typecheck/checker.dart';
import 'shadow_workspace.dart' show WorkspaceLayout;

/// Default number of runtime hit checks allowed per mutant run.
const int kernelDefaultHitLimit = 1000000;

/// Symbolic marker of the mutator runtime header inserted by instrumentation.
const String kernelRuntimeHeaderMarker = 'var __mS = <String, Object?>{';

/// Runtime library generated into the shadow workspace as
/// `_mutator_runtime/lib/runtime.dart`.
const String kernelRuntimePubspec = '''
name: _mutator_runtime
environment:
  sdk: '>=3.8.0 <4.0.0'
''';

const String kernelRuntimeLibrary = '''
const String hitLimitMessage = 'mutator: hit limit reached';

String activeKey = '';
bool collectEnabled = true;
int hitLimitValue = 1000000;
int hits = 0;
String? currentTestId;
String? currentSuiteFile;
final Map<String, Set<String>> coverageByTest = <String, Set<String>>{};
final Set<String> staticCoverage = <String>{};
final Map<String, Set<String>> staticCoverageByFile = <String, Set<String>>{};
final Map<String, Set<String>> infectedByTest = <String, Set<String>>{};
final Set<String> staticInfected = <String>{};

void configure({
  required String active,
  required bool collect,
  required int hitLimit,
}) {
  activeKey = active;
  collectEnabled = collect;
  hitLimitValue = hitLimit;
  hits = 0;
  currentTestId = null;
  currentSuiteFile = null;
  coverageByTest.clear();
  staticCoverage.clear();
  staticCoverageByFile.clear();
  infectedByTest.clear();
  staticInfected.clear();
}

bool hit() {
  hits += 1;
  if (hits > hitLimitValue) {
    throw StateError(hitLimitMessage);
  }
  return true;
}

void coverKeys(List<Object?> keys, List<int> ids) {
  final testId = currentTestId;
  final suiteFile = currentSuiteFile;
  for (final id in ids) {
    if (id < 0 || id >= keys.length) continue;
    final key = keys[id];
    if (key is! String) continue;
    if (testId == null || testId.isEmpty) {
      staticCoverage.add(key);
      if (suiteFile != null && suiteFile.isNotEmpty) {
        (staticCoverageByFile[suiteFile] ??= <String>{}).add(key);
      }
    } else {
      (coverageByTest[testId] ??= <String>{}).add(key);
    }
  }
}

void weakKeys(List<Object?> keys, Object? original, List<Object?> pairs) {
  final testId = currentTestId;
  for (var i = 0; i + 1 < pairs.length; i += 2) {
    final id = pairs[i];
    if (id is! int || id < 0 || id >= keys.length) continue;
    final mutated = pairs[i + 1];
    if (original == mutated) continue;
    final key = keys[id];
    if (key is! String) continue;
    if (testId == null || testId.isEmpty) {
      staticInfected.add(key);
    } else {
      (infectedByTest[testId] ??= <String>{}).add(key);
    }
  }
}

Map<String, List<String>> coverageByTestSnapshot() => <String, List<String>>{
  for (final entry in coverageByTest.entries)
    entry.key: entry.value.toList()..sort(),
};

List<String> staticCoverageSnapshot() => staticCoverage.toList()..sort();

Map<String, List<String>> staticByFileSnapshot() => <String, List<String>>{
  for (final entry in staticCoverageByFile.entries)
    entry.key: entry.value.toList()..sort(),
};

Map<String, List<String>> infectedByTestSnapshot() => <String, List<String>>{
  for (final entry in infectedByTest.entries)
    entry.key: entry.value.toList()..sort(),
};
''';

const String _runtimeImport =
    "import 'package:_mutator_runtime/runtime.dart' as __mr;\n";

/// Rewrites an instrumented library so its emitted runtime header reads
/// switching, hit-limit, and coverage state from `_mutator_runtime`.
///
/// Files without emitted placements are returned unchanged.
String prepareKernelSource(String code) {
  final markerIndex = code.indexOf(kernelRuntimeHeaderMarker);
  if (markerIndex < 0) {
    return code;
  }
  var tail = code.substring(markerIndex);
  tail = tail
      .replaceFirst(
        "  'active': const String.fromEnvironment('MUTATOR_ACTIVE', defaultValue: ''),",
        "  'active': __mr.activeKey,",
      )
      .replaceFirst(
        "  'collect': const bool.fromEnvironment('MUTATOR_COLLECT', defaultValue: true),",
        "  'collect': __mr.collectEnabled,",
      )
      .replaceFirst(
        "  'hitLimit': const int.fromEnvironment('MUTATOR_HIT_LIMIT', defaultValue: 1000000),",
        "  'hitLimit': __mr.hitLimitValue,",
      )
      .replaceFirst(
        RegExp(r'bool __mH\(\) \{[\s\S]*?\n\}'),
        'bool __mH() => __mr.hit();',
      )
      .replaceFirst(
        RegExp(r'Object\? __mCov\(List<int> ids\) \{[\s\S]*?\n\}'),
        'Object? __mCov(List<int> ids) {\n'
        '  if (!__mC) return null;\n'
        '  __mr.coverKeys(__mS[\'keys\'] as List<Object?>, ids);\n'
        '  return null;\n'
        '}',
      )
      .replaceFirst(
        RegExp(
          r'T __mW<T>\(T original, List<Object\?>\? pairs\) \{[\s\S]*?\n\}',
        ),
        'T __mW<T>(T original, List<Object?>? pairs) {\n'
        '  if (pairs == null) return original;\n'
        '  __mr.weakKeys(__mS[\'keys\'] as List<Object?>, original, pairs);\n'
        '  return original;\n'
        '}',
      );
  if (!tail.contains('__mr.hit()') ||
      !tail.contains('__mr.coverKeys') ||
      !tail.contains('__mr.weakKeys')) {
    throw StateError('unsupported mutator runtime template');
  }
  final header = code.substring(0, markerIndex);
  final parsed = parseString(content: header, throwIfDiagnostics: false);
  final unit = parsed.unit;
  if (unit.directives.any((Directive d) => d is PartOfDirective)) {
    return '$header$tail';
  }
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
    return '${header.substring(0, insertAt)}\n$_runtimeImport'
        '${header.substring(insertAt)}$tail';
  }
  var insertAt = 0;
  if (header.startsWith('#!')) {
    final nl = header.indexOf('\n');
    insertAt = nl < 0 ? header.length : nl + 1;
  }
  if (header.substring(insertAt).startsWith('// @dart=')) {
    final nl = header.indexOf('\n', insertAt);
    insertAt = nl < 0 ? header.length : nl + 1;
  }
  return '${header.substring(0, insertAt)}$_runtimeImport'
      '${header.substring(insertAt)}$tail';
}

/// Replaces branches of unviable mutants with a type-safe stub so the single
/// shared kernel snapshot still compiles. Such mutants are reported as
/// compile errors by [KernelIsolateSession.runMutant] without spawning a worker.
String neutralizeUnviableMutants(
  String code,
  Iterable<Mutant> mutants,
  Set<String> unviableKeys,
) {
  var result = code;
  for (final mutant in mutants) {
    if (!unviableKeys.contains(mutant.key)) {
      continue;
    }
    final key = _escapeSingleQuoted(mutant.key);
    final expressionMarker = "(__mA == '$key' && __mH() ? (";
    final expressionAt = result.indexOf(expressionMarker);
    if (expressionAt >= 0) {
      final openIndex = expressionAt + expressionMarker.length - 1;
      final closeIndex = _findMatchingClose(result, openIndex);
      if (closeIndex > openIndex) {
        final expression = result.substring(openIndex + 1, closeIndex);
        result = result.replaceRange(
          openIndex + 1,
          closeIndex,
          '($expression) as Never',
        );
        continue;
      }
    }
    final statementMarker = "if (__mA == '$key' && __mH()) {";
    final statementAt = result.indexOf(statementMarker);
    if (statementAt >= 0) {
      final openIndex = statementAt + statementMarker.length - 1;
      final closeIndex = _findMatchingClose(result, openIndex);
      if (closeIndex > openIndex) {
        result = result.replaceRange(
          openIndex + 1,
          closeIndex,
          "throw StateError('mutator: unviable');",
        );
      }
    }
  }
  return result;
}

int _findMatchingClose(String text, int openIndex) {
  final open = text.codeUnitAt(openIndex);
  final close = open == 0x28 ? 0x29 : 0x7d;
  var depth = 0;
  var index = openIndex;
  while (index < text.length) {
    final code = text.codeUnitAt(index);
    if (code == 0x27 || code == 0x22) {
      index = _skipQuoted(text, index, code);
      continue;
    }
    if (code == open) {
      depth++;
    } else if (code == close) {
      depth--;
      if (depth == 0) {
        return index;
      }
    }
    index++;
  }
  return -1;
}

int _skipQuoted(String text, int start, int quote) {
  final triple =
      start + 2 < text.length &&
      text.codeUnitAt(start + 1) == quote &&
      text.codeUnitAt(start + 2) == quote;
  final width = triple ? 3 : 1;
  var index = start + width;
  while (index < text.length) {
    if (triple) {
      if (index + 2 < text.length &&
          text.codeUnitAt(index) == quote &&
          text.codeUnitAt(index + 1) == quote &&
          text.codeUnitAt(index + 2) == quote) {
        return index + 3;
      }
      index++;
    } else {
      final code = text.codeUnitAt(index);
      if (code == 0x5c) {
        index += 2;
        continue;
      }
      if (code == quote) {
        return index + 1;
      }
      index++;
    }
  }
  return text.length;
}

/// Builds the generated harness script that imports every test file once and
/// runs selected suites through package:test in the worker isolate.
String buildKernelHarnessSource(List<String> testFiles) {
  final imports = StringBuffer();
  final invocations = StringBuffer();
  for (var i = 0; i < testFiles.length; i++) {
    final rel = testFiles[i];
    final escaped = _escapeSingleQuoted(rel);
    imports.writeln("import '$escaped' as t$i;");
    invocations.writeln('''
    if (files == null || files.contains('$escaped')) {
      await _runFile('$escaped', () async {
        final dynamic fn = t$i.main;
        final dynamic result = fn();
        if (result is Future) await result;
      }, testIds, sendPort);
    }''');
  }
  return '''
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:_mutator_runtime/runtime.dart' as rt;
import 'package:test_api/backend.dart';
import 'package:test_api/src/backend/state.dart' show Result;
import 'package:test_core/src/runner/engine.dart';
import 'package:test_core/src/runner/plugin/environment.dart';
import 'package:test_core/src/runner/runner_suite.dart';
import 'package:test_core/src/runner/suite.dart';
import 'package:test_core/src/util/os.dart';

$imports
final List<Map<String, Object?>> _tests = <Map<String, Object?>>[];
final List<Map<String, Object?>> _fileErrors = <Map<String, Object?>>[];
final List<String> _runErrors = <String>[];

Future<void> main(List<String> args, SendPort sendPort) async {
  try {
    final dynamic decoded = jsonDecode(args.isEmpty ? '{}' : args.first);
    final Map<String, Object?> config = decoded is Map
        ? Map<String, Object?>.from(decoded)
        : <String, Object?>{};
    final dynamic activeRaw = config['active'];
    final String active = activeRaw is String ? activeRaw : '';
    final bool collect = config['collect'] != false;
    final dynamic hitLimitRaw = config['hitLimit'];
    final int hitLimit = hitLimitRaw is int ? hitLimitRaw : 1000000;
    final dynamic testIdsRaw = config['testIds'];
    final List<String>? testIds = testIdsRaw is List
        ? <String>[
            for (final dynamic value in testIdsRaw)
              if (value is String) value,
          ]
        : null;
    final dynamic filesRaw = config['files'];
    final Set<String>? files = filesRaw is List
        ? <String>{
            for (final dynamic value in filesRaw)
              if (value is String) value,
          }
        : null;
    rt.configure(active: active, collect: collect, hitLimit: hitLimit);
$invocations
  } catch (error, stack) {
    _runErrors.add('\$error\\n\$stack');
  }
  sendPort.send(<String, Object?>{
    'event': 'result',
    'tests': _tests,
    'fileErrors': _fileErrors,
    'runErrors': _runErrors,
    'coverage': rt.coverageByTestSnapshot(),
    'staticCoverage': rt.staticCoverageSnapshot(),
    'staticByFile': rt.staticByFileSnapshot(),
    'infected': rt.infectedByTestSnapshot(),
  });
}

Future<void> _runFile(
  String relFile,
  FutureOr<void> Function() testMain,
  List<String>? testIds,
  SendPort sendPort,
) async {
  Set<String>? selected;
  if (testIds != null) {
    final String prefix = '\$relFile#';
    selected = <String>{
      for (final id in testIds)
        if (id.startsWith(prefix)) id.substring(prefix.length),
    };
    if (selected.isEmpty) return;
  }
  rt.currentSuiteFile = relFile;
  final declarer = Declarer();
  try {
    final Future<void> declared = declarer.declare<Future<void>>(() async {
      await testMain();
    });
    await declared;
  } catch (error) {
    _fileErrors.add(<String, Object?>{'file': relFile, 'message': '\$error'});
    rt.currentSuiteFile = null;
    return;
  }
  rt.currentSuiteFile = null;
  var group = declarer.build();
  final Set<String>? names = selected;
  if (names != null) {
    group = group.filter((test) => names.contains(test.name)) ??
        Group.root(<GroupEntry>[]);
  }
  if (group.testCount == 0) return;
  final suite = RunnerSuite(
    const PluginEnvironment(),
    SuiteConfiguration.empty,
    group,
    SuitePlatform(Runtime.vm, os: currentOSGuess),
    path: relFile,
  );
  final engine = Engine();
  engine.suiteSink.add(suite);
  engine.suiteSink.close();
  final started = engine.onTestStarted.listen((live) {
    rt.currentTestId = '\$relFile#\${live.test.name}';
    sendPort.send(<String, Object?>{
      'event': 'progress',
      'test': rt.currentTestId,
    });
  });
  try {
    await runZoned(
      () => Invoker.guard(engine.run),
      zoneValues: <Symbol, Object?>{#test.declarer: declarer},
    );
  } catch (error) {
    _runErrors.add('\$relFile: \$error');
  } finally {
    await started.cancel();
    rt.currentTestId = null;
  }
  for (final live in engine.liveTests) {
    _tests.add(<String, Object?>{
      'id': '\$relFile#\${live.test.name}',
      'name': live.test.name,
      'failed': live.state.result.isFailing,
      'messages': <String>[
        for (final error in live.errors) error.error.toString(),
      ],
    });
  }
}
''';
}

/// Rewrites the root package entry to point at the shadow workspace and adds
/// the generated `_mutator_runtime` package.
String rewritePackageConfigForShadow(
  String originalConfigJson, {
  required String rootDir,
  Uri? configUri,
  String? packageName,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(originalConfigJson);
  } on FormatException catch (error) {
    throw RunnerSetupError('invalid package_config.json: ${error.message}');
  }
  if (decoded is! Map) {
    throw const RunnerSetupError(
      'invalid package_config.json: expected a JSON object',
    );
  }
  final config = Map<String, Object?>.from(decoded);
  final packages = config['packages'];
  if (packages is! List) {
    throw const RunnerSetupError(
      'invalid package_config.json: missing packages list',
    );
  }
  final rootPath = p.normalize(p.absolute(rootDir));
  final configBaseUri =
      configUri ?? Uri.directory(p.join(rootPath, '.dart_tool'));
  final rewritten = <Map<String, Object?>>[];
  for (final entry in packages) {
    if (entry is! Map) {
      throw const RunnerSetupError(
        'invalid package_config.json: invalid package entry',
      );
    }
    final package = Map<String, Object?>.from(entry);
    final rawRootUri = package['rootUri'];
    if (rawRootUri is String) {
      final resolved = configBaseUri.resolve(rawRootUri);
      final resolvedPath = p.normalize(resolved.toFilePath());
      if (packageName == null
          ? resolvedPath == rootPath
          : package['name'] == packageName) {
        package['rootUri'] = '../';
      } else if (!rawRootUri.startsWith('file://')) {
        package['rootUri'] = resolved.toString();
      }
    }
    if (package['name'] == '_mutator_runtime') {
      continue;
    }
    rewritten.add(package);
  }
  rewritten.add(<String, Object?>{
    'name': '_mutator_runtime',
    'rootUri': '../_mutator_runtime',
    'packageUri': 'lib/',
    'languageVersion': '3.8',
  });
  final output = <String, Object?>{...config, 'packages': rewritten};
  return const JsonEncoder.withIndent('  ').convert(output);
}

/// Builds a [DryRunResult] from the worker isolate payload.
DryRunResult kernelDryRunResult({
  required Map<String, Object?> payload,
  required String rootDir,
  required Map<String, Mutant> mutantsByKey,
  required Map<String, String> testSources,
}) {
  final tests = <TestInfo>[];
  final failed = <String>[];
  final failures = <String, String>{};
  final index = <String, TestLocation>{};
  final rawTests = payload['tests'];
  if (rawTests is List) {
    for (final entry in rawTests) {
      if (entry is! Map) continue;
      final id = entry['id'];
      if (id is! String) continue;
      final nameRaw = entry['name'];
      final name = nameRaw is String ? nameRaw : _taskNameFromTestId(id);
      final messages = _stringList(entry['messages']);
      tests.add(
        TestInfo(
          id: id,
          fingerprint: cyrb53('$id\u0000${testSources[testFileOf(id)] ?? ''}'),
          durationMs: 0,
        ),
      );
      index[id] = TestLocation(
        moduleId: p.normalize(p.join(rootDir, testFileOf(id))),
        taskId: name,
      );
      if (entry['failed'] == true) {
        failed.add(id);
        failures[id] = messages.isEmpty ? 'test failed' : messages.join('\n');
      }
    }
  }
  final rawFileErrors = payload['fileErrors'];
  if (rawFileErrors is List) {
    for (final entry in rawFileErrors) {
      if (entry is! Map) continue;
      final file = entry['file'];
      if (file is! String) continue;
      final message = entry['message'];
      if (!failed.contains(file)) {
        failed.add(file);
      }
      failures[file] = message is String ? message : 'file error';
    }
  }
  final mutantKeys = mutantsByKey.keys.toSet();
  final coverage = <String, List<String>>{};
  final rawCoverage = payload['coverage'];
  if (rawCoverage is Map) {
    for (final entry in rawCoverage.entries) {
      final testId = entry.key;
      final values = entry.value;
      if (testId is! String || values is! List) continue;
      for (final value in values) {
        if (value is String && mutantKeys.contains(value)) {
          final testIds = coverage.putIfAbsent(value, () => <String>[]);
          if (!testIds.contains(testId)) {
            testIds.add(testId);
          }
        }
      }
    }
  }
  for (final testIds in coverage.values) {
    testIds.sort();
  }
  final staticKeys = <String>{};
  final rawStatic = payload['staticCoverage'];
  if (rawStatic is List) {
    for (final value in rawStatic) {
      if (value is String && mutantKeys.contains(value)) {
        staticKeys.add(value);
      }
    }
  }
  final staticByFile = <String, Set<String>>{};
  final rawStaticByFile = payload['staticByFile'];
  final attributedStatic = <String>{};
  if (rawStaticByFile is Map) {
    for (final entry in rawStaticByFile.entries) {
      final suiteFile = entry.key;
      final values = entry.value;
      if (suiteFile is! String || values is! List) continue;
      for (final value in values) {
        if (value is String && mutantKeys.contains(value)) {
          (staticByFile[suiteFile] ??= <String>{}).add(value);
          attributedStatic.add(value);
        }
      }
    }
  }
  final unattributedStatic = staticKeys.difference(attributedStatic);
  if (unattributedStatic.isNotEmpty) {
    final suiteFiles = <String>{
      for (final t in tests) testFileOf(t.id),
      ...testSources.keys,
    };
    for (final suiteFile in suiteFiles) {
      if (suiteFile.isEmpty) continue;
      (staticByFile[suiteFile] ??= <String>{}).addAll(unattributedStatic);
    }
  }
  Map<String, List<String>>? infected;
  final rawInfected = payload['infected'];
  if (rawInfected is Map) {
    final byKey = <String, List<String>>{};
    for (final entry in rawInfected.entries) {
      final testId = entry.key;
      final values = entry.value;
      if (testId is! String || values is! List) continue;
      for (final value in values) {
        if (value is String && mutantKeys.contains(value)) {
          final testIds = byKey.putIfAbsent(value, () => <String>[]);
          if (!testIds.contains(testId)) {
            testIds.add(testId);
          }
        }
      }
    }
    if (byKey.isNotEmpty) {
      infected = byKey;
    }
  }
  return DryRunResult(
    tests: tests,
    coverage: coverage,
    staticKeys: staticKeys,
    failed: failed,
    failures: failures.isEmpty ? null : failures,
    hits: const <String, int>{},
    index: index,
    staticByFile: staticByFile,
    deps: const <String, List<String>>{},
    infected: infected,
  );
}

/// Classifies one worker isolate payload into a [MutantRunResult].
MutantRunResult kernelMutantResult({
  required Map<String, Object?>? payload,
  required List<String> errors,
  required bool timedOut,
  required Set<String> selected,
  required double durationMs,
}) {
  if (timedOut) {
    return MutantRunResult(
      status: MutantStatus.timeout,
      killedBy: const <String>[],
      durationMs: durationMs,
      timeoutCause: TimeoutCause.time,
    );
  }
  if (payload == null) {
    final report = RunReport(
      tests: const <RunTestReport>[],
      fileErrors: const <FileErrorReport>[],
      runErrors: errors.isEmpty ? const <String>['isolate exited'] : errors,
      selected: selected,
    );
    return classifyRun(report).toRunResult(durationMs);
  }
  final tests = <RunTestReport>[];
  final rawTests = payload['tests'];
  if (rawTests is List) {
    for (final entry in rawTests) {
      if (entry is! Map) continue;
      final id = entry['id'];
      if (id is! String) continue;
      tests.add(
        RunTestReport(
          id: id,
          failed: entry['failed'] == true,
          messages: _stringList(entry['messages']),
        ),
      );
    }
  }
  final fileErrors = <FileErrorReport>[];
  final rawFileErrors = payload['fileErrors'];
  if (rawFileErrors is List) {
    for (final entry in rawFileErrors) {
      if (entry is! Map) continue;
      final file = entry['file'];
      final message = entry['message'];
      if (file is String) {
        fileErrors.add(
          FileErrorReport(
            file: file,
            message: message is String ? message : 'file error',
          ),
        );
      }
    }
  }
  final report = RunReport(
    tests: tests,
    fileErrors: fileErrors,
    runErrors: _stringList(payload['runErrors']),
    selected: selected,
  );
  return classifyRun(report).toRunResult(durationMs);
}

/// Converts kernel timings to milliseconds without truncating sub-millisecond runs.
double kernelDurationMs(Duration elapsed) =>
    elapsed.inMicroseconds / Duration.microsecondsPerMillisecond;

/// High-speed kernel-isolate [Session].
final class KernelIsolateSession implements Session {
  KernelIsolateSession({
    required String rootDir,
    List<String>? files,
    List<String>? testFiles,
    InstrumentOptions? instrumentOptions,
    double timeoutMs = 30000,
    int? hitLimit = kernelDefaultHitLimit,
    this._keepWorkspace = false,
  }) : _rootDir = p.normalize(p.absolute(rootDir)),
       _timeoutMs = timeoutMs,
       _hitLimit = hitLimit ?? kernelDefaultHitLimit {
    if (!timeoutMs.isFinite || timeoutMs <= 0) {
      throw ArgumentError.value(timeoutMs, 'timeoutMs');
    }
    if (_hitLimit < 0) {
      throw ArgumentError.value(_hitLimit, 'hitLimit');
    }
    if (!Directory(_rootDir).existsSync()) {
      throw RunnerSetupError('project root does not exist: $_rootDir');
    }
    final WorkspaceLayout layout;
    if (File(p.join(_rootDir, 'pubspec.yaml')).existsSync()) {
      layout = WorkspaceLayout.detect(_rootDir);
    } else {
      final fallbackConfig = File(
        p.join(_rootDir, '.dart_tool', 'package_config.json'),
      );
      if (!fallbackConfig.existsSync()) {
        throw const RunnerSetupError(
          'Missing .dart_tool/package_config.json. Run `dart pub get` first.',
        );
      }
      layout = WorkspaceLayout(
        packageRoot: _rootDir,
        workspaceRoot: _rootDir,
        packageName: p.basename(_rootDir),
        isPubWorkspace: false,
        isFlutter: false,
        packageConfigPath: fallbackConfig.path,
      );
    }
    final configFile = File(layout.packageConfigPath);
    if (!configFile.existsSync()) {
      throw const RunnerSetupError(
        'Missing .dart_tool/package_config.json. Run `dart pub get` first.',
      );
    }
    final targetPaths = _resolveTargetFiles(files);
    _testFiles = _resolveTestFiles(testFiles);
    _workDir = Directory.systemTemp.createTempSync('mutator_kernel_').path;
    _shadowDir = Directory(_workDir);
    try {
      _testSources.addAll(_copyTargetsAndTestSources());
      final mutants = <Mutant>[];
      for (final relFile in targetPaths) {
        final source = File(
          p.join(_rootDir, relFile.replaceAll('/', p.separator)),
        ).readAsStringSync();
        final result = instrument(relFile, source, instrumentOptions);
        _fileResults[relFile] = result;
        mutants.addAll(result.mutants);
      }
      _mutants = List<Mutant>.unmodifiable(mutants);
      _mutantsByKey = Map<String, Mutant>.unmodifiable(<String, Mutant>{
        for (final mutant in _mutants) mutant.key: mutant,
      });
      _writeRuntimePackage();
      final shadowConfig = rewritePackageConfigForShadow(
        configFile.readAsStringSync(),
        configUri: configFile.uri,
        packageName: layout.packageName,
        rootDir: _rootDir,
      );
      File(p.join(_shadowDir.path, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(shadowConfig);
      _harnessFile = File(p.join(_shadowDir.path, '.mutator_harness.dart'))
        ..writeAsStringSync(buildKernelHarnessSource(_testFiles));
      _dillFile = File(p.join(_shadowDir.path, '.mutator_harness.dill'));
    } on Object {
      if (!_keepWorkspace && _shadowDir.existsSync()) {
        try {
          _shadowDir.deleteSync(recursive: true);
        } on FileSystemException {
          // Best-effort cleanup after construction failure.
        }
      }
      rethrow;
    }
  }

  final String _rootDir;
  final double _timeoutMs;
  final int _hitLimit;
  final bool _keepWorkspace;
  late final String _workDir;
  late final Directory _shadowDir;
  late final List<String> _testFiles;
  late final File _harnessFile;
  late final File _dillFile;
  final Map<String, String> _testSources = <String, String>{};
  final Map<String, InstrumentResult> _fileResults =
      <String, InstrumentResult>{};
  late final List<Mutant> _mutants;
  late final Map<String, Mutant> _mutantsByKey;
  final Map<String, String> _unviableMessages = <String, String>{};
  Future<void>? _compileFuture;
  bool _recoveredInvalid = false;
  bool _closed = false;

  String get workDir => _workDir;
  String get dillPath => _dillFile.path;

  @override
  List<Mutant> mutants() => _mutants;

  @override
  Future<List<String>> testFiles() async => <String>[
    for (final rel in _testFiles)
      p.normalize(p.join(_rootDir, rel.replaceAll('/', p.separator))),
  ];

  @override
  Future<List<String>?> relatedTestFiles(List<String> sources) async => null;

  @override
  bool excludesTestFile(String file) => false;

  @override
  List<String> configFiles() {
    return <String>[
      for (final name in const <String>[
        'pubspec.yaml',
        'pubspec.lock',
        'dart_test.yaml',
      ])
        if (File(p.join(_rootDir, name)).existsSync())
          p.normalize(p.join(_rootDir, name)),
    ];
  }

  @override
  Future<DryRunResult> dryRun([List<String>? files]) async {
    if (_closed) {
      throw StateError('KernelIsolateSession is closed');
    }
    await _ensureCompiled();
    final targets = _resolveTestSubset(files);
    if (targets.isEmpty) {
      return DryRunResult.empty();
    }
    final config = <String, Object?>{
      'active': '',
      'collect': true,
      'hitLimit': _hitLimit,
      'files': targets,
    };
    final clock = RunClock(
      RunClockOptions(
        timeoutMs: _timeoutMs,
        stallMs: null,
        countLoading: true,
        files: targets.length,
      ),
    );
    final outcome = await _runSuites(config, clock, targets);
    if (outcome.timedOut) {
      throw const RunnerSetupError('kernel dry run timed out');
    }
    final payload = outcome.result;
    if (payload == null) {
      throw RunnerSetupError(
        'kernel dry run failed: ${outcome.errors.join('\n')}',
      );
    }
    final runErrors = _stringList(payload['runErrors']);
    if (runErrors.isNotEmpty) {
      throw RunnerSetupError('kernel dry run failed: ${runErrors.join('\n')}');
    }
    return kernelDryRunResult(
      payload: payload,
      rootDir: _rootDir,
      mutantsByKey: _mutantsByKey,
      testSources: _testSources,
    );
  }

  @override
  Future<MutantRunResult> runMutant(
    String key,
    List<String> testIds,
    RunMutantOptions options,
  ) async {
    if (_closed) {
      throw StateError('KernelIsolateSession is closed');
    }
    if (!_mutantsByKey.containsKey(key)) {
      throw ArgumentError.value(key, 'key', 'Unknown mutant key');
    }
    await _ensureCompiled();
    final unviableMessage = _unviableMessages[key];
    if (unviableMessage != null) {
      return MutantRunResult(
        status: MutantStatus.runtimeError,
        killedBy: const <String>[],
        durationMs: 0,
        reason: 'compileError: $unviableMessage',
      );
    }
    final selected = testIds.toSet();
    final config = <String, Object?>{
      'active': key,
      'collect': false,
      'hitLimit': options.hitLimit ?? _hitLimit,
      'testIds': testIds,
    };
    final clock = RunClock(
      RunClockOptions(
        timeoutMs: options.timeoutMs,
        stallMs: options.stallMs,
        countLoading: true,
        files: testIds.isEmpty ? 1 : testIds.length,
      ),
    );
    final outcome = await _runSuites(
      config,
      clock,
      testIds.map(testFileOf).toSet(),
    );
    return kernelMutantResult(
      payload: outcome.result,
      errors: outcome.errors,
      timedOut: outcome.timedOut,
      selected: selected,
      durationMs: outcome.durationMs,
    );
  }

  @override
  void useTestIndex(Map<String, TestLocation> index) {}

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    try {
      await _compileFuture;
    } on Object {
      // Cleanup still proceeds when compilation failed.
    }
    if (!_keepWorkspace && _shadowDir.existsSync()) {
      try {
        _shadowDir.deleteSync(recursive: true);
      } on FileSystemException {
        // Best-effort cleanup of the session workspace.
      }
    }
  }

  Future<void> _ensureCompiled() {
    return _compileFuture ??= _compile();
  }

  Future<Map<String, String>> _detectUnviable() async {
    final unviable = <String, String>{};
    final candidates = <TypecheckMutant>[];
    for (final entry in _fileResults.entries) {
      final absoluteFile = p.join(
        _rootDir,
        entry.key.replaceAll('/', p.separator),
      );
      for (final mutant in entry.value.mutants) {
        if (mutant.ignored != null) {
          continue;
        }
        candidates.add(TypecheckMutant.fromMutant(mutant, file: absoluteFile));
      }
    }
    if (candidates.isEmpty) {
      return unviable;
    }
    final checker = DartTypeChecker(root: _rootDir);
    try {
      unviable.addAll(await checker.check(candidates));
    } on Object {
      // A checker failure leaves the code to the compiler's diagnostics.
    } finally {
      await checker.close();
    }
    return unviable;
  }

  void _writePreparedSources(Set<String> unviableKeys) {
    for (final entry in _fileResults.entries) {
      final code = neutralizeUnviableMutants(
        entry.value.code,
        entry.value.mutants,
        unviableKeys,
      );
      final prepared = prepareKernelSource(code);
      final shadowFile = File(
        p.join(_shadowDir.path, entry.key.replaceAll('/', p.separator)),
      );
      shadowFile.parent.createSync(recursive: true);
      shadowFile.writeAsStringSync(prepared);
    }
  }

  Future<ProcessResult> _runCompiler() {
    return Process.run(Platform.resolvedExecutable, <String>[
      'compile',
      'kernel',
      '--packages=${p.join(_shadowDir.path, '.dart_tool', 'package_config.json')}',
      '-o',
      _dillFile.path,
      _harnessFile.path,
    ], workingDirectory: _shadowDir.path);
  }

  Future<void> _compile() async {
    _writePreparedSources(const <String>{});
    var result = await _runCompiler();
    if (result.exitCode != 0 && !_recoveredInvalid) {
      _recoveredInvalid = true;
      final unviable = await _detectUnviable();
      if (unviable.isNotEmpty) {
        _unviableMessages
          ..clear()
          ..addAll(unviable);
        _writePreparedSources(unviable.keys.toSet());
        result = await _runCompiler();
      }
    }
    if (result.exitCode != 0) {
      throw RunnerSetupError(
        'dart compile kernel failed (${result.exitCode}): '
        '${result.stdout}${result.stderr}',
      );
    }
    if (!_dillFile.existsSync()) {
      throw const RunnerSetupError('dart compile kernel produced no snapshot');
    }
  }

  void _writeRuntimePackage() {
    final runtimeDir = Directory(p.join(_shadowDir.path, '_mutator_runtime'));
    File(p.join(runtimeDir.path, 'pubspec.yaml')).parent
        .createSync(recursive: true);
    File(p.join(runtimeDir.path, 'pubspec.yaml'))
        .writeAsStringSync(kernelRuntimePubspec);
    final library = File(p.join(runtimeDir.path, 'lib', 'runtime.dart'));
    library.parent.createSync(recursive: true);
    library.writeAsStringSync(kernelRuntimeLibrary);
  }

  /// Copies the project (excluding VCS/build caches), returning test sources.
  Map<String, String> _copyTargetsAndTestSources() {
    _copyDirectory(Directory(_rootDir), _shadowDir, depth: 0);
    final sources = <String, String>{};
    for (final rel in _testFiles) {
      final file = File(
        p.join(_shadowDir.path, rel.replaceAll('/', p.separator)),
      );
      if (file.existsSync()) {
        sources[rel] = file.readAsStringSync();
      } else {
        final original = File(
          p.join(_rootDir, rel.replaceAll('/', p.separator)),
        );
        sources[rel] = original.readAsStringSync();
        file.parent.createSync(recursive: true);
        original.copySync(file.path);
      }
    }
    return sources;
  }

  void _copyDirectory(Directory src, Directory dst, {required int depth}) {
    dst.createSync(recursive: true);
    for (final entity in src.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (depth == 0 && _skippedTopLevel.contains(name)) {
        continue;
      }
      final target = p.join(dst.path, name);
      if (entity is Directory) {
        _copyDirectory(entity, Directory(target), depth: depth + 1);
      } else if (entity is File) {
        entity.copySync(target);
      } else if (entity is Link) {
        final rawTarget = entity.targetSync();
        final linkTarget = p.isAbsolute(rawTarget)
            ? rawTarget
            : p.normalize(p.join(p.dirname(entity.path), rawTarget));
        Link(target).createSync(linkTarget);
      }
    }
  }

  List<String> _resolveTargetFiles(List<String>? files) {
    if (files != null) {
      return <String>[for (final input in files) _normalizeProjectPath(input)];
    }
    final libDir = Directory(p.join(_rootDir, 'lib'));
    if (!libDir.existsSync()) {
      return const <String>[];
    }
    final found = <String>[];
    for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        found.add(normalizeRelativePath(relativePath(_rootDir, entity.path)));
      }
    }
    found.sort();
    return found;
  }

  List<String> _resolveTestFiles(List<String>? testFiles) {
    if (testFiles != null) {
      return <String>[
        for (final input in testFiles) _normalizeProjectPath(input),
      ];
    }
    final testDir = Directory(p.join(_rootDir, 'test'));
    if (!testDir.existsSync()) {
      return const <String>[];
    }
    final found = <String>[];
    for (final entity in testDir.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File && entity.path.endsWith('_test.dart')) {
        final rel = normalizeRelativePath(relativePath(_rootDir, entity.path));
        if (rel.startsWith('test/fixtures/')) {
          continue;
        }
        found.add(rel);
      }
    }
    found.sort();
    return found;
  }

  String _normalizeProjectPath(String input) {
    final relative = p.isAbsolute(input)
        ? relativePath(_rootDir, input)
        : normalizeRelativePath(input);
    if (relative == '..' || relative.startsWith('../')) {
      throw RunnerSetupError('path escapes project root: $input');
    }
    final file = File(p.join(_rootDir, relative.replaceAll('/', p.separator)));
    if (!file.existsSync()) {
      throw RunnerSetupError('file not found: $input');
    }
    return relative;
  }

  List<String> _resolveTestSubset(List<String>? files) {
    if (files == null) {
      return _testFiles;
    }
    final allowed = <String>{
      for (final input in files)
        p.isAbsolute(input)
            ? relativePath(_rootDir, input)
            : normalizeRelativePath(input),
    };
    return <String>[
      for (final rel in _testFiles)
        if (allowed.contains(rel)) rel,
    ];
  }

  Future<_IsolateOutcome> _runSuites(
    Map<String, Object?> config,
    RunClock clock,
    Iterable<String> files,
  ) async {
    final lists = <String, List<Object?>>{};
    final maps = <String, Map<String, Object?>>{};
    final watch = Stopwatch()..start();
    try {
      for (final file in files) {
        final outcome = await _runIsolate({
          ...config,
          'files': [file],
        }, clock);
        final payload = outcome.result;
        if (payload == null) {
          final elapsed = kernelDurationMs(watch.elapsed);
          return outcome.timedOut
              ? _IsolateOutcome.timedOut(elapsed)
              : _IsolateOutcome.error(outcome.errors, elapsed);
        }
        for (final entry in payload.entries) {
          final value = entry.value;
          if (value is List) (lists[entry.key] ??= []).addAll(value);
          if (value is Map) {
            (maps[entry.key] ??= {}).addAll(Map<String, Object?>.from(value));
          }
        }
      }
      return _IsolateOutcome.result({
        ...lists,
        ...maps,
      }, kernelDurationMs(watch.elapsed));
    } finally {
      clock.stop();
    }
  }

  Future<_IsolateOutcome> _runIsolate(
    Map<String, Object?> config,
    RunClock clock,
  ) async {
    final receive = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final subscriptions = <StreamSubscription<Object?>>[];
    final completer = Completer<_IsolateOutcome>();
    final errorMessages = <String>[];
    final stopwatch = Stopwatch()..start();
    Isolate? isolate;

    void finish(_IsolateOutcome outcome) {
      if (!completer.isCompleted) {
        completer.complete(outcome);
      }
    }

    subscriptions.add(
      receive.listen((Object? message) {
        if (message is! Map) {
          return;
        }
        final map = Map<String, Object?>.from(message);
        if (map['event'] == 'progress') {
          clock.progress();
          return;
        }
        if (map['event'] == 'result') {
          finish(
            _IsolateOutcome.result(map, kernelDurationMs(stopwatch.elapsed)),
          );
        }
      }),
    );
    subscriptions.add(
      errorPort.listen((Object? message) {
        if (message is List && message.isNotEmpty) {
          errorMessages.add(message.first.toString());
        } else {
          errorMessages.add(message.toString());
        }
      }),
    );
    subscriptions.add(
      exitPort.listen((Object? _) {
        Timer(const Duration(milliseconds: 5), () {
          if (!completer.isCompleted) {
            finish(
              _IsolateOutcome.error(
                errorMessages.isEmpty
                    ? const <String>['isolate exited without result']
                    : List<String>.of(errorMessages),
                kernelDurationMs(stopwatch.elapsed),
              ),
            );
          }
        });
      }),
    );

    try {
      isolate = await Isolate.spawnUri(
        Uri.file(_dillFile.path),
        <String>[jsonEncode(config)],
        receive.sendPort,
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
        errorsAreFatal: true,
      );
    } on Object catch (error) {
      await _disposePorts(subscriptions, receive, errorPort, exitPort);
      throw RunnerSetupError('failed to spawn kernel isolate: $error');
    }
    unawaited(
      clock.expired.then((String _) {
        if (!completer.isCompleted) {
          isolate?.kill(priority: Isolate.immediate);
          finish(_IsolateOutcome.timedOut(kernelDurationMs(stopwatch.elapsed)));
        }
      }),
    );
    final outcome = await completer.future;

    isolate.kill(priority: Isolate.immediate);
    await _disposePorts(subscriptions, receive, errorPort, exitPort);
    return outcome;
  }

  Future<void> _disposePorts(
    List<StreamSubscription<Object?>> subscriptions,
    ReceivePort receive,
    ReceivePort errorPort,
    ReceivePort exitPort,
  ) async {
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    receive.close();
    errorPort.close();
    exitPort.close();
  }
}

const Set<String> _skippedTopLevel = <String>{
  '.git',
  '.dart_tool',
  '.mutator',
  'build',
};

String _escapeSingleQuoted(String value) =>
    value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

String _taskNameFromTestId(String testId) {
  final index = testId.indexOf('#');
  return index < 0 ? testId : testId.substring(index + 1);
}

List<String> _stringList(Object? value) {
  if (value is! List) {
    return const <String>[];
  }
  return <String>[
    for (final entry in value)
      if (entry is String) entry,
  ];
}

enum _IsolateOutcomeKind { result, timeout, error }

final class _IsolateOutcome {
  _IsolateOutcome.result(this.result, this.durationMs)
    : kind = _IsolateOutcomeKind.result,
      errors = const <String>[];

  _IsolateOutcome.timedOut(this.durationMs)
    : kind = _IsolateOutcomeKind.timeout,
      result = null,
      errors = const <String>[];

  _IsolateOutcome.error(this.errors, this.durationMs)
    : kind = _IsolateOutcomeKind.error,
      result = null;

  final _IsolateOutcomeKind kind;
  final Map<String, Object?>? result;
  final List<String> errors;
  final double durationMs;

  bool get timedOut => kind == _IsolateOutcomeKind.timeout;
}
