import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart';
import 'package:mutator_dart/src/report/mte_report.dart';
import 'package:test/test.dart';

const Set<String> _mteStatuses = <String>{
  'Killed',
  'Survived',
  'NoCoverage',
  'CompileError',
  'RuntimeError',
  'Timeout',
  'Ignored',
  'Pending',
};

void expectValidMteSchema(Map<String, Object?> json) {
  expect(json['schemaVersion'], isA<String>());
  expect(
    RegExp(r'^([1-2])(\.(([1-9]\d*)|0)){0,2}$')
        .hasMatch(json['schemaVersion']! as String),
    isTrue,
  );
  final thresholds = json['thresholds']! as Map<String, Object?>;
  for (final key in const <String>['high', 'low']) {
    final value = thresholds[key];
    expect(value, isA<int>());
    expect(value! as int, inInclusiveRange(0, 100));
  }
  final framework = json['framework']! as Map<String, Object?>;
  expect(framework['name'], isA<String>());
  if (json.containsKey('projectRoot')) {
    expect(json['projectRoot'], isA<String>());
  }
  final files = json['files']! as Map<String, Object?>;
  for (final fileValue in files.values) {
    final file = fileValue! as Map<String, Object?>;
    expect(file['language'], isA<String>());
    expect(file['source'], isA<String>());
    final mutants = file['mutants']! as List<Object?>;
    final encoded = <String>{};
    for (final mutantValue in mutants) {
      final mutant = mutantValue! as Map<String, Object?>;
      expect(mutant['id'], isA<String>());
      expect(mutant['mutatorName'], isA<String>());
      expect(mutant['replacement'], anyOf(isA<String>(), isNull));
      expect(_mteStatuses, contains(mutant['status']));
      final location = mutant['location']! as Map<String, Object?>;
      for (final end in const <String>['start', 'end']) {
        final pos = location[end]! as Map<String, Object?>;
        expect(pos['line'], isA<int>());
        expect(pos['column'], isA<int>());
        expect(pos['line']! as int, greaterThanOrEqualTo(1));
        expect(pos['column']! as int, greaterThanOrEqualTo(1));
      }
      expect(
        encoded.add(jsonEncode(mutant)),
        isTrue,
        reason: 'mutants must be unique items',
      );
      for (final listKey in const <String>['killedBy', 'coveredBy']) {
        if (mutant.containsKey(listKey)) {
          for (final item in mutant[listKey]! as List<Object?>) {
            expect(item, isA<String>());
          }
        }
      }
      if (mutant.containsKey('statusReason')) {
        expect(mutant['statusReason'], isA<String>());
      }
      if (mutant.containsKey('duration')) {
        expect(mutant['duration'], isA<num>());
      }
      if (mutant.containsKey('static')) {
        expect(mutant['static'], isA<bool>());
      }
    }
  }
  final testFiles = json['testFiles'];
  if (testFiles != null) {
    for (final testFileValue in (testFiles as Map<String, Object?>).values) {
      final testFile = testFileValue! as Map<String, Object?>;
      final tests = testFile['tests']! as List<Object?>;
      for (final testValue in tests) {
        final test = testValue! as Map<String, Object?>;
        expect(test['id'], isA<String>());
        expect(test['name'], isA<String>());
      }
    }
  }
}

ReportEntry entry(
  String root,
  String file,
  String key,
  MutantStatus status, {
  ReportSource source = ReportSource.run,
  List<String> killedBy = const <String>[],
  List<String> coveredBy = const <String>[],
  KillAttribution? attribution,
  ReportFocus? focus,
  String? reason,
  String? accepted,
  String? ignored,
  int line = 2,
  int column = 9,
  int endLine = 2,
  int endColumn = 14,
}) => ReportEntry(
  mutant: Mutant(
    key: key,
    file: '$root/$file',
    mutator: 'ArithmeticOperator',
    range: const Range(start: 38, end: 43),
    location: Location(
      start: Position(line: line, column: column),
      end: Position(line: endLine, column: endColumn),
    ),
    original: 'a + b',
    replacement: 'a - b',
    scope: Scope(
      id: 'add',
      hash: 'h',
      range: const Range(start: 0, end: 46),
      location: const Location(
        start: Position(line: 1, column: 0),
        end: Position(line: 3, column: 1),
      ),
    ),
    ignored: ignored,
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

void main() {
  test('mutatorVersion matches pubspec.yaml version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*(\S+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(match?.group(1), mutatorVersion);
  });

  late Directory temp;
  late String root;
  late String source;
  late Report report;

  setUpAll(() {
    temp = Directory.systemTemp.createTempSync('mutator_mte_');
    root = temp.path;
    source = 'int add(int a, int b) {\n  return a + b;\n}\n';
    File('$root/add.dart').writeAsStringSync(source);
    File('$root/util.dart').writeAsStringSync('const x = 1;\n');
    report = Report(
      entries: <ReportEntry>[
        entry(
          root,
          'add.dart',
          'k1',
          MutantStatus.killed,
          killedBy: <String>['add_test.dart#add > sums'],
          coveredBy: <String>[
            'add_test.dart#add > sums',
            'add_test.dart#add > zero',
          ],
        ),
        entry(
          root,
          'add.dart',
          'k2',
          MutantStatus.survived,
          coveredBy: <String>['add_test.dart#add > zero'],
        ),
        entry(
          root,
          'add.dart',
          'k3',
          MutantStatus.ignored,
          source: ReportSource.staticSource,
          ignored: 'disabled by comment',
        ),
        entry(
          root,
          'add.dart',
          'k4',
          MutantStatus.pending,
          source: ReportSource.skipped,
        ),
        entry(
          root,
          'add.dart',
          'k6',
          MutantStatus.survived,
          source: ReportSource.staticSource,
          reason: 'notInfected',
          coveredBy: <String>['add_test.dart#add > zero'],
        ),
        entry(
          root,
          'util.dart',
          'k5',
          MutantStatus.noCoverage,
          source: ReportSource.staticSource,
          line: 1,
          column: 17,
          endLine: 1,
          endColumn: 18,
        ),
      ],
      executed: 2,
      dryRunFiles: const <String>[],
      score: 0.5,
      scope: ReportScope.all,
      durationMs: 10,
      notRun: const NotRunCounts(sampled: 0, budget: 0),
    );
  });

  tearDownAll(() {
    temp.deleteSync(recursive: true);
  });

  group('formatMutationTestingJson', () {
    late Map<String, Object?> json;

    setUp(() {
      json = formatMutationTestingJson(report, root);
    });

    test('only named tests can appear as test IDs in an MTE report', () {
      final attribution = KillAttribution(
        tests: const <String>['add_test.dart#sums'],
        files: const <String>['add_test.dart#other.dart'],
        loadErrors: const <String>['broken.dart'],
      );
      final entries = <ReportEntry>[
        entry(
          root,
          'add.dart',
          'mixed',
          MutantStatus.killed,
          attribution: attribution,
          killedBy: <String>[
            ...attribution.tests,
            ...attribution.files,
            ...attribution.loadErrors,
          ],
        ),
        entry(
          root,
          'add.dart',
          'error',
          MutantStatus.runtimeError,
          killedBy: const <String>['broken.dart'],
        ),
      ];
      final mixed = formatMutationTestingJson(
        Report(
          entries: entries,
          executed: 2,
          dryRunFiles: const <String>[],
          score: 0.5,
          scope: ReportScope.all,
          durationMs: 10,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
        ),
        root,
      );
      final mutants =
          (mixed['files']! as Map<String, Object?>)['add.dart']!
              as Map<String, Object?>;
      expect(
        (mutants['mutants']! as List<Object?>)
            .map((Object? m) => (m! as Map<String, Object?>)['killedBy'])
            .toList(),
        equals(<Object?>[
          <String>['add_test.dart#sums'],
          <String>[],
        ]),
      );
      expect(
        (mixed['testFiles']! as Map<String, Object?>).keys.toList(),
        equals(<String>['add_test.dart']),
      );
      expectValidMteSchema(mixed);
    });

    test('validates against mutation-testing-report-schema v2 rules', () {
      expectValidMteSchema(json);
    });

    test('top-level metadata and thresholds', () {
      expect(json['schemaVersion'], equals('2'));
      expect(
        json['thresholds'],
        equals(<String, Object?>{'high': 80, 'low': 60}),
      );
      expect(json['projectRoot'], equals(root));
      expect(
        json['framework'],
        equals(<String, Object?>{'name': 'mutator', 'version': mutatorVersion}),
      );
      expect(json['comparison'], equals('unavailable'));
      expect(json['findings'], isA<List<Object?>>());
      final custom = formatMutationTestingJson(
        report,
        root,
        thresholds: const Thresholds(high: 90.0, low: 70.5),
      );
      expect(
        custom['thresholds'],
        equals(<String, Object?>{'high': 90, 'low': 70.5}),
      );
      expect(
        (custom['thresholds']! as Map<String, Object?>)['high'],
        isA<int>(),
      );
      expect(
        (custom['thresholds']! as Map<String, Object?>)['low'],
        isA<double>(),
      );
      expect((json['thresholds']! as Map<String, Object?>)['high'], isA<int>());
    });

    test('files keyed by relative path with dart language and source', () {
      final files = json['files']! as Map<String, Object?>;
      expect(
        files.keys.toList()..sort(),
        equals(<String>['add.dart', 'util.dart']),
      );
      expect(
        files['add.dart'],
        isA<Map<String, Object?>>()
            .having(
              (Map<String, Object?> m) => m['language'],
              'language',
              'dart',
            )
            .having((Map<String, Object?> m) => m['source'], 'source', source),
      );
      expect(
        (files['util.dart']! as Map<String, Object?>)['language'],
        equals('dart'),
      );
    });

    test('mutants use 1-based columns and map statuses', () {
      final files = json['files']! as Map<String, Object?>;
      final mutants =
          (files['add.dart']! as Map<String, Object?>)['mutants']!
              as List<Object?>;
      expect(mutants, hasLength(5));
      expect(
        mutants[0],
        equals(<String, Object?>{
          'id': 'k1',
          'mutatorName': 'ArithmeticOperator',
          'replacement': 'a - b',
          'location': <String, Object?>{
            'start': <String, Object?>{'line': 2, 'column': 10},
            'end': <String, Object?>{'line': 2, 'column': 15},
          },
          'status': 'Killed',
          'killedBy': <String>['add_test.dart#add > sums'],
          'coveredBy': <String>[
            'add_test.dart#add > sums',
            'add_test.dart#add > zero',
          ],
        }),
      );
      final survived = mutants[1]! as Map<String, Object?>;
      expect(survived['status'], equals('Survived'));
      expect(survived.containsKey('statusReason'), isFalse);
      final ignored = mutants[2]! as Map<String, Object?>;
      expect(ignored['status'], equals('Ignored'));
      expect(ignored['statusReason'], equals('disabled by comment'));
      final pending = mutants[3]! as Map<String, Object?>;
      expect(pending['status'], equals('Pending'));
      expect(pending.containsKey('statusReason'), isFalse);
      expect(
        mutants[4]! as Map<String, Object?>,
        isA<Map<String, Object?>>()
            .having(
              (Map<String, Object?> m) => m['status'],
              'status',
              'Survived',
            )
            .having(
              (Map<String, Object?> m) => m['statusReason'],
              'statusReason',
              'not infected: no covering test reaches it with a value it changes',
            ),
      );
      final utilMutant =
          ((files['util.dart']! as Map<String, Object?>)['mutants']!
                      as List<Object?>)
                  .single!
              as Map<String, Object?>;
      expect(utilMutant['status'], equals('NoCoverage'));
      expect(
        utilMutant['location'],
        equals(<String, Object?>{
          'start': <String, Object?>{'line': 1, 'column': 18},
          'end': <String, Object?>{'line': 1, 'column': 19},
        }),
      );
    });

    test('accepted mutants carry their reason', () {
      final accepted = formatMutationTestingJson(
        Report(
          entries: <ReportEntry>[
            entry(
              root,
              'add.dart',
              'k9',
              MutantStatus.ignored,
              accepted: 'equivalent',
            ),
          ],
          executed: 0,
          dryRunFiles: const <String>[],
          score: 1,
          scope: ReportScope.all,
          durationMs: 1,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
        ),
        root,
      );
      final mutant =
          ((accepted['files']! as Map<String, Object?>)['add.dart']!
                  as Map<String, Object?>)['mutants']!
              as List<Object?>;
      expect(
        mutant.single,
        isA<Map<String, Object?>>()
            .having(
              (Map<String, Object?> m) => m['status'],
              'status',
              'Ignored',
            )
            .having(
              (Map<String, Object?> m) => m['statusReason'],
              'statusReason',
              'accepted: equivalent',
            ),
      );
    });

    test('mutants proven equivalent by types carry the proof', () {
      final proven = formatMutationTestingJson(
        Report(
          entries: <ReportEntry>[
            entry(
              root,
              'add.dart',
              'k9',
              MutantStatus.ignored,
              reason: 'equivalent: a is never nullish',
            ),
          ],
          executed: 0,
          dryRunFiles: const <String>[],
          score: 1,
          scope: ReportScope.all,
          durationMs: 1,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
        ),
        root,
      );
      final mutant =
          ((proven['files']! as Map<String, Object?>)['add.dart']!
                  as Map<String, Object?>)['mutants']!
              as List<Object?>;
      expect(
        (mutant.single! as Map<String, Object?>)['statusReason'],
        equals('equivalent: a is never nullish'),
      );
    });

    test('counts only selected mutants and keeps out-of-diff rechecks visible as findings', () {
      final entries = <ReportEntry>[
        entry(
          root,
          'add.dart',
          'selected',
          MutantStatus.killed,
          focus: ReportFocus.diff,
          killedBy: const <String>['test.dart#selected'],
        ),
        entry(
          root,
          'add.dart',
          'cached',
          MutantStatus.killed,
          source: ReportSource.reuse,
          killedBy: const <String>['test.dart#cached'],
          coveredBy: const <String>['test.dart#cached'],
        ),
        entry(
          root,
          'util.dart',
          'uncovered',
          MutantStatus.noCoverage,
          source: ReportSource.staticSource,
        ),
        entry(
          root,
          'util.dart',
          'accepted',
          MutantStatus.ignored,
          accepted: 'equivalent',
        ),
        entry(
          root,
          'util.dart',
          'rechecked',
          MutantStatus.survived,
          focus: ReportFocus.recheck,
        ),
      ];
      final scoped = formatMutationTestingJson(
        Report(
          entries: entries,
          executed: 1,
          dryRunFiles: const <String>[],
          score: 0.5,
          scope: ReportScope.diff,
          durationMs: 1,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
        ),
        root,
      );
      final files = scoped['files']! as Map<String, Object?>;
      final mutants = <Map<String, Object?>>[
        for (final file in files.values)
          ...(((file! as Map<String, Object?>)['mutants']! as List<Object?>)
              .cast<Map<String, Object?>>()),
      ];
      expect(
        mutants.map((Map<String, Object?> m) => m['status']).toList(),
        equals(<String>['Killed', 'Pending', 'Pending', 'Pending', 'Pending']),
      );
      expect(
        mutants
            .skip(1)
            .every(
              (Map<String, Object?> m) =>
                  (m['coveredBy']! as List<Object?>).isEmpty &&
                  (m['killedBy']! as List<Object?>).isEmpty,
            ),
        isTrue,
      );
      expect(mutants[3].containsKey('statusReason'), isFalse);
      expect(mutants[4]['statusReason'], contains('Survived'));
      final testFiles = scoped['testFiles']! as Map<String, Object?>;
      final addTests =
          (testFiles['test.dart']! as Map<String, Object?>)['tests']!
              as List<Object?>;
      expect(
        addTests
            .map((Object? t) => (t! as Map<String, Object?>)['name'])
            .toList(),
        equals(<String>['selected']),
      );
      expect(
        (scoped['findings']! as List<Object?>).cast<Map<String, Object?>>(),
        contains(
          isA<Map<String, Object?>>()
              .having(
                (Map<String, Object?> f) => f['kind'],
                'kind',
                'mutationGap',
              )
              .having((Map<String, Object?> f) => f['key'], 'key', 'rechecked'),
        ),
      );
      expectValidMteSchema(scoped);
    });

    test(
      'rechecks keep the critical gap or acceptance reason while pending',
      () {
        final entries = <ReportEntry>[
          entry(
            root,
            'add.dart',
            'gap',
            MutantStatus.survived,
            focus: ReportFocus.recheck,
            reason: 'notInfected',
          ),
          entry(
            root,
            'add.dart',
            'waived',
            MutantStatus.ignored,
            focus: ReportFocus.recheck,
            accepted: 'equivalent for valid inputs',
          ),
        ];
        final scoped = formatMutationTestingJson(
          Report(
            entries: entries,
            executed: 0,
            dryRunFiles: const <String>[],
            score: 0,
            scope: ReportScope.diff,
            durationMs: 1,
            notRun: const NotRunCounts(sampled: 0, budget: 0),
            criticalMutants: const <String>['gap', 'waived'],
          ),
          root,
        );
        final mutants =
            ((scoped['files']! as Map<String, Object?>)['add.dart']!
                    as Map<String, Object?>)['mutants']!
                as List<Object?>;
        final gap = mutants[0]! as Map<String, Object?>;
        final waived = mutants[1]! as Map<String, Object?>;
        expect(gap['status'], equals('Pending'));
        expect(gap['statusReason'], startsWith('critical region:'));
        expect(gap['statusReason'], contains('Survived'));
        expect(gap['statusReason'], contains('not infected'));
        expect(waived['status'], equals('Pending'));
        expect(
          waived['statusReason'],
          contains('accepted: equivalent for valid inputs'),
        );
        final findings = (scoped['findings']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(findings, hasLength(1));
        expect(findings.single['kind'], equals('criticalGap'));
        expect(findings.single['key'], equals('gap'));
      },
    );

    test('critical undetected mutants carry the critical reason with other reasons', () {
      final out = formatMutationTestingJson(
        Report(
          entries: <ReportEntry>[
            entry(
              root,
              'add.dart',
              'k1',
              MutantStatus.survived,
              reason: 'notInfected',
              coveredBy: const <String>['add_test.dart#t'],
            ),
            entry(
              root,
              'add.dart',
              'k2',
              MutantStatus.ignored,
              ignored: 'disabled',
            ),
          ],
          executed: 1,
          dryRunFiles: const <String>[],
          score: 0,
          scope: ReportScope.all,
          durationMs: 1,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
          criticalMutants: const <String>['k1', 'k2'],
        ),
        root,
      );
      final mutants =
          ((out['files']! as Map<String, Object?>)['add.dart']!
                  as Map<String, Object?>)['mutants']!
              as List<Object?>;
      expect(
        (mutants[0]! as Map<String, Object?>)['statusReason'],
        equals(
          'critical region: must be killed or accepted; not infected: no covering test reaches it with a value it changes',
        ),
      );
      // An Ignored accepted/undetected? Ignored is not undetected, so no critical reason.
      expect(
        (mutants[1]! as Map<String, Object?>)['statusReason'],
        equals('disabled'),
      );
    });

    test('lists changed test files the runner did not collect as warnings', () {
      expect(json.containsKey('warnings'), isFalse);
      final warned = formatMutationTestingJson(
        report,
        root,
        extras: const ReportExtras(uncollectedTests: <String>['x_test.dart']),
      );
      final warnings = (warned['warnings']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(warnings, hasLength(1));
      expect(warnings.single['kind'], equals('uncollectedTest'));
      expect(warnings.single['file'], equals('x_test.dart'));
      expect(warnings.single['message'], contains('does not collect'));
    });

    test('mutants possibly reached in a child process say so and warn about spawning tests', () {
      final spawned = formatMutationTestingJson(
        Report(
          entries: report.entries,
          executed: report.executed,
          dryRunFiles: report.dryRunFiles,
          score: report.score,
          scope: report.scope,
          durationMs: report.durationMs,
          notRun: report.notRun,
          childProcessMutants: const <String>['k5'],
        ),
        root,
        extras: const ReportExtras(
          childProcessTests: <ChildProcessTest>[
            ChildProcessTest(
              test: 'cli_test.dart#runs',
              command: 'dart run util.dart',
              entries: <String>['util.dart'],
            ),
          ],
        ),
      );
      final utilMutant =
          (((spawned['files']! as Map<String, Object?>)['util.dart']!
                          as Map<String, Object?>)['mutants']!
                      as List<Object?>)
                  .single!
              as Map<String, Object?>;
      expect(utilMutant['status'], equals('NoCoverage'));
      expect(
        utilMutant['statusReason'],
        contains('possibly reached in a child process'),
      );
      final warnings = (spawned['warnings']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(warnings.single['kind'], equals('childProcessTest'));
      expect(warnings.single['test'], equals('cli_test.dart#runs'));
      expect(warnings.single['command'], equals('dart run util.dart'));
      expect(warnings.single['message'], contains('child process'));
    });

    test('testFiles lists every referenced test once and handles ids without a hash', () {
      expect(
        json['testFiles'],
        equals(<String, Object?>{
          'add_test.dart': <String, Object?>{
            'tests': <Map<String, Object?>>[
              <String, Object?>{
                'id': 'add_test.dart#add > sums',
                'name': 'add > sums',
              },
              <String, Object?>{
                'id': 'add_test.dart#add > zero',
                'name': 'add > zero',
              },
            ],
          },
        }),
      );
      final bare = formatMutationTestingJson(
        Report(
          entries: <ReportEntry>[
            entry(
              root,
              'add.dart',
              'k1',
              MutantStatus.killed,
              killedBy: const <String>['notest', '#only'],
            ),
          ],
          executed: 1,
          dryRunFiles: const <String>[],
          score: 1,
          scope: ReportScope.all,
          durationMs: 1,
          notRun: const NotRunCounts(sampled: 0, budget: 0),
        ),
        root,
      );
      expect(
        bare['testFiles'],
        equals(<String, Object?>{
          '': <String, Object?>{
            'tests': <Map<String, Object?>>[
              <String, Object?>{'id': '#only', 'name': 'only'},
              <String, Object?>{'id': 'notest', 'name': 'notest'},
            ],
          },
        }),
      );
    });

    test('includes comparison, selectionReasons, testChanges, and killMatrix extensions', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 2,
        noKills: const <String>['new#weak'],
        subsumed: <SubsumedTest>[
          SubsumedTest(test: 't1', kills: 1, by: <String>['t2']),
        ],
        duplicates: <DuplicateTestGroup>[
          DuplicateTestGroup(tests: <String>['d1', 'd2'], kills: 1),
        ],
        observations: const <TestObservation>[
          TestObservation(
            test: 'new#weak',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
        ],
      );
      final out = formatMutationTestingJson(
        Report(
          entries: report.entries,
          executed: report.executed,
          dryRunFiles: report.dryRunFiles,
          score: report.score,
          scope: report.scope,
          durationMs: report.durationMs,
          notRun: report.notRun,
          killMatrix: matrix,
        ),
        root,
        extras: const ReportExtras(
          comparison: 'available',
          selectionReasons: <SelectionReason>[
            SelectionReason(key: 'k1', tests: <String>['add_test.dart#sums']),
          ],
          testChanges: TestChanges(
            added: <String>['new#weak'],
            changed: <String>[],
            removed: <String>[],
          ),
        ),
      );
      expect(out['comparison'], equals('available'));
      expect(
        out['selectionReasons'],
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'key': 'k1',
            'reason': 'changedTest',
            'tests': <String>['add_test.dart#sums'],
          },
        ]),
      );
      expect(
        out['testChanges'],
        equals(<String, Object?>{
          'added': <String>['new#weak'],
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
          'tests': 2,
          'noKills': <String>['new#weak'],
          'subsumed': <Map<String, Object?>>[
            <String, Object?>{
              'test': 't1',
              'kills': 1,
              'by': <String>['t2'],
            },
          ],
          'duplicates': <Map<String, Object?>>[
            <String, Object?>{
              'tests': <String>['d1', 'd2'],
              'kills': 1,
            },
          ],
          'observations': <Map<String, Object?>>[
            <String, Object?>{
              'test': 'new#weak',
              'status': 'noKills',
              'kills': 0,
              'measured': 1,
              'incomplete': 0,
            },
          ],
        }),
      );
      expectValidMteSchema(out);
    });
  });

  group('formatHtml', () {
    test('embeds the report and loads mutation-testing-elements from a pinned CDN url', () {
      final json = formatMutationTestingJson(report, root);
      final html = formatHtml(json);
      expect(
        html,
        contains(
          'https://www.unpkg.com/mutation-testing-elements@3.9.0/dist/mutation-test-elements.js',
        ),
      );
      expect(html, contains('integrity="$mteIntegrity"'));
      expect(html, contains('crossorigin="anonymous"'));
      expect(html, contains('referrerpolicy="no-referrer"'));
      expect(html, contains('<mutation-test-report-app'));
      expect(html, contains('"schemaVersion":"2"'));
      expect(html, contains('title-postfix="mutator"'));
    });

    test('escapes < so sources cannot close the script tag', () {
      File('$root/add.dart').writeAsStringSync(
        'const tag = "</script><script>alert(1)</script>";\n',
      );
      try {
        final json = formatMutationTestingJson(report, root);
        ((json['files']! as Map<String, Object?>)['add.dart']!
                as Map<String, Object?>)['source'] =
            '</script><script>alert(1)</script>';
        final html = formatHtml(json);
        expect(html, isNot(contains('</script><script>alert(1)')));
        expect(html, contains(r'\u003c/script>'));
      } finally {
        File('$root/add.dart').writeAsStringSync(source);
      }
    });

    property('PBT: embedded JSON never contains raw < even with script-closing sources', () {
      final pieceArb = constantFrom(const <String>[
        '</script>',
        '<script>',
        '<',
        '>',
        '/script',
        'x',
        '\n',
        '"',
        r'\u003c',
        '🌙',
      ]);
      forAll(list(pieceArb, maxLength: 20), (List<String> pieces) {
        final src = pieces.join();
        final json = <String, Object?>{
          'schemaVersion': '2',
          'files': <String, Object?>{
            'a.dart': <String, Object?>{
              'language': 'dart',
              'source': src,
              'mutants': <Map<String, Object?>>[
                <String, Object?>{
                  'id': 'k',
                  'mutatorName': 'StringLiteral',
                  'replacement': src,
                  'location': <String, Object?>{
                    'start': <String, Object?>{'line': 1, 'column': 1},
                    'end': <String, Object?>{'line': 1, 'column': 2},
                  },
                  'status': 'Survived',
                  'coveredBy': <String>[src],
                  'killedBy': <String>[],
                },
              ],
            },
          },
        };
        final html = formatHtml(json);
        const marker = 'app.report = ';
        final start = html.indexOf(marker) + marker.length;
        final end = html.indexOf(';\n  function updateTheme', start);
        final embedded = html.substring(start, end);
        expect(embedded.contains('<'), isFalse);
        expect(jsonDecode(embedded), equals(json));
      }, maxExamples: 60);
    });
  });
}
