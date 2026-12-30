import 'dart:async';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/shard_scheduler.dart';
import 'package:test/test.dart' hide TestLocation;

void main() {
  group('splitByFile', () {
    test(
      'keeps a cheap job intact and preserves file/test encounter order',
      () {
        expect(
          splitByFile(
            const <String>['a.dart#1', 'b.dart#1', 'a.dart#2'],
            const <String, num>{
              'a.dart#1': 100,
              'a.dart#2': 100,
              'b.dart#1': 100,
            },
            10_000,
          ),
          <List<String>>[
            <String>['a.dart#1', 'b.dart#1', 'a.dart#2'],
          ],
        );
        expect(
          splitByFile(
            const <String>[
              'a.dart#1',
              'b.dart#1',
              'a.dart#2',
              'c.dart#1',
              'd.dart#1',
            ],
            const <String, num>{
              'a.dart#1': 6000,
              'b.dart#1': 3000,
              'c.dart#1': 3000,
              'a.dart#2': 1000,
              'd.dart#1': 20_000,
            },
            10_000,
          ),
          <List<String>>[
            <String>['a.dart#1', 'a.dart#2', 'b.dart#1'],
            <String>['c.dart#1'],
            <String>['d.dart#1'],
          ],
        );
      },
    );

    property('shards partition the original test list by complete files', () {
      forAll(list(string(minLength: 1, maxLength: 8), maxLength: 24), (ids) {
        final tests = <String>[
          for (var index = 0; index < ids.length; index++)
            'file${ids[index].codeUnits.first % 4}.dart#$index',
        ];
        final shards = splitByFile(tests, <String, num>{
          for (final test in tests) test: 10,
        }, 11);
        final flattened = shards.expand((shard) => shard).toList();
        expect(flattened.toSet(), tests.toSet());
        final filesInOrder = <String>[
          for (final test in tests)
            if (testFileOf(test) != '' &&
                !tests
                    .take(tests.indexOf(test))
                    .map(testFileOf)
                    .contains(testFileOf(test)))
              testFileOf(test),
        ];
        expect(flattened.map(testFileOf).toSet().toList(), filesInOrder);
        for (final file in filesInOrder) {
          expect(
            flattened.where((test) => testFileOf(test) == file).toList(),
            tests.where((test) => testFileOf(test) == file).toList(),
          );
        }
        for (final shard in shards) {
          if (shard.isNotEmpty) {
            final files = shard.map(testFileOf).toSet();
            expect(files, hasLength(1));
          }
        }
      }, maxExamples: 100);
    });
  });

  group('runSharded', () {
    property(
      'work stealing settles each job once and partitions cutoff work',
      () {
        forAll(
          combine4(
            list(integer(min: 0, max: 12), maxLength: 24),
            integer(min: 1, max: 8),
            integer(min: 0, max: 1),
            integer(min: 0, max: 24),
          ),
          (args) async {
            final (codes, workers, matrixFlag, deadlineSeed) = args;
            final values = codes.isEmpty ? <int>[0] : codes;
            final count = 1 + values.first % 5;
            final jobs = <_Job>[
              for (var index = 0; index < count; index++)
                _Job('job-$index', <List<String>>[
                  for (
                    var shard = 0;
                    shard < 1 + values[(index + 1) % values.length] % 3;
                    shard++
                  )
                    <String>['test/$index.dart#$shard'],
                ]),
            ];
            final allIds = jobs.map((job) => job.id).toSet();
            final completedCosts = <String, double>{};
            final settledCosts = <String, double>{};
            final settledDurations = <String, double>{};
            final settledStatuses = <String, MutantStatus>{};
            final settledCounts = <String, int>{};
            final shardCalls = <String, int>{};
            final allShards = matrixFlag == 1;
            final totalShards = jobs.fold<int>(
              0,
              (sum, job) => sum + job.shards.length,
            );
            final stopAfter = deadlineSeed % (totalShards + 1);
            final outcomes = const <MutantStatus>[
              MutantStatus.survived,
              MutantStatus.killed,
              MutantStatus.runtimeError,
              MutantStatus.timeout,
            ];
            final left = await runSharded(
              workers: workers,
              jobs: jobs,
              allShards: allShards,
              shouldStop: () =>
                  shardCalls.values.fold<int>(0, (a, b) => a + b) >= stopAfter,
              run: (worker, job, shard) async {
                await Future<void>.delayed(Duration.zero);
                final jobIndex = int.parse(job.id.substring(4));
                final shardIndex = job.shards.indexOf(shard);
                final code = values[(jobIndex + shardIndex) % values.length];
                final duration = (code % 5 + 1).toDouble();
                completedCosts.update(
                  job.id,
                  (value) => value + duration,
                  ifAbsent: () => duration,
                );
                shardCalls.update(
                  job.id,
                  (value) => value + 1,
                  ifAbsent: () => 1,
                );
                final status = outcomes[code % outcomes.length];
                return MutantRunResult(
                  status: status,
                  killedBy: status == MutantStatus.killed
                      ? <String>[shard.single]
                      : const <String>[],
                  durationMs: duration,
                );
              },
              onDone: (job, outcome) {
                settledCounts.update(
                  job.id,
                  (value) => value + 1,
                  ifAbsent: () => 1,
                );
                settledCosts[job.id] = completedCosts[job.id] ?? 0;
                settledDurations[job.id] = outcome.durationMs;
                settledStatuses[job.id] = outcome.status;
              },
            );
            final leftIds = left.map((job) => job.id).toSet();
            final doneIds = settledCosts.keys.toSet();
            expect(doneIds.intersection(leftIds), isEmpty);
            expect(doneIds.union(leftIds), allIds);
            for (final count in settledCounts.values) {
              expect(count, 1);
            }
            for (final id in doneIds) {
              final fullRun = allShards
                  ? settledStatuses[id] != MutantStatus.timeout
                  : settledStatuses[id] == MutantStatus.survived;
              if (fullRun) {
                expect(settledDurations[id], settledCosts[id]);
              }
            }
          },
          maxExamples: 40,
        );
      },
    );

    test(
      'starts first shards of distinct jobs and sums completed durations',
      () async {
        final started = <String>[];
        final completed = <String, MutantRunResult>{};
        final jobs = <_Job>[
          _Job('one', const <List<String>>[
            <String>['a'],
            <String>['b'],
            <String>['c'],
          ]),
          _Job('two', const <List<String>>[
            <String>['x'],
          ]),
        ];
        await runSharded(
          workers: 2,
          jobs: jobs,
          run: (worker, job, shard) async {
            started.add('${job.id}:${shard.single}');
            await Future<void>.delayed(const Duration(milliseconds: 1));
            return _outcome(MutantStatus.survived, 1);
          },
          onDone: (job, outcome) => completed[job.id] = outcome,
        );
        expect(started.take(2).toSet(), <String>{'one:a', 'two:x'});
        expect(completed['one']?.durationMs, 3);
      },
    );

    test(
      'a kill stops later shards but includes earlier completed durations',
      () async {
        final ran = <String>[];
        MutantRunResult? done;
        await runSharded(
          workers: 1,
          jobs: <_Job>[
            _Job('job', const <List<String>>[
              <String>['survive'],
              <String>['kill'],
              <String>['unused'],
            ]),
          ],
          run: (worker, job, shard) async {
            ran.add(shard.single);
            return shard.single == 'kill'
                ? _outcome(
                    MutantStatus.killed,
                    3,
                    killedBy: const <String>['kill'],
                  )
                : _outcome(MutantStatus.survived, 2);
          },
          onDone: (job, outcome) => done = outcome,
        );
        expect(ran, <String>['survive', 'kill']);
        expect(done?.durationMs, 5);
      },
    );

    test(
      'a decisive shard settles once and ignores another in-flight result',
      () async {
        final settled = <String>[];
        final left = await runSharded(
          workers: 2,
          jobs: <_Job>[
            _Job('job', const <List<String>>[
              <String>['slow'],
              <String>['kill'],
              <String>['unused'],
            ]),
          ],
          run: (worker, job, shard) async {
            if (shard.single == 'slow') {
              await Future<void>.delayed(const Duration(milliseconds: 5));
              return _outcome(MutantStatus.survived, 9);
            }
            return _outcome(
              MutantStatus.killed,
              1,
              killedBy: <String>[shard.single],
            );
          },
          onDone: (job, outcome) =>
              settled.add('${job.id}:${outcome.status.name}'),
        );
        expect(settled, <String>['job:killed']);
        expect(left, isEmpty);
      },
    );

    test(
      'precheck gates every shard and kill matrix combines non-timeout shards',
      () async {
        final ran = <String>[];
        final settled = <MutantRunResult>[];
        final left = await runSharded(
          workers: 2,
          allShards: true,
          jobs: <_Job>[
            _Job('skip', const <List<String>>[
              <String>['never-a'],
              <String>['never-b'],
            ]),
            _Job('matrix', const <List<String>>[
              <String>['a'],
              <String>['b'],
              <String>['c'],
            ]),
          ],
          precheck: (job) async => job.id == 'skip',
          run: (worker, job, shard) async {
            ran.add(shard.single);
            return shard.single == 'b'
                ? _outcome(MutantStatus.survived, 2)
                : _outcome(
                    MutantStatus.killed,
                    2,
                    killedBy: <String>[shard.single],
                  );
          },
          onDone: (job, outcome) => settled.add(outcome),
        );
        expect(left, isEmpty);
        expect(ran.toSet(), <String>{'a', 'b', 'c'});
        expect(settled.single.killedBy, <String>['a', 'c']);
        expect(settled.single.durationMs, 6);
      },
    );

    test(
      'kill matrix prioritizes Killed and merges attributed shard failures',
      () async {
        MutantRunResult? done;
        await runSharded(
          workers: 1,
          allShards: true,
          jobs: <_Job>[
            _Job('job', const <List<String>>[
              <String>['load'],
              <String>['kill'],
              <String>['survive'],
            ]),
          ],
          run: (worker, job, shard) async => switch (shard.single) {
            'load' => MutantRunResult(
              status: MutantStatus.runtimeError,
              killedBy: const <String>['load-error.dart'],
              reason: 'load failed',
              durationMs: 1,
            ),
            'kill' => MutantRunResult(
              status: MutantStatus.killed,
              killedBy: const <String>['test/a.dart#case', 'test-file.dart'],
              attribution: KillAttribution(
                tests: const <String>['test/a.dart#case'],
                files: const <String>['test-file.dart'],
                loadErrors: const <String>['test-file.dart'],
              ),
              durationMs: 2,
            ),
            _ => _outcome(MutantStatus.survived, 3),
          },
          onDone: (job, outcome) => done = outcome,
        );
        expect(done?.status, MutantStatus.killed);
        expect(done?.killedBy, <String>[
          'load-error.dart',
          'test/a.dart#case',
          'test-file.dart',
        ]);
        expect(done?.attribution?.tests, <String>['test/a.dart#case']);
        expect(done?.attribution?.files, <String>['test-file.dart']);
        expect(done?.attribution?.loadErrors, <String>[
          'load-error.dart',
          'test-file.dart',
        ]);
        expect(done?.reason, isNull);
      },
    );

    test(
      'all killed matrix shards retain a plain kill without attribution',
      () async {
        MutantRunResult? done;
        await runSharded(
          workers: 2,
          allShards: true,
          jobs: <_Job>[
            _Job('job', const <List<String>>[
              <String>['a'],
              <String>['b'],
            ]),
          ],
          run: (worker, job, shard) async => _outcome(
            MutantStatus.killed,
            1,
            killedBy: <String>[shard.single],
          ),
          onDone: (job, outcome) => done = outcome,
        );
        expect(done?.status, MutantStatus.killed);
        expect(done?.attribution, isNull);
        expect(done?.killedBy, <String>['a', 'b']);
      },
    );

    test(
      'all attributed kills combine their test and file lists in shard order',
      () async {
        MutantRunResult? done;
        await runSharded(
          workers: 1,
          allShards: true,
          jobs: <_Job>[
            _Job('job', const <List<String>>[
              <String>['a'],
              <String>['b'],
            ]),
          ],
          run: (worker, job, shard) async => MutantRunResult(
            status: MutantStatus.killed,
            killedBy: <String>[shard.single],
            attribution: KillAttribution(
              tests: <String>['test/${shard.single}#case'],
              files: <String>['file-${shard.single}.dart'],
              loadErrors: const <String>[],
            ),
            durationMs: 1,
          ),
          onDone: (job, outcome) => done = outcome,
        );
        expect(done?.attribution?.tests, <String>[
          'test/a#case',
          'test/b#case',
        ]);
        expect(done?.attribution?.files, <String>[
          'file-a.dart',
          'file-b.dart',
        ]);
      },
    );

    test('kill matrix combines runtime errors and keeps the first reason in shard order', () async {
      MutantRunResult? done;
      await runSharded(
        workers: 1,
        allShards: true,
        jobs: <_Job>[
          _Job('job', const <List<String>>[
            <String>['first'],
            <String>['second'],
          ]),
        ],
        run: (worker, job, shard) async => MutantRunResult(
          status: MutantStatus.runtimeError,
          killedBy: <String>[shard.single],
          reason: shard.single == 'first' ? 'first error' : 'second error',
          durationMs: 1,
        ),
        onDone: (job, outcome) => done = outcome,
      );
      expect(done?.status, MutantStatus.runtimeError);
      expect(done?.reason, 'first error');
      expect(done?.killedBy, <String>['first', 'second']);
      expect(done?.attribution, isNull);
    });

    test(
      'kill matrix stops on timeout and deadline leaves started jobs unsettled',
      () async {
        final matrixRan = <String>[];
        final matrixDone = <MutantRunResult>[];
        await runSharded(
          workers: 1,
          allShards: true,
          jobs: <_Job>[
            _Job('matrix', const <List<String>>[
              <String>['a'],
              <String>['timeout'],
              <String>['c'],
            ]),
          ],
          run: (worker, job, shard) async {
            matrixRan.add(shard.single);
            return _outcome(
              shard.single == 'timeout'
                  ? MutantStatus.timeout
                  : MutantStatus.killed,
              1,
            );
          },
          onDone: (job, outcome) => matrixDone.add(outcome),
        );
        expect(matrixRan, <String>['a', 'timeout']);
        expect(matrixDone.single.status, MutantStatus.timeout);

        var started = 0;
        final left = await runSharded(
          workers: 1,
          jobs: <_Job>[
            _Job('one', const <List<String>>[
              <String>['a'],
              <String>['b'],
            ]),
            _Job('two', const <List<String>>[
              <String>['c'],
            ]),
          ],
          run: (worker, job, shard) async {
            started++;
            return _outcome(MutantStatus.survived, 1);
          },
          onDone: (job, outcome) {},
          shouldStop: () => started >= 1,
        );
        expect(left.map((job) => job.id), <String>['one', 'two']);
      },
    );

    test('later worker errors are handled while worker zero drains', () async {
      final drain = Completer<void>();
      final failing = Completer<void>();
      final result = expectLater(
        runSharded(
          workers: 2,
          jobs: const [
            _Job('slow', [
              ['a'],
            ]),
            _Job('fail', [
              ['b'],
            ]),
          ],
          run: (worker, job, _) async {
            if (worker == 1) {
              failing.complete();
              throw StateError('later worker');
            }
            await drain.future;
            return _outcome(MutantStatus.survived, 1);
          },
          onDone: (_, _) {},
        ),
        throwsStateError,
      );
      await failing.future;
      await Future<void>.delayed(Duration.zero);
      drain.complete();
      await result;
    });

    test('a pending precheck cannot launch a runner after failure', () async {
      final checking = Completer<void>();
      final release = Completer<bool>();
      final started = <String>[];
      final result = expectLater(
        runSharded(
          workers: 2,
          jobs: const [
            _Job('fail', [
              ['a'],
            ]),
            _Job('waiting', [
              ['b'],
            ]),
          ],
          precheck: (job) async {
            if (job.id == 'fail') return false;
            checking.complete();
            return release.future;
          },
          run: (_, job, _) async {
            started.add(job.id);
            throw StateError('failed');
          },
          onDone: (_, _) {},
        ),
        throwsStateError,
      );
      await checking.future;
      await Future<void>.delayed(Duration.zero);
      release.complete(false);
      await result;
      expect(started, ['fail']);
    });

    test('runner errors stop new claims after in-flight work drains', () async {
      final started = <String>[];
      final completed = <String>[];
      await expectLater(
        runSharded(
          workers: 2,
          jobs: <_Job>[
            _Job('fail', const <List<String>>[
              <String>['a'],
            ]),
            _Job('drain', const <List<String>>[
              <String>['b'],
            ]),
            _Job('untouched', const <List<String>>[
              <String>['c'],
            ]),
          ],
          run: (worker, job, shard) async {
            started.add(job.id);
            if (job.id == 'fail') {
              throw StateError('runner failed');
            }
            await Future<void>.delayed(const Duration(milliseconds: 2));
            return _outcome(MutantStatus.survived, 1);
          },
          onDone: (job, outcome) => completed.add(job.id),
        ),
        throwsStateError,
      );
      expect(started, <String>['fail', 'drain']);
      expect(completed, <String>['drain']);
    });
  });
}

final class _Job implements ShardedJob {
  const _Job(this.id, this.shards);

  final String id;
  @override
  final List<List<String>> shards;
}

MutantRunResult _outcome(
  MutantStatus status,
  double duration, {
  List<String> killedBy = const <String>[],
}) => MutantRunResult(status: status, killedBy: killedBy, durationMs: duration);
