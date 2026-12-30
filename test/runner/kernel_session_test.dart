import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/classify.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/instrument/instrument.dart';
import 'package:mutator_dart/src/runner/kernel_session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide TestLocation;

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

const String _fixtureCalc = r'''
int add(int a, int b) => a + b;
int keep(int x) => x + 0;
int unused(int x) => x + 1;
int countDown(int n) {
  var i = n;
  while (i > 0) {
    i--;
  }
  return i;
}
Future<int> slow(int x) async {
  if (x == 0) {
    await Future<void>.delayed(const Duration(seconds: 30));
  }
  return x;
}
''';

const String _fixtureTest = r'''
import 'package:fixture/calc.dart';
import 'package:test/test.dart';
void main() {
  test('add', () { expect(add(2, 3), equals(5)); });
  test('keep', () { expect(keep(7), equals(7)); });
  test('countdown', () { expect(countDown(3), equals(0)); });
  test('slow', () async { expect(await slow(1), equals(1)); });
}
''';

Future<void> _runPubGet(String root) async {
  final result = await Process.run(Platform.resolvedExecutable, <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: root);
  if (result.exitCode != 0) {
    fail('dart pub get --offline failed: ${result.stdout}${result.stderr}');
  }
}

Directory _createFixture(String name) {
  final root = Directory.systemTemp.createTempSync('mutator_${name}_');
  Directory(p.join(root.path, 'lib')).createSync(recursive: true);
  Directory(p.join(root.path, 'test')).createSync(recursive: true);
  File(p.join(root.path, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
environment:
  sdk: '>=3.8.0 <4.0.0'
dev_dependencies:
  test: ^1.25.0
''');
  File(p.join(root.path, 'lib', 'calc.dart')).writeAsStringSync(_fixtureCalc);
  File(p.join(root.path, 'test', 'calc_test.dart'))
      .writeAsStringSync(_fixtureTest);
  return root;
}

final class _DirectRun {
  const _DirectRun({
    required this.timedOut,
    required this.exitCode,
    required this.output,
  });

  final bool timedOut;
  final int exitCode;
  final String output;
}

Future<_DirectRun> _runDartTest(
  String root, {
  String? coverageDir,
  required Duration timeout,
}) async {
  final args = <String>[
    'test',
    '--reporter=compact',
    if (coverageDir != null) '--coverage=$coverageDir',
  ];
  final process = await Process.start(
    Platform.resolvedExecutable,
    args,
    workingDirectory: root,
  );
  final buffer = StringBuffer();
  final outSub = process.stdout.transform(utf8.decoder).listen(buffer.write);
  final errSub = process.stderr.transform(utf8.decoder).listen(buffer.write);
  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });
  final code = await process.exitCode;
  timer.cancel();
  await outSub.cancel();
  await errSub.cancel();
  return _DirectRun(
    timedOut: timedOut,
    exitCode: code,
    output: buffer.toString(),
  );
}

Set<int> _coveredLinesFromCoverage(Directory directory, String relative) {
  final covered = <int>{};
  final suffix = '/$relative';
  for (final entity in directory.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.json')) {
      continue;
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(entity.readAsStringSync());
    } on FormatException {
      continue;
    }
    if (decoded is! Map) {
      continue;
    }
    final coverage = decoded['coverage'];
    if (coverage is! List) {
      continue;
    }
    for (final entry in coverage) {
      if (entry is! Map) {
        continue;
      }
      final source = entry['source'];
      if (source is! String) {
        continue;
      }
      final packageSuffix = relative.startsWith('lib/')
          ? relative.substring(4)
          : relative;
      final matches =
          source.endsWith(suffix) || source == 'package:fixture/$packageSuffix';
      if (!matches) {
        continue;
      }
      final hits = entry['hits'];
      if (hits is! List) {
        continue;
      }
      for (var i = 0; i + 1 < hits.length; i += 2) {
        final line = hits[i];
        final count = hits[i + 1];
        if (line is int && count is int && count > 0) {
          covered.add(line);
        }
      }
    }
  }
  return covered;
}

Mutant _mutantStub({
  String key = 'k1',
  String file = 'lib/a.dart',
  String mutator = 'ArithmeticOperator',
  String original = 'a + b',
  String replacement = 'a - b',
  Range range = const Range(start: 10, end: 15),
}) => Mutant(
  key: key,
  file: file,
  mutator: mutator,
  range: range,
  location: const Location(
    start: Position(line: 2, column: 3),
    end: Position(line: 2, column: 8),
  ),
  original: original,
  replacement: replacement,
  scope: Scope(
    id: 'f',
    hash: 'h',
    range: const Range(start: 0, end: 20),
    location: const Location(
      start: Position(line: 1, column: 1),
      end: Position(line: 2, column: 1),
    ),
  ),
);

void main() {
  test('kernel timings preserve fractional milliseconds', () {
    expect(kernelDurationMs(const Duration(microseconds: 1250)), 1.25);
  });

  group('prepareKernelSource', () {
    test('returns code without runtime header unchanged', () {
      const source = 'int add(int a, int b) => a + b;\n';
      expect(prepareKernelSource(source), source);
    });

    test('patches runtime header and inserts runtime import', () {
      final result = instrument('lib/calc.dart', _fixtureCalc);
      final patched = prepareKernelSource(result.code);
      expect(patched, isNot(equals(result.code)));
      expect(
        patched,
        contains("import 'package:_mutator_runtime/runtime.dart' as __mr;"),
      );
      expect(patched, contains("'active': __mr.activeKey,"));
      expect(patched, contains("'collect': __mr.collectEnabled,"));
      expect(patched, contains("'hitLimit': __mr.hitLimitValue,"));
      expect(patched, contains('bool __mH() => __mr.hit();'));
      expect(patched, contains('__mr.coverKeys('));
      expect(patched, contains('__mr.weakKeys('));
      expect(patched, isNot(contains('String.fromEnvironment')));
      expect(patched, isNot(contains('bool.fromEnvironment')));
      expect(patched, isNot(contains('int.fromEnvironment')));
    });

    test('throws when the runtime template cannot be patched', () {
      expect(
        () => prepareKernelSource(
          'var __mS = <String, Object?>{};\nint f() => 1;\n',
        ),
        throwsStateError,
      );
    });
  });

  group('neutralizeUnviableMutants', () {
    test('rewrites expression branches and leaves others untouched', () {
      final mutant = _mutantStub(key: 'bad', replacement: 'null');
      final code =
          "int f() => (__mA == 'bad' && __mH() ? (null) : (__mC ? __mCov(const [0]) : null, (1)).\$2);\n";
      final result = neutralizeUnviableMutants(
        code,
        <Mutant>[mutant],
        <String>{'bad'},
      );
      expect(
        result,
        contains('__mA == \'bad\' && __mH() ? ((null) as Never) : '),
      );
      expect(result, isNot(contains('? (null) :')));
    });

    test('rewrites statement branches to a throwing stub', () {
      final mutant = _mutantStub(
        key: 'block',
        mutator: 'BlockStatement',
        replacement: '{}',
      );
      const code =
          "int f() {if (__mA == 'block' && __mH()) {{}} else {return 1;}}\n";
      final result = neutralizeUnviableMutants(
        code,
        <Mutant>[mutant],
        <String>{'block'},
      );
      expect(result, contains('throw StateError(\'mutator: unviable\');'));
      expect(result, isNot(equals(code)));
    });

    test('skips valid keys and unmatched patterns', () {
      final mutant = _mutantStub(key: 'other', replacement: 'null');
      const code = "int f() => (__mA == 'valid' && __mH() ? (null) : 1);\n";
      expect(
        neutralizeUnviableMutants(code, <Mutant>[mutant], <String>{'other'}),
        code,
      );
      expect(
        neutralizeUnviableMutants(
          code,
          <Mutant>[mutant.copyWithKey('other', replacement: 'X')],
          <String>{'other'},
        ),
        code,
      );
    });
  });

  group('buildKernelHarnessSource', () {
    test('imports every test file and escapes single quotes', () {
      final source = buildKernelHarnessSource(<String>[
        'test/a_test.dart',
        "test/weird'file_test.dart",
      ]);
      expect(source, contains("import 'test/a_test.dart' as t0;"));
      expect(source, contains("import 'test/weird\\'file_test.dart' as t1;"));
      expect(source, contains("_runFile('test/a_test.dart'"));
      expect(source, contains('t0.main'));
      expect(source, contains('t1.main'));
      expect(source, contains('await _runFile('));
    });

    test('empty test list still builds a valid harness', () {
      final source = buildKernelHarnessSource(const <String>[]);
      expect(source, contains('Future<void> main('));
      expect(source, isNot(contains(' as t0;')));
    });
  });

  group('rewritePackageConfigForShadow', () {
    final root = Directory.systemTemp.createTempSync('mutator_pkgcfg_');

    tearDownAll(() {
      if (root.existsSync()) {
        root.deleteSync(recursive: true);
      }
    });

    test('rewrites root, resolves relatives, and adds runtime package', () {
      final original = jsonEncode(<String, Object?>{
        'configVersion': 2,
        'packages': <Map<String, Object?>>[
          <String, Object?>{
            'name': 'fixture',
            'rootUri': '../',
            'packageUri': 'lib/',
          },
          <String, Object?>{
            'name': 'sibling',
            'rootUri': '../sibling',
            'packageUri': 'lib/',
          },
          <String, Object?>{
            'name': 'absolute',
            'rootUri': 'file:///opt/absolute',
            'packageUri': 'lib/',
          },
          <String, Object?>{
            'name': '_mutator_runtime',
            'rootUri': '../old_runtime',
            'packageUri': 'lib/',
          },
        ],
      });
      final rewritten = rewritePackageConfigForShadow(
        original,
        rootDir: root.path,
      );
      final decoded = jsonDecode(rewritten) as Map<String, Object?>;
      final packages = (decoded['packages']! as List)
          .cast<Map<String, Object?>>();
      final byName = <String, Map<String, Object?>>{
        for (final package in packages) package['name']! as String: package,
      };
      expect(byName['fixture']!['rootUri'], '../');
      expect(byName['sibling']!['rootUri'], startsWith('file://'));
      expect(byName['sibling']!['rootUri'], contains('/sibling'));
      expect(byName['absolute']!['rootUri'], 'file:///opt/absolute');
      expect(byName['_mutator_runtime']!['rootUri'], '../_mutator_runtime');
      expect(
        packages.where((package) => package['name'] == '_mutator_runtime'),
        hasLength(1),
      );
    });

    test('rejects malformed package configs', () {
      expect(
        () => rewritePackageConfigForShadow('{', rootDir: root.path),
        throwsA(isA<RunnerSetupError>()),
      );
      expect(
        () => rewritePackageConfigForShadow('[]', rootDir: root.path),
        throwsA(isA<RunnerSetupError>()),
      );
      expect(
        () => rewritePackageConfigForShadow(
          jsonEncode(<String, Object?>{'configVersion': 2}),
          rootDir: root.path,
        ),
        throwsA(isA<RunnerSetupError>()),
      );
      expect(
        () => rewritePackageConfigForShadow(
          jsonEncode(<String, Object?>{
            'packages': <Object?>[3],
          }),
          rootDir: root.path,
        ),
        throwsA(isA<RunnerSetupError>()),
      );
    });
  });

  group('kernelDryRunResult', () {
    test('maps tests, failures, file errors, coverage, and static keys', () {
      final m1 = _mutantStub(key: 'k1', file: 'lib/a.dart');
      final m2 = _mutantStub(key: 'k2', file: 'lib/b.dart');
      final payload = <String, Object?>{
        'tests': <Object?>[
          <String, Object?>{
            'id': 'test/a_test.dart#pass',
            'name': 'pass',
            'failed': false,
            'messages': <String>[],
          },
          <String, Object?>{
            'id': 'test/a_test.dart#fail',
            'name': 'fail',
            'failed': true,
            'messages': <String>['boom'],
          },
          <String, Object?>{'id': 3},
        ],
        'fileErrors': <Object?>[
          <String, Object?>{'file': 'test/b_test.dart', 'message': 'load'},
          <String, Object?>{'file': 'test/a_test.dart', 'message': 'again'},
          <String, Object?>{'file': 7, 'message': 'ignored'},
        ],
        'coverage': <String, Object?>{
          'test/a_test.dart#pass': <Object?>['k1', 'k1', 'unknown', 4],
          'test/a_test.dart#fail': <Object?>[],
        },
        'staticCoverage': <Object?>['k2', 'k2', 'missing'],
        'infected': <String, Object?>{
          'test/a_test.dart#pass': <Object?>['k1', 'k1', 'missing'],
        },
      };
      final result = kernelDryRunResult(
        payload: payload,
        rootDir: '/tmp/root',
        mutantsByKey: <String, Mutant>{'k1': m1, 'k2': m2},
        testSources: <String, String>{'test/a_test.dart': 'source'},
      );
      expect(
        result.tests.map((test) => test.id),
        equals(<String>['test/a_test.dart#pass', 'test/a_test.dart#fail']),
      );
      expect(result.coverage, <String, List<String>>{
        'k1': <String>['test/a_test.dart#pass'],
      });
      expect(result.failed, <String>[
        'test/a_test.dart#fail',
        'test/b_test.dart',
        'test/a_test.dart',
      ]);
      expect(result.failures, <String, String>{
        'test/a_test.dart#fail': 'boom',
        'test/b_test.dart': 'load',
        'test/a_test.dart': 'again',
      });
      expect(result.staticKeys, <String>{'k2'});
      expect(result.staticByFile, <String, Set<String>>{
        'test/a_test.dart': <String>{'k2'},
      });
      expect(result.infected, <String, List<String>>{
        'k1': <String>['test/a_test.dart#pass'],
      });
      expect(
        result.index['test/a_test.dart#pass'],
        TestLocation(moduleId: '/tmp/root/test/a_test.dart', taskId: 'pass'),
      );
    });

    test('handles empty and malformed payload pieces defensively', () {
      final result = kernelDryRunResult(
        payload: <String, Object?>{
          'tests': <Object?>[
            3,
            <String, Object?>{'id': 1},
          ],
          'fileErrors': <Object?>[1],
          'coverage': <String, Object?>{'t': 'bad'},
          'staticCoverage': 'bad',
          'infected': <String, Object?>{'t': 'bad'},
        },
        rootDir: '/tmp/root',
        mutantsByKey: const <String, Mutant>{},
        testSources: const <String, String>{},
      );
      expect(result.tests, isEmpty);
      expect(result.failed, isEmpty);
      expect(result.failures, isNull);
      expect(result.coverage, isEmpty);
      expect(result.staticKeys, isEmpty);
      expect(result.infected, isNull);

      final failedWithoutMessages = kernelDryRunResult(
        payload: <String, Object?>{
          'tests': <Object?>[
            <String, Object?>{'id': 't#x', 'failed': true},
          ],
        },
        rootDir: '/tmp/root',
        mutantsByKey: const <String, Mutant>{},
        testSources: const <String, String>{},
      );
      expect(failedWithoutMessages.failures, <String, String>{
        't#x': 'test failed',
      });
      expect(failedWithoutMessages.index['t#x']!.taskId, 'x');
    });
  });

  group('kernelMutantResult', () {
    const selected = <String>{'t#a'};

    test('classifies a normal report', () {
      final killed = kernelMutantResult(
        payload: <String, Object?>{
          'tests': <Object?>[
            <String, Object?>{
              'id': 't#a',
              'failed': true,
              'messages': <String>['Expected: 5 Actual: -1'],
            },
          ],
          'fileErrors': <Object?>[],
          'runErrors': <Object?>[],
        },
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 12.5,
      );
      expect(killed.status, MutantStatus.killed);
      expect(killed.killedBy, <String>['t#a']);
      expect(killed.durationMs, 12.5);

      final survived = kernelMutantResult(
        payload: <String, Object?>{
          'tests': <Object?>[],
          'fileErrors': <Object?>[],
        },
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 1,
      );
      expect(survived.status, MutantStatus.survived);

      final hitLimit = kernelMutantResult(
        payload: <String, Object?>{
          'tests': <Object?>[
            <String, Object?>{
              'id': 't#a',
              'failed': true,
              'messages': <String>[HIT_LIMIT_MESSAGE],
            },
          ],
        },
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 1,
      );
      expect(hitLimit.status, MutantStatus.timeout);
      expect(hitLimit.timeoutCause, TimeoutCause.hitLimit);

      final loadError = kernelMutantResult(
        payload: <String, Object?>{
          'fileErrors': <Object?>[
            <String, Object?>{'file': 't', 'message': 'load failed'},
          ],
        },
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 1,
      );
      expect(loadError.status, MutantStatus.runtimeError);
      expect(loadError.reason, contains('load failed'));
    });

    test('handles timeouts, missing payloads, and run errors', () {
      final timedOut = kernelMutantResult(
        payload: null,
        errors: const <String>[],
        timedOut: true,
        selected: selected,
        durationMs: 44,
      );
      expect(timedOut.status, MutantStatus.timeout);
      expect(timedOut.timeoutCause, TimeoutCause.time);

      final noPayload = kernelMutantResult(
        payload: null,
        errors: const <String>['isolate boom'],
        timedOut: false,
        selected: selected,
        durationMs: 2,
      );
      expect(noPayload.status, MutantStatus.runtimeError);
      expect(noPayload.reason, contains('isolate boom'));

      final noErrors = kernelMutantResult(
        payload: null,
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 2,
      );
      expect(noErrors.status, MutantStatus.runtimeError);

      final malformed = kernelMutantResult(
        payload: <String, Object?>{
          'tests': <Object?>[
            <String, Object?>{'id': 1},
            <String, Object?>{'id': 't#a', 'failed': false, 'messages': 'bad'},
          ],
          'fileErrors': <Object?>[
            <String, Object?>{'file': 1},
            <String, Object?>{'file': 't'},
          ],
          'runErrors': <Object?>['run'],
        },
        errors: const <String>[],
        timedOut: false,
        selected: selected,
        durationMs: 2,
      );
      expect(malformed.status, MutantStatus.runtimeError);
    });
  });

  test(
    'workspace kernel suites share a compiled program and isolate mutable state',
    () async {
      final root = _createFixture('kernel_member');
      addTearDown(() => root.deleteSync(recursive: true));
      final member = Directory(p.join(root.path, 'packages', 'a'))
        ..createSync(recursive: true);
      for (final name in ['pubspec.yaml', 'lib', 'test']) {
        if (name == 'pubspec.yaml') {
          File(p.join(root.path, name)).renameSync(p.join(member.path, name));
        } else {
          Directory(p.join(root.path, name))
              .renameSync(p.join(member.path, name));
        }
      }
      File(p.join(root.path, 'pubspec.yaml')).writeAsStringSync(
        'name: workspace\nenvironment:\n  sdk: ^3.8.0\nworkspace: [packages/a]\n',
      );
      File(p.join(member.path, 'pubspec.yaml'))
          .writeAsStringSync('resolution: workspace\n', mode: FileMode.append);
      File(
        p.join(member.path, 'lib/calc.dart'),
      ).writeAsStringSync('var counter = 0; int sum(int a, int b) => a + b;');
      for (final suite in ['calc', 'second']) {
        File(p.join(member.path, 'test/${suite}_test.dart'))
            .writeAsStringSync("""
import 'package:test/test.dart';
import 'package:fixture/calc.dart';
void main() => test('isolated', () { expect(counter++, 0); expect(sum(2, 3), 5); });
""");
      }
      await _runPubGet(root.path);
      final session = KernelIsolateSession(
        rootDir: member.path,
        files: ['lib/calc.dart'],
      );
      addTearDown(session.close);
      final dry = await session.dryRun();
      expect(dry.failed, isEmpty);
      final key = session
          .mutants()
          .firstWhere((m) => m.original == '+' && m.replacement == '-')
          .key;
      final ids = dry.coverage[key]!;
      expect(ids, hasLength(2));
      final result = await session.runMutant(
        key,
        ids,
        const RunMutantOptions(timeoutMs: 10000),
      );
      expect(result.killedBy, unorderedEquals(ids));
    },
    skip: _mutationSwitching,
    timeout: const Timeout(Duration(seconds: 90)),
  );

  group('KernelIsolateSession differential oracle', () {
    late Directory fixtureRoot;
    late KernelIsolateSession session;
    late DryRunResult dry;
    late Set<String> allTestIds;
    late Map<String, String> kernelVerdicts;
    late Map<String, String> directVerdicts;
    late Map<String, TimeoutCause?> kernelTimeoutCauses;
    late Set<String> unviableKeys;

    if (_mutationSwitching) {
      test(
        'skipped during self-hosted mutation run',
        () {},
        skip: 'heavy subprocess test',
      );
      return;
    }

    setUpAll(() async {
      fixtureRoot = _createFixture('kernel_differential');
      await _runPubGet(fixtureRoot.path);
      session = KernelIsolateSession(
        rootDir: fixtureRoot.path,
        files: const <String>['lib/calc.dart'],
        instrumentOptions: InstrumentOptions(
          enabledMutators: const <String>[
            'ArithmeticOperator',
            'EqualityOperator',
            'UpdateOperator',
            'ArrowFunction',
          ],
        ),
      );
      expect(session.mutants(), isNotEmpty);
      dry = await session.dryRun();
      expect(dry.failed, isEmpty);
      allTestIds = dry.tests.map((test) => test.id).toSet();
      expect(allTestIds, hasLength(4));
      final coveredKeys = dry.coverage.keys.toSet();

      kernelVerdicts = <String, String>{};
      kernelTimeoutCauses = <String, TimeoutCause?>{};
      unviableKeys = <String>{};
      for (final mutant in session.mutants()) {
        if (!coveredKeys.contains(mutant.key)) {
          kernelVerdicts[mutant.key] = 'NoCoverage';
          continue;
        }
        final result = await session.runMutant(
          mutant.key,
          allTestIds.toList(),
          const RunMutantOptions(timeoutMs: 2000, hitLimit: 200),
        );
        if (result.status == MutantStatus.runtimeError &&
            (result.reason ?? '').startsWith('compileError')) {
          unviableKeys.add(mutant.key);
          continue;
        }
        kernelVerdicts[mutant.key] = result.status.wireName;
        if (result.status == MutantStatus.timeout) {
          kernelTimeoutCauses[mutant.key] = result.timeoutCause;
        }
      }
      expect(unviableKeys, isNotEmpty);

      // Direct `dart test` oracle: baseline coverage plus one plain source
      // substitution run per valid mutant.
      final originalSource = File(p.join(fixtureRoot.path, 'lib', 'calc.dart'))
          .readAsStringSync();
      final coverageDir = Directory(
        p.join(fixtureRoot.path, '.direct_coverage'),
      );
      if (coverageDir.existsSync()) {
        coverageDir.deleteSync(recursive: true);
      }
      final baseline = await _runDartTest(
        fixtureRoot.path,
        coverageDir: coverageDir.path,
        timeout: const Duration(seconds: 60),
      );
      expect(baseline.timedOut, isFalse);
      expect(baseline.exitCode, 0, reason: baseline.output);
      final coveredLines = _coveredLinesFromCoverage(
        coverageDir,
        'lib/calc.dart',
      );
      final sourceFile = File(p.join(fixtureRoot.path, 'lib', 'calc.dart'));
      directVerdicts = <String, String>{};
      for (final mutant in session.mutants()) {
        if (unviableKeys.contains(mutant.key)) {
          continue;
        }
        if (!coveredLines.contains(mutant.location.start.line)) {
          directVerdicts[mutant.key] = 'NoCoverage';
          continue;
        }
        final mutated = originalSource.replaceRange(
          mutant.range.start,
          mutant.range.end,
          mutant.replacement,
        );
        sourceFile.writeAsStringSync(mutated);
        try {
          final run = await _runDartTest(
            fixtureRoot.path,
            timeout: const Duration(seconds: 10),
          );
          if (run.timedOut) {
            directVerdicts[mutant.key] = 'Timeout';
          } else if (run.exitCode == 0) {
            directVerdicts[mutant.key] = 'Survived';
          } else {
            directVerdicts[mutant.key] = 'Killed';
          }
        } finally {
          sourceFile.writeAsStringSync(originalSource);
        }
      }
      coverageDir.deleteSync(recursive: true);
    });

    tearDownAll(() async {
      await session.close();
      if (fixtureRoot.existsSync()) {
        fixtureRoot.deleteSync(recursive: true);
      }
    });

    test('matches direct dart test verdicts 100%', () {
      expect(kernelVerdicts, equals(directVerdicts));
      expect(
        kernelVerdicts.values.toSet(),
        containsAll(<String>['Killed', 'Survived', 'NoCoverage', 'Timeout']),
      );
      expect(kernelVerdicts, hasLength(directVerdicts.length));
      expect(directVerdicts.length, greaterThanOrEqualTo(5));
    });

    test('distinguishes hitLimit from wall-clock timeouts', () {
      expect(kernelTimeoutCauses.values, contains(TimeoutCause.hitLimit));
      expect(kernelTimeoutCauses.values, contains(TimeoutCause.time));
      final hitLimitKey = kernelTimeoutCauses.entries
          .firstWhere((entry) => entry.value == TimeoutCause.hitLimit)
          .key;
      final timeoutKey = kernelTimeoutCauses.entries
          .firstWhere((entry) => entry.value == TimeoutCause.time)
          .key;
      expect(kernelVerdicts[hitLimitKey], 'Timeout');
      expect(kernelVerdicts[timeoutKey], 'Timeout');
    });

    test('unviable mutants short-circuit as compile errors', () async {
      final unviableKey = unviableKeys.first;
      final result = await session.runMutant(
        unviableKey,
        allTestIds.toList(),
        const RunMutantOptions(timeoutMs: 500),
      );
      expect(result.status, MutantStatus.runtimeError);
      expect(result.reason, startsWith('compileError:'));
      expect(result.durationMs, 0);
      expect(() async {
        await session.runMutant(
          'missing-key',
          allTestIds.toList(),
          const RunMutantOptions(timeoutMs: 500),
        );
      }, throwsArgumentError);
    });

    test('session metadata and lifecycle', () async {
      final tests = await session.testFiles();
      expect(tests, hasLength(1));
      expect(tests.single, endsWith('test/calc_test.dart'));
      expect(await session.relatedTestFiles(const <String>[]), isNull);
      expect(session.excludesTestFile(tests.single), isFalse);
      expect(
        session.configFiles().any((file) => file.endsWith('pubspec.yaml')),
        isTrue,
      );
      session.useTestIndex(<String, TestLocation>{});
      expect(File(session.dillPath).existsSync(), isTrue);
      expect(Directory(session.workDir).existsSync(), isTrue);
    });

    test('invalid dryRun file subset yields an empty result', () async {
      final result = await session.dryRun(const <String>[
        'test/does_not_exist_test.dart',
      ]);
      expect(result.tests, isEmpty);
      expect(result.coverage, isEmpty);
    });

    test('constructor validates options and missing files', () async {
      expect(
        () => KernelIsolateSession(rootDir: fixtureRoot.path, timeoutMs: 0),
        throwsArgumentError,
      );
      expect(
        () => KernelIsolateSession(
          rootDir: fixtureRoot.path,
          timeoutMs: double.nan,
        ),
        throwsArgumentError,
      );
      expect(
        () => KernelIsolateSession(rootDir: fixtureRoot.path, hitLimit: -1),
        throwsArgumentError,
      );
      expect(
        () =>
            KernelIsolateSession(rootDir: p.join(fixtureRoot.path, 'missing')),
        throwsA(isA<RunnerSetupError>()),
      );
      expect(
        () => KernelIsolateSession(
          rootDir: fixtureRoot.path,
          files: const <String>['lib/missing.dart'],
        ),
        throwsA(isA<RunnerSetupError>()),
      );
      final noConfig = Directory.systemTemp.createTempSync('mutator_nocfg_');
      try {
        expect(
          () => KernelIsolateSession(rootDir: noConfig.path),
          throwsA(isA<RunnerSetupError>()),
        );
      } finally {
        noConfig.deleteSync(recursive: true);
      }
    });
  });

  group('kernel runtime constants', () {
    test('runtime exposes switching, hit limit, coverage, and weak hooks', () {
      expect(kernelRuntimeLibrary, contains('void configure('));
      expect(kernelRuntimeLibrary, contains('bool hit()'));
      expect(kernelRuntimeLibrary, contains('void coverKeys('));
      expect(kernelRuntimeLibrary, contains('void weakKeys('));
      expect(kernelRuntimeLibrary, contains('mutator: hit limit reached'));
      expect(kernelRuntimePubspec, contains('name: _mutator_runtime'));
    });

    property('arbitrary headerless source stays byte-identical', () {
      forAll(string(minLength: 0, maxLength: 40), (String source) {
        if (source.contains(kernelRuntimeHeaderMarker)) {
          return;
        }
        expect(prepareKernelSource(source), source);
      }, maxExamples: 40);
    });

    test('prepareKernelSource does not inject import into part of files', () {
      final instrumented = instrument(
        'lib/part.dart',
        "part of 'main.dart';\nint f(int x) => x + 1;\n",
      );
      final prepared = prepareKernelSource(instrumented.code);
      expect(prepared, isNot(contains('_mutator_runtime/runtime.dart')));
      expect(prepared, contains("part of 'main.dart';"));
    });
  });
}

extension on Mutant {
  Mutant copyWithKey(String newKey, {String? replacement}) => Mutant(
    key: newKey,
    file: file,
    mutator: mutator,
    range: range,
    location: location,
    original: original,
    replacement: replacement ?? this.replacement,
    scope: scope,
    ignored: ignored,
    weak: weak,
    critical: critical,
  );
}
