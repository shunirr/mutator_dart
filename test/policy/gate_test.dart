import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:test/test.dart';

void main() {
  const thresholds = Thresholds(high: 80, low: 60);
  const location = Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  );

  Report makeReport(
    double scoreValue, [
    List<MutantStatus> statuses = const <MutantStatus>[],
  ]) {
    final entries = <ReportEntry>[
      for (var i = 0; i < statuses.length; i++)
        ReportEntry(
          mutant: Mutant(
            key: 'k$i',
            file: '/p/a.dart',
            mutator: 'ArithmeticOperator',
            range: const Range(start: 0, end: 1),
            location: location,
            original: 'a',
            replacement: 'b',
            scope: Scope(
              id: 's',
              hash: 'h',
              range: const Range(start: 0, end: 1),
              location: location,
            ),
          ),
          status: statuses[i],
          source: ReportSource.run,
          killedBy: const <String>[],
          coveredBy: const <String>[],
        ),
    ];
    return Report(
      entries: entries,
      executed: statuses.length,
      dryRunFiles: const <String>[],
      score: scoreValue,
      scope: ReportScope.all,
      durationMs: 1,
      notRun: const NotRunCounts(sampled: 0, budget: 0),
    );
  }

  group('scoreLevel', () {
    test('classifies high, low, and danger around threshold boundaries', () {
      const cases = <(double, ScoreLevel)>[
        (0.8, ScoreLevel.high),
        (0.95, ScoreLevel.high),
        (0.799, ScoreLevel.low),
        (0.6, ScoreLevel.low),
        (0.599, ScoreLevel.danger),
      ];
      for (final (double value, ScoreLevel expected) in cases) {
        expect(scoreLevel(value, thresholds), equals(expected));
      }
    });
  });

  group('qualityGate', () {
    test('passes by default', () {
      expect(
        qualityGate(
          makeReport(0, const <MutantStatus>[MutantStatus.survived]),
          thresholds: thresholds,
          failOnSurvived: false,
        ),
        isEmpty,
      );
    });

    test('fails below thresholds.break', () {
      expect(
        qualityGate(
          makeReport(0.5),
          thresholds: thresholds.copyWith(breakAt: 60),
          failOnSurvived: false,
        ),
        equals(const <String>[
          'mutation score 50.0% is below the break threshold 60%',
        ]),
      );
      expect(
        qualityGate(
          makeReport(0.5),
          thresholds: thresholds.copyWith(breakAt: 60.5),
          failOnSurvived: false,
        ),
        equals(const <String>[
          'mutation score 50.0% is below the break threshold 60.5%',
        ]),
      );
      expect(
        qualityGate(
          makeReport(0.6),
          thresholds: thresholds.copyWith(breakAt: 60),
          failOnSurvived: false,
        ),
        isEmpty,
      );
    });

    test('fails on survived mutants when asked', () {
      expect(
        qualityGate(
          makeReport(0.5, const <MutantStatus>[
            MutantStatus.survived,
            MutantStatus.killed,
          ]),
          thresholds: thresholds,
          failOnSurvived: true,
        ),
        equals(const <String>['1 mutant(s) survived (--fail-on-survived)']),
      );
    });

    test('with --since, only survivors in the diff or rechecked count', () {
      final base = makeReport(0.5, const <MutantStatus>[
        MutantStatus.survived,
        MutantStatus.survived,
        MutantStatus.survived,
        MutantStatus.killed,
      ]);
      final diffReport = base.copyWith(
        scope: ReportScope.diff,
        entries: <ReportEntry>[
          base.entries[0].copyWith(focus: ReportFocus.diff),
          base.entries[1].copyWith(focus: ReportFocus.recheck),
          base.entries[2],
          base.entries[3],
        ],
      );
      expect(
        qualityGate(diffReport, thresholds: thresholds, failOnSurvived: true),
        equals(const <String>['2 mutant(s) survived (--fail-on-survived)']),
      );
      expect(
        reported(diffReport).map((ReportEntry e) => e.mutant.key).toList(),
        equals(const <String>['k0', 'k1']),
      );
      expect(
        scorePopulation(diffReport)
            .map((ReportEntry e) => e.mutant.key)
            .toList(),
        equals(const <String>['k0']),
      );
      expect(
        scorePopulation(base).map((ReportEntry e) => e.mutant.key).toList(),
        equals(const <String>['k0', 'k1', 'k2', 'k3']),
      );
    });

    test('survivors possibly reached in a child process do not fail --fail-on-survived', () {
      final base = makeReport(0, const <MutantStatus>[
        MutantStatus.survived,
        MutantStatus.survived,
      ]);
      final oneChild = base.copyWith(childProcessMutants: const <String>['k0']);
      expect(
        qualityGate(oneChild, thresholds: thresholds, failOnSurvived: true),
        equals(const <String>['1 mutant(s) survived (--fail-on-survived)']),
      );
      final bothChild = base.copyWith(
        childProcessMutants: const <String>['k0', 'k1'],
      );
      expect(
        qualityGate(bothChild, thresholds: thresholds, failOnSurvived: true),
        isEmpty,
      );
    });

    test('NotRunCounts equality and Report/ReportEntry copyWith helpers', () {
      const n1 = NotRunCounts(sampled: 2, budget: 3);
      const n2 = NotRunCounts(sampled: 2, budget: 3);
      const n3 = NotRunCounts(sampled: 1, budget: 3);
      const n4 = NotRunCounts(sampled: 2, budget: 4);
      expect(n1, equals(n1));
      expect(n1, equals(n2));
      expect(n1.hashCode, equals(n2.hashCode));
      expect(n1, isNot(equals(n3)));
      expect(n1, isNot(equals(n4)));
      expect(n1, isNot(equals('other')));

      final r = makeReport(0.5, const <MutantStatus>[MutantStatus.killed])
          .copyWith(
            shard: const Shard(index: 1, total: 2),
            childProcessMutants: const <String>['k0'],
            criticalMutants: const <String>['k0'],
          );
      final e0 = r.entries.first.copyWith(
        attribution: KillAttribution(
          tests: const <String>['t#1'],
          files: const <String>[],
          loadErrors: const <String>[],
        ),
        focus: ReportFocus.diff,
        reason: 'notInfected',
        accepted: 'equiv',
        matrix: true,
      );
      expect(e0.attribution, isNotNull);
      expect(e0.focus, equals(ReportFocus.diff));
      expect(e0.reason, equals('notInfected'));
      expect(e0.accepted, equals('equiv'));
      expect(e0.matrix, isTrue);

      final eCleared = e0.copyWith(
        clearAttribution: true,
        clearFocus: true,
        clearReason: true,
        clearAccepted: true,
      );
      expect(eCleared.attribution, isNull);
      expect(eCleared.focus, isNull);
      expect(eCleared.reason, isNull);
      expect(eCleared.accepted, isNull);

      final rCleared = r.copyWith(
        clearShard: true,
        clearChildProcessMutants: true,
        clearCriticalMutants: true,
        clearKillMatrix: true,
      );
      expect(rCleared.shard, isNull);
      expect(rCleared.childProcessMutants, isNull);
      expect(rCleared.criticalMutants, isNull);
      expect(rCleared.killMatrix, isNull);
    });
  });

  group('kiri_check PBT invariants', () {
    final problemStatusArb = constantFrom(const <MutantStatus>[
      MutantStatus.survived,
      MutantStatus.noCoverage,
      MutantStatus.pending,
    ]);
    final breakArb = combine2(
      boolean(),
      float(min: 0.0, max: 100.0),
    ).map((tuple) => tuple.$1 ? null : tuple.$2);

    property('any undetected or Pending critical mutant ALWAYS fails gate regardless of thresholds', () {
      forAll<(MutantStatus, double, double?, bool)>(
        combine4(
          problemStatusArb,
          float(min: 0.0, max: 1.0),
          breakArb,
          boolean(),
        ),
        ((MutantStatus, double, double?, bool) args) {
          final critStatus = args.$1;
          final scoreVal = args.$2;
          final breakVal = args.$3;
          final failOnSurvived = args.$4;

          final r = makeReport(scoreVal, <MutantStatus>[
            critStatus,
            MutantStatus.killed,
          ]).copyWith(criticalMutants: const <String>['k0']);

          final failures = qualityGate(
            r,
            thresholds: Thresholds(high: 10, low: 5, breakAt: breakVal),
            failOnSurvived: failOnSurvived,
          );
          expect(failures, isNotEmpty);
          expect(
            failures.any((String msg) => msg.contains('critical regions')),
            isTrue,
          );
        },
        maxExamples: 100,
      );
    });
  });
}
