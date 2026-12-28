// Additive, machine-readable workflow findings and kill-matrix JSON encoding.

import 'package:meta/meta.dart';

import '../core/types.dart';
import '../policy/gate.dart';
import '../policy/kill_matrix.dart';
import 'text_report.dart';

/// A single structured, machine-readable finding for JSON and agent reports.
@immutable
final class WorkflowFinding {
  const WorkflowFinding({
    required this.kind,
    required this.severity,
    required this.message,
    this.key,
    this.gap,
    this.test,
    this.measured,
    this.reason,
    this.status,
    this.previousKillers,
    this.previousFiles,
  });

  /// `criticalGap`, `mutationGap`, `detectionRegression`, `newTestNoKills`,
  /// or `testNotMeasured`.
  final String kind;

  /// `error`, `warning`, or `info`.
  final String severity;

  final String message;
  final String? key;
  final String? gap;
  final String? test;
  final int? measured;
  final String? reason;
  final String? status;
  final List<String>? previousKillers;
  final List<String>? previousFiles;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind,
    'severity': severity,
    if (key != null) 'key': key,
    if (gap != null) 'gap': gap,
    if (test != null) 'test': test,
    if (measured != null) 'measured': measured,
    if (reason != null) 'reason': reason,
    if (status != null) 'status': status,
    if (previousKillers != null) 'previousKillers': previousKillers,
    if (previousFiles != null) 'previousFiles': previousFiles,
    'message': message,
  };
}

/// Builds structured findings for undetected mutants, detection regressions,
/// new tests that kill nothing, and unmeasured test observations.
List<WorkflowFinding> workflowFindings(Report report, {ReportExtras? extras}) {
  final critical = report.criticalMutants?.toSet() ?? const <String>{};
  final findings = <WorkflowFinding>[];
  for (final entry in reported(report)) {
    final key = entry.mutant.key;
    final gap = gapOf(entry);
    final String? reportedGap;
    if (gap != null) {
      reportedGap = gap.wireName;
    } else if (entry.status == MutantStatus.pending && critical.contains(key)) {
      reportedGap = 'notRun';
    } else {
      reportedGap = null;
    }
    if (reportedGap == null) {
      continue;
    }
    final required = critical.contains(key);
    findings.add(
      WorkflowFinding(
        kind: required ? 'criticalGap' : 'mutationGap',
        severity: required ? 'error' : 'warning',
        key: key,
        gap: reportedGap,
        message: required
            ? 'Critical mutant must be detected or explicitly accepted; pending work must run.'
            : 'Review this undetected mutant; strengthen a test or record why it is equivalent.',
      ),
    );
  }
  for (final regression in extras?.regressions ?? const <RegressionInfo>[]) {
    findings.add(
      WorkflowFinding(
        kind: 'detectionRegression',
        severity: 'warning',
        key: regression.key,
        status: regression.status,
        previousKillers: regression.previousKillers,
        previousFiles: regression.previousFiles,
        message: 'Previously detected in unchanged code, now undetected: review the changed tests and their dependencies.',
      ),
    );
  }
  final added = extras?.testChanges?.added.toSet() ?? const <String>{};
  for (final observation
      in report.killMatrix?.observations ?? const <TestObservation>[]) {
    if (!added.contains(observation.test)) {
      continue;
    }
    if (observation.status == TestObservationStatus.noKills) {
      findings.add(
        WorkflowFinding(
          kind: 'newTestNoKills',
          severity: 'warning',
          test: observation.test,
          measured: observation.measured,
          message: 'New test detects none of the measured mutants; review its assertions and the enabled mutation rules.',
        ),
      );
    } else if (observation.status == TestObservationStatus.notReached ||
        observation.status == TestObservationStatus.incomplete) {
      findings.add(
        WorkflowFinding(
          kind: 'testNotMeasured',
          severity: 'info',
          test: observation.test,
          reason: observation.status.wireName,
          message: 'Detection power is not established by this run; check the selected code, mutation rules and incomplete work.',
        ),
      );
    }
  }
  return findings;
}

/// JSON representation of a [KillMatrixAnalysis].
Map<String, Object?> killMatrixToJson(KillMatrixAnalysis k) {
  final observations = k.observations;
  return <String, Object?>{
    'mutants': <String, Object?>{
      'full': k.mutants.full,
      'timeout': k.mutants.timeout,
      'incomplete': k.mutants.incomplete,
    },
    'tests': k.tests,
    'noKills': k.noKills,
    'subsumed': <Map<String, Object?>>[
      for (final s in k.subsumed)
        <String, Object?>{'test': s.test, 'kills': s.kills, 'by': s.by},
    ],
    'duplicates': <Map<String, Object?>>[
      for (final d in k.duplicates)
        <String, Object?>{'tests': d.tests, 'kills': d.kills},
    ],
    if (observations != null)
      'observations': <Map<String, Object?>>[
        for (final o in observations)
          <String, Object?>{
            'test': o.test,
            'status': o.status.wireName,
            'kills': o.kills,
            'measured': o.measured,
            'incomplete': o.incomplete,
          },
      ],
  };
}
