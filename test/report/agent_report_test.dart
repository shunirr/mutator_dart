import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart';
import 'package:mutator_dart/src/report/agent_report.dart';
import 'package:mutator_dart/src/report/text_report.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;
  late String root;
  late String source;

  setUpAll(() {
    temp = Directory.systemTemp.createTempSync('mutator_agent_');
    root = temp.path;
    source = 'int isAdult(int age) {\n  return age >= 18;\n}\n';
    File('$root/a.dart').writeAsStringSync(source);
    File('$root/big.dart').writeAsStringSync(
      List<String>.generate(500, (int i) => 'line ${i + 1}').join('\n'),
    );
  });

  tearDownAll(() {
    temp.deleteSync(recursive: true);
  });

  Mutant mutant({
    String key = 'k1',
    String? file,
    String mutator = 'EqualityOperator',
    String original = 'age >= 18',
    String replacement = 'age > 18',
    int line = 2,
    int column = 9,
    int endLine = 2,
    int endColumn = 18,
    String scopeId = 'isAdult',
    int scopeStartLine = 1,
    int scopeEndLine = 3,
  }) => Mutant(
    key: key,
    file: file ?? '$root/a.dart',
    mutator: mutator,
    range: Range(
      start: source.indexOf('age >= 18'),
      end: source.indexOf('age >= 18') + 9,
    ),
    location: Location(
      start: Position(line: line, column: column),
      end: Position(line: endLine, column: endColumn),
    ),
    original: original,
    replacement: replacement,
    scope: Scope(
      id: scopeId,
      hash: 'h',
      range: Range(start: 0, end: source.length - 1),
      location: Location(
        start: Position(line: scopeStartLine, column: 0),
        end: Position(line: scopeEndLine, column: 1),
      ),
    ),
  );

  ReportEntry entry(
    MutantStatus status, {
    Mutant? mutantValue,
    ReportSource sourceKind = ReportSource.run,
    ReportFocus? focus,
    String? reason,
    String? accepted,
    List<String> coveredBy = const <String>['a_test.dart#adult'],
    String? key,
    String? scopeId,
  }) => ReportEntry(
    mutant:
        mutantValue ?? mutant(key: key ?? 'k1', scopeId: scopeId ?? 'isAdult'),
    status: status,
    source: sourceKind,
    killedBy: const <String>[],
    coveredBy: coveredBy,
    focus: focus,
    reason: reason,
    accepted: accepted,
  );

  Report report(
    List<ReportEntry> entries, {
    ReportScope scope = ReportScope.all,
    double score = 0,
    int? executed,
    double durationMs = 1,
    Shard? shard,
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
    notRun: const NotRunCounts(sampled: 0, budget: 0),
    shard: shard,
    childProcessMutants: childProcessMutants,
    criticalMutants: criticalMutants,
    killMatrix: killMatrix,
  );

  group('formatAgentReport', () {
    test(
      'one record per undetected mutant with gap, code around it, and fix',
      () {
        final r = report(
          <ReportEntry>[
            entry(
              MutantStatus.survived,
              reason: 'notInfected',
              focus: ReportFocus.diff,
            ),
            entry(
              MutantStatus.killed,
              focus: ReportFocus.diff,
              mutantValue: mutant(key: 'k2'),
            ),
            entry(MutantStatus.survived, key: 'k3'),
          ],
          scope: ReportScope.diff,
          score: 0.5,
          executed: 1,
        );
        const extras = ReportExtras(
          uncollectedTests: <String>['x_test.dart'],
          skippedTests: <SkippedTest>[
            SkippedTest(file: 'x_test.dart', line: 2, text: 'it.skip('),
          ],
        );
        final out = jsonDecode(
          formatAgentReport(r, root, extras: extras),
        ) as Map<String, Object?>;
        expect(out['version'], equals(1));
        expect(out['scope'], equals('diff'));
        expect(out['score'], equals(0.5));
        expect(
          out['counts'],
          equals(<String, Object?>{'Survived': 1, 'Killed': 1}),
        );
        final gaps = (out['gaps']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(gaps, hasLength(1));
        expect(
          gaps.single,
          equals(<String, Object?>{
            'key': 'k1',
            'gap': 'notInfected',
            'file': 'a.dart',
            'line': 2,
            'column': 10,
            'mutator': 'EqualityOperator',
            'original': 'age >= 18',
            'replacement': 'age > 18',
            'scope': <String, Object?>{
              'id': 'isAdult',
              'startLine': 1,
              'endLine': 3,
              'source': source.trimRight(),
            },
            'coveredBy': <String>['a_test.dart#adult'],
            'coveredByCount': 1,
            'fix': _fixContaining('input'),
          }),
        );
        final warnings = (out['warnings']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(warnings, hasLength(2));
        expect(warnings[0]['kind'], equals('uncollectedTest'));
        expect(warnings[0]['file'], equals('x_test.dart'));
        expect(warnings[0]['message'], isA<String>());
        expect(warnings[1]['kind'], equals('skippedTest'));
        expect(warnings[1]['file'], equals('x_test.dart'));
        expect(warnings[1]['line'], equals(2));
        expect(warnings[1]['message'], contains('it.skip('));
      },
    );

    test(
      'counts duplicate statuses and leaves score null when nothing scores',
      () {
        final r = report(<ReportEntry>[
          entry(MutantStatus.survived, key: 'k1'),
          entry(MutantStatus.survived, key: 'k2'),
        ], score: 0);
        final out =
            jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
        expect(out['counts'], equals(<String, Object?>{'Survived': 2}));
        expect(out['score'], equals(0));

        final pending = report(<ReportEntry>[
          entry(MutantStatus.pending, key: 'k1'),
        ], score: 1);
        expect(
          (jsonDecode(formatAgentReport(pending, root))
              as Map<String, Object?>)['score'],
          isNull,
        );
        final diffOutside = report(
          <ReportEntry>[entry(MutantStatus.killed, key: 'k1')],
          scope: ReportScope.diff,
          score: 1,
        );
        expect(
          (jsonDecode(formatAgentReport(diffOutside, root))
              as Map<String, Object?>)['score'],
          isNull,
        );
      },
    );

    test(
      'warns first when tests reached no mutant and includes all warning kinds',
      () {
        final r = report(
          <ReportEntry>[entry(MutantStatus.noCoverage, key: 'k1')],
          score: 0,
          executed: 0,
        );
        const extras = ReportExtras(
          noCoverage: true,
          uncollectedTests: <String>['u_test.dart'],
          skippedTests: <SkippedTest>[
            SkippedTest(file: 's_test.dart', line: 4, text: 'skip'),
          ],
          unknownKeys: <String>['bad'],
          childProcessTests: <ChildProcessTest>[
            ChildProcessTest(
              test: 'cli_test.dart#runs',
              command: 'dart run tool.dart',
              entries: <String>['tool.dart'],
            ),
          ],
        );
        final out = jsonDecode(
          formatAgentReport(r, root, extras: extras),
        ) as Map<String, Object?>;
        final warnings = (out['warnings']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(
          warnings.map((Map<String, Object?> w) => w['kind']).toList(),
          equals(<String>[
            'noCoverage',
            'uncollectedTest',
            'skippedTest',
            'unknownKey',
            'childProcessTest',
          ]),
        );
        expect(
          warnings.first,
          equals(<String, Object?>{
            'kind': 'noCoverage',
            'message': NO_COVERAGE_MESSAGE,
          }),
        );
        expect(warnings[1]['message'], contains('does not collect'));
        expect(warnings[2]['message'], contains('skips a test'));
        expect(warnings[3]['key'], equals('bad'));
        expect(
          warnings[3]['message'],
          equals('--only: no mutant with key bad'),
        );
        expect(warnings[4]['test'], equals('cli_test.dart#runs'));
        expect(warnings[4]['message'], contains('child process'));
      },
    );

    test('workflow findings distinguish critical gaps, regressions and unmeasured new tests', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 3,
        noKills: const <String>['new#weak'],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
        observations: const <TestObservation>[
          TestObservation(
            test: 'new#weak',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
          TestObservation(
            test: 'new#outside',
            status: TestObservationStatus.notReached,
            kills: 0,
            measured: 0,
            incomplete: 0,
          ),
          TestObservation(
            test: 'new#incomplete',
            status: TestObservationStatus.incomplete,
            kills: 0,
            measured: 0,
            incomplete: 3,
          ),
          TestObservation(
            test: 'old#ignored',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
        ],
      );
      final r = report(
        <ReportEntry>[entry(MutantStatus.survived, focus: ReportFocus.diff)],
        scope: ReportScope.diff,
        score: 0,
        executed: 1,
        criticalMutants: const <String>['k1'],
        killMatrix: matrix,
      );
      const extras = ReportExtras(
        testChanges: TestChanges(
          added: <String>['new#weak', 'new#outside', 'new#incomplete'],
          changed: <String>[],
          removed: <String>[],
        ),
        regressions: <RegressionInfo>[
          RegressionInfo(
            key: 'k1',
            status: 'Survived',
            previousKillers: <String>['old#test'],
          ),
        ],
      );
      final out = jsonDecode(
        formatAgentReport(r, root, extras: extras),
      ) as Map<String, Object?>;
      final findings = (out['findings']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        findings,
        containsAll(<Matcher>[
          allOf(
            containsPair('kind', 'criticalGap'),
            containsPair('severity', 'error'),
            containsPair('key', 'k1'),
            containsPair('gap', 'notDetected'),
          ),
          allOf(
            containsPair('kind', 'detectionRegression'),
            containsPair('severity', 'warning'),
            containsPair('key', 'k1'),
            containsPair('status', 'Survived'),
            containsPair('previousKillers', <String>['old#test']),
          ),
          allOf(
            containsPair('kind', 'newTestNoKills'),
            containsPair('severity', 'warning'),
            containsPair('test', 'new#weak'),
            containsPair('measured', 1),
          ),
          allOf(
            containsPair('kind', 'testNotMeasured'),
            containsPair('severity', 'info'),
            containsPair('test', 'new#outside'),
            containsPair('reason', 'notReached'),
          ),
          allOf(
            containsPair('kind', 'testNotMeasured'),
            containsPair('test', 'new#incomplete'),
            containsPair('reason', 'incomplete'),
          ),
        ]),
      );
      expect(
        findings.where((Map<String, Object?> f) => f['test'] == 'old#ignored'),
        isEmpty,
      );
    });

    test('flags gaps possibly reached in a child process and warns about spawning tests', () {
      final r = report(
        <ReportEntry>[
          entry(MutantStatus.noCoverage, key: 'k1'),
          entry(MutantStatus.survived, key: 'k2'),
        ],
        score: 0,
        executed: 1,
        childProcessMutants: const <String>['k1'],
      );
      const extras = ReportExtras(
        childProcessTests: <ChildProcessTest>[
          ChildProcessTest(
            test: 'cli_test.dart#runs',
            command: 'dart run a.dart',
            entries: <String>['a.dart'],
          ),
        ],
      );
      final out = jsonDecode(
        formatAgentReport(r, root, extras: extras),
      ) as Map<String, Object?>;
      final gaps = (out['gaps']! as List<Object?>).cast<Map<String, Object?>>();
      expect(
        gaps
            .map(
              (Map<String, Object?> g) => <Object?>[
                g['key'],
                g['childProcess'],
              ],
            )
            .toList(),
        equals(<Object?>[
          <Object?>['k1', true],
          <Object?>['k2', null],
        ]),
      );
      expect(gaps[1].containsKey('childProcess'), isFalse);
      final warnings = (out['warnings']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(warnings.single['kind'], equals('childProcessTest'));
      expect(warnings.single['test'], equals('cli_test.dart#runs'));
      expect(warnings.single['command'], equals('dart run a.dart'));
      expect(warnings.single['message'], contains('child process'));
    });

    test(
      'marks recheck, critical, simplify flags, and fix guidance per gap',
      () {
        final guard = entry(
          MutantStatus.survived,
          key: 'guard',
          focus: ReportFocus.recheck,
          mutantValue: mutant(
            key: 'guard',
            mutator: 'ConditionalExpression',
            original: 'age >= 18',
            replacement: 'true',
          ),
        );
        final unreached = entry(
          MutantStatus.noCoverage,
          key: 'unreached',
          mutantValue: mutant(
            key: 'unreached',
            mutator: 'ConditionalExpression',
            original: 'age >= 18',
            replacement: 'false',
          ),
        );
        final value = entry(
          MutantStatus.survived,
          key: 'value',
          mutantValue: mutant(key: 'value'),
        );
        final r = report(
          <ReportEntry>[guard, unreached, value],
          score: 0,
          executed: 2,
          criticalMutants: const <String>['guard'],
        );
        final out =
            jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
        final gaps = (out['gaps']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(
          gaps
              .map(
                (Map<String, Object?> g) => <Object?>[g['key'], g['simplify']],
              )
              .toList(),
          equals(<Object?>[
            <Object?>['guard', 'condition'],
            <Object?>['unreached', null],
            <Object?>['value', null],
          ]),
        );
        expect(gaps[0]['recheck'], isTrue);
        expect(gaps[0]['critical'], isTrue);
        expect(gaps[1]['gap'], equals('notReached'));
        expect(gaps[1]['fix'], contains('No test executes this code'));
        expect(gaps[2]['gap'], equals('notDetected'));
        expect(gaps[2]['fix'], contains('assert on the observable result'));
        expect(gaps[0]['fix'], contains('assert on the observable result'));
        expect(gaps[1].containsKey('simplify'), isFalse);
        expect(gaps[2].containsKey('simplify'), isFalse);
      },
    );

    test('long scopes are cut to the lines around the mutant', () {
      final bigMutant = mutant(
        file: '$root/big.dart',
        line: 250,
        column: 0,
        endLine: 250,
        endColumn: 4,
        scopeStartLine: 1,
        scopeEndLine: 500,
      );
      final r = report(<ReportEntry>[
        entry(MutantStatus.survived, mutantValue: bigMutant),
      ], score: 0);
      final out =
          jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
      final scope =
          ((out['gaps']! as List<Object?>).single!
                  as Map<String, Object?>)['scope']!
              as Map<String, Object?>;
      expect(scope['startLine'], equals(210));
      expect(scope['endLine'], equals(290));
      final lines = (scope['source']! as String).split('\n');
      expect(lines.first, equals('line 210'));
      expect(lines.last, equals('line 290'));
    });

    test('scopes of exactly 80 lines are not cut and nearby long scopes are not cut', () {
      final exact = mutant(
        file: '$root/big.dart',
        line: 105,
        column: 0,
        endLine: 105,
        endColumn: 4,
        scopeStartLine: 100,
        scopeEndLine: 180,
      );
      final r = report(<ReportEntry>[
        entry(MutantStatus.survived, mutantValue: exact),
      ], score: 0);
      final out =
          jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
      final scope =
          ((out['gaps']! as List<Object?>).single!
                  as Map<String, Object?>)['scope']!
              as Map<String, Object?>;
      expect(scope['startLine'], equals(100));
      expect(scope['endLine'], equals(180));
      final lines = (scope['source']! as String).split('\n');
      expect(lines.first, equals('line 100'));
      expect(lines.last, equals('line 180'));
    });

    test('scope source is clamped to the file length', () {
      final shortFile = File('$root/short.dart');
      shortFile.writeAsStringSync(
        List<String>.generate(10, (int i) => 's ${i + 1}').join('\n'),
      );
      final m = mutant(
        file: '$root/short.dart',
        line: 5,
        column: 0,
        endLine: 5,
        endColumn: 2,
        scopeStartLine: 1,
        scopeEndLine: 500,
      );
      final r = report(<ReportEntry>[
        entry(MutantStatus.survived, mutantValue: m),
      ], score: 0);
      final out =
          jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
      final scope =
          ((out['gaps']! as List<Object?>).single!
                  as Map<String, Object?>)['scope']!
              as Map<String, Object?>;
      expect(
        scope['source'],
        equals(List<String>.generate(10, (int i) => 's ${i + 1}').join('\n')),
      );
    });

    test(
      'covering tests are capped and those naming the function come first',
      () {
        final coveredBy = <String>[
          for (var i = 0; i < 20; i++) 'other_test.dart#case $i',
          'a_test.dart#isAdult > boundary',
        ];
        final r = report(<ReportEntry>[
          entry(MutantStatus.survived, coveredBy: coveredBy),
        ], score: 0);
        final out =
            jsonDecode(formatAgentReport(r, root)) as Map<String, Object?>;
        final gap =
            (out['gaps']! as List<Object?>).single! as Map<String, Object?>;
        expect(gap['coveredBy'], hasLength(10));
        expect(
          (gap['coveredBy']! as List<Object?>).first,
          equals('a_test.dart#isAdult > boundary'),
        );
        expect(gap['coveredByCount'], equals(21));
        // Dotted scope ids rank by their last segment.
        final dotted = rankTests(<String>[
          'x_test.dart#other',
          'x_test.dart#Class.isAdult works',
        ], 'Class.isAdult');
        expect(dotted.first, equals('x_test.dart#Class.isAdult works'));
        // Top-level scopes do not rank test names.
        expect(
          rankTests(<String>[
            'x_test.dart#top:abc',
            'x_test.dart#other',
          ], '<top:abc>'),
          equals(<String>['x_test.dart#top:abc', 'x_test.dart#other']),
        );
        // Names are matched case-insensitively, and ids without a # use the full id.
        expect(
          rankTests(<String>['x_test.dart#OTHER', 'noHashISADULT'], 'isAdult'),
          equals(<String>['noHashISADULT', 'x_test.dart#OTHER']),
        );
      },
    );

    test('exposes accepted keys that no longer type-check and optional extension fields', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 1,
        noKills: const <String>[],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      final r = report(
        <ReportEntry>[entry(MutantStatus.compileError, key: 'k1')],
        score: 1,
        shard: const Shard(index: 1, total: 2),
        killMatrix: matrix,
      );
      const extras = ReportExtras(
        acceptance: AcceptanceSummary(
          killed: <String>[],
          stale: <String>[],
          compileError: <String>['k1'],
        ),
        comparison: 'available',
        selectionOnly: true,
        selectionReasons: <SelectionReason>[
          SelectionReason(key: 'k1', tests: <String>['t1']),
        ],
        testChanges: TestChanges(
          added: <String>['t1'],
          changed: <String>[],
          removed: <String>[],
        ),
        estimate: RunEstimateInfo(
          durationMs: 123.5,
          workers: 2,
          mutants: 4,
          historySamples: 1,
        ),
      );
      final out = jsonDecode(
        formatAgentReport(r, root, extras: extras),
      ) as Map<String, Object?>;
      expect(
        out['acceptance'],
        equals(<String, Object?>{
          'killed': <String>[],
          'stale': <String>[],
          'compileError': <String>['k1'],
        }),
      );
      expect(out['shard'], equals(<String, Object?>{'index': 1, 'total': 2}));
      expect(
        out['estimate'],
        equals(<String, Object?>{
          'durationMs': 123.5,
          'workers': 2,
          'mutants': 4,
          'historySamples': 1,
        }),
      );
      expect(out['comparison'], equals('available'));
      expect(out['selection'], equals('only'));
      expect(
        out['selectionReasons'],
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'key': 'k1',
            'reason': 'changedTest',
            'tests': <String>['t1'],
          },
        ]),
      );
      expect(
        out['testChanges'],
        equals(<String, Object?>{
          'added': <String>['t1'],
          'changed': <String>[],
          'removed': <String>[],
        }),
      );
      expect(
        out['killMatrix'],
        equals(<String, Object?>{
          'mutants': <String, Object?>{
            'full': 1,
            'timeout': 0,
            'incomplete': 0,
          },
          'tests': 1,
          'noKills': <String>[],
          'subsumed': <Map<String, Object?>>[],
          'duplicates': <Map<String, Object?>>[],
        }),
      );

      final plain = report(<ReportEntry>[
        entry(MutantStatus.killed, key: 'k1'),
      ], score: 1);
      final plainOut =
          jsonDecode(formatAgentReport(plain, root)) as Map<String, Object?>;
      for (final absent in const <String>[
        'shard',
        'estimate',
        'selection',
        'selectionReasons',
        'testChanges',
        'acceptance',
        'killMatrix',
      ]) {
        expect(plainOut.containsKey(absent), isFalse, reason: absent);
      }
      expect(plainOut['comparison'], equals('unavailable'));
      expect(plainOut['findings'], isEmpty);
      expect(plainOut['warnings'], isEmpty);
    });

    test('returns compact single-document JSON', () {
      final text = formatAgentReport(
        report(<ReportEntry>[entry(MutantStatus.killed, key: 'k1')]),
        root,
      );
      expect(text.startsWith('{'), isTrue);
      expect(text.endsWith('}'), isTrue);
      expect(jsonDecode(text), isA<Map<String, Object?>>());
    });

    property('PBT: emits valid single-document JSON with 1-based locations and bounded coveredBy', () {
      final statusArb = constantFrom(const <MutantStatus>[
        MutantStatus.survived,
        MutantStatus.noCoverage,
        MutantStatus.killed,
        MutantStatus.ignored,
        MutantStatus.timeout,
      ]);
      final lineArb = integer(min: 1, max: 500);
      final colArb = integer(min: 0, max: 100);
      final coveredArb = list(
        string(minLength: 0, maxLength: 20),
        maxLength: 25,
      );
      forAll(combine4(statusArb, lineArb, colArb, coveredArb), (
        (MutantStatus, int, int, List<String>) tuple,
      ) {
        final (status, line, column, covered) = tuple;
        final m = mutant(
          file: '$root/big.dart',
          line: line,
          column: column,
          endLine: line,
          endColumn: column + 1,
          scopeStartLine: 1,
          scopeEndLine: line < 500 ? line : 500,
        );
        final r = report(<ReportEntry>[
          entry(status, mutantValue: m, coveredBy: covered),
        ], score: 0);
        final text = formatAgentReport(r, root);
        expect(text.startsWith('{'), isTrue);
        expect(text.endsWith('}'), isTrue);
        final decoded = jsonDecode(text) as Map<String, Object?>;
        expect(decoded['version'], equals(1));
        final gaps = (decoded['gaps']! as List<Object?>)
            .cast<Map<String, Object?>>();
        for (final gap in gaps) {
          expect(gap['line']! as int, greaterThanOrEqualTo(1));
          expect(gap['column']! as int, greaterThanOrEqualTo(1));
          final coveredBy = (gap['coveredBy']! as List<Object?>).cast<String>();
          expect(coveredBy.length, lessThanOrEqualTo(10));
          expect(gap['coveredByCount'], equals(covered.length));
          expect(gap['scope'], isA<Map<String, Object?>>());
          expect(
            ((gap['scope']! as Map<String, Object?>)['startLine']! as int),
            greaterThanOrEqualTo(1),
          );
        }
      }, maxExamples: 80);
    });
  });
}

Matcher _fixContaining(String text) =>
    allOf(isA<String>(), predicate<String>((String s) => s.contains(text)));
