import 'package:mutator_dart/src/exec/estimate.dart';
import 'package:test/test.dart';

void main() {
  final jobs = <({String key, List<String> tests})>[
    (key: 'a', tests: <String>['test/a.dart#one', 'test/a.dart#two']),
    (key: 'b', tests: <String>['test/b.dart#one']),
  ];
  final durations = <String, num>{
    'test/a.dart#one': 1000,
    'test/a.dart#two': 2000,
    'test/b.dart#one': 4000,
  };

  test(
    'cold estimates include one overhead per file and divide by workers',
    () {
      final plan = estimateWork(
        jobs,
        durations: durations,
        fileOverheadMs: 500,
        workers: 2,
      );
      expect(plan.costs['a'], 3500);
      expect(plan.costs['b'], 4500);
      expect(plan.estimate.durationMs, 4000);
      expect(plan.estimate.historySamples, 0);
    },
  );

  test('historical timings override estimates and observed work scales remaining time', () {
    final plan = estimateWork(
      jobs,
      durations: durations,
      fileOverheadMs: 500,
      workers: 1,
      previous: const <String, num>{'a': 500},
    );
    expect(plan.estimate.durationMs, 5000);
    expect(plan.estimate.historySamples, 1);
    expect(remainingMs(plan, 0, 0), 5000);
    expect(remainingMs(plan, plan.costs['a']!, 1000), 9000);
    expect(remainingMs(plan, plan.totalCostMs, 2000), 0);
  });

  test(
    'skipped typechecked work is removed and does not dilute calibration',
    () {
      final plan = estimateWork(
        jobs,
        durations: durations,
        fileOverheadMs: 0,
        workers: 1,
      );
      expect(remainingMs(plan, 0, 0, 100), 6900);
      expect(remainingMs(plan, 100, 200, 100), 13_600);
    },
  );

  test('empty or invalid work inputs stay finite', () {
    final empty = estimateWork(
      const <({String key, List<String> tests})>[],
      durations: const <String, num>{},
      fileOverheadMs: 0,
      workers: 0,
    );
    expect(empty.estimate.durationMs, 0);
    expect(remainingMs(empty, 0, 0), 0);
    final invalid = estimateWork(
      jobs,
      durations: const <String, num>{},
      fileOverheadMs: double.nan,
      workers: 2,
      previous: const <String, num>{'a': double.nan, 'b': double.infinity},
    );
    expect(remainingMs(invalid, invalid.costs['a']!, 10).isFinite, isTrue);
  });

  test('duration formatting stays readable for long runs', () {
    expect(
      <num>[0, 100, 1500, 90_000, 7_260_000].map(formatDuration).toList(),
      <String>['0s', '<1s', '2s', '1m 30s', '2h 1m'],
    );
  });
}
