import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/timeout_retry.dart';
import 'package:test/test.dart' hide TestLocation;

void main() {
  test('normal verdicts do not retry', () async {
    var calls = 0;
    final normal = await runWithTimeoutRetry((options) async {
      calls++;
      return _result(MutantStatus.killed);
    }, const RunMutantOptions(timeoutMs: 1000));
    expect(normal.retried, false);
    expect(calls, 1);
  });

  test('hit-limit timeouts are returned without retry', () async {
    var calls = 0;
    final limited = await runWithTimeoutRetry((options) async {
      calls++;
      return _result(MutantStatus.timeout, timeoutCause: TimeoutCause.hitLimit);
    }, const RunMutantOptions(timeoutMs: 1000));
    expect(limited.retried, false);
    expect(limited.outcome.status, MutantStatus.timeout);
    expect(calls, 1);
  });

  test(
    'wall timeouts retry once with three times the total and stall budget',
    () async {
      final seen = <RunMutantOptions>[];
      final outcomes = <MutantRunResult>[
        _result(
          MutantStatus.timeout,
          timeoutCause: TimeoutCause.time,
          duration: 10,
        ),
        _result(MutantStatus.survived, duration: 25),
      ];
      final retried = await runWithTimeoutRetry((options) async {
        seen.add(options);
        return outcomes[seen.length - 1];
      }, const RunMutantOptions(timeoutMs: 100, stallMs: 30, hitLimit: 9));
      expect(retried.retried, 'timeout');
      expect(retried.outcome.durationMs, 35);
      expect(seen.last.timeoutMs, 300);
      expect(seen.last.stallMs, 90);
      expect(seen.last.hitLimit, 9);
    },
  );

  test('two wall-clock timeouts remain a timeout after one retry', () async {
    var calls = 0;
    final retried = await runWithTimeoutRetry((options) async {
      calls++;
      return _result(MutantStatus.timeout, timeoutCause: TimeoutCause.time);
    }, const RunMutantOptions(timeoutMs: 100));
    expect(calls, 2);
    expect(retried.retried, 'timeout');
    expect(retried.outcome.status, MutantStatus.timeout);
  });

  test(
    'two runtime errors remain confirmed after one same-budget retry',
    () async {
      var calls = 0;
      final retried = await runWithTimeoutRetry((options) async {
        calls++;
        return _result(MutantStatus.runtimeError);
      }, const RunMutantOptions(timeoutMs: 100, stallMs: 50));
      expect(calls, 2);
      expect(retried.retried, 'runtimeError');
      expect(retried.outcome.status, MutantStatus.runtimeError);
      expect(retried.outcome.durationMs, 200);
    },
  );

  test('runtime errors rerun once with the original options and keep the second verdict', () async {
    final seen = <RunMutantOptions>[];
    final outcomes = <MutantRunResult>[
      _result(MutantStatus.runtimeError, duration: 7),
      _result(MutantStatus.killed, duration: 8, killedBy: const <String>['t']),
    ];
    final retried = await runWithTimeoutRetry((options) async {
      seen.add(options);
      return outcomes[seen.length - 1];
    }, const RunMutantOptions(timeoutMs: 500, stallMs: 250, isStatic: true));
    expect(retried.retried, 'runtimeError');
    expect(retried.outcome.status, MutantStatus.killed);
    expect(retried.outcome.killedBy, <String>['t']);
    expect(retried.outcome.durationMs, 15);
    expect(seen, <RunMutantOptions>[
      const RunMutantOptions(timeoutMs: 500, stallMs: 250, isStatic: true),
      const RunMutantOptions(timeoutMs: 500, stallMs: 250, isStatic: true),
    ]);
  });

  test('retry counters track attempts and confirmed causes', () {
    final counts = RetryCounts();
    expect(counts.count(false, MutantStatus.killed), isNull);
    expect(counts.count('timeout', MutantStatus.timeout), contains('3x'));
    expect(counts.count('timeout', MutantStatus.survived), contains('3x'));
    expect(
      counts.count('runtimeError', MutantStatus.runtimeError),
      contains('confirm'),
    );
    expect(
      counts.count('runtimeError', MutantStatus.killed),
      contains('confirm'),
    );
    expect(counts.timeout.toJson(), <String, int>{
      'retried': 2,
      'confirmed': 1,
    });
    expect(counts.runtimeError.toJson(), <String, int>{
      'retried': 2,
      'confirmed': 1,
    });
  });

  test('retry counters do not confirm a different verdict', () {
    final counts = RetryCounts();
    counts.count('timeout', MutantStatus.survived);
    counts.count('runtimeError', MutantStatus.killed);
    expect(counts.timeout.confirmed, 0);
    expect(counts.runtimeError.confirmed, 0);
    counts.count('timeout', MutantStatus.timeout);
    counts.count('runtimeError', MutantStatus.runtimeError);
    expect(counts.timeout.confirmed, 1);
    expect(counts.runtimeError.confirmed, 1);
  });
}

MutantRunResult _result(
  MutantStatus status, {
  TimeoutCause? timeoutCause,
  double duration = 100,
  List<String> killedBy = const <String>[],
}) => MutantRunResult(
  status: status,
  killedBy: killedBy,
  durationMs: duration,
  timeoutCause: timeoutCause,
);
