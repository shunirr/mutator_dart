import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/checkpoint.dart';
import 'package:mutator_dart/src/exec/tally.dart';
import 'package:test/test.dart' hide TestLocation;

void main() {
  property(
    'checkpoint crash and resume preserves the uninterrupted result list',
    () {
      forAll(
        combine2(
          list(integer(min: 0, max: 3), maxLength: 8),
          integer(min: 0, max: 8),
        ),
        (input) {
          final (codes, prefixSeed) = input;
          final planA = _classifiedMany(codes.length);
          final planB = _classifiedMany(codes.length);
          final outcomes = <MutantRunResult>[
            for (var index = 0; index < codes.length; index++)
              _runOutcome(codes[index], index),
          ];
          final prefix = prefixSeed % (codes.length + 1);
          for (var index = 0; index < planA.jobs.length; index++) {
            _settle(planA.tally, planA.jobs[index], outcomes[index]);
          }
          final checkpoint = SqliteCheckpoint(':memory:', 'input-set');
          for (var index = 0; index < prefix; index++) {
            checkpoint.save(planB.jobs[index], outcomes[index]);
          }
          final remaining = checkpoint.restore(
            planB.jobs,
            planB.tally,
            killMatrix: false,
          );
          for (final job in remaining) {
            _settle(planB.tally, job, outcomes[job.index]);
          }
          expect(
            planB.tally.results.map((result) => result.toJson()).toList(),
            planA.tally.results.map((result) => result.toJson()).toList(),
          );
          checkpoint.close();
        },
        maxExamples: 40,
      );
    },
  );

  group('SqliteCheckpoint', () {
    test('stores each verdict and restores it after a process restart', () {
      final directory = Directory.systemTemp.createTempSync(
        'mutator-checkpoint-',
      );
      final path = '${directory.path}/resume.sqlite';
      try {
        final first = _classified();
        final checkpoint = SqliteCheckpoint(path, 'input-a');
        checkpoint.save(
          first.jobs.single,
          MutantRunResult(
            status: MutantStatus.killed,
            killedBy: const <String>['test/a.dart#case'],
            durationMs: 42,
          ),
        );
        checkpoint.close();

        final resumed = _classified();
        final restore = SqliteCheckpoint(path, 'input-a');
        expect(
          restore.restore(resumed.jobs, resumed.tally, killMatrix: false),
          isEmpty,
        );
        expect(resumed.tally.results.single.status, MutantStatus.killed);
        expect(resumed.tally.results.single.durationMs, 42);
        restore.finish();
        restore.close();

        final afterPublish = _classified();
        final clean = SqliteCheckpoint(path, 'input-a');
        expect(
          clean.restore(
            afterPublish.jobs,
            afterPublish.tally,
            killMatrix: false,
          ),
          hasLength(1),
        );
        clean.close();
      } finally {
        directory.deleteSync(recursive: true);
      }
    });

    test('uses an input namespace and retains attributed matrix verdicts', () {
      final first = _classified();
      final checkpoint = SqliteCheckpoint(':memory:', 'input-a');
      checkpoint.save(
        first.jobs.single,
        MutantRunResult(
          status: MutantStatus.killed,
          killedBy: const <String>['test/a.dart#case', 'test/b.dart'],
          attribution: KillAttribution(
            tests: const <String>['test/a.dart#case'],
            files: const <String>[],
            loadErrors: const <String>['test/b.dart'],
          ),
          durationMs: 20,
        ),
      );
      final matrix = _classified();
      expect(
        checkpoint.restore(matrix.jobs, matrix.tally, killMatrix: true),
        hasLength(1),
      );
      expect(matrix.tally.results, isEmpty);
      final normal = _classified();
      expect(
        checkpoint.restore(normal.jobs, normal.tally, killMatrix: false),
        isEmpty,
      );
      expect(normal.tally.results.single.attribution?.loadErrors, <String>[
        'test/b.dart',
      ]);
      checkpoint.close();
    });
  });

  group('JsonlCheckpoint', () {
    test('interleaved saves and finishes preserve other namespaces', () {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/resume';
      final job = _classified().jobs.single;
      final a = JsonlCheckpoint(path, 'a');
      final b = JsonlCheckpoint(path, 'b');
      bool saved(String namespace) {
        final plan = _classified();
        final store = JsonlCheckpoint(path, namespace);
        try {
          return store
              .restore(plan.jobs, plan.tally, killMatrix: false)
              .isEmpty;
        } finally {
          store.close();
        }
      }

      a.save(job, _runOutcome(0, 0));
      b.save(job, _runOutcome(1, 0));
      expect(saved('a'), isTrue);
      a.finish();
      expect(saved('b'), isTrue);
      b.save(job, _runOutcome(1, 0));
      expect(saved('a'), isFalse);
      b.finish();
      expect(saved('b'), isFalse);
      a.close();
      b.close();
    });

    test('a changed external stamp invalidates saved resume verdicts', () {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/resume';
      String inputs(String stamp) =>
          checkpointInputs(['same'], externalStamp: stamp);
      final first = JsonlCheckpoint(path, inputs('old'));
      first.save(_classified().jobs.single, _runOutcome(0, 0));
      first.close();
      for (final stamp in ['old', 'new']) {
        final plan = _classified();
        final store = JsonlCheckpoint(path, inputs(stamp));
        expect(
          store.restore(plan.jobs, plan.tally, killMatrix: false),
          hasLength(stamp == 'new' ? 1 : 0),
        );
        store.close();
      }
    });

    test('reruns only the job with a malformed outcome', () {
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/resume');
      final plan = _classifiedMany(2);
      final store = JsonlCheckpoint(file.path, 'a');
      for (final job in plan.jobs) {
        store.save(job, _runOutcome(0, job.index));
      }
      store.close();
      final lines = file.readAsLinesSync();
      final record = jsonDecode(lines.first) as Map<String, Object?>;
      for (final malformed in [
        null,
        <Object?>[],
        <String, Object?>{},
        {'status': 'invalid'},
      ]) {
        record['outcome'] = malformed;
        file.writeAsStringSync([jsonEncode(record), lines.last].join('\n'));
        final restarted = JsonlCheckpoint(file.path, 'a');
        final resumed = _classifiedMany(2);
        expect(
          restarted.restore(resumed.jobs, resumed.tally, killMatrix: false),
          [resumed.jobs.first],
        );
        restarted.close();
      }
    });
    test(
      'atomically persists resumable records and promotes only after finish',
      () {
        final directory = Directory.systemTemp.createTempSync('mutator-jsonl-');
        final path = '${directory.path}/resume.jsonl';
        try {
          final first = _classified();
          final checkpoint = JsonlCheckpoint(path, 'input-a');
          checkpoint.save(
            first.jobs.single,
            MutantRunResult(
              status: MutantStatus.survived,
              killedBy: const <String>[],
              durationMs: 5,
            ),
          );
          checkpoint.close();

          final resumed = _classified();
          final restart = JsonlCheckpoint(path, 'input-a');
          expect(
            restart.restore(resumed.jobs, resumed.tally, killMatrix: false),
            isEmpty,
          );
          expect(resumed.tally.results.single.status, MutantStatus.survived);
          restart.finish();
          restart.close();
          expect(
            Directory(directory.path)
                .listSync()
                .where((e) => e.path.endsWith('.tmp')),
            isEmpty,
          );
        } finally {
          directory.deleteSync(recursive: true);
        }
      },
    );

    test(
      'ignores a truncated final JSONL record while keeping completed records',
      () {
        final directory = Directory.systemTemp.createTempSync(
          'mutator-jsonl-tail-',
        );
        final path = '${directory.path}/resume.jsonl';
        try {
          File(path).writeAsStringSync(
            '{"inputs":"other","job":"x","outcome":{}}\n{"broken"',
          );
          final checkpoint = JsonlCheckpoint(path, 'input-a');
          expect(
            checkpoint.restore(
              _classified().jobs,
              _classified().tally,
              killMatrix: false,
            ),
            hasLength(1),
          );
          checkpoint.close();
        } finally {
          directory.deleteSync(recursive: true);
        }
      },
    );
  });
  group('OpenedCheckpoint', () {
    test('restores a JSONL verdict left by an earlier SQLite fallback', () {
      final directory = Directory.systemTemp.createTempSync('mutator-opened-');
      final sqlitePath = '${directory.path}/resume.sqlite';
      final jsonlPath = '${directory.path}/resume.jsonl';
      try {
        final first = _classified();
        final fallback = JsonlCheckpoint(jsonlPath, 'input-a');
        fallback.save(
          first.jobs.single,
          MutantRunResult(
            status: MutantStatus.killed,
            killedBy: const <String>['test/a.dart#case'],
            durationMs: 12,
          ),
        );
        fallback.close();

        final resumed = _classified();
        final opened = openCheckpoint(sqlitePath, jsonlPath, 'input-a');
        expect(opened.primary, isA<SqliteCheckpoint>());
        expect(opened.secondary, isA<JsonlCheckpoint>());
        expect(
          opened.restore(resumed.jobs, resumed.tally, killMatrix: false),
          isEmpty,
        );
        expect(resumed.tally.results.single.status, MutantStatus.killed);
        opened.finish();
        opened.close();

        final afterPublish = _classified();
        final clean = openCheckpoint(sqlitePath, jsonlPath, 'input-a');
        expect(
          clean.restore(
            afterPublish.jobs,
            afterPublish.tally,
            killMatrix: false,
          ),
          hasLength(1),
        );
        clean.close();
      } finally {
        directory.deleteSync(recursive: true);
      }
    });

    test('restores a SQLite verdict when SQLite is unavailable this run', () {
      final directory = Directory.systemTemp.createTempSync('mutator-opened-');
      final sqlitePath = '${directory.path}/resume.sqlite';
      final jsonlPath = '${directory.path}/resume.jsonl';
      try {
        final first = _classified();
        final saved = SqliteCheckpoint(sqlitePath, 'input-a');
        saved.save(
          first.jobs.single,
          MutantRunResult(
            status: MutantStatus.survived,
            killedBy: const <String>[],
            durationMs: 7,
          ),
        );
        saved.close();

        final resumed = _classified();
        final opened = OpenedCheckpoint(
          JsonlCheckpoint(jsonlPath, 'input-a'),
          SqliteCheckpoint(sqlitePath, 'input-a'),
        );
        expect(
          opened.restore(resumed.jobs, resumed.tally, killMatrix: false),
          isEmpty,
        );
        expect(resumed.tally.results.single.status, MutantStatus.survived);
        opened.finish();
        opened.close();

        final afterPublish = _classified();
        final clean = SqliteCheckpoint(sqlitePath, 'input-a');
        expect(
          clean.restore(
            afterPublish.jobs,
            afterPublish.tally,
            killMatrix: false,
          ),
          hasLength(1),
        );
        clean.close();
      } finally {
        directory.deleteSync(recursive: true);
      }
    });

    test('falls back to JSONL when SQLite cannot be opened', () {
      final directory = Directory.systemTemp.createTempSync('mutator-opened-');
      final sqlitePath = '${directory.path}/resume.sqlite';
      final jsonlPath = '${directory.path}/resume.jsonl';
      try {
        Directory(sqlitePath).createSync();
        final first = _classified();
        final fallback = JsonlCheckpoint(jsonlPath, 'input-a');
        fallback.save(
          first.jobs.single,
          MutantRunResult(
            status: MutantStatus.killed,
            killedBy: const <String>['test/a.dart#case'],
            durationMs: 3,
          ),
        );
        fallback.close();

        final resumed = _classified();
        final opened = openCheckpoint(sqlitePath, jsonlPath, 'input-a');
        expect(opened.primary, isA<JsonlCheckpoint>());
        expect(
          opened.restore(resumed.jobs, resumed.tally, killMatrix: false),
          isEmpty,
        );
        expect(resumed.tally.results.single.status, MutantStatus.killed);
        opened.close();
      } finally {
        directory.deleteSync(recursive: true);
      }
    });
  });
}

ClassifiedPlan _classified() => _classifiedMany(1);

ClassifiedPlan _classifiedMany(int count) {
  final entries = <PlanEntry>[
    for (var index = 0; index < count; index++)
      RunPlanEntry(
        mutant: _mutant(index == 0 ? 'mutant-a' : 'mutant-$index'),
        tests: <String>['test/$index.dart#case'],
        isStatic: false,
        timeoutMs: 1000,
      ),
  ];
  return classifyPlan(entries, <String, List<String>>{
    for (var index = 0; index < count; index++)
      (index == 0 ? 'mutant-a' : 'mutant-$index'): <String>[
        'test/$index.dart#case',
      ],
  });
}

MutantRunResult _runOutcome(int code, int index) {
  final status = <MutantStatus>[
    MutantStatus.survived,
    MutantStatus.killed,
    MutantStatus.timeout,
    MutantStatus.runtimeError,
  ][code];
  return MutantRunResult(
    status: status,
    killedBy: status == MutantStatus.killed
        ? <String>['test/$index.dart#case']
        : const <String>[],
    durationMs: index + 0.5,
    timeoutCause: status == MutantStatus.timeout ? TimeoutCause.time : null,
  );
}

void _settle(Tally tally, Job job, MutantRunResult outcome) {
  final entry = TallyEntry(
    mutant: job.entry.mutant,
    status: outcome.status,
    source: 'run',
    killedBy: outcome.killedBy,
    coveredBy: job.entry.tests,
    attribution: outcome.attribution,
    reason: outcome.reason,
  );
  tally.settle(
    job.index,
    entry,
    resultOf(entry, durationMs: outcome.durationMs),
  );
}

Mutant _mutant(String key) => Mutant(
  key: key,
  file: '/project/lib/a.dart',
  mutator: 'ArithmeticOperator',
  range: const Range(start: 4, end: 5),
  location: const Location(
    start: Position(line: 1, column: 4),
    end: Position(line: 1, column: 5),
  ),
  original: '+',
  replacement: '-',
  scope: Scope(
    id: 'add',
    hash: 'scope-hash',
    range: const Range(start: 0, end: 10),
    location: const Location(
      start: Position(line: 1, column: 0),
      end: Position(line: 1, column: 10),
    ),
  ),
);
