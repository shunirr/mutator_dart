import 'dart:async';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/cli/progress.dart';
import 'package:test/test.dart';

final class _ManualTimer implements Timer {
  _ManualTimer(this.duration, this.callback);

  final Duration duration;
  final void Function() callback;
  bool _active = true;
  int _tick = 0;

  @override
  void cancel() {
    _active = false;
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;

  void fire() {
    if (!_active) {
      return;
    }
    _tick++;
    callback();
  }
}

void main() {
  group('progress constants and formatting', () {
    test('heartbeat interval and bar limits match the spec', () {
      expect(progressHeartbeatInterval, const Duration(seconds: 15));
      expect(progressRedrawIntervalMs, 100);
      expect(maxProgressBarWidth, 24);
    });

    test('MutationProgress equality, hashCode, and toString', () {
      const a = MutationProgress(
        completed: 3,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      const b = MutationProgress(
        completed: 3,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      const c = MutationProgress(
        completed: 4,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('completed: 3'));
    });

    test('formatProgressLine renders a bar, percent, elapsed, and ETA', () {
      const state = MutationProgress(
        completed: 5,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      final line = formatProgressLine(state, columns: 80);
      expect(line, startsWith('['));
      expect(line, contains('50% 5/10'));
      expect(line, contains('elapsed 2s'));
      expect(line, contains('ETA ~4s'));
      expect(line, endsWith('] 50% 5/10  elapsed 2s  ETA ~4s'));
    });

    test('completed and total are clamped for percent and bar fill', () {
      const over = MutationProgress(
        completed: 30,
        total: 10,
        elapsedMs: 0,
        remainingMs: 0,
      );
      final line = formatProgressLine(over, columns: 120);
      expect(line, contains('100% 10/10'));
      expect(line, isNot(contains('30%')));

      const under = MutationProgress(
        completed: -5,
        total: 10,
        elapsedMs: 0,
        remainingMs: 0,
      );
      expect(formatProgressLine(under, columns: 120), contains('0% 0/10'));

      const empty = MutationProgress(
        completed: 0,
        total: 0,
        elapsedMs: 0,
        remainingMs: 0,
      );
      final emptyLine = formatProgressLine(empty, columns: 120);
      expect(emptyLine, contains('0% 0/0'));
      expect(emptyLine, contains('----------'));
    });

    test('narrow columns omit the bar and truncate the label', () {
      const state = MutationProgress(
        completed: 1,
        total: 2,
        elapsedMs: 1234,
        remainingMs: 5678,
      );
      for (final columns in const <int>[0, 1, 2, 5, 20, 30]) {
        final line = formatProgressLine(state, columns: columns);
        final limit = columns < 2 ? 1 : columns - 1;
        expect(line.length, lessThanOrEqualTo(limit));
        expect(line, isNot(contains('\n')));
      }
      expect(formatProgressLine(state, columns: 20), isNot(startsWith('[')));
    });

    test('a very wide terminal caps the bar width at 24', () {
      const state = MutationProgress(
        completed: 1,
        total: 4,
        elapsedMs: 100,
        remainingMs: 200,
      );
      final line = formatProgressLine(state, columns: 200);
      final close = line.indexOf(']');
      expect(close, equals(25));
      expect(line.substring(0, close), equals('[${'=' * 6}${'-' * 18}'));
    });

    test('percent rounds down and bar fill uses integer division', () {
      const state = MutationProgress(
        completed: 1,
        total: 3,
        elapsedMs: 0,
        remainingMs: 0,
      );
      final line = formatProgressLine(state, columns: 120);
      expect(line, contains('33% 1/3'));
      final brackets = '['.allMatches(line).length;
      expect(brackets, equals(1));
    });

    test('equality compares every field on non-identical instances', () {
      final a = MutationProgress(
        completed: 3,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      final b = MutationProgress(
        completed: 3,
        total: 10,
        elapsedMs: 2000,
        remainingMs: 4000,
      );
      expect(identical(a, b), isFalse);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a == a, isTrue);
      final variants = <MutationProgress>[
        MutationProgress(
          completed: 4,
          total: 10,
          elapsedMs: 2000,
          remainingMs: 4000,
        ),
        MutationProgress(
          completed: 3,
          total: 11,
          elapsedMs: 2000,
          remainingMs: 4000,
        ),
        MutationProgress(
          completed: 3,
          total: 10,
          elapsedMs: 2001,
          remainingMs: 4000,
        ),
        MutationProgress(
          completed: 3,
          total: 10,
          elapsedMs: 2000,
          remainingMs: 4001,
        ),
      ];
      for (final variant in variants) {
        expect(a == variant, isFalse, reason: variant.toString());
      }
    });

    test('exact bar widths react to the column budget', () {
      const state = MutationProgress(
        completed: 1,
        total: 2,
        elapsedMs: 1000,
        remainingMs: 6000,
      );
      expect(
        formatProgressLine(state, columns: 46),
        equals('[=======-------] 50% 1/2  elapsed 1s  ETA ~6s'),
      );
      expect(
        formatProgressLine(state, columns: 36),
        equals('[==--] 50% 1/2  elapsed 1s  ETA ~6s'),
      );
    });

    test('formatHeartbeat includes completed/total, elapsed, and ETA', () {
      const state = MutationProgress(
        completed: 7,
        total: 9,
        elapsedMs: 65000,
        remainingMs: 125000,
      );
      expect(
        formatHeartbeat(state),
        equals('progress: 7/9, elapsed 1m 5s, ETA ~2m 5s'),
      );
    });
  });

  group('TerminalProgress', () {
    test('draws, throttles incomplete redraws, and ends lines', () {
      final buffer = StringBuffer();
      var now = 1000;
      final progress = TerminalProgress(
        buffer,
        columns: 80,
        clockMs: () => now,
      );
      const half = MutationProgress(
        completed: 1,
        total: 2,
        elapsedMs: 100,
        remainingMs: 100,
      );
      const half2 = MutationProgress(
        completed: 1,
        total: 2,
        elapsedMs: 200,
        remainingMs: 50,
      );
      const done = MutationProgress(
        completed: 2,
        total: 2,
        elapsedMs: 300,
        remainingMs: 0,
      );
      progress.onProgress(half);
      expect(buffer.toString(), contains('\r\u001b[2K'));
      expect(buffer.toString(), contains('50% 1/2'));
      final drawn = buffer.length;
      now = 1050;
      progress.onProgress(half2);
      expect(buffer.length, equals(drawn));
      now = 1100;
      progress.onProgress(half2);
      expect(buffer.length, greaterThan(drawn));
      final beforeDone = buffer.length;
      now = 1101;
      progress.onProgress(done);
      expect(buffer.length, greaterThan(beforeDone));
      expect(buffer.toString(), contains('100% 2/2'));
      final beforeEnd = buffer.length;
      progress.onProgress(null);
      expect(buffer.toString().substring(beforeEnd), equals('\n'));
      final afterEnd = buffer.length;
      progress.onProgress(null);
      expect(buffer.length, equals(afterEnd));
      progress.log('hello');
      expect(buffer.toString(), endsWith('hello\n'));
      progress.log('world');
      expect(buffer.toString(), endsWith('hello\nworld\n'));
    });

    test('fresh progress log emits no leading newline and null is a no-op', () {
      final buffer = StringBuffer();
      final progress = TerminalProgress(buffer, clockMs: () => 0);
      progress.onProgress(null);
      expect(buffer.toString(), isEmpty);
      progress.log('hello');
      expect(buffer.toString(), equals('hello\n'));
      expect(progress.log, isNotNull);
    });

    test('log ends a visible bar line before writing the message', () {
      final buffer = StringBuffer();
      final progress = TerminalProgress(buffer, clockMs: () => 0);
      progress.onProgress(
        const MutationProgress(
          completed: 0,
          total: 4,
          elapsedMs: 0,
          remainingMs: 1000,
        ),
      );
      progress.log('a log line');
      expect(buffer.toString(), contains('\n'));
      expect(buffer.toString(), endsWith('a log line\n'));
    });
  });

  group('ProgressHeartbeat', () {
    test('starts one periodic timer, ticks, and stops idempotently', () {
      final timers = <_ManualTimer>[];
      final logs = <String>[];
      final heartbeat = ProgressHeartbeat(
        log: logs.add,
        message: () => 'beat',
        interval: const Duration(seconds: 15),
        timerFactory: (Duration duration, void Function() callback) {
          final timer = _ManualTimer(duration, callback);
          timers.add(timer);
          return timer;
        },
      );
      expect(heartbeat.isActive, isFalse);
      heartbeat.start();
      expect(heartbeat.isActive, isTrue);
      expect(timers, hasLength(1));
      expect(timers.single.duration, const Duration(seconds: 15));
      heartbeat.start();
      expect(timers, hasLength(1));
      timers.single.fire();
      expect(logs, equals(<String>['beat']));
      heartbeat.tick();
      expect(logs, equals(<String>['beat', 'beat']));
      heartbeat.stop();
      expect(heartbeat.isActive, isFalse);
      expect(timers.single.isActive, isFalse);
      heartbeat.stop();
      heartbeat.start();
      expect(timers, hasLength(2));
      expect(timers.last.isActive, isTrue);
      heartbeat.stop();
    });

    test('stop before start is harmless', () {
      final heartbeat = ProgressHeartbeat(
        log: (_) {},
        message: () => 'x',
        timerFactory: (Duration _, void Function() _) =>
            _ManualTimer(const Duration(seconds: 1), () {}),
      );
      heartbeat.stop();
      expect(heartbeat.isActive, isFalse);
    });
  });

  group('kiri_check PBT invariants', () {
    property(
      'progress lines never exceed the column limit and always terminate',
      () {
        forAll(
          combine4(
            integer(min: 0, max: 500),
            integer(min: 0, max: 500),
            integer(min: 0, max: 500000),
            integer(min: 1, max: 160),
          ),
          ((int completed, int total, int elapsed, int columns) state) {
            final line = formatProgressLine(
              MutationProgress(
                completed: state.$1,
                total: state.$2,
                elapsedMs: state.$3.toDouble(),
                remainingMs: state.$3.toDouble(),
              ),
              columns: state.$4,
            );
            final limit = state.$4 < 2 ? 1 : state.$4 - 1;
            expect(line.length, lessThanOrEqualTo(limit));
            expect(line.contains('\n'), isFalse);
            expect(line.contains('elapsed '), anyOf(isTrue, isFalse));
          },
        );
      },
    );

    property('heartbeat format keeps completed and total in order', () {
      forAll(
        combine2(integer(min: 0, max: 10000), integer(min: 0, max: 10000)),
        ((int completed, int total) values) {
          final text = formatHeartbeat(
            MutationProgress(
              completed: values.$1,
              total: values.$2,
              elapsedMs: 0,
              remainingMs: 0,
            ),
          );
          expect(text, startsWith('progress: ${values.$1}/${values.$2},'));
          expect(text.contains('ETA ~'), isTrue);
        },
      );
    });
  });
}
