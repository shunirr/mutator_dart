import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/critical.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:test/test.dart';

void main() {
  const thresholds = Thresholds(high: 80, low: 60);
  const location = Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  );

  ReportEntry makeEntry(
    String key,
    String file,
    MutantStatus status, {
    bool critical = false,
    ReportFocus? focus,
    String? reason,
    String? accepted,
  }) => ReportEntry(
    mutant: Mutant(
      key: key,
      file: file,
      mutator: 'ArithmeticOperator',
      range: const Range(start: 0, end: 1),
      location: location,
      original: 'a + b',
      replacement: 'a - b',
      scope: Scope(
        id: 's',
        hash: 'h',
        range: const Range(start: 0, end: 1),
        location: location,
      ),
      critical: critical,
    ),
    status: status,
    source: ReportSource.run,
    killedBy: const <String>[],
    coveredBy: const <String>[],
    focus: focus,
    reason: reason,
    accepted: accepted,
  );

  Report makeReport(
    List<ReportEntry> entries, {
    List<String>? criticalKeys,
    List<String>? childProcessMutants,
    ReportScope scope = ReportScope.all,
  }) => Report(
    entries: entries,
    executed: entries.length,
    dryRunFiles: const <String>[],
    score: 0.5,
    scope: scope,
    durationMs: 1,
    notRun: const NotRunCounts(sampled: 0, budget: 0),
    criticalMutants: criticalKeys,
    childProcessMutants: childProcessMutants,
  );

  group('criticalMutants', () {
    test(
      'mutants in files matching a glob (relative to root) or marked critical',
      () {
        final entries = <ReportEntry>[
          makeEntry('auth', '/p/src/auth/login.dart', MutantStatus.survived),
          makeEntry('deep', '/p/src/auth/deep/token.dart', MutantStatus.killed),
          makeEntry('other', '/p/src/util.dart', MutantStatus.survived),
          makeEntry(
            'marked',
            '/p/src/util.dart',
            MutantStatus.survived,
            critical: true,
          ),
          makeEntry('rel', 'src/auth/rel.dart', MutantStatus.survived),
        ];
        expect(
          criticalMutants(entries, '/p', const <String>['src/auth/**']),
          equals(const <String>['auth', 'deep', 'marked', 'rel']),
        );
        expect(
          criticalMutants(entries, '/p', const <String>[]),
          equals(const <String>['marked']),
        );
      },
    );

    test('supports Windows-style separators when matching globs', () {
      final entries = <ReportEntry>[
        makeEntry('win', r'C:\p\lib\auth\login.dart', MutantStatus.survived),
      ];
      expect(
        criticalMutants(entries, r'C:\p', const <String>['lib/auth/**']),
        equals(const <String>['win']),
      );
    });
  });

  group('criticalSummary', () {
    test('returns null when no critical mutants are configured', () {
      expect(criticalSummary(makeReport(const <ReportEntry>[])), isNull);
      expect(
        criticalSummary(
          makeReport(const <ReportEntry>[], criticalKeys: const <String>[]),
        ),
        isNull,
      );
    });

    test(
      'partitions critical mutants into detected, undetected, accepted, notRun',
      () {
        final r = makeReport(
          <ReportEntry>[
            makeEntry('k', '/p/a.dart', MutantStatus.killed),
            makeEntry('t', '/p/a.dart', MutantStatus.timeout),
            makeEntry('re', '/p/a.dart', MutantStatus.runtimeError),
            makeEntry('s', '/p/a.dart', MutantStatus.survived),
            makeEntry('nc', '/p/a.dart', MutantStatus.noCoverage),
            makeEntry(
              'acc',
              '/p/a.dart',
              MutantStatus.ignored,
              accepted: 'equivalent',
            ),
            makeEntry('p', '/p/a.dart', MutantStatus.pending),
            makeEntry('other', '/p/b.dart', MutantStatus.survived),
          ],
          criticalKeys: const <String>['k', 't', 're', 's', 'nc', 'acc', 'p'],
        );

        final summary = criticalSummary(r)!;
        expect(
          summary.detected.map((ReportEntry e) => e.mutant.key).toList(),
          equals(const <String>['k', 't', 're']),
        );
        expect(
          summary.undetected.map((ReportEntry e) => e.mutant.key).toList(),
          equals(const <String>['s', 'nc']),
        );
        expect(
          summary.accepted.map((ReportEntry e) => e.mutant.key).toList(),
          equals(const <String>['acc']),
        );
        expect(
          summary.notRun.map((ReportEntry e) => e.mutant.key).toList(),
          equals(const <String>['p']),
        );
      },
    );
  });

  group('qualityGate with critical regions', () {
    List<String> gate(Report r, {bool failOnSurvived = false}) =>
        qualityGate(r, thresholds: thresholds, failOnSurvived: failOnSurvived);

    test('any undetected critical mutant fails, whatever the thresholds and --fail-on-survived', () {
      final r = makeReport(
        <ReportEntry>[
          makeEntry('a', '/p/a.dart', MutantStatus.survived),
          makeEntry('b', '/p/a.dart', MutantStatus.noCoverage),
          makeEntry(
            'c',
            '/p/a.dart',
            MutantStatus.survived,
            reason: 'notInfected',
          ),
          makeEntry('d', '/p/b.dart', MutantStatus.survived),
        ],
        criticalKeys: const <String>['a', 'b', 'c'],
      );
      expect(
        gate(r),
        equals(const <String>[
          '3 undetected mutant(s) in critical regions: each must be killed or accepted',
        ]),
      );
    });

    test('killed, accepted, compile errors and ignored mutants pass', () {
      final r = makeReport(
        <ReportEntry>[
          makeEntry('a', '/p/a.dart', MutantStatus.killed),
          makeEntry(
            'b',
            '/p/a.dart',
            MutantStatus.ignored,
            accepted: 'equivalent',
          ),
          makeEntry('d', '/p/a.dart', MutantStatus.compileError),
          makeEntry('e', '/p/a.dart', MutantStatus.ignored),
          makeEntry('f', '/p/a.dart', MutantStatus.timeout),
        ],
        criticalKeys: const <String>['a', 'b', 'd', 'e', 'f'],
      );
      expect(gate(r), isEmpty);
    });

    test('a critical mutant left pending (time budget, sampling) fails: every one must run', () {
      final r = makeReport(
        <ReportEntry>[
          makeEntry('a', '/p/a.dart', MutantStatus.killed),
          makeEntry('c', '/p/a.dart', MutantStatus.pending),
        ],
        criticalKeys: const <String>['a', 'c'],
      );
      expect(
        gate(r),
        equals(const <String>[
          '1 mutant(s) in critical regions not run (--time-budget, --mutants-per-line): each must run',
        ]),
      );

      final since = makeReport(
        <ReportEntry>[
          makeEntry(
            'a',
            '/p/a.dart',
            MutantStatus.killed,
            focus: ReportFocus.diff,
          ),
          makeEntry('c', '/p/a.dart', MutantStatus.pending),
        ],
        scope: ReportScope.diff,
        criticalKeys: const <String>['a', 'c'],
      );
      expect(gate(since), isEmpty);
    });

    test('mutants possibly reached in a child process still count', () {
      final r = makeReport(
        <ReportEntry>[makeEntry('a', '/p/a.dart', MutantStatus.survived)],
        criticalKeys: const <String>['a'],
        childProcessMutants: const <String>['a'],
      );
      expect(
        gate(r),
        equals(const <String>[
          '1 undetected mutant(s) in critical regions: each must be killed or accepted',
        ]),
      );

      final nonCrit = makeReport(
        <ReportEntry>[makeEntry('a', '/p/a.dart', MutantStatus.survived)],
        childProcessMutants: const <String>['a'],
      );
      expect(gate(nonCrit, failOnSurvived: true), isEmpty);
    });

    test('with --since, only the reported mutants count', () {
      final r = makeReport(
        <ReportEntry>[
          makeEntry('a', '/p/a.dart', MutantStatus.survived),
          makeEntry(
            'b',
            '/p/a.dart',
            MutantStatus.survived,
            focus: ReportFocus.diff,
          ),
          makeEntry(
            'c',
            '/p/a.dart',
            MutantStatus.killed,
            focus: ReportFocus.diff,
          ),
        ],
        scope: ReportScope.diff,
        criticalKeys: const <String>['a', 'c'],
      );
      expect(gate(r), isEmpty);
      expect(
        gate(r.copyWith(criticalMutants: const <String>['a', 'b'])),
        equals(const <String>[
          '1 undetected mutant(s) in critical regions: each must be killed or accepted',
        ]),
      );
    });
  });
}
