import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/tally.dart';
import 'package:test/test.dart' hide TestLocation;

void main() {
  test(
    'reports stay in plan order while snapshot results append in settle order',
    () {
      final tally = Tally();
      final first = _mutant('first');
      final second = _mutant('second');
      tally.hold(
        0,
        TallyEntry(
          mutant: first,
          status: MutantStatus.pending,
          source: 'run',
          killedBy: const <String>[],
          coveredBy: const <String>['test/a.dart#1'],
        ),
      );
      tally.settle(
        1,
        TallyEntry(
          mutant: second,
          status: MutantStatus.noCoverage,
          source: 'static',
          killedBy: const <String>[],
          coveredBy: const <String>[],
        ),
      );
      tally.settle(
        0,
        TallyEntry(
          mutant: first,
          status: MutantStatus.killed,
          source: 'run',
          killedBy: const <String>['test/a.dart#1'],
          coveredBy: const <String>['test/a.dart#1'],
          matrix: true,
        ),
      );
      expect(tally.report.map((entry) => entry!.mutant.key), <String>[
        'first',
        'second',
      ]);
      expect(tally.results.map((result) => result.key), <String>[
        'second',
        'first',
      ]);
      expect(tally.results.last.matrix, isTrue);
      expect(tally.results.first.matrix, isFalse);
    },
  );

  test(
    'classifyPlan holds jobs and typecheck-sensitive no-coverage entries',
    () {
      final first = _mutant('run');
      final second = _mutant('empty');
      final classified = classifyPlan(
        <PlanEntry>[
          RunPlanEntry(
            mutant: first,
            tests: const <String>['test/a.dart#1'],
            isStatic: false,
            timeoutMs: 1000,
          ),
          NoCoveragePlanEntry(mutant: second),
        ],
        const <String, List<String>>{
          'run': <String>['test/a.dart#1'],
        },
      );
      expect(classified.jobs.single.entry.mutant.key, 'run');
      expect(classified.noCoverage, <int>[1]);
      expect(classified.tally.report[0]?.status, MutantStatus.pending);
    },
  );

  test(
    'typecheck applies compile errors and leaves unchecked work pending',
    () {
      final failed = _mutant('failed');
      final unchecked = _mutant('unchecked');
      final classified = classifyPlan(
        <PlanEntry>[
          RunPlanEntry(
            mutant: failed,
            tests: const <String>['test/a.dart#1'],
            isStatic: false,
            timeoutMs: 1000,
          ),
          NotInfectedPlanEntry(mutant: unchecked),
        ],
        const <String, List<String>>{
          'failed': <String>['test/a.dart#1'],
          'unchecked': <String>['test/a.dart#2'],
        },
      );
      applyTypecheck(
        classified.tally,
        classified.jobs,
        classified.notInfected,
        TypecheckVerdicts(
          errors: const <String, String>{'failed': 'bad type\nnext line'},
          unchecked: const <String>{'unchecked'},
        ),
      );
      expect(classified.jobs, isEmpty);
      expect(classified.tally.report[0]?.status, MutantStatus.compileError);
      expect(classified.tally.results.last.reason, 'type error: bad type');
      expect(classified.tally.report[1]?.status, MutantStatus.pending);
      expect(classified.tally.notRun.budget, 1);
    },
  );

  test(
    'ignored mutants discard coverage and matrix kills keep their marker',
    () {
      final ignored = classifyPlan(
        <PlanEntry>[
          IgnoredPlanEntry(mutant: _mutant('ignored'), reason: 'static'),
        ],
        const <String, List<String>>{
          'ignored': <String>['test/a.dart#1'],
        },
      );
      expect(ignored.tally.results.single.coveredBy, isEmpty);
      expect(ignored.tally.results.single.status, MutantStatus.ignored);

      final matrix = _mutant('matrix');
      final reused = classifyPlan(
        <PlanEntry>[
          ReusePlanEntry(
            mutant: matrix,
            result: MutantResult(
              key: matrix.key,
              file: matrix.file,
              scopeId: matrix.scope.id,
              scopeHash: matrix.scope.hash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/a.dart#1'],
              coveredBy: const <String>['test/a.dart#1'],
              matrix: true,
            ),
          ),
        ],
        const <String, List<String>>{
          'matrix': <String>['test/a.dart#1'],
        },
      );
      expect(reused.tally.results.single.matrix, isTrue);
    },
  );

  test(
    'skipped mutants stay Pending and retain coverage for later selection',
    () {
      final tally = Tally();
      tally.skip(0, _mutant('skipped'), const <String>['test/a.dart#1']);
      expect(tally.report.single?.status, MutantStatus.pending);
      expect(tally.results.single.coveredBy, <String>['test/a.dart#1']);
    },
  );

  test('reused NoCoverage waits for typecheck only while in scope', () {
    final mutant = _mutant('empty');
    final result = MutantResult(
      key: mutant.key,
      file: mutant.file,
      scopeId: mutant.scope.id,
      scopeHash: mutant.scope.hash,
      status: MutantStatus.noCoverage,
      killedBy: const <String>[],
      coveredBy: const <String>[],
    );
    final entry = ReusePlanEntry(mutant: mutant, result: result);
    final inside = classifyPlan(<PlanEntry>[
      entry,
    ], const <String, List<String>>{});
    expect(inside.noCoverage, <int>[0]);
    final outside = classifyPlan(
      <PlanEntry>[entry],
      const <String, List<String>>{},
      inScope: const <String, String>{},
    );
    expect(outside.noCoverage, isEmpty);
    expect(outside.tally.results.single.status, MutantStatus.noCoverage);

    final direct = classifyPlan(
      <PlanEntry>[NoCoveragePlanEntry(mutant: _mutant('direct-empty'))],
      const <String, List<String>>{},
      inScope: const <String, String>{},
    );
    expect(direct.noCoverage, isEmpty);
    expect(direct.tally.results.single.status, MutantStatus.noCoverage);
  });

  test(
    'sampling and in-scope rechecks preserve their distinct skip policies',
    () {
      final run = RunPlanEntry(
        mutant: _mutant('run'),
        tests: const <String>['test/a.dart#1'],
        isStatic: false,
        timeoutMs: 1000,
      );
      final notInfected = NotInfectedPlanEntry(mutant: _mutant('weak'));
      final sampledOut = classifyPlan(
        <PlanEntry>[run, notInfected],
        const <String, List<String>>{},
        sampled: const <String>{'other'},
      );
      expect(sampledOut.tally.notRun.sampled, 2);
      expect(
        sampledOut.tally.report.every(
          (entry) => entry?.status == MutantStatus.pending,
        ),
        isTrue,
      );

      final recheck = classifyPlan(
        <PlanEntry>[run],
        const <String, List<String>>{},
        inScope: const <String, String>{'run': 'recheck'},
        sampled: const <String>{},
      );
      expect(recheck.jobs, hasLength(1));
      final outside = classifyPlan(
        <PlanEntry>[run],
        const <String, List<String>>{},
        inScope: const <String, String>{},
      );
      expect(outside.tally.notRun.sampled, 0);
      expect(outside.tally.report.single?.status, MutantStatus.pending);
    },
  );

  test(
    'typecheck-equivalent and no-coverage errors produce their final verdicts',
    () {
      final equivalent = _mutant('equivalent');
      final noCoverage = _mutant('no-coverage');
      final classified = classifyPlan(
        <PlanEntry>[
          NotInfectedPlanEntry(mutant: equivalent),
          NoCoveragePlanEntry(mutant: noCoverage),
        ],
        const <String, List<String>>{
          'equivalent': <String>['test/a.dart#1'],
        },
      );
      applyTypecheck(
        classified.tally,
        classified.jobs,
        classified.notInfected,
        TypecheckVerdicts(
          errors: const <String, String>{'no-coverage': 'missing return type'},
          equivalent: const <String, String>{
            'equivalent': 'equivalent: value is non-null',
          },
        ),
        noCoverage: classified.noCoverage,
      );
      expect(classified.tally.report[0]?.status, MutantStatus.ignored);
      final equivalentResult = classified.tally.results.singleWhere(
        (result) => result.key == 'equivalent',
      );
      expect(equivalentResult.reason, 'equivalent: value is non-null');
      expect(classified.tally.report[1]?.status, MutantStatus.compileError);
      final noCoverageResult = classified.tally.results.singleWhere(
        (result) => result.key == 'no-coverage',
      );
      expect(noCoverageResult.coveredBy, isEmpty);
    },
  );

  test('failuresOf marks only unattributed matrix kills', () {
    final killed = MutantRunResult(
      status: MutantStatus.killed,
      killedBy: const <String>['test/a.dart#1'],
      durationMs: 1,
    );
    final attributed = MutantRunResult(
      status: MutantStatus.killed,
      killedBy: const <String>['test/a.dart#1'],
      attribution: KillAttribution(
        tests: const <String>['test/a.dart#1'],
        files: const <String>[],
        loadErrors: const <String>[],
      ),
      durationMs: 1,
    );
    final survived = MutantRunResult(
      status: MutantStatus.survived,
      killedBy: const <String>[],
      durationMs: 1,
    );
    expect(failuresOf(killed).matrix, isFalse);
    expect(failuresOf(killed, killMatrix: true).matrix, isTrue);
    expect(failuresOf(attributed, killMatrix: true).matrix, isFalse);
    expect(failuresOf(survived, killMatrix: true).matrix, isFalse);
  });

  test(
    'TallyEntry copyWith retains optional fields unless asked to clear them',
    () {
      final entry = TallyEntry(
        mutant: _mutant('copy'),
        status: MutantStatus.killed,
        source: 'run',
        killedBy: const <String>['test/a.dart#1'],
        coveredBy: const <String>['test/a.dart#1'],
        attribution: KillAttribution(
          tests: const <String>['test/a.dart#1'],
          files: const <String>[],
          loadErrors: const <String>[],
        ),
        reason: 'original reason',
      );
      final retained = entry.copyWith(status: MutantStatus.survived);
      expect(retained.attribution, isNotNull);
      expect(retained.reason, 'original reason');
      final cleared = entry.copyWith(clearAttribution: true, clearReason: true);
      expect(cleared.attribution, isNull);
      expect(cleared.reason, isNull);
    },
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
