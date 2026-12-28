// The verdict of a mutant run, from what the runner reported: each adapter
// normalizes its runner's report into a RunReport, so every runner decides
// Killed / Timeout / RuntimeError / Survived the same way.

import 'package:meta/meta.dart';

import 'runner_contract.dart';
import 'types.dart';

/// Thrown by instrumented code once a run exceeds its hit limit; adapters
/// report such a run as a Timeout (`timeoutCause: TimeoutCause.hitLimit`).
// TODO(wave4): unify with runtime_template.dart if shared.
const String hitLimitMessage = 'mutator: hit limit reached';

/// Alias matching upstream `HIT_LIMIT_MESSAGE` identifier.
// ignore: constant_identifier_names
const String HIT_LIMIT_MESSAGE = hitLimitMessage;

/// Verdict produced by [classifyRun] before attaching wall-clock duration.
@immutable
final class RunClassification {
  RunClassification({
    required this.status,
    required List<String> killedBy,
    this.attribution,
    this.timeoutCause,
    this.reason,
  }) : killedBy = List<String>.unmodifiable(killedBy);

  final MutantStatus status;
  final List<String> killedBy;
  final KillAttribution? attribution;
  final TimeoutCause? timeoutCause;
  final String? reason;

  /// Combines this verdict with [durationMs] into a [MutantRunResult].
  MutantRunResult toRunResult(double durationMs) => MutantRunResult(
    status: status,
    killedBy: killedBy,
    attribution: attribution,
    durationMs: durationMs,
    timeoutCause: timeoutCause,
    reason: reason,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunClassification &&
          other.status == status &&
          _listEquals(other.killedBy, killedBy) &&
          other.attribution == attribution &&
          other.timeoutCause == timeoutCause &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(
    status,
    Object.hashAll(killedBy),
    attribution,
    timeoutCause,
    reason,
  );

  @override
  String toString() =>
      'RunClassification(status: ${status.wireName}, killedBy: ${killedBy.length})';
}

/// Only named failures identify a test for ranking, reuse or per-test reports.
List<String> killingTests(MutantResult result) {
  if (result.status != MutantStatus.killed) {
    return const <String>[];
  }
  return result.attribution?.tests ?? result.killedBy;
}

/// Classifies a normalized [RunReport] into a [RunClassification].
// mutator-critical
RunClassification classifyRun(RunReport report) {
  final failed = <RunTestReport>[
    for (final t in report.tests)
      if (t.failed && report.selected.contains(t.id)) t,
  ];
  final loadErrors = <String>{for (final e in report.fileErrors) e.file}
      .toList();

  if (failed.isEmpty && loadErrors.isEmpty) {
    if (report.runErrors.isEmpty) {
      return RunClassification(
        status: MutantStatus.survived,
        killedBy: const <String>[],
      );
    }
    return RunClassification(
      status: MutantStatus.runtimeError,
      killedBy: const <String>[],
      reason: 'error: ${_firstLine(report.runErrors.first)}',
    );
  }

  // The hit limit guards against endless loops: a run stopped only by it
  // (in tests, or while loading a test file) is a timeout. Errors outside
  // test files do not decide it.
  bool isHitLimit(List<String> messages) =>
      messages.isNotEmpty &&
      messages.every((String m) => m.contains(hitLimitMessage));

  if (failed.every((RunTestReport t) => isHitLimit(t.messages)) &&
      report.fileErrors.every(
        (FileErrorReport e) => e.message.contains(hitLimitMessage),
      )) {
    return RunClassification(
      status: MutantStatus.timeout,
      timeoutCause: TimeoutCause.hitLimit,
      killedBy: const <String>[],
    );
  }

  // Test files that broke with no test failing: the mutant broke the run, not a test.
  if (failed.isEmpty) {
    final error = report.fileErrors.first;
    return RunClassification(
      status: MutantStatus.runtimeError,
      killedBy: loadErrors,
      reason: 'error: ${error.file}: ${_firstLine(error.message)}',
    );
  }

  final killedBy = <String>{
    for (final t in failed) t.fileOnly ?? t.id,
    ...loadErrors,
  }.toList();

  if (loadErrors.isEmpty &&
      failed.every((RunTestReport t) => t.fileOnly == null)) {
    return RunClassification(status: MutantStatus.killed, killedBy: killedBy);
  }

  final tests = <String>{
    for (final t in failed)
      if (t.fileOnly == null) t.id,
  }.toList();
  final files = <String>{
    for (final t in failed)
      if (t.fileOnly != null) t.fileOnly!,
  }.toList();
  return RunClassification(
    status: MutantStatus.killed,
    killedBy: killedBy,
    attribution: KillAttribution(
      tests: tests,
      files: files,
      loadErrors: loadErrors,
    ),
  );
}

String _firstLine(String message) => message.split('\n').first.trim();

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
