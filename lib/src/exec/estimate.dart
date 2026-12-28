// Wall-time estimates combine test history, file startup cost, and observed work.

import 'dart:math' as math;

import '../core/runner_contract.dart';
import '../core/sample.dart';

/// Approximate mutant execution wall time, excluding setup and type checking.
final class RunEstimate {
  const RunEstimate({
    required this.durationMs,
    required this.workers,
    required this.mutants,
    required this.historySamples,
  });

  final double durationMs;
  final int workers;
  final int mutants;
  final int historySamples;
}

/// Work totals and per-mutant costs used for progress estimates.
final class WorkEstimate {
  const WorkEstimate({
    required this.estimate,
    required this.costs,
    required this.totalCostMs,
  });

  final RunEstimate estimate;
  final Map<String, double> costs;
  final double totalCostMs;
}

/// Estimates queued work using historical mutant timings when available.
WorkEstimate estimateWork(
  List<({String key, List<String> tests})> jobs, {
  required Map<String, num> durations,
  required num fileOverheadMs,
  required int workers,
  Map<String, num>? previous,
}) {
  final costs = <String, double>{};
  var historySamples = 0;
  final overhead = fileOverheadMs.isFinite
      ? math.max(0, fileOverheadMs.toDouble())
      : 0.0;
  for (final job in jobs) {
    final known = previous?[job.key];
    final historical = known != null && known.isFinite && known > 0;
    if (historical) {
      historySamples++;
    }
    final files = <String>{for (final test in job.tests) testFileOf(test)}
        .length;
    final measured = historical
        ? known.toDouble()
        : estimatedCost(job.tests, durations) + overhead * files;
    costs[job.key] = math.max(1, measured.isFinite ? measured : 1).toDouble();
  }
  final safeWorkers = math.max(1, workers);
  final totalCostMs = costs.values.fold<double>(0, (sum, value) => sum + value);
  return WorkEstimate(
    costs: Map<String, double>.unmodifiable(costs),
    totalCostMs: totalCostMs,
    estimate: RunEstimate(
      durationMs: totalCostMs / safeWorkers,
      workers: safeWorkers,
      mutants: jobs.length,
      historySamples: historySamples,
    ),
  );
}

/// Estimates pending wall time after removing skipped work and calibrating runs.
double remainingMs(
  WorkEstimate plan,
  double completedCostMs,
  double observedWorkMs, [
  double skippedCostMs = 0,
]) {
  final remaining = math.max(
    0,
    plan.totalCostMs - completedCostMs - skippedCostMs,
  );
  final scale = completedCostMs > 0 && observedWorkMs > 0
      ? observedWorkMs / completedCostMs
      : 1.0;
  return remaining * scale / plan.estimate.workers;
}

/// Formats milliseconds as a compact human-readable duration.
String formatDuration(num milliseconds) {
  if (!milliseconds.isFinite || milliseconds <= 0) {
    return '0s';
  }
  if (milliseconds < 1000) {
    return '<1s';
  }
  final seconds = (milliseconds / 1000).ceil();
  if (seconds < 60) {
    return '${seconds}s';
  }
  final minutes = seconds ~/ 60;
  if (minutes < 60) {
    return '${minutes}m ${seconds % 60}s';
  }
  return '${minutes ~/ 60}h ${minutes % 60}m';
}
