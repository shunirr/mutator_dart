// Quality gate and score level evaluation over a mutation Report.

import 'package:meta/meta.dart';

import '../core/types.dart';
import 'config.dart';
import 'critical.dart';
import 'kill_matrix.dart';

/// Score band relative to configured high/low thresholds.
enum ScoreLevel {
  high('high'),
  low('low'),
  danger('danger');

  const ScoreLevel(this.wireName);

  final String wireName;
}

/// Origin of a [ReportEntry] verdict.
enum ReportSource {
  run('run'),
  reuse('reuse'),
  staticSource('static'),
  skipped('skipped');

  const ReportSource(this.wireName);

  final String wireName;
}

/// Selection focus under `--since`.
enum ReportFocus {
  diff('diff'),
  recheck('recheck');

  const ReportFocus(this.wireName);

  final String wireName;
}

/// Overall report evaluation scope (`all` vs `--since`/`--only` `diff`).
enum ReportScope {
  all('all'),
  diff('diff');

  const ReportScope(this.wireName);

  final String wireName;
}

/// Counts of mutants that needed a run but stayed `Pending`.
@immutable
final class NotRunCounts {
  const NotRunCounts({required this.sampled, required this.budget});

  final int sampled;
  final int budget;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotRunCounts &&
          other.sampled == sampled &&
          other.budget == budget;

  @override
  int get hashCode => Object.hash(sampled, budget);
}

/// Single mutant entry inside a [Report].
@immutable
final class ReportEntry {
  ReportEntry({
    required this.mutant,
    required this.status,
    required this.source,
    required List<String> killedBy,
    this.attribution,
    required List<String> coveredBy,
    this.focus,
    this.reason,
    this.accepted,
    this.matrix = false,
  }) : killedBy = List<String>.unmodifiable(killedBy),
       coveredBy = List<String>.unmodifiable(coveredBy);

  final Mutant mutant;
  final MutantStatus status;
  final ReportSource source;
  final List<String> killedBy;
  final KillAttribution? attribution;
  final List<String> coveredBy;
  final ReportFocus? focus;
  final String? reason;
  final String? accepted;
  final bool matrix;

  ReportEntry copyWith({
    Mutant? mutant,
    MutantStatus? status,
    ReportSource? source,
    List<String>? killedBy,
    KillAttribution? attribution,
    bool clearAttribution = false,
    List<String>? coveredBy,
    ReportFocus? focus,
    bool clearFocus = false,
    String? reason,
    bool clearReason = false,
    String? accepted,
    bool clearAccepted = false,
    bool? matrix,
  }) => ReportEntry(
    mutant: mutant ?? this.mutant,
    status: status ?? this.status,
    source: source ?? this.source,
    killedBy: killedBy ?? this.killedBy,
    attribution: clearAttribution ? null : (attribution ?? this.attribution),
    coveredBy: coveredBy ?? this.coveredBy,
    focus: clearFocus ? null : (focus ?? this.focus),
    reason: clearReason ? null : (reason ?? this.reason),
    accepted: clearAccepted ? null : (accepted ?? this.accepted),
    matrix: matrix ?? this.matrix,
  );
}

/// Complete mutation testing report evaluated by gates and reporters.
@immutable
final class Report {
  Report({
    this.shard,
    required List<ReportEntry> entries,
    required this.executed,
    required List<String> dryRunFiles,
    required this.score,
    required this.scope,
    required this.durationMs,
    required this.notRun,
    List<String>? childProcessMutants,
    List<String>? criticalMutants,
    this.killMatrix,
  }) : entries = List<ReportEntry>.unmodifiable(entries),
       dryRunFiles = List<String>.unmodifiable(dryRunFiles),
       childProcessMutants = childProcessMutants == null
           ? null
           : List<String>.unmodifiable(childProcessMutants),
       criticalMutants = criticalMutants == null
           ? null
           : List<String>.unmodifiable(criticalMutants);

  final Shard? shard;
  final List<ReportEntry> entries;
  final int executed;
  final List<String> dryRunFiles;
  final double score;
  final ReportScope scope;
  final double durationMs;
  final NotRunCounts notRun;
  final List<String>? childProcessMutants;
  final List<String>? criticalMutants;
  final KillMatrixAnalysis? killMatrix;

  Report copyWith({
    Shard? shard,
    bool clearShard = false,
    List<ReportEntry>? entries,
    int? executed,
    List<String>? dryRunFiles,
    double? score,
    ReportScope? scope,
    double? durationMs,
    NotRunCounts? notRun,
    List<String>? childProcessMutants,
    bool clearChildProcessMutants = false,
    List<String>? criticalMutants,
    bool clearCriticalMutants = false,
    KillMatrixAnalysis? killMatrix,
    bool clearKillMatrix = false,
  }) => Report(
    shard: clearShard ? null : (shard ?? this.shard),
    entries: entries ?? this.entries,
    executed: executed ?? this.executed,
    dryRunFiles: dryRunFiles ?? this.dryRunFiles,
    score: score ?? this.score,
    scope: scope ?? this.scope,
    durationMs: durationMs ?? this.durationMs,
    notRun: notRun ?? this.notRun,
    childProcessMutants: clearChildProcessMutants
        ? null
        : (childProcessMutants ?? this.childProcessMutants),
    criticalMutants: clearCriticalMutants
        ? null
        : (criticalMutants ?? this.criticalMutants),
    killMatrix: clearKillMatrix ? null : (killMatrix ?? this.killMatrix),
  );
}

/// Maps a `[0.0, 1.0]` mutation [score] to `high`, `low`, or `danger`.
ScoreLevel scoreLevel(double score, Thresholds thresholds) {
  final percent = score * 100;
  return percent >= thresholds.high
      ? ScoreLevel.high
      : percent >= thresholds.low
      ? ScoreLevel.low
      : ScoreLevel.danger;
}

/// The entries [report] reports on: with `--since`, diff + rechecked entries.
List<ReportEntry> reported(Report report) {
  if (report.scope == ReportScope.diff) {
    return report.entries.where((ReportEntry e) => e.focus != null).toList();
  }
  return report.entries;
}

/// The entries the score is computed over: with `--since`, only diff entries.
List<ReportEntry> scorePopulation(Report report) {
  if (report.scope == ReportScope.diff) {
    return report.entries
        .where((ReportEntry e) => e.focus == ReportFocus.diff)
        .toList();
  }
  return report.entries;
}

/// Reasons [report] fails the quality gate (exit 2); empty when it passes.
List<String> qualityGate(
  Report report, {
  required Thresholds thresholds,
  required bool failOnSurvived,
}) {
  final failures = <String>[];
  final percent = report.score * 100;
  final breakAt = thresholds.breakAt;
  if (breakAt != null && percent < breakAt) {
    final breakLabel = breakAt == breakAt.truncateToDouble()
        ? breakAt.toInt().toString()
        : breakAt.toString();
    failures.add(
      'mutation score ${percent.toStringAsFixed(1)}% is below the break threshold $breakLabel%',
    );
  }
  // Possibly reached in a child process: still listed, but not counted.
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  final survived = reported(report)
      .where(
        (ReportEntry e) =>
            e.status == MutantStatus.survived &&
            !childProcess.contains(e.mutant.key),
      )
      .length;
  if (failOnSurvived && survived > 0) {
    failures.add('$survived mutant(s) survived (--fail-on-survived)');
  }
  // Critical regions fail regardless of thresholds and flags, child-process mutants included.
  final critical = criticalSummary(report);
  if (critical != null && critical.undetected.isNotEmpty) {
    failures.add(
      '${critical.undetected.length} undetected mutant(s) in critical regions: each must be killed or accepted',
    );
  }
  if (critical != null && critical.notRun.isNotEmpty) {
    failures.add(
      '${critical.notRun.length} mutant(s) in critical regions not run (--time-budget, --mutants-per-line): each must run',
    );
  }
  return failures;
}
