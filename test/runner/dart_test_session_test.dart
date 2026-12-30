import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/classify.dart';
import 'package:mutator_dart/src/core/plan.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/runner/dart_test_session.dart';
import 'package:mutator_dart/src/runner/runtime_package.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide TestLocation;

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

String _dartExe() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

Future<void> _copyDir(String src, String dst) async {
  await Directory(dst).create(recursive: true);
  await for (final entity in Directory(src).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final target = p.join(dst, base);
    if (entity is Directory) {
      await _copyDir(entity.path, target);
    } else if (entity is File) {
      await entity.copy(target);
    }
  }
}

Future<void> _pubGet(String dir) async {
  var result = await Process.run(_dartExe(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir);
  if (result.exitCode != 0) {
    result = await Process.run(_dartExe(), const <String>[
      'pub',
      'get',
    ], workingDirectory: dir);
  }
  expect(
    result.exitCode,
    0,
    reason: 'dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}',
  );
}

Map<String, String> _snapshotFiles(String root) {
  final files = <String, String>{};
  for (final entity in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (entity is! File) {
      continue;
    }
    final rel = p.relative(entity.path, from: root);
    if (rel.startsWith('.mutator') || rel.startsWith('.dart_tool')) {
      continue;
    }
    files[rel] = entity.readAsStringSync();
  }
  return files;
}

void main() {
  late String basicDir;
  late String loopDir;

  setUpAll(() async {
    final tmp = await Directory.systemTemp.createTemp('mutator_session_fix_');
    addTearDown(() async {
      if (tmp.existsSync()) {
        await tmp.delete(recursive: true);
      }
    });
    basicDir = p.join(tmp.path, 'basic_pkg');
    loopDir = p.join(tmp.path, 'loop_pkg');
    await _copyDir(
      p.join(
        Directory.current.path,
        'test',
        'fixtures',
        'dart_projects',
        'basic_pkg',
      ),
      basicDir,
    );
    await _copyDir(
      p.join(
        Directory.current.path,
        'test',
        'fixtures',
        'dart_projects',
        'loop_pkg',
      ),
      loopDir,
    );
    await _pubGet(basicDir);
    await _pubGet(loopDir);
  });

  group('NDJSON protocol parser & helpers', () {
    test(
      'parses suites, duplicates, skipped, hidden errors, coverage, and done',
      () {
        final loaded = <String>[];
        final finished = <String>[];
        final parser = DartTestJsonParser(
          onSuiteLoaded: loaded.add,
          onSuiteFinished: finished.add,
        );

        final covPayload = jsonEncode(<String, Object?>{
          'cov': <String, Object?>{
            'static': <String>['k_static'],
            'perTest': <String, Object?>{
              'dup': <String>['k1'],
              'dup#2': <String>['k2'],
            },
          },
          'inf': <String, Object?>{
            'static': <String>[],
            'perTest': <String, Object?>{
              'dup': <String>['k1'],
            },
          },
          'hits': <String, int>{'k1': 4, 'k2': 2},
        });

        parser.feedAll(<String>[
          jsonEncode(<String, Object?>{'type': 'start', 'time': 0}),
          jsonEncode(<String, Object?>{
            'type': 'suite',
            'suite': <String, Object?>{
              'id': 0,
              'platform': 'vm',
              'path': 'test/a_test.dart',
            },
            'time': 0,
          }),
          jsonEncode(<String, Object?>{
            'type': 'suite',
            'suite': <String, Object?>{
              'id': 1,
              'platform': 'vm',
              'path': 'test/b_test.dart',
            },
            'time': 0,
          }),
          jsonEncode(<String, Object?>{
            'type': 'allSuites',
            'count': 2,
            'time': 1,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 1,
              'name': 'loading test/a_test.dart',
              'suiteID': 0,
              'groupIDs': <int>[],
            },
            'time': 1,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 1,
            'result': 'success',
            'skipped': false,
            'hidden': true,
            'time': 10,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 2,
              'name': 'loading test/b_test.dart',
              'suiteID': 1,
              'groupIDs': <int>[],
            },
            'time': 2,
          }),
          jsonEncode(<String, Object?>{
            'type': 'error',
            'testID': 2,
            'error': 'Compile error in b',
            'stackTrace': '',
            'isFailure': false,
            'time': 11,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 2,
            'result': 'error',
            'skipped': false,
            'hidden': true,
            'time': 12,
          }),
          jsonEncode(<String, Object?>{
            'type': 'group',
            'group': <String, Object?>{
              'id': 3,
              'suiteID': 0,
              'parentID': null,
              'name': '',
              'testCount': 3,
            },
            'time': 12,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 4,
              'name': 'dup',
              'suiteID': 0,
              'groupIDs': <int>[3],
            },
            'time': 15,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 4,
            'result': 'success',
            'skipped': false,
            'hidden': false,
            'time': 25,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 5,
              'name': 'dup',
              'suiteID': 0,
              'groupIDs': <int>[3],
            },
            'time': 26,
          }),
          jsonEncode(<String, Object?>{
            'type': 'error',
            'testID': 5,
            'error': 'Expected 1 to be 2',
            'stackTrace': 'test/a_test.dart 10:5',
            'isFailure': true,
            'time': 30,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 5,
            'result': 'failure',
            'skipped': false,
            'hidden': false,
            'time': 31,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 6,
              'name': 'skipped one',
              'suiteID': 0,
              'groupIDs': <int>[3],
              'metadata': <String, Object?>{'skip': true},
            },
            'time': 31,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 6,
            'result': 'success',
            'skipped': true,
            'hidden': false,
            'time': 32,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testStart',
            'test': <String, Object?>{
              'id': 7,
              'name': '(tearDownAll)',
              'suiteID': 0,
              'groupIDs': <int>[3],
            },
            'time': 32,
          }),
          jsonEncode(<String, Object?>{
            'type': 'print',
            'testID': 7,
            'messageType': 'print',
            'message': '$mutatorCoverageMarker$covPayload',
            'time': 33,
          }),
          jsonEncode(<String, Object?>{
            'type': 'testDone',
            'testID': 7,
            'result': 'success',
            'skipped': false,
            'hidden': true,
            'time': 34,
          }),
          'non-json stdout line',
          '{corrupt json',
          jsonEncode(<String, Object?>{
            'type': 'done',
            'success': false,
            'time': 35,
          }),
        ]);

        expect(parser.allSuitesCount, 2);
        expect(loaded, <String>['test/a_test.dart']);
        expect(finished, <String>['test/a_test.dart']);
        expect(parser.doneSuccess, isFalse);
        expect(parser.nonJsonLines, <String>[
          'non-json stdout line',
          '{corrupt json',
        ]);
        expect(parser.skippedIds, <String>{'test/a_test.dart#skipped one'});
        expect(parser.fileErrors, const <FileErrorReport>[
          FileErrorReport(
            file: 'test/b_test.dart',
            message: 'Compile error in b',
          ),
        ]);
        expect(parser.outcomes.map((o) => o.id), <String>[
          'test/a_test.dart#dup',
          'test/a_test.dart#dup#2',
        ]);
        expect(parser.outcomes[0].durationMs, 10.0);
        expect(parser.outcomes[1].failed, isTrue);

        final dry = parser.toDryRunResult(
          packageRoot: '/proj',
          testFingerprints: const <String, String>{'test/a_test.dart': 'fp_a'},
        );
        expect(dry.tests.length, 2);
        expect(dry.staticKeys, <String>{'k_static'});
        expect(dry.coverage['k1'], <String>['test/a_test.dart#dup']);
        expect(dry.coverage['k2'], <String>['test/a_test.dart#dup#2']);
        expect(dry.infected?['k1'], <String>['test/a_test.dart#dup']);
        expect(dry.hits, <String, int>{'k1': 4, 'k2': 2});
        expect(dry.failed, <String>[
          'test/b_test.dart',
          'test/a_test.dart#dup#2',
        ]);

        final report = parser.toRunReport(
          selectedIds: <String>{'test/a_test.dart#dup'},
          wholeFileFallback: true,
        );
        final verdict = classifyRun(report);
        expect(verdict.status, MutantStatus.killed);
        expect(verdict.attribution?.files, <String>['test/a_test.dart']);
        expect(verdict.attribution?.loadErrors, <String>['test/b_test.dart']);
      },
    );

    test(
      'buildTestCommand, buildTestEnvironment, and buildNameFilterPattern',
      () {
        final dartCmd = buildTestCommand(
          isFlutter: false,
          suiteArgs: const <String>['test/a_test.dart'],
          dartExecutable: '/usr/bin/dart',
          concurrency: 2,
          nameFilter: r'^(?:foo)$',
          earlyExit: true,
        );
        expect(dartCmd.executable, '/usr/bin/dart');
        expect(dartCmd.arguments, const <String>[
          'test',
          '--reporter=json',
          '--fail-fast',
          '--concurrency=2',
          '--name',
          r'^(?:foo)$',
          'test/a_test.dart',
        ]);

        final flutterCmd = buildTestCommand(
          isFlutter: true,
          suiteArgs: const <String>['test/w_test.dart'],
          flutterExecutable: '/opt/flutter/bin/flutter',
          concurrency: 1,
        );
        expect(flutterCmd.executable, '/opt/flutter/bin/flutter');
        expect(flutterCmd.arguments, const <String>[
          'test',
          '--machine',
          '--no-pub',
          '--concurrency=1',
          'test/w_test.dart',
        ]);

        final env = buildTestEnvironment(
          baseEnv: const <String, String>{
            'DART_VM_OPTIONS': '--enable-asserts',
          },
          activeKey: 'k_abc',
          collect: false,
          hitLimit: 12345,
          maxHeapMb: 512,
        );
        expect(env['MUTATOR_ACTIVE'], 'k_abc');
        expect(env['MUTATOR_COLLECT'], 'false');
        expect(env['MUTATOR_HIT_LIMIT'], '12345');
        expect(
          env['DART_VM_OPTIONS'],
          '--enable-asserts --old_gen_heap_size=512',
        );

        expect(
          buildNameFilterPattern(
            const <String>['test/a_test.dart#one', 'test/a_test.dart#one#2'],
            const <String, List<String>>{
              'test/a_test.dart': <String>['one', 'two'],
            },
          ),
          r'^(?:one)$',
        );
        expect(
          buildNameFilterPattern(
            const <String>['test/a_test.dart#one', 'test/a_test.dart#two'],
            const <String, List<String>>{
              'test/a_test.dart': <String>['one', 'two'],
            },
          ),
          isNull,
        );

        final batchSource = generateFlutterBatchTestSource(
          mutantKey: 'k1',
          suiteImports: const <String>['../a_test.orig.dart'],
          hitLimit: 5000,
        );
        expect(batchSource, contains('__mutator_batch:k1'));
        expect(batchSource, contains('hitLimit: 5000'));
      },
    );

    property('kiri_check PBT: NDJSON parser handles interleaved suites, prints, errors, skipped, hidden, and duplicates', () {
      forAll(
        list(
          combine5(
            integer(min: 0, max: 2), // suite index
            string(minLength: 1, maxLength: 12), // test name
            boolean(), // failed
            boolean(), // skipped
            boolean(), // hidden
          ),
          minLength: 1,
          maxLength: 20,
        ),
        (List<(int, String, bool, bool, bool)> specs) {
          final parser = DartTestJsonParser();
          for (var s = 0; s < 3; s++) {
            parser.feedLine(
              jsonEncode(<String, Object?>{
                'type': 'suite',
                'suite': <String, Object?>{
                  'id': s,
                  'platform': 'vm',
                  'path': 'test/s${s}_test.dart',
                },
                'time': 0,
              }),
            );
          }
          var nextId = 10;
          var time = 10;
          final startIds = <int>[];
          for (final spec in specs) {
            final testId = nextId++;
            startIds.add(testId);
            parser.feedLine(
              jsonEncode(<String, Object?>{
                'type': 'testStart',
                'test': <String, Object?>{
                  'id': testId,
                  'name': spec.$2.replaceAll('#', '_'),
                  'suiteID': spec.$1,
                  'groupIDs': <int>[1],
                  'metadata': <String, Object?>{'skip': spec.$4},
                },
                'time': time,
              }),
            );
            time += 2;
          }
          // Interleave prints, errors, and completions in reverse/mixed order.
          for (var i = specs.length - 1; i >= 0; i--) {
            final spec = specs[i];
            final testId = startIds[i];
            parser.feedLine(
              jsonEncode(<String, Object?>{
                'type': 'print',
                'testID': testId,
                'messageType': 'print',
                'message': 'noise output',
                'time': time,
              }),
            );
            if (spec.$3) {
              parser.feedLine(
                jsonEncode(<String, Object?>{
                  'type': 'error',
                  'testID': testId,
                  'error': 'boom',
                  'stackTrace': '',
                  'isFailure': true,
                  'time': time,
                }),
              );
            }
            parser.feedLine(
              jsonEncode(<String, Object?>{
                'type': 'testDone',
                'testID': testId,
                'result': spec.$3 ? 'failure' : 'success',
                'skipped': spec.$4,
                'hidden': spec.$5,
                'time': time + 3,
              }),
            );
            time += 5;
          }

          final expectedVisible = specs.where((s) => !s.$4 && !s.$5).length;
          expect(parser.outcomes.length, expectedVisible);
          // Every visible test ID must be strictly unique (#2, #3, ...).
          final ids = parser.outcomes.map((o) => o.id).toList();
          expect(ids.toSet().length, ids.length);
          for (final o in parser.outcomes) {
            expect(o.durationMs, greaterThanOrEqualTo(0));
          }
        },
      );
    });
  });

  group('Hermetic DartTestSession integration', () {
    if (_mutationSwitching) {
      test(
        'skipped during self-hosted mutation run',
        () {},
        skip: 'heavy subprocess test',
      );
      return;
    }
    test(
      'batch timeout retries only suites without a completed result',
      () async {
        final tmp = Directory.systemTemp.createTempSync(
          'mutator_batch_budget_',
        );
        addTearDown(() => tmp.deleteSync(recursive: true));
        final runner = File(p.join(tmp.path, 'runner'));
        runner.writeAsStringSync(r'''#!/usr/bin/env python3
import json, os, sys, time
batch = any('.mutator_batch' in arg for arg in sys.argv)
path = 'test/.mutator_batch/batch_0_test.dart' if batch else 'test/math_test.dart'
key = 'first' if batch else os.environ['MUTATOR_ACTIVE']
with open(__file__ + '.log', 'a') as log:
    log.write(('batch' if batch else key) + '\n')
def emit(**frame):
    print(json.dumps(frame), flush=True)
emit(type='suite', suite={'id': 1, 'path': path})
emit(type='group', group={'suiteID': 1, 'testCount': 1})
name = '__mutator_batch:first suite_0 x' if batch else 'x'
emit(type='testStart', test={'id': 2, 'suiteID': 1, 'name': name})
emit(type='testDone', testID=2, result='failure' if batch else 'success')
if batch:
    emit(type='testStart', test={'id': 3, 'suiteID': 1, 'name': '(tearDownAll)'})
    emit(type='print', testID=3, message='__mutator_batch_teardown_complete__')
    emit(type='testDone', testID=3, result='success', hidden=True)
    emit(type='suite', suite={'id': 2, 'path': 'test/.mutator_batch/batch_1_test.dart'})
    emit(type='group', group={'suiteID': 2, 'testCount': 1})
    emit(type='testStart', test={'id': 4, 'suiteID': 2, 'name': '__mutator_batch:second suite_0 x'})
    emit(type='testDone', testID=4, result='success')
    emit(type='testStart', test={'id': 5, 'suiteID': 2, 'name': '(tearDownAll)'})
    time.sleep(30)
''');
        expect(Process.runSync('chmod', ['+x', runner.path]).exitCode, 0);
        final session = await DartTestSession.create(
          root: basicDir,
          dartExecutable: runner.path,
          sourceFiles: [],
          filterCompileErrors: false,
        );
        addTearDown(session.close);
        const ids = ['test/math_test.dart#x'];
        final result = await session.runFlutterBatch({
          'first': ids,
          'second': ids,
        }, const RunMutantOptions(timeoutMs: 2000));
        expect(result['first']!.killedBy, ids);
        expect(result['second']!.status, MutantStatus.survived);
        expect(File('${runner.path}.log').readAsLinesSync(), [
          'batch',
          'second',
        ]);
      },
      skip: Platform.isWindows,
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test('selected failures keep original suite identities across early exit and batch', () async {
      final root = Directory.systemTemp.createTempSync('mutator_suite_names_');
      addTearDown(() => root.deleteSync(recursive: true));
      File(p.join(basicDir, 'pubspec.yaml'))
          .copySync(p.join(root.path, 'pubspec.yaml'));
      Directory(p.join(root.path, 'lib')).createSync();
      Directory(p.join(root.path, 'test')).createSync();
      File(p.join(root.path, 'lib/sum.dart'))
          .writeAsStringSync('int sum(int a, int b) => a + b;');
      const a = 'test/a_test.dart';
      const b = r"test/b'$_test.dart";
      const imports =
          "import 'package:test/test.dart'; import '../lib/sum.dart';";
      File(p.join(root.path, a))
          .writeAsStringSync("$imports void main() { test('same', () {}); }");
      File(p.join(root.path, b)).writeAsStringSync(
        "$imports void main() { test('same', () => expect(sum(2, 3), 5)); test('killer', () => expect(sum(3, 4), 7)); }",
      );
      await _pubGet(root.path);
      final session = await DartTestSession.create(
        root: root.path,
        maxWorkers: 1,
      );
      addTearDown(session.close);
      final dry = await session.dryRun();
      expect(dry.failed, isEmpty, reason: dry.failures.toString());
      expect(dry.tests, hasLength(3));
      final key = session
          .mutants()
          .firstWhere((m) => m.original == '+' && m.replacement == '-')
          .key;
      const selection = ['$a#same', '$b#killer'];
      const options = RunMutantOptions(timeoutMs: 15000);
      final single = await session.runMutant(key, selection, options);
      expect(single.killedBy, ['$b#killer']);
      final batch = await session.runFlutterBatch({key: selection}, options);
      expect(batch[key]!.killedBy, ['$b#killer'], reason: batch[key]!.reason);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test(
      'basic_pkg: dryRun, killed, survived, noCoverage, notInfected, earlyExit, killMatrix, maxHeapMb, unmodified tree',
      timeout: const Timeout(Duration(seconds: 90)),
      () async {
        final before = _snapshotFiles(basicDir);
        final session = await DartTestSession.create(
          root: basicDir,
          maxWorkers: 2,
          maxHeapMb: 256,
        );
        try {
          expect(await session.testFiles(), hasLength(2));
          expect(session.configFiles(), isNotEmpty);

          final dry = await session.dryRun();
          expect(dry.failed, isEmpty);
          expect(dry.tests.length, 7);
          expect(dry.hits, isNotEmpty);
          expect(dry.infected, isNotNull);

          final allMutants = session.mutants();
          final addPlus = allMutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'add' &&
                m.mutator == 'ArithmeticOperator' &&
                m.original == '+',
          );
          final survivedMutant = allMutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'survivedArithmetic' &&
                m.mutator == 'ArithmeticOperator' &&
                m.original == '+',
          );
          final uncoveredMutant = allMutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'uncoveredHelper' &&
                m.mutator == 'ArithmeticOperator',
          );
          final weakCondTrueMutant = allMutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'weakNotInfected' &&
                m.mutator == 'ConditionalExpression' &&
                m.replacement == 'true',
          );
          expect(weakCondTrueMutant.weak, isTrue);

          // Verify planner classifies uncovered -> NoCoverage and weak -> NotInfected
          final planEntries = plan(
            PlanInput(
              mutants: <Mutant>[
                addPlus,
                survivedMutant,
                uncoveredMutant,
                weakCondTrueMutant,
              ],
              tests: dry.tests,
              coverage: dry.coverage,
              staticKeys: dry.staticKeys,
              infection: InfectionData(
                infected: dry.infected!,
                observed: dry.tests.map((TestInfo t) => t.id).toSet(),
              ),
              previous: null,
              toolVersion: '0.0.21',
              envHash: 'env',
            ),
          );
          expect(planEntries[0], isA<RunPlanEntry>());
          expect(planEntries[1], isA<RunPlanEntry>());
          expect(planEntries[2], isA<NoCoveragePlanEntry>());
          expect(planEntries[3], isA<NotInfectedPlanEntry>());

          // Early exit stops on first failing test
          final addTests = dry.coverage[addPlus.key]!;
          expect(addTests.length, greaterThanOrEqualTo(3));
          final mathAddTests = addTests
              .where((String id) => id.startsWith('test/math_test.dart#'))
              .toList();
          expect(mathAddTests.length, 2);
          final killedEarly = await session.runMutant(
            addPlus.key,
            mathAddTests,
            const RunMutantOptions(timeoutMs: 15000, earlyExit: true),
          );
          expect(killedEarly.status, MutantStatus.killed);
          expect(killedEarly.killedBy.length, 1);

          // --kill-matrix (earlyExit: false) runs all covering tests
          final killedMatrix = await session.runMutant(
            addPlus.key,
            addTests,
            const RunMutantOptions(timeoutMs: 15000, earlyExit: false),
          );
          expect(killedMatrix.status, MutantStatus.killed);
          expect(killedMatrix.killedBy.length, addTests.length);

          // Survived mutant
          final survivedRes = await session.runMutant(
            survivedMutant.key,
            dry.coverage[survivedMutant.key]!,
            const RunMutantOptions(timeoutMs: 15000),
          );
          expect(survivedRes.status, MutantStatus.survived);

          // Single-invocation batch execution path
          final batchRes = await session.runFlutterBatch(<String, List<String>>{
            addPlus.key: addTests,
            survivedMutant.key: dry.coverage[survivedMutant.key]!,
          }, const RunMutantOptions(timeoutMs: 15000));
          expect(
            batchRes[addPlus.key]?.status,
            MutantStatus.killed,
            reason: batchRes[addPlus.key]?.reason,
          );
          expect(batchRes[addPlus.key]!.killedBy, unorderedEquals(addTests));
          expect(batchRes[survivedMutant.key]?.status, MutantStatus.survived);
        } finally {
          await session.close();
        }
        expect(_snapshotFiles(basicDir), equals(before));
      },
    );

    test(
      'failing baseline is reported cleanly in DryRunResult.failed',
      timeout: const Timeout(Duration(seconds: 60)),
      () async {
        final tmp = await Directory.systemTemp.createTemp('mutator_fail_base_');
        addTearDown(() async {
          if (tmp.existsSync()) {
            await tmp.delete(recursive: true);
          }
        });
        await _copyDir(
          p.join(
            Directory.current.path,
            'test',
            'fixtures',
            'dart_projects',
            'basic_pkg',
          ),
          tmp.path,
        );
        final mathTest = File(p.join(tmp.path, 'test', 'math_test.dart'));
        mathTest.writeAsStringSync(
          mathTest.readAsStringSync().replaceFirst(
            'expect(add(2, 3), 5);',
            'expect(add(2, 3), 999);',
          ),
        );
        await _pubGet(tmp.path);

        final session = await DartTestSession.create(root: tmp.path);
        try {
          final dry = await session.dryRun();
          expect(dry.failed, contains('test/math_test.dart#add computes sum'));
          expect(dry.failures, isNotNull);
        } finally {
          await session.close();
        }
      },
    );

    test(
      'loop_pkg: infinite loop stopped by hitLimit and sleep stopped by wall-clock Timeout',
      timeout: const Timeout(Duration(seconds: 90)),
      () async {
        final before = _snapshotFiles(loopDir);
        final session = await DartTestSession.create(root: loopDir);
        try {
          final dry = await session.dryRun();
          expect(dry.failed, isEmpty);

          final mutants = session.mutants();
          final loopInc = mutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'countUp' &&
                m.mutator == 'UpdateOperator' &&
                m.original == '++',
          );
          final hitLimitRes = await session.runMutant(
            loopInc.key,
            dry.coverage[loopInc.key]!,
            const RunMutantOptions(timeoutMs: 15000, hitLimit: 50),
          );
          expect(hitLimitRes.status, MutantStatus.timeout);
          expect(hitLimitRes.timeoutCause, TimeoutCause.hitLimit);

          final slowCond = mutants.firstWhere(
            (Mutant m) =>
                m.ignored == null &&
                m.scope.id == 'slowOnZero' &&
                m.mutator == 'ConditionalExpression' &&
                m.replacement == 'false',
          );
          final wallClockRes = await session.runMutant(
            slowCond.key,
            dry.coverage[slowCond.key]!,
            const RunMutantOptions(timeoutMs: 500, stallMs: 500),
          );
          expect(wallClockRes.status, MutantStatus.timeout);
          expect(wallClockRes.timeoutCause, TimeoutCause.time);
        } finally {
          await session.close();
        }
        expect(_snapshotFiles(loopDir), equals(before));
      },
    );
  });
}
