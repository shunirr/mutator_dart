import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart';
import 'package:mutator_dart/src/report/text_report.dart';
import 'package:mutator_dart/src/report/workflow_findings.dart';
import 'package:test/test.dart';

ReportEntry makeEntry(
  String key,
  MutantStatus status, {
  ReportFocus? focus,
  String? reason,
  String file = '/p/lib/a.dart',
  int line = 1,
}) => ReportEntry(
  mutant: Mutant(
    key: key,
    file: file,
    mutator: 'EqualityOperator',
    range: Range(start: line, end: line + 1),
    location: Location(
      start: Position(line: line, column: 0),
      end: Position(line: line, column: 1),
    ),
    original: 'a < b',
    replacement: 'a <= b',
    scope: Scope(
      id: 'f',
      hash: 'h',
      range: Range(start: 0, end: line + 1),
      location: Location(
        start: const Position(line: 1, column: 0),
        end: Position(line: line, column: 1),
      ),
    ),
  ),
  status: status,
  source: ReportSource.run,
  killedBy: const <String>[],
  coveredBy: const <String>[],
  focus: focus,
  reason: reason,
);

Report makeReport(
  List<ReportEntry> entries, {
  ReportScope scope = ReportScope.all,
  List<String>? criticalMutants,
  KillMatrixAnalysis? killMatrix,
}) => Report(
  entries: entries,
  executed: entries.length,
  dryRunFiles: const <String>[],
  score: 0,
  scope: scope,
  durationMs: 1,
  notRun: const NotRunCounts(sampled: 0, budget: 0),
  criticalMutants: criticalMutants,
  killMatrix: killMatrix,
);

void main() {
  group('workflowFindings', () {
    test('reports critical and ordinary gaps and pending critical work', () {
      final report = makeReport(
        <ReportEntry>[
          makeEntry('k1', MutantStatus.survived, reason: 'notInfected'),
          makeEntry('k2', MutantStatus.survived),
          makeEntry('k3', MutantStatus.noCoverage),
          makeEntry('k4', MutantStatus.killed),
          makeEntry('k5', MutantStatus.pending),
          makeEntry('k6', MutantStatus.pending),
          makeEntry('k7', MutantStatus.ignored),
          makeEntry('k8', MutantStatus.survived),
        ],
        criticalMutants: const <String>['k5', 'k8'],
      );
      final findings = workflowFindings(report);
      expect(
        findings.map((WorkflowFinding f) => f.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'kind': 'mutationGap',
            'severity': 'warning',
            'key': 'k1',
            'gap': 'notInfected',
            'message': 'Review this undetected mutant; strengthen a test or record why it is equivalent.',
          },
          <String, Object?>{
            'kind': 'mutationGap',
            'severity': 'warning',
            'key': 'k2',
            'gap': 'notDetected',
            'message': 'Review this undetected mutant; strengthen a test or record why it is equivalent.',
          },
          <String, Object?>{
            'kind': 'mutationGap',
            'severity': 'warning',
            'key': 'k3',
            'gap': 'notReached',
            'message': 'Review this undetected mutant; strengthen a test or record why it is equivalent.',
          },
          <String, Object?>{
            'kind': 'criticalGap',
            'severity': 'error',
            'key': 'k5',
            'gap': 'notRun',
            'message': 'Critical mutant must be detected or explicitly accepted; pending work must run.',
          },
          <String, Object?>{
            'kind': 'criticalGap',
            'severity': 'error',
            'key': 'k8',
            'gap': 'notDetected',
            'message': 'Critical mutant must be detected or explicitly accepted; pending work must run.',
          },
        ]),
      );
    });

    test('with --since reports only focused entries, including rechecks', () {
      final report = makeReport(<ReportEntry>[
        makeEntry('context', MutantStatus.survived),
        makeEntry('diff', MutantStatus.survived, focus: ReportFocus.diff),
        makeEntry(
          'recheck',
          MutantStatus.noCoverage,
          focus: ReportFocus.recheck,
        ),
      ], scope: ReportScope.diff);
      expect(
        workflowFindings(report).map((WorkflowFinding f) => f.key).toList(),
        equals(<String>['diff', 'recheck']),
      );
    });

    test('includes detection regressions with optional previous files', () {
      final findings = workflowFindings(
        makeReport(<ReportEntry>[]),
        extras: const ReportExtras(
          regressions: <RegressionInfo>[
            RegressionInfo(
              key: 'k1',
              status: 'Survived',
              previousKillers: <String>['t1'],
              previousFiles: <String>['f1'],
            ),
            RegressionInfo(
              key: 'k2',
              status: 'NoCoverage',
              previousKillers: <String>[],
            ),
          ],
        ),
      );
      expect(
        findings.map((WorkflowFinding f) => f.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'kind': 'detectionRegression',
            'severity': 'warning',
            'key': 'k1',
            'status': 'Survived',
            'previousKillers': <String>['t1'],
            'previousFiles': <String>['f1'],
            'message': 'Previously detected in unchanged code, now undetected: review the changed tests and their dependencies.',
          },
          <String, Object?>{
            'kind': 'detectionRegression',
            'severity': 'warning',
            'key': 'k2',
            'status': 'NoCoverage',
            'previousKillers': <String>[],
            'message': 'Previously detected in unchanged code, now undetected: review the changed tests and their dependencies.',
          },
        ]),
      );
      expect(findings[1].toJson().containsKey('previousFiles'), isFalse);
    });

    test('reports new tests without kills and unmeasured new tests', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 1, timeout: 0, incomplete: 0),
        tests: 4,
        noKills: const <String>['new#weak'],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
        observations: const <TestObservation>[
          TestObservation(
            test: 'new#weak',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 2,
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
            incomplete: 1,
          ),
          TestObservation(
            test: 'new#strong',
            status: TestObservationStatus.detected,
            kills: 1,
            measured: 1,
            incomplete: 0,
          ),
          TestObservation(
            test: 'old#weak',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
        ],
      );
      final findings = workflowFindings(
        makeReport(<ReportEntry>[], killMatrix: matrix),
        extras: const ReportExtras(
          testChanges: TestChanges(
            added: <String>[
              'new#weak',
              'new#outside',
              'new#incomplete',
              'new#strong',
            ],
            changed: <String>[],
            removed: <String>[],
          ),
        ),
      );
      expect(
        findings.map((WorkflowFinding f) => f.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'kind': 'newTestNoKills',
            'severity': 'warning',
            'test': 'new#weak',
            'measured': 2,
            'message': 'New test detects none of the measured mutants; review its assertions and the enabled mutation rules.',
          },
          <String, Object?>{
            'kind': 'testNotMeasured',
            'severity': 'info',
            'test': 'new#outside',
            'reason': 'notReached',
            'message': 'Detection power is not established by this run; check the selected code, mutation rules and incomplete work.',
          },
          <String, Object?>{
            'kind': 'testNotMeasured',
            'severity': 'info',
            'test': 'new#incomplete',
            'reason': 'incomplete',
            'message': 'Detection power is not established by this run; check the selected code, mutation rules and incomplete work.',
          },
        ]),
      );
    });

    test('handles no extras, no observations, and empty added tests', () {
      expect(workflowFindings(makeReport(<ReportEntry>[])), isEmpty);
      final matrixNoObservations = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 0, timeout: 0, incomplete: 0),
        tests: 0,
        noKills: const <String>[],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      expect(
        workflowFindings(
          makeReport(<ReportEntry>[], killMatrix: matrixNoObservations),
          extras: const ReportExtras(
            testChanges: TestChanges(
              added: <String>['x'],
              changed: <String>[],
              removed: <String>[],
            ),
          ),
        ),
        isEmpty,
      );
      final withObservations = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 0, timeout: 0, incomplete: 0),
        tests: 1,
        noKills: const <String>['t'],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
        observations: const <TestObservation>[
          TestObservation(
            test: 't',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
        ],
      );
      expect(
        workflowFindings(
          makeReport(<ReportEntry>[], killMatrix: withObservations),
          extras: const ReportExtras(),
        ),
        isEmpty,
      );
    });
  });

  group('WorkflowFinding.toJson', () {
    test('includes only present optional fields', () {
      expect(
        const WorkflowFinding(
          kind: 'mutationGap',
          severity: 'warning',
          message: 'm',
        ).toJson(),
        equals(<String, Object?>{
          'kind': 'mutationGap',
          'severity': 'warning',
          'message': 'm',
        }),
      );
      expect(
        const WorkflowFinding(
          kind: 'detectionRegression',
          severity: 'warning',
          message: 'm',
          key: 'k',
          gap: 'notRun',
          test: 't',
          measured: 3,
          reason: 'incomplete',
          status: 'Survived',
          previousKillers: <String>['p'],
          previousFiles: <String>['f'],
        ).toJson(),
        equals(<String, Object?>{
          'kind': 'detectionRegression',
          'severity': 'warning',
          'key': 'k',
          'gap': 'notRun',
          'test': 't',
          'measured': 3,
          'reason': 'incomplete',
          'status': 'Survived',
          'previousKillers': <String>['p'],
          'previousFiles': <String>['f'],
          'message': 'm',
        }),
      );
    });
  });

  group('killMatrixToJson', () {
    test('encodes counts, subsumed, duplicates, and observations', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 2, timeout: 1, incomplete: 3),
        tests: 4,
        noKills: const <String>['n1'],
        subsumed: <SubsumedTest>[
          SubsumedTest(test: 's', kills: 2, by: <String>['a', 'b']),
        ],
        duplicates: <DuplicateTestGroup>[
          DuplicateTestGroup(tests: <String>['d1', 'd2'], kills: 1),
        ],
        observations: const <TestObservation>[
          TestObservation(
            test: 'o',
            status: TestObservationStatus.incomplete,
            kills: 1,
            measured: 2,
            incomplete: 3,
          ),
        ],
      );
      expect(
        killMatrixToJson(matrix),
        equals(<String, Object?>{
          'mutants': <String, Object?>{
            'full': 2,
            'timeout': 1,
            'incomplete': 3,
          },
          'tests': 4,
          'noKills': <String>['n1'],
          'subsumed': <Map<String, Object?>>[
            <String, Object?>{
              'test': 's',
              'kills': 2,
              'by': <String>['a', 'b'],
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
              'test': 'o',
              'status': 'incomplete',
              'kills': 1,
              'measured': 2,
              'incomplete': 3,
            },
          ],
        }),
      );
    });

    test('omits observations when not collected', () {
      final matrix = KillMatrixAnalysis(
        mutants: const MatrixMutantCounts(full: 0, timeout: 0, incomplete: 0),
        tests: 0,
        noKills: const <String>[],
        subsumed: const <SubsumedTest>[],
        duplicates: const <DuplicateTestGroup>[],
      );
      final json = killMatrixToJson(matrix);
      expect(json.containsKey('observations'), isFalse);
      expect(
        json['mutants'],
        equals(<String, Object?>{'full': 0, 'timeout': 0, 'incomplete': 0}),
      );
      expect(json['tests'], equals(0));
      expect(json['noKills'], equals(<String>[]));
      expect(json['subsumed'], equals(<Map<String, Object?>>[]));
      expect(json['duplicates'], equals(<Map<String, Object?>>[]));
    });
  });
}
