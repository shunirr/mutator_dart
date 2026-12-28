// One tally keeps plan-order reports and settled snapshot results in sync.

import '../core/runner_contract.dart';
import '../core/types.dart';

/// A report-facing verdict with the source and coverage that produced it.
final class TallyEntry {
  TallyEntry({
    required this.mutant,
    required this.status,
    required this.source,
    required List<String> killedBy,
    required List<String> coveredBy,
    this.attribution,
    this.reason,
    this.matrix = false,
  }) : killedBy = List<String>.unmodifiable(killedBy),
       coveredBy = List<String>.unmodifiable(coveredBy);

  final Mutant mutant;
  final MutantStatus status;
  final String source;
  final List<String> killedBy;
  final List<String> coveredBy;
  final KillAttribution? attribution;
  final String? reason;
  final bool matrix;

  TallyEntry copyWith({
    MutantStatus? status,
    String? source,
    List<String>? killedBy,
    List<String>? coveredBy,
    KillAttribution? attribution,
    bool clearAttribution = false,
    String? reason,
    bool clearReason = false,
    bool? matrix,
  }) => TallyEntry(
    mutant: mutant,
    status: status ?? this.status,
    source: source ?? this.source,
    killedBy: killedBy ?? this.killedBy,
    coveredBy: coveredBy ?? this.coveredBy,
    attribution: clearAttribution ? null : attribution ?? this.attribution,
    reason: clearReason ? null : reason ?? this.reason,
    matrix: matrix ?? this.matrix,
  );
}

/// A run entry that has not yet been executed.
final class Job {
  const Job({required this.index, required this.entry});

  final int index;
  final RunPlanEntry entry;
}

/// Counters for mutants left pending by sampling or a time budget.
final class NotRunCounts {
  int sampled = 0;
  int budget = 0;
}

/// Type-check results used to settle mutants without running tests.
final class TypecheckVerdicts {
  TypecheckVerdicts({
    Map<String, String> errors = const <String, String>{},
    Map<String, String> equivalent = const <String, String>{},
    Set<String> unchecked = const <String>{},
  }) : errors = Map<String, String>.unmodifiable(errors),
       equivalent = Map<String, String>.unmodifiable(equivalent),
       unchecked = Set<String>.unmodifiable(unchecked);

  final Map<String, String> errors;
  final Map<String, String> equivalent;
  final Set<String> unchecked;
}

/// Plan verdicts, unsettled jobs, and entries waiting on type checking.
final class ClassifiedPlan {
  const ClassifiedPlan({
    required this.tally,
    required this.jobs,
    required this.notInfected,
    required this.noCoverage,
  });

  final Tally tally;
  final List<Job> jobs;
  final List<int> notInfected;
  final List<int> noCoverage;
}

/// Report entries are indexed by plan order; results append in settle order.
final class Tally {
  final List<TallyEntry?> report = <TallyEntry?>[];
  final List<MutantResult> results = <MutantResult>[];
  final NotRunCounts notRun = NotRunCounts();

  void hold(int index, TallyEntry entry) {
    _ensureIndex(index);
    report[index] = entry;
  }

  void settle(int index, TallyEntry entry, [MutantResult? result]) {
    _ensureIndex(index);
    report[index] = entry;
    results.add(result ?? resultOf(entry));
  }

  void skip(int index, Mutant mutant, List<String> coveredBy) {
    settle(
      index,
      TallyEntry(
        mutant: mutant,
        status: MutantStatus.pending,
        source: 'skipped',
        killedBy: const <String>[],
        coveredBy: coveredBy,
      ),
    );
  }

  void _ensureIndex(int index) {
    if (index < 0) {
      throw RangeError.value(index, 'index');
    }
    while (report.length <= index) {
      report.add(null);
    }
  }
}

/// Snapshot-facing result created from a report entry.
MutantResult resultOf(
  TallyEntry entry, {
  double? durationMs,
  List<String>? coveredBy,
}) => MutantResult(
  key: entry.mutant.key,
  file: entry.mutant.file,
  scopeId: entry.mutant.scope.id,
  scopeHash: entry.mutant.scope.hash,
  status: entry.status,
  killedBy: entry.killedBy,
  attribution: entry.attribution,
  coveredBy: coveredBy ?? entry.coveredBy,
  durationMs: durationMs,
  reason: entry.reason,
  matrix: entry.matrix,
);

/// Failure attribution and kill-matrix marker carried through reuse.
({List<String> killedBy, KillAttribution? attribution, bool matrix}) failuresOf(
  MutantRunResult outcome, {
  bool killMatrix = false,
}) => (
  killedBy: outcome.killedBy,
  attribution: outcome.attribution,
  matrix:
      killMatrix &&
      outcome.status == MutantStatus.killed &&
      outcome.attribution == null,
);

/// Settles plan entries that do not need an execution job.
// mutator-critical
ClassifiedPlan classifyPlan(
  List<PlanEntry> entries,
  Map<String, List<String>> coverage, {
  Map<String, String>? inScope,
  Set<String>? sampled,
}) {
  final tally = Tally();
  final jobs = <Job>[];
  final notInfected = <int>[];
  final noCoverage = <int>[];
  for (var index = 0; index < entries.length; index++) {
    final entry = entries[index];
    final mutant = entry.mutant;
    final coveredBy = List<String>.of(coverage[mutant.key] ?? const []);
    final focus = inScope?[mutant.key];
    final sampledOut =
        sampled != null && !sampled.contains(mutant.key) && focus != 'recheck';
    if ((entry is RunPlanEntry || entry is NotInfectedPlanEntry) &&
        ((inScope != null && focus == null) || sampledOut)) {
      if (inScope == null || focus != null) {
        tally.notRun.sampled++;
      }
      tally.skip(index, mutant, coveredBy);
      continue;
    }
    switch (entry) {
      case IgnoredPlanEntry():
        final ignored = TallyEntry(
          mutant: mutant,
          status: MutantStatus.ignored,
          source: 'static',
          killedBy: const <String>[],
          coveredBy: coveredBy,
        );
        tally.settle(
          index,
          ignored.copyWith(coveredBy: const <String>[]),
          resultOf(ignored, coveredBy: const <String>[]),
        );
      case NoCoveragePlanEntry():
        final held = TallyEntry(
          mutant: mutant,
          status: MutantStatus.noCoverage,
          source: 'static',
          killedBy: const <String>[],
          coveredBy: coveredBy,
        );
        if (inScope != null && focus == null) {
          tally.settle(
            index,
            held.copyWith(coveredBy: const <String>[]),
            resultOf(held, coveredBy: const <String>[]),
          );
        } else {
          noCoverage.add(index);
          tally.hold(index, held);
        }
      case NotInfectedPlanEntry():
        notInfected.add(index);
        tally.hold(
          index,
          TallyEntry(
            mutant: mutant,
            status: MutantStatus.survived,
            source: 'static',
            killedBy: const <String>[],
            coveredBy: coveredBy,
            reason: 'notInfected',
          ),
        );
      case ReusePlanEntry(:final result):
        if (result.status == MutantStatus.noCoverage &&
            (inScope == null || focus != null)) {
          noCoverage.add(index);
          tally.hold(
            index,
            TallyEntry(
              mutant: mutant,
              status: MutantStatus.noCoverage,
              source: 'reuse',
              killedBy: const <String>[],
              coveredBy: coveredBy,
            ),
          );
        } else {
          final reused = TallyEntry(
            mutant: mutant,
            status: result.status,
            source: 'reuse',
            killedBy: result.killedBy,
            attribution: result.attribution,
            coveredBy: coveredBy,
            reason: result.reason,
            matrix: result.matrix,
          );
          tally.settle(
            index,
            reused,
            MutantResult(
              key: result.key,
              file: result.file,
              scopeId: result.scopeId,
              scopeHash: result.scopeHash,
              status: result.status,
              killedBy: result.killedBy,
              attribution: result.attribution,
              coveredBy: coveredBy,
              durationMs: result.durationMs,
              reason: result.reason,
              matrix: result.matrix,
            ),
          );
        }
      case RunPlanEntry():
        jobs.add(Job(index: index, entry: entry));
        tally.hold(
          index,
          TallyEntry(
            mutant: mutant,
            status: MutantStatus.pending,
            source: 'run',
            killedBy: const <String>[],
            coveredBy: coveredBy,
          ),
        );
    }
  }
  return ClassifiedPlan(
    tally: tally,
    jobs: jobs,
    notInfected: notInfected,
    noCoverage: noCoverage,
  );
}

/// Applies compile and equivalence verdicts, retaining unchecked jobs as pending.
void applyTypecheck(
  Tally tally,
  List<Job> jobs,
  List<int> notInfected,
  TypecheckVerdicts verdicts, {
  List<int> noCoverage = const <int>[],
}) {
  ({MutantStatus status, String? reason})? decided(String key) {
    final error = verdicts.errors[key];
    if (error != null) {
      return (
        status: MutantStatus.compileError,
        reason: 'type error: ${error.split('\n').first.trim()}',
      );
    }
    final equivalent = verdicts.equivalent[key];
    if (equivalent != null) {
      return (status: MutantStatus.ignored, reason: equivalent);
    }
    return null;
  }

  for (final index in noCoverage) {
    final entry = tally.report[index]!;
    final verdict = verdicts.unchecked.contains(entry.mutant.key)
        ? null
        : decided(entry.mutant.key);
    final settled = verdict == null
        ? entry
        : entry.copyWith(
            status: verdict.status,
            reason: verdict.reason,
            clearReason: verdict.reason == null,
          );
    tally.settle(index, settled, resultOf(settled, coveredBy: const []));
  }
  for (final index in notInfected) {
    final entry = tally.report[index]!;
    if (verdicts.unchecked.contains(entry.mutant.key)) {
      tally.notRun.budget++;
      tally.skip(index, entry.mutant, entry.coveredBy);
      continue;
    }
    final verdict = decided(entry.mutant.key);
    final settled = verdict == null
        ? entry
        : entry.copyWith(
            status: verdict.status,
            reason: verdict.reason,
            clearReason: verdict.reason == null,
          );
    tally.settle(index, settled);
  }
  for (var index = jobs.length - 1; index >= 0; index--) {
    final job = jobs[index];
    if (verdicts.unchecked.contains(job.entry.mutant.key)) {
      tally.notRun.budget++;
      tally.skip(
        job.index,
        job.entry.mutant,
        tally.report[job.index]!.coveredBy,
      );
      jobs.removeAt(index);
      continue;
    }
    final verdict = decided(job.entry.mutant.key);
    if (verdict == null) {
      continue;
    }
    final previous = tally.report[job.index]!;
    final settled = TallyEntry(
      mutant: job.entry.mutant,
      status: verdict.status,
      source: 'static',
      killedBy: const <String>[],
      coveredBy: previous.coveredBy,
      reason: verdict.reason,
    );
    tally.settle(job.index, settled);
    jobs.removeAt(index);
  }
}
