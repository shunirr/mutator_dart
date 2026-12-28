// Interactive TTY progress bar and 15-second stderr heartbeat for long runs.

import 'dart:async';
import 'dart:math' as math;

import '../exec/estimate.dart';

/// Interval between non-interactive heartbeat log lines.
const Duration progressHeartbeatInterval = Duration(seconds: 15);

/// Minimum delay between two redraws of an incomplete progress bar.
const int progressRedrawIntervalMs = 100;

/// Maximum width of the visual progress bar.
const int maxProgressBarWidth = 24;

/// Snapshot of mutation execution progress.
final class MutationProgress {
  const MutationProgress({
    required this.completed,
    required this.total,
    required this.elapsedMs,
    required this.remainingMs,
  });

  final int completed;
  final int total;
  final double elapsedMs;
  final double remainingMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MutationProgress &&
          other.completed == completed &&
          other.total == total &&
          other.elapsedMs == elapsedMs &&
          other.remainingMs == remainingMs;

  @override
  int get hashCode => Object.hash(completed, total, elapsedMs, remainingMs);

  @override
  String toString() => 'MutationProgress(completed: $completed, total: $total)';
}

int _defaultClockMs() => DateTime.now().millisecondsSinceEpoch;

/// Formats one rendered progress line for a terminal of [columns] columns.
///
/// The line never exceeds `max(1, columns - 1)` characters so a trailing cursor
/// has room to wrap without scrolling a blank line.
String formatProgressLine(MutationProgress state, {int columns = 80}) {
  final widthLimit = math.max(1, columns - 1);
  final total = state.total;
  final completed = total <= 0 ? 0 : state.completed.clamp(0, total);
  final percent = total <= 0 ? 0 : (100 * completed) ~/ total;
  final label =
      '$percent% $completed/$total  elapsed ${formatDuration(state.elapsedMs)}  '
      'ETA ~${formatDuration(state.remainingMs)}';
  final barWidth = math.min(maxProgressBarWidth, widthLimit - label.length - 3);
  final filled = barWidth >= 4 && total > 0
      ? (barWidth * completed) ~/ total
      : 0;
  final String bar;
  if (barWidth >= 4) {
    final safeFilled = math.min(filled, barWidth);
    bar = '[${'=' * safeFilled}${'-' * (barWidth - safeFilled)}] ';
  } else {
    bar = '';
  }
  final line = '$bar$label';
  return line.length > widthLimit ? line.substring(0, widthLimit) : line;
}

/// Formats a single heartbeat line written to stderr on non-TTY runs.
String formatHeartbeat(MutationProgress state) =>
    'progress: ${state.completed}/${state.total}, '
    'elapsed ${formatDuration(state.elapsedMs)}, '
    'ETA ~${formatDuration(state.remainingMs)}';

/// Draws an interactive progress bar on a terminal stream.
final class TerminalProgress {
  TerminalProgress(this.stream, {int? columns, int Function()? clockMs})
    : columns = columns ?? 80,
      _clockMs = clockMs ?? _defaultClockMs;

  final StringSink stream;
  int columns;
  final int Function() _clockMs;
  bool _visible = false;
  int _drawnAt = 0;

  /// Ends any currently drawn bar line so normal messages start cleanly.
  void endLine() {
    if (_visible) {
      stream.write('\n');
    }
    _visible = false;
  }

  /// Logs [message] without corrupting the bar line.
  void log(String message) {
    endLine();
    stream.write('$message\n');
  }

  /// Renders [state], or ends the bar when [state] is `null`.
  void onProgress(MutationProgress? state) {
    if (state == null) {
      endLine();
      return;
    }
    final now = _clockMs();
    if (_visible &&
        state.completed != state.total &&
        now - _drawnAt < progressRedrawIntervalMs) {
      return;
    }
    final line = formatProgressLine(state, columns: columns);
    stream.write('\r\u001b[2K$line');
    _visible = true;
    _drawnAt = now;
  }
}

/// Timer factory used by [ProgressHeartbeat]; injectable for tests.
typedef HeartbeatTimerFactory = Timer Function(
  Duration duration,
  void Function() callback,
);

Timer _periodicTimer(Duration duration, void Function() callback) =>
    Timer.periodic(duration, (_) => callback());

/// Periodic heartbeat for non-interactive runs (default interval: 15 seconds).
final class ProgressHeartbeat {
  ProgressHeartbeat({
    required this.log,
    required this.message,
    this.interval = progressHeartbeatInterval,
    HeartbeatTimerFactory? timerFactory,
  }) : _timerFactory = timerFactory ?? _periodicTimer;

  final void Function(String message) log;
  final String Function() message;
  final Duration interval;
  final HeartbeatTimerFactory _timerFactory;
  Timer? _timer;

  bool get isActive => _timer != null;

  /// Emits one heartbeat message immediately.
  void tick() {
    log(message());
  }

  /// Starts periodic heartbeats. Calling [start] twice keeps one timer.
  void start() {
    if (_timer != null) {
      return;
    }
    _timer = _timerFactory(interval, tick);
  }

  /// Stops periodic heartbeats if running.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
