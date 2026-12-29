import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:mutator_dart/src/exec/run_clock.dart';
import 'package:test/test.dart';

void main() {
  test('observation reports remaining budgets from monotonic elapsed time', () {
    fakeAsync((async) {
      async.elapse(const Duration(milliseconds: 3));
      final clock = RunClock(
        const RunClockOptions(
          timeoutMs: 10,
          stallMs: 4,
          countLoading: true,
          files: 1,
        ),
        nowMicros: () => async.elapsed.inMicroseconds,
      );

      clock.loaded('a.dart');
      expect(clock.observation.remainingMs, 10);
      expect(clock.observation.stallRemainingMs, 4);

      async.elapse(const Duration(milliseconds: 1));
      expect(clock.observation.remainingMs, 9);
      expect(clock.observation.stallRemainingMs, 3);
      clock.stop();
    });
  });

  test('zero budget and zero files are valid boundary inputs', () async {
    final zeroBudget = RunClock(
      const RunClockOptions(
        timeoutMs: 0,
        stallMs: null,
        countLoading: true,
        files: 0,
      ),
    );
    expect(await zeroBudget.expired, 'timeout');
    expect(
      () => RunClock(
        const RunClockOptions(
          timeoutMs: 1,
          stallMs: null,
          countLoading: false,
          files: -1,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('non-finite and negative total budgets are rejected', () {
    for (final timeoutMs in <double>[double.nan, double.infinity, -1]) {
      expect(
        () => RunClock(
          RunClockOptions(
            timeoutMs: timeoutMs,
            stallMs: null,
            countLoading: false,
            files: 1,
          ),
        ),
        throwsArgumentError,
      );
    }
  });

  test('the execution budget starts after loading and expires once', () async {
    final clock = RunClock(
      const RunClockOptions(
        timeoutMs: 30,
        stallMs: null,
        countLoading: false,
        files: 1,
        loadTimeoutMs: 100,
      ),
    );
    var expired = false;
    unawaited(clock.expired.then((_) => expired = true));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(expired, isFalse);
    clock.loaded('a.dart');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(expired, isTrue);
    clock.stop();
  });

  test(
    'loading between files pauses without refilling the remaining budget',
    () async {
      final clock = RunClock(
        const RunClockOptions(
          timeoutMs: 80,
          stallMs: null,
          countLoading: false,
          files: 2,
          loadTimeoutMs: 100,
        ),
      );
      var expired = false;
      unawaited(clock.expired.then((_) => expired = true));
      clock.loaded('a.dart');
      await Future<void>.delayed(const Duration(milliseconds: 35));
      clock.finished('a.dart');
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(expired, isFalse);
      clock.loaded('b.dart');
      await Future<void>.delayed(const Duration(milliseconds: 55));
      expect(expired, isTrue);
      clock.stop();
    },
  );

  test('a file that never loads still reaches the loading timeout', () async {
    final clock = RunClock(
      const RunClockOptions(
        timeoutMs: 20,
        stallMs: null,
        countLoading: false,
        files: 1,
        loadTimeoutMs: 20,
      ),
    );
    expect(await clock.expired, 'timeout');
  });

  test('countLoading charges time while test files are loading', () async {
    final clock = RunClock(
      const RunClockOptions(
        timeoutMs: 20,
        stallMs: 100,
        countLoading: true,
        files: 1,
      ),
    );
    expect(await clock.expired, 'timeout');
  });

  test(
    'the budget continues while another file executes and after the last file',
    () async {
      final clock = RunClock(
        const RunClockOptions(
          timeoutMs: 90,
          stallMs: null,
          countLoading: false,
          files: 2,
          loadTimeoutMs: 100,
        ),
      );
      var expired = false;
      unawaited(clock.expired.then((_) => expired = true));
      clock
        ..loaded('a.dart')
        ..loaded('b.dart');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      clock.finished('a.dart');
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(expired, isFalse);
      clock.finished('b.dart');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(expired, isTrue);
      clock.stop();
    },
  );

  test(
    'progress resets the stall timer without changing the total budget',
    () async {
      final clock = RunClock(
        const RunClockOptions(
          timeoutMs: 100,
          stallMs: 35,
          countLoading: false,
          files: 1,
        ),
      );
      var expired = false;
      unawaited(clock.expired.then((_) => expired = true));
      clock.loaded('a.dart');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      clock.progress();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(expired, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(expired, isTrue);
      clock.stop();
    },
  );

  test('a stopped clock never expires', () async {
    final clock = RunClock(
      const RunClockOptions(
        timeoutMs: 20,
        stallMs: 20,
        countLoading: false,
        files: 1,
      ),
    );
    var expired = false;
    unawaited(clock.expired.then((_) => expired = true));
    clock
      ..loaded('a.dart')
      ..stop()
      ..finished('a.dart')
      ..loaded('b.dart');
    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(expired, isFalse);
  });

  test('progress without a stall budget is a no-op', () async {
    final clock = RunClock(
      const RunClockOptions(
        timeoutMs: 30,
        stallMs: null,
        countLoading: false,
        files: 1,
      ),
    );
    clock.loaded('a.dart');
    expect(clock.progress, returnsNormally);
    expect(await clock.expired, 'timeout');
  });

  test(
    'a longer load allowance is honored while the test file is pending',
    () async {
      final clock = RunClock(
        const RunClockOptions(
          timeoutMs: 20,
          stallMs: null,
          countLoading: false,
          files: 1,
          loadTimeoutMs: 45,
        ),
      );
      var expired = false;
      unawaited(clock.expired.then((_) => expired = true));
      await Future<void>.delayed(const Duration(milliseconds: 25));
      expect(expired, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(expired, isTrue);
    },
  );
}
