import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart';
import 'package:mutator_dart/src/report/text_report.dart';
import 'package:test/test.dart';

ReportEntry entry(
  int i,
  MutantStatus status, {
  ReportSource source = ReportSource.run,
  ReportFocus? focus,
  String file = '/p/src/a.dart',
  String mutator = 'ArithmeticOperator',
  String original = 'a + b',
  String replacement = 'a - b',
  int line = -1,
  int? endLine,
  int column = 0,
  int endColumn = 1,
  int? scopeEndLine,
  String? reason,
  String? accepted,
  List<String> killedBy = const <String>[],
  List<String> coveredBy = const <String>[],
  String? scopeId,
  KillAttribution? attribution,
}) {
  final effectiveLine = line < 0 ? i + 1 : line;
  final key = 'k$i';
  final location = Location(
    start: Position(line: effectiveLine, column: column),
    end: Position(line: endLine ?? effectiveLine, column: endColumn),
  );
  return ReportEntry(
    mutant: Mutant(
      key: key,
      file: file,
      mutator: mutator,
      range: Range(start: i, end: i + 1),
      location: location,
      original: original,
      replacement: replacement,
      scope: Scope(
        id: scopeId ?? 'f',
        hash: 'h',
        range: const Range(start: 0, end: 1),
        location: Location(
          start: Position(line: 1, column: 0),
          end: Position(line: scopeEndLine ?? 1, column: 1),
        ),
      ),
    ),
    status: status,
    source: source,
    killedBy: killedBy,
    attribution: attribution,
    coveredBy: coveredBy,
    focus: focus,
    reason: reason,
    accepted: accepted,
  );
}

Report report(
  List<ReportEntry> entries, {
  ReportScope scope = ReportScope.all,
  double score = 0,
  int? executed,
  double durationMs = 1,
  Shard? shard,
  NotRunCounts notRun = const NotRunCounts(sampled: 0, budget: 0),
  List<String>? childProcessMutants,
  List<String>? criticalMutants,
  KillMatrixAnalysis? killMatrix,
}) => Report(
  entries: entries,
  executed: executed ?? entries.length,
  dryRunFiles: const <String>[],
  score: score,
  scope: scope,
  durationMs: durationMs,
  notRun: notRun,
  shard: shard,
  childProcessMutants: childProcessMutants,
  criticalMutants: criticalMutants,
  killMatrix: killMatrix,
);

void main() {
  group('helpers', () {
    test('uncollectedMessage, skippedMessage and childProcessMessage', () {
      expect(
        uncollectedMessage('test/x_test.dart'),
        startsWith(
          'test/x_test.dart changed, but the test runner does not collect it',
        ),
      );
      expect(
        skippedMessage(
          const SkippedTest(
            file: 'test/x_test.dart',
            line: 3,
            text: "it.skip('b',\n  () => {",
          ),
        ),
        "test/x_test.dart:3 skips a test in the change, so it checks nothing: it.skip('b', () => {",
      );
      expect(
        childProcessMessage('dart run bin/tool.dart'),
        contains('`dart run bin/tool.dart`'),
      );
      expect(
        childProcessMessage('dart run bin/tool.dart'),
        contains(POSSIBLY_IN_CHILD_PROCESS),
      );
    });

    test('spawningSummary groups by test file and sorts entries', () {
      expect(
        spawningSummary(const <ChildProcessTest>[
          ChildProcessTest(
            test: 'test/cli_test.dart#runs',
            command: 'node cli.js',
            entries: <String>['src/cli.js', 'lib/util.js'],
          ),
          ChildProcessTest(
            test: 'test/cli_test.dart#runs2',
            command: 'node cli.js --help',
            entries: <String>['src/cli.js'],
          ),
          ChildProcessTest(
            test: 'test/tool_test.dart#tool',
            command: 'node tool.js',
            entries: <String>['bin/tool.js'],
          ),
        ]),
        equals(<String>[
          'test/cli_test.dart (2 tests)  lib/util.js, src/cli.js',
          'test/tool_test.dart (1 test)  bin/tool.js',
        ]),
      );
    });

    test('gapOf classifies statuses and survival reasons', () {
      expect(gapOf(entry(0, MutantStatus.noCoverage)), equals(Gap.notReached));
      expect(
        gapOf(entry(1, MutantStatus.survived, reason: 'notInfected')),
        equals(Gap.notInfected),
      );
      expect(gapOf(entry(2, MutantStatus.survived)), equals(Gap.notDetected));
      expect(
        gapOf(entry(3, MutantStatus.survived, reason: 'equivalent: x')),
        equals(Gap.notDetected),
      );
      for (final status in <MutantStatus>[
        MutantStatus.killed,
        MutantStatus.timeout,
        MutantStatus.runtimeError,
        MutantStatus.ignored,
        MutantStatus.compileError,
        MutantStatus.pending,
      ]) {
        expect(gapOf(entry(4, status)), isNull);
      }
    });

    test('oneLine flattens whitespace and truncates at the bound', () {
      expect(oneLine('a +\n\t b'), equals('a + b'));
      expect(oneLine('abcde', 5), equals('abcde'));
      expect(oneLine('abcdef', 5), equals('abcd…'));
      expect(oneLine('a' * 60), equals('a' * 60));
      expect(oneLine('a' * 61), equals('${'a' * 59}…'));
      expect(oneLine(' a b ', 3), equals(' a…'));
    });
  });

  group('formatSummary', () {
    test('diff whose only entry is a recheck says n/a for changed code', () {
      final r = report(
        <ReportEntry>[
          entry(0, MutantStatus.killed, focus: ReportFocus.recheck),
        ],
        scope: ReportScope.diff,
        score: 1,
        executed: 1,
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          'mutants: 0 in the diff, 1 rechecked (1 in total; executed 1, reused 0)',
        ),
      );
      expect(text, contains('score (changed code): n/a (no mutants to score)'));
      expect(text, isNot(contains('100.0%')));
    });

    test('diff with no scored mutants says n/a, not 100%', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.killed)],
        scope: ReportScope.diff,
        score: 1,
        executed: 0,
      );
      final text = formatSummary(r, '/p');
      expect(text, contains('score (changed code): n/a (no mutants to score)'));
      expect(text, isNot(contains('100.0%')));
      expect(
        text,
        contains('mutants: 0 in the diff (1 in total; executed 0, reused 0)'),
      );
    });

    test('lists at most 20 mutants per gap kind and counts the rest', () {
      final entries = <ReportEntry>[
        for (var i = 0; i < 30; i++) entry(i, MutantStatus.noCoverage),
        for (var i = 0; i < 5; i++) entry(100 + i, MutantStatus.survived),
      ];
      final r = report(entries, executed: 35);
      final lines = formatSummary(r, '/p').split('\n');
      final listed = lines.where((String l) => l.startsWith('  src/')).toList();
      expect(listed, hasLength(25));
      expect(
        listed.take(5).every((String l) => l.contains('Survived')),
        isTrue,
      );
      expect(lines.last, contains('10 more'));
      expect(lines.last, contains('--reporter json'));
    });

    test('does not add an overflow line with exactly 20 entries', () {
      final entries = <ReportEntry>[
        for (var i = 0; i < 20; i++) entry(i, MutantStatus.noCoverage),
      ];
      final text = formatSummary(report(entries), '/p');
      expect(text, isNot(contains('more')));
      expect(
        text.split('\n').where((String l) => l.startsWith('  src/')),
        hasLength(20),
      );
    });

    test('splits undetected mutants into detection, infection, and reach', () {
      final r = report(
        <ReportEntry>[
          entry(0, MutantStatus.noCoverage),
          entry(1, MutantStatus.survived, reason: 'notInfected'),
          entry(2, MutantStatus.survived),
          entry(3, MutantStatus.killed),
        ],
        score: 0.25,
        executed: 2,
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains('Killed 1 · Survived 2 (1 not infected) · NoCoverage 1'),
      );
      expect(text, isNot(contains('equivalent by types')));
      expect(text, isNot(contains('accepted:')));
      expect(text, isNot(contains('  k0')));
      final detected = text.indexOf(
        'not detected - tests run it, but none fails:',
      );
      final infected = text.indexOf(
        'not infected - tests run it, but never with a value it changes:',
      );
      final reached = text.indexOf('not reached - no test runs it:');
      expect(detected, greaterThan(0));
      expect(infected, greaterThan(detected));
      expect(reached, greaterThan(infected));
      expect(text, contains('  src/a.dart:3:1'));
      expect(text, contains('  src/a.dart:2:1'));
      expect(text, contains('  src/a.dart:1:1'));
      expect(text, isNot(contains('(0 not infected)')));
    });

    test(
      'does not show the not-infected suffix when none are not infected',
      () {
        final r = report(<ReportEntry>[
          entry(0, MutantStatus.survived),
        ], score: 0);
        expect(formatSummary(r, '/p'), contains('Survived 1\n'));
      },
    );

    test('warns about uncollected changed tests and annotates them', () {
      final r = report(<ReportEntry>[
        entry(0, MutantStatus.survived),
      ], scope: ReportScope.diff);
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(
          uncollectedTests: <String>['test/x_test.dart'],
        ),
      );
      expect(
        text,
        contains(
          'warning: test/x_test.dart changed, but the test runner does not collect it',
        ),
      );
      expect(text, contains('mutants: 0 in the diff'));
      expect(text, isNot(contains('selected')));
      final annotations = formatAnnotations(
        r,
        '/p',
        extras: const ReportExtras(
          uncollectedTests: <String>['test/x_test.dart'],
        ),
      );
      expect(
        annotations,
        contains(
          '::warning file=test/x_test.dart,title=Test file not collected::',
        ),
      );
      expect(
        formatSummary(
          r,
          '/p',
          extras: const ReportExtras(uncollectedTests: <String>[]),
        ),
        isNot(contains('warning:')),
      );
    });

    test('warns about skipped tests in the change and annotates them', () {
      const extras = ReportExtras(
        skippedTests: <SkippedTest>[
          SkippedTest(
            file: 'test/x_test.dart',
            line: 3,
            text: "it.skip('b', () => {",
          ),
        ],
      );
      final r = report(<ReportEntry>[], scope: ReportScope.diff, score: 1);
      expect(
        formatSummary(r, '/p', extras: extras),
        contains(
          "warning: test/x_test.dart:3 skips a test in the change, so it checks nothing: it.skip('b', () => {",
        ),
      );
      expect(
        formatAnnotations(r, '/p', extras: extras),
        contains('::warning file=test/x_test.dart,line=3,title=Skipped test::'),
      );
    });

    test('counts accepted mutants and lists killed, compile-error, and stale entries', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.ignored, accepted: 'equivalent'),
        entry(1, MutantStatus.killed, column: 3),
      ];
      final r = report(entries, score: 1);
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(
          acceptance: AcceptanceSummary(
            killed: <String>['k1'],
            stale: <String>['gone'],
            compileError: <String>[],
          ),
        ),
      );
      expect(
        text,
        contains('accepted: 1 undetected mutant (mutator.accepted.json)'),
      );
      expect(
        text,
        contains(
          'accepted, but detected now - remove from mutator.accepted.json:\n  src/a.dart:2:4',
        ),
      );
      expect(text, contains('  k1'));
      expect(
        text,
        contains(
          'accepted, but the mutant no longer exists - remove from mutator.accepted.json:\n  gone',
        ),
      );
    });

    test(
      'uses plural for multiple accepted mutants and lists compile errors only',
      () {
        final entries = <ReportEntry>[
          entry(0, MutantStatus.ignored, accepted: 'equivalent'),
          entry(1, MutantStatus.ignored, accepted: 'equivalent'),
          entry(2, MutantStatus.compileError),
          entry(3, MutantStatus.pending),
        ];
        final text = formatSummary(
          report(entries, score: 1),
          '/p',
          extras: const ReportExtras(
            acceptance: AcceptanceSummary(
              killed: <String>[],
              stale: <String>[],
              compileError: <String>['k2'],
            ),
          ),
        );
        expect(
          text,
          contains('accepted: 2 undetected mutants (mutator.accepted.json)'),
        );
        expect(text, contains('  src/a.dart:3:1'));
        expect(text, contains('CompileError'));
        expect(text, contains('  k2'));
        expect(
          text,
          contains(
            'accepted, but it no longer type-checks - remove from mutator.accepted.json or update its type:',
          ),
        );
        expect(text, isNot(contains('k3')));
        expect(text, isNot(contains('no longer exists')));
      },
    );

    test('past 20 accepted entries to clean up points to the agent report', () {
      final entries = <ReportEntry>[
        for (var i = 0; i < 21; i++) entry(i, MutantStatus.compileError),
        for (var i = 0; i < 21; i++) entry(100 + i, MutantStatus.killed),
      ];
      final acceptance = AcceptanceSummary(
        killed: <String>[for (var i = 0; i < 21; i++) 'k${100 + i}'],
        stale: const <String>[],
        compileError: <String>[for (var i = 0; i < 21; i++) 'k$i'],
      );
      final text = formatSummary(
        report(entries, score: 1),
        '/p',
        extras: ReportExtras(acceptance: acceptance),
      );
      expect(
        text,
        contains('  … 1 more (see acceptance.killed in --reporter agent)'),
      );
      expect(
        text,
        contains(
          '  … 1 more (see acceptance.compileError in --reporter agent)',
        ),
      );
    });

    test('with --only says mutants were selected', () {
      final r = report(
        <ReportEntry>[
          entry(0, MutantStatus.killed, focus: ReportFocus.diff),
          entry(1, MutantStatus.pending),
        ],
        scope: ReportScope.diff,
        score: 1,
        executed: 1,
      );
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(selectionOnly: true),
      );
      expect(text, contains('mutants: 1 selected with --only (2 in total'));
      expect(text, contains('score (selected): 100.0% [high]'));
    });

    test('reports sampled and budget not-run counts', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.killed),
        entry(1, MutantStatus.pending),
        entry(2, MutantStatus.pending),
        entry(3, MutantStatus.pending),
      ];
      final r = report(
        entries,
        scope: ReportScope.diff,
        score: 1,
        executed: 1,
        notRun: const NotRunCounts(sampled: 2, budget: 1),
      );
      expect(
        formatSummary(r, '/p'),
        contains(
          'not run: 2 sampled out (--mutants-per-line), 1 over the time budget (--time-budget)',
        ),
      );
      expect(formatSummary(r, '/p'), contains('2 sampled out'));
      final budgetOnly = report(
        entries,
        scope: ReportScope.diff,
        score: 1,
        executed: 1,
        notRun: const NotRunCounts(sampled: 0, budget: 1),
      );
      expect(
        formatSummary(budgetOnly, '/p'),
        contains('not run: 1 over the time budget (--time-budget)'),
      );
      expect(
        formatSummary(
          report(entries, scope: ReportScope.diff, score: 1, executed: 1),
          '/p',
        ),
        isNot(contains('not run')),
      );
    });

    test('with --since counts only changed code and lists rechecks apart', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.survived, focus: ReportFocus.diff, line: 1),
        entry(1, MutantStatus.killed, focus: ReportFocus.diff, line: 2),
        entry(2, MutantStatus.survived, source: ReportSource.reuse, line: 3),
        entry(3, MutantStatus.noCoverage, source: ReportSource.reuse, line: 4),
        entry(4, MutantStatus.survived, focus: ReportFocus.recheck, line: 5),
        entry(5, MutantStatus.killed, focus: ReportFocus.recheck, line: 6),
      ];
      final r = report(
        entries,
        scope: ReportScope.diff,
        score: 0.5,
        executed: 3,
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          'mutants: 2 in the diff, 2 rechecked (6 in total; executed 3, reused 2)',
        ),
      );
      expect(text, contains('Killed 1 · Survived 1\n'));
      final listed = text
          .split('\n')
          .where((String l) => l.startsWith('  src/'))
          .toList();
      expect(listed, hasLength(2));
      expect(listed[0], matches(r'^  src/a\.dart:1:1 +Survived'));
      expect(listed[1], matches(r'^  src/a\.dart:5:1 +Survived'));
      expect(
        text,
        contains(
          'not detected - tests run it, but none fails:\n  src/a.dart:1:1',
        ),
      );
      expect(
        text,
        contains(
          'killed before, undetected now (their killing test is gone):\n  src/a.dart:5:1',
        ),
      );
    });

    test('reports retry counts for runtime errors and timeouts', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.runtimeError)],
        score: 1,
        executed: 2,
      );
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(
          runtimeErrorRetries: RetryCounts(retried: 3, confirmed: 1),
          timeoutRetries: RetryCounts(retried: 2, confirmed: 0),
        ),
      );
      expect(
        text,
        contains('runtime errors re-run to confirm them: 3 (1 failed again)'),
      );
      expect(
        text,
        contains('timeouts re-run with a longer budget: 2 (0 timed out again)'),
      );
      final none = formatSummary(r, '/p');
      expect(none, isNot(contains('re-run')));
    });

    test('warns when tests reached no mutant at all', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.noCoverage)],
        score: 0,
        executed: 0,
      );
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(noCoverage: true),
      );
      expect(text, contains('warning: $NO_COVERAGE_MESSAGE'));
      expect(
        NO_COVERAGE_MESSAGE,
        contains('the tests ran but reached no mutant'),
      );
      expect(
        formatSummary(r, '/p', extras: const ReportExtras()),
        isNot(contains('reached no mutant')),
      );
      expect(formatSummary(r, '/p'), isNot(contains('warning:')));
    });

    test('warns about child processes and lists their mutants apart', () {
      final r = report(
        <ReportEntry>[
          entry(0, MutantStatus.noCoverage),
          entry(1, MutantStatus.survived),
          entry(2, MutantStatus.noCoverage),
        ],
        score: 0,
        executed: 1,
        childProcessMutants: <String>['k0', 'k1'],
      );
      const extras = ReportExtras(
        childProcessTests: <ChildProcessTest>[
          ChildProcessTest(
            test: 'test/cli_test.dart#runs',
            command: 'node src/cli.js',
            entries: <String>['src/cli.js'],
          ),
          ChildProcessTest(
            test: 'test/cli_test.dart#runs',
            command: 'node src/cli.js --help',
            entries: <String>['src/cli.js'],
          ),
          ChildProcessTest(
            test: 'test/cli_test.dart#fails',
            command: 'node lib/util.js',
            entries: <String>['lib/util.js'],
          ),
          ChildProcessTest(
            test: 'test/tool_test.dart#tool',
            command: 'node bin/tool.js',
            entries: <String>['data/a.txt', 'bin/tool.js'],
          ),
        ],
      );
      final text = formatSummary(r, '/p', extras: extras);
      expect(
        text,
        contains(
          'warning: these tests run code in a child process; mutator cannot observe mutants there:\n  test/cli_test.dart (2 tests)  lib/util.js, src/cli.js\n  test/tool_test.dart (1 test)  bin/tool.js, data/a.txt\n',
        ),
      );
      expect(
        text,
        contains('not reached - no test runs it:\n  src/a.dart:3:1'),
      );
      expect(
        text,
        contains(
          'possibly reached in a child process - no in-process test detects it:\n  src/a.dart:1:1',
        ),
      );
      expect(text, contains('  src/a.dart:2:1'));
      expect(text, isNot(contains('not detected')));
    });

    test('summarizes critical regions, lists their undetected entries first, and shows accepted ones', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.killed),
        entry(1, MutantStatus.survived, line: 2),
        entry(2, MutantStatus.ignored, accepted: 'equivalent reason', line: 3),
        entry(3, MutantStatus.pending),
        entry(4, MutantStatus.survived, line: 5),
      ];
      final r = report(
        entries,
        score: 0,
        criticalMutants: <String>['k0', 'k1', 'k2', 'k3'],
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          'critical regions: 50.0% (1 detected, 1 undetected, 1 accepted, 1 not run)',
        ),
      );
      expect(
        text,
        contains(
          'undetected in critical regions - kill or accept each:\n  src/a.dart:2:1',
        ),
      );
      expect(text, contains('accepted in critical regions:'));
      expect(
        text,
        contains('  src/a.dart:3:1  a + b -> a - b  (equivalent reason)'),
      );
      // Critical undetected is not repeated in the ordinary gap heading.
      expect(
        text,
        contains(
          'not detected - tests run it, but none fails:\n  src/a.dart:5:1',
        ),
      );
      expect(RegExp('src/a\\.dart:2:1').allMatches(text), hasLength(1));
    });

    test('critical summary handles no scored critical entries and omitted not-run suffix', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.pending),
        entry(1, MutantStatus.survived, line: 2),
      ];
      final r = report(entries, score: 0, criticalMutants: <String>['k0']);
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          'critical regions: - (0 detected, 0 undetected, 0 accepted, 1 not run)',
        ),
      );
      final noNotRun = report(
        <ReportEntry>[entry(0, MutantStatus.survived)],
        score: 0,
        criticalMutants: <String>['k0'],
      );
      expect(
        formatSummary(noNotRun, '/p'),
        contains(
          'critical regions: 0.0% (0 detected, 1 undetected, 0 accepted)',
        ),
      );
    });

    test('notes critical mutants possibly reached in a child process', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.survived)],
        score: 0,
        criticalMutants: <String>['k0'],
        childProcessMutants: <String>['k0'],
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          '  (1 possibly reached in a child process: they still count, critical code must be tested in process)',
        ),
      );
      final noSpawned = formatSummary(
        report(
          <ReportEntry>[entry(0, MutantStatus.survived)],
          score: 0,
          criticalMutants: const <String>['k0'],
        ),
        '/p',
      );
      expect(noSpawned, isNot(contains('they still count')));
    });

    test('formats kill matrix sections with observations, overflow, and plurals', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 2, timeout: 1, incomplete: 3),
        tests: 4,
        noKills: <String>[for (var i = 0; i < 21; i++) 't$i'],
        subsumed: <SubsumedTest>[
          SubsumedTest(test: 's1', kills: 2, by: <String>['big', 'big2']),
          SubsumedTest(test: 's2', kills: 1, by: <String>['solo']),
        ],
        duplicates: <DuplicateTestGroup>[
          DuplicateTestGroup(tests: <String>['d1', 'd2'], kills: 2),
        ],
        observations: const <TestObservation>[
          TestObservation(
            test: 'r1',
            status: TestObservationStatus.notReached,
            kills: 0,
            measured: 0,
            incomplete: 0,
          ),
          TestObservation(
            test: 'i1',
            status: TestObservationStatus.incomplete,
            kills: 0,
            measured: 0,
            incomplete: 2,
          ),
          TestObservation(
            test: 'ok',
            status: TestObservationStatus.detected,
            kills: 1,
            measured: 2,
            incomplete: 0,
          ),
        ],
      );
      final text = formatSummary(
        report(<ReportEntry>[], killMatrix: matrix),
        '/p',
      );
      expect(
        text,
        contains(
          'kill matrix: 2 mutants with a full matrix, 4 collected tests; excluded: 1 timed out, 3 without one (not run, killed with early exit, or a test file failing to load)',
        ),
      );
      expect(
        text,
        contains('detects nothing - covers mutants, but kills none of them:'),
      );
      expect(text, contains('  t19'));
      expect(text, isNot(contains('  t20')));
      expect(text, contains('  … 1 more (see --reporter json or agent)'));
      expect(
        text,
        contains(
          'no viable mutant reached - detection power is not measured:\n  r1',
        ),
      );
      expect(
        text,
        contains(
          'measurement incomplete - no conclusion about detection power:\n  i1',
        ),
      );
      expect(text, isNot(contains('  ok')));
      expect(text, contains('  s1  subsumed by big (+1 more)  (2 kills)'));
      expect(text, contains('  s2  subsumed by solo  (1 kill)'));
      expect(text, contains('  d1 = d2  (2 kills)'));
    });

    test('formats a minimal kill matrix without observations', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 1,
        noKills: const <String>[],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      final text = formatSummary(
        report(<ReportEntry>[], killMatrix: matrix),
        '/p',
      );
      expect(
        text,
        contains('kill matrix: 1 mutant with a full matrix, 1 covering test'),
      );
      expect(text, isNot(contains('excluded')));
      expect(text, isNot(contains('detects nothing')));
      final zero = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 0, timeout: 0, incomplete: 0),
        tests: 0,
        noKills: const <String>[],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      expect(
        formatSummary(report(<ReportEntry>[], killMatrix: zero), '/p'),
        contains('kill matrix: 0 mutants with a full matrix, 0 covering tests'),
      );
      final twenty = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 1,
        noKills: <String>[for (var i = 0; i < 20; i++) 't$i'],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      final twentyText = formatSummary(
        report(<ReportEntry>[], killMatrix: twenty),
        '/p',
      );
      expect(twentyText, contains('  t19'));
      expect(
        twentyText,
        isNot(contains('more (see --reporter json or agent)')),
      );
    });

    test('RegressionInfo.toJson includes optional previous files', () {
      expect(
        const RegressionInfo(
          key: 'k',
          status: 'Survived',
          previousKillers: <String>['t'],
        ).toJson(),
        equals(<String, Object?>{
          'key': 'k',
          'status': 'Survived',
          'previousKillers': <String>['t'],
        }),
      );
      expect(
        const RegressionInfo(
          key: 'k',
          status: 'Survived',
          previousKillers: <String>['t'],
          previousFiles: <String>['f'],
        ).toJson(),
        equals(<String, Object?>{
          'key': 'k',
          'status': 'Survived',
          'previousKillers': <String>['t'],
          'previousFiles': <String>['f'],
        }),
      );
    });

    test('lists detection regressions with detectors or unknown detector', () {
      final r = report(<ReportEntry>[], score: 1);
      final text = formatSummary(
        r,
        '/p',
        extras: const ReportExtras(
          regressions: <RegressionInfo>[
            RegressionInfo(
              key: 'r1',
              status: 'Survived',
              previousKillers: <String>['t1'],
              previousFiles: <String>['f1'],
            ),
            RegressionInfo(
              key: 'r2',
              status: 'NoCoverage',
              previousKillers: <String>[],
            ),
          ],
        ),
      );
      expect(
        text,
        contains(
          'detection regressed - unchanged code was detected before, review the tests:',
        ),
      );
      expect(text, contains('  r1  Survived, previously killed by t1, f1'));
      expect(
        text,
        contains('  r2  NoCoverage, previously killed (detector unknown)'),
      );
    });

    test('includes shard, equivalent-by-types, score bands, pending exclusion, and duration', () {
      final entries = <ReportEntry>[
        entry(
          0,
          MutantStatus.ignored,
          reason: 'equivalent: a is never nullish',
        ),
        entry(1, MutantStatus.pending),
        entry(2, MutantStatus.killed),
        entry(3, MutantStatus.survived),
      ];
      final r = report(
        entries,
        score: 0.5,
        durationMs: 1500,
        shard: const Shard(index: 2, total: 4),
      );
      final text = formatSummary(r, '/p');
      expect(text, startsWith('shard: 2/4 (score covers this shard)\n'));
      expect(text, contains('equivalent by types: 1'));
      expect(
        text,
        contains('score: 50.0% [danger] (excluding 1 pending)  (1.5s)'),
      );
      expect(
        formatSummary(r, '/p', thresholds: const Thresholds(high: 90, low: 40)),
        contains('50.0% [low]'),
      );
      expect(
        formatSummary(r, '/p', thresholds: const Thresholds(high: 40, low: 20)),
        contains('50.0% [high]'),
      );
    });

    test('pending-only report says n/a and excludes pending counts', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.pending)],
        score: 1,
        durationMs: 2500,
      );
      final text = formatSummary(r, '/p');
      expect(
        text,
        contains(
          'score: n/a (no mutants to score) (excluding 1 pending)  (2.5s)',
        ),
      );
      expect(formatSummary(r, '/p'), isNot(contains('100.0%')));
    });

    test('empty report still formats baseline lines', () {
      final text = formatSummary(report(<ReportEntry>[]), '/p');
      expect(text, contains('mutants: 0 (executed 0, reused 0)'));
      expect(text, contains('score: n/a (no mutants to score)  (0.0s)'));
    });
  });

  group('formatAnnotations', () {
    test('with --since annotates only survivors in the diff or rechecked', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.survived, focus: ReportFocus.diff, line: 1),
        entry(1, MutantStatus.survived, line: 2),
        entry(2, MutantStatus.survived, focus: ReportFocus.recheck, line: 3),
      ];
      final r = report(entries, scope: ReportScope.diff, score: 0, executed: 2);
      final annotationLines = formatAnnotations(r, '/p').split('\n');
      expect(
        annotationLines
            .map((String l) => RegExp(r'line=(\d+)').firstMatch(l)?.group(1))
            .toList(),
        equals(<String?>['1', '3']),
      );
    });

    test('says how to accept the mutant if it is equivalent', () {
      final r = report(<ReportEntry>[entry(0, MutantStatus.survived)]);
      expect(
        formatAnnotations(r, '/p'),
        matches(
          r'^::warning file=src/a\.dart,line=1,col=1,endLine=1,endColumn=2,title=Mutant not detected::ArithmeticOperator: a \+ b -> a - b \(if equivalent: mutator accept k0 --reason \.\.\.\)$',
        ),
      );
    });

    test('uses 1-based end columns and flattens text', () {
      final r = report(<ReportEntry>[
        entry(
          0,
          MutantStatus.survived,
          line: 2,
          column: 4,
          endLine: 2,
          endColumn: 9,
          original: 'a\n + b',
          replacement: 'a  -  b',
        ),
      ]);
      expect(
        formatAnnotations(r, '/p'),
        contains(
          '::warning file=src/a.dart,line=2,col=5,endLine=2,endColumn=10,title=Mutant not detected::ArithmeticOperator: a + b -> a - b',
        ),
      );
    });

    test('titles each annotation with the kind of gap; unreached only with --since or critical', () {
      final entries = <ReportEntry>[
        entry(0, MutantStatus.survived),
        entry(1, MutantStatus.survived, reason: 'notInfected'),
        entry(2, MutantStatus.noCoverage),
      ];
      final r = report(entries, score: 0, executed: 2);
      List<String?> titles(Report reportValue) =>
          formatAnnotations(reportValue, '/p')
              .split('\n')
              .map(
                (String l) =>
                    RegExp(r'title=([^:]+)::').firstMatch(l)?.group(1),
              )
              .toList();
      expect(
        titles(r),
        equals(<String?>['Mutant not detected', 'Mutant not infected']),
      );
      final diff = report(
        <ReportEntry>[
          for (final e in entries)
            ReportEntry(
              mutant: e.mutant,
              status: e.status,
              source: e.source,
              killedBy: e.killedBy,
              coveredBy: e.coveredBy,
              reason: e.reason,
              focus: ReportFocus.diff,
            ),
        ],
        scope: ReportScope.diff,
        score: 0,
        executed: 2,
      );
      expect(
        titles(diff),
        equals(<String?>[
          'Mutant not detected',
          'Mutant not infected',
          'Mutant not reached',
        ]),
      );
      final critical = report(
        entries,
        score: 0,
        executed: 2,
        criticalMutants: <String>['k0', 'k1', 'k2'],
      );
      expect(
        titles(critical),
        equals(<String?>[
          'Critical mutant not detected',
          'Critical mutant not infected',
          'Critical mutant not reached',
        ]),
      );
      final criticalLines = formatAnnotations(critical, '/p').split('\n');
      expect(
        criticalLines.every((String l) => l.startsWith('::error ')),
        isTrue,
      );
    });

    test('annotation properties and messages round trip independently', () {
      const path = 'test/a,: %0A\r\n_test.dart';
      final output = formatAnnotations(
        report([]),
        '/p',
        extras: const ReportExtras(uncollectedTests: [path]),
      );
      final match = RegExp(
        r'^::warning file=([^,:]+),title=Test file not collected::(.*)$',
      ).firstMatch(output)!;
      expect(Uri.decodeComponent(match[1]!), path);
      expect(Uri.decodeComponent(match[2]!), uncollectedMessage(path));
      expect(match[2], contains('a,:'));
    });

    test('annotates child-process gaps and prefixes warnings', () {
      final r = report(
        <ReportEntry>[entry(0, MutantStatus.survived, line: 2)],
        childProcessMutants: <String>['k0'],
      );
      const extras = ReportExtras(
        uncollectedTests: <String>['test/x_test.dart'],
        skippedTests: <SkippedTest>[
          SkippedTest(file: 'test/y_test.dart', line: 4, text: 'it.skip('),
        ],
      );
      final lines = formatAnnotations(r, '/p', extras: extras).split('\n');
      expect(lines, hasLength(3));
      expect(lines[0], startsWith('::warning file=test/x_test.dart'));
      expect(lines[1], startsWith('::warning file=test/y_test.dart,line=4'));
      expect(
        lines[2],
        contains('(possibly reached in a child process; if equivalent:'),
      );
    });

    test('skips entries without a gap', () {
      final r = report(<ReportEntry>[entry(0, MutantStatus.killed)]);
      expect(formatAnnotations(r, '/p'), isEmpty);
    });
  });
}
