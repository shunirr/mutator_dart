// Retries distinguish machine slowness from hit-limit loops and flaky errors.

import '../core/runner_contract.dart';
import '../core/types.dart';

/// Multiplier for a wall-clock timeout retry.
// ignore: constant_identifier_names
const double RETRY_FACTOR = 3;

/// The final verdict and the reason a retry was made, if any.
final class TimeoutRetryResult {
  const TimeoutRetryResult({required this.outcome, required this.retried});

  final MutantRunResult outcome;
  final Object retried;
}

/// Runs a second attempt for timeouts and runtime errors, with adjusted policy.
// mutator-critical
Future<TimeoutRetryResult> runWithTimeoutRetry(
  Future<MutantRunResult> Function(RunMutantOptions options) run,
  RunMutantOptions options,
) async {
  final first = await run(options);
  if (first.status == MutantStatus.runtimeError) {
    final second = await run(options);
    return TimeoutRetryResult(
      outcome: _withDuration(second, first.durationMs + second.durationMs),
      retried: 'runtimeError',
    );
  }
  if (first.status != MutantStatus.timeout ||
      first.timeoutCause == TimeoutCause.hitLimit) {
    return TimeoutRetryResult(outcome: first, retried: false);
  }
  final second = await run(
    RunMutantOptions(
      timeoutMs: options.timeoutMs * RETRY_FACTOR,
      stallMs: options.stallMs == null ? null : options.stallMs! * RETRY_FACTOR,
      isStatic: options.isStatic,
      hitLimit: options.hitLimit,
      earlyExit: options.earlyExit,
    ),
  );
  return TimeoutRetryResult(
    outcome: _withDuration(second, first.durationMs + second.durationMs),
    retried: 'timeout',
  );
}

/// Counts attempted retries and those whose cause was confirmed.
final class TimeoutRetries {
  int retried = 0;
  int confirmed = 0;

  Map<String, int> toJson() => <String, int>{
    'retried': retried,
    'confirmed': confirmed,
  };
}

/// Retry counters grouped by original cause.
final class RetryCounts {
  final TimeoutRetries timeout = TimeoutRetries();
  final TimeoutRetries runtimeError = TimeoutRetries();

  /// Records one retry and returns its report message, if one ran.
  String? count(Object retried, MutantStatus status) {
    if (retried == 'timeout') {
      timeout.retried++;
      if (status == MutantStatus.timeout) {
        timeout.confirmed++;
      }
      return 'timed out, re-ran with ${RETRY_FACTOR.toInt()}x the budget';
    }
    if (retried == 'runtimeError') {
      runtimeError.retried++;
      if (status == MutantStatus.runtimeError) {
        runtimeError.confirmed++;
      }
      return 'runtime error, re-ran to confirm it';
    }
    return null;
  }
}

MutantRunResult _withDuration(MutantRunResult outcome, double durationMs) =>
    MutantRunResult(
      status: outcome.status,
      killedBy: outcome.killedBy,
      attribution: outcome.attribution,
      durationMs: durationMs,
      timeoutCause: outcome.timeoutCause,
      reason: outcome.reason,
    );
