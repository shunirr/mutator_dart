// Per-file shard splitting and concurrent work-stealing execution.

import '../core/runner_contract.dart';
import '../core/types.dart';

/// Splits an expensive test set into file-preserving, target-sized shards.
List<List<String>> splitByFile(
  List<String> tests,
  Map<String, num> durations,
  num targetMs,
) {
  num cost(Iterable<String> values) =>
      values.fold<num>(0, (sum, test) => sum + (durations[test] ?? 0));

  if (cost(tests) <= targetMs) {
    return <List<String>>[List<String>.of(tests)];
  }
  final byFile = <String, List<String>>{};
  for (final test in tests) {
    (byFile[testFileOf(test)] ??= <String>[]).add(test);
  }
  final shards = <List<String>>[];
  var current = <String>[];
  for (final group in byFile.values) {
    if (current.isNotEmpty && cost(current) + cost(group) > targetMs) {
      shards.add(current);
      current = <String>[];
    }
    current.addAll(group);
  }
  if (current.isNotEmpty) {
    shards.add(current);
  }
  return shards;
}

/// Job shape consumed by [runSharded].
abstract interface class ShardedJob {
  List<List<String>> get shards;
}

/// Runs first shards of jobs before helping with their remaining shards.
/// Completed jobs are settled once; jobs cut off by [shouldStop] are returned.
// mutator-critical
Future<List<J>> runSharded<J extends ShardedJob>({
  required int workers,
  required List<J> jobs,
  required Future<MutantRunResult> Function(
    int worker,
    J job,
    List<String> shard,
  )
  run,
  required void Function(J job, MutantRunResult outcome) onDone,
  bool Function()? shouldStop,
  bool allShards = false,
  Future<bool> Function(J job)? precheck,
}) async {
  if (workers < 1) {
    throw ArgumentError.value(workers, 'workers', 'Must be at least 1');
  }
  final state = <_JobState<J>>[for (final job in jobs) _JobState<J>(job)];
  var unstarted = 0;
  var failed = false;

  _JobState<J>? take() {
    if (failed || (shouldStop?.call() ?? false)) {
      return null;
    }
    if (unstarted < state.length) {
      return state[unstarted++];
    }
    for (final item in state) {
      if (item.next > 0 &&
          !item.settled &&
          !item.checking &&
          item.next < item.job.shards.length) {
        return item;
      }
    }
    return null;
  }

  void settle(_JobState<J> item, MutantRunResult outcome) {
    if (item.settled) {
      return;
    }
    item.settled = true;
    onDone(item.job, _withDuration(outcome, item.durationMs));
  }

  Future<void> work(int worker) async {
    try {
      for (var item = take(); item != null; item = take()) {
        if (item.next == 0 && precheck != null) {
          item.checking = true;
          item.next = 1;
          final decided = await precheck(item.job);
          item.checking = false;
          item.next = 0;
          if (decided) {
            item.settled = true;
            continue;
          }
          if (shouldStop?.call() ?? false) {
            continue;
          }
        }
        final index = item.next++;
        if (index >= item.job.shards.length) {
          continue;
        }
        item.running++;
        final outcome = await run(worker, item.job, item.job.shards[index]);
        item.running--;
        if (item.settled) {
          continue;
        }
        item.durationMs += outcome.durationMs;
        item.outcomes[index] = outcome;
        final decisive = allShards
            ? outcome.status == MutantStatus.timeout
            : outcome.status != MutantStatus.survived;
        if (decisive) {
          settle(item, outcome);
        } else if (item.next >= item.job.shards.length && item.running == 0) {
          settle(item, allShards ? _combine(item.outcomes) : outcome);
        }
      }
    } on Object {
      failed = true;
      rethrow;
    }
  }

  final futures = <Future<void>>[
    for (var worker = 0; worker < workers; worker++) work(worker),
  ];
  Object? failure;
  StackTrace? failureStack;
  for (final future in futures) {
    try {
      await future;
    } on Object catch (error, stackTrace) {
      failure ??= error;
      failureStack ??= stackTrace;
    }
  }
  if (failure != null) {
    Error.throwWithStackTrace(failure, failureStack!);
  }
  return <J>[
    for (final item in state)
      if (!item.settled) item.job,
  ];
}

final class _JobState<J extends ShardedJob> {
  _JobState(this.job);

  final J job;
  int next = 0;
  int running = 0;
  double durationMs = 0;
  bool settled = false;
  bool checking = false;
  final Map<int, MutantRunResult> outcomes = <int, MutantRunResult>{};
}

MutantRunResult _withDuration(MutantRunResult value, double durationMs) =>
    MutantRunResult(
      status: value.status,
      killedBy: value.killedBy,
      attribution: value.attribution,
      durationMs: durationMs,
      timeoutCause: value.timeoutCause,
      reason: value.reason,
    );

MutantRunResult _combine(Map<int, MutantRunResult> indexed) {
  final outcomes = <MutantRunResult>[
    for (final index in indexed.keys.toList()..sort()) indexed[index]!,
  ];
  final status = outcomes.any((value) => value.status == MutantStatus.killed)
      ? MutantStatus.killed
      : outcomes.any((value) => value.status == MutantStatus.runtimeError)
      ? MutantStatus.runtimeError
      : MutantStatus.survived;
  final reason = status == MutantStatus.runtimeError
      ? outcomes.where((value) => value.reason != null).firstOrNull?.reason
      : null;
  List<String> collect(Iterable<String> Function(MutantRunResult) values) =>
      <String>{for (final outcome in outcomes) ...values(outcome)}.toList();

  final killedBy = collect((value) => value.killedBy);
  if (status == MutantStatus.killed &&
      outcomes.any(
        (value) =>
            value.attribution != null ||
            value.status == MutantStatus.runtimeError,
      )) {
    return MutantRunResult(
      status: status,
      killedBy: killedBy,
      durationMs: 0,
      attribution: KillAttribution(
        tests: collect(killingTests),
        files: collect((value) => value.attribution?.files ?? const []),
        loadErrors: collect(
          (value) => value.status == MutantStatus.runtimeError
              ? value.killedBy
              : value.attribution?.loadErrors ?? const [],
        ),
      ),
    );
  }
  return MutantRunResult(
    status: status,
    killedBy: killedBy,
    durationMs: 0,
    reason: reason,
  );
}

List<String> killingTests(MutantRunResult outcome) =>
    outcome.status == MutantStatus.killed
    ? outcome.attribution?.tests ?? outcome.killedBy
    : const <String>[];
