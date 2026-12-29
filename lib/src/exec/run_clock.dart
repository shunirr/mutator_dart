// A mutant's execution budget pauses while test files are still loading.

import 'dart:async';
import 'dart:math' as math;

/// Maximum wall-clock wait for a test file to become executable.
// ignore: constant_identifier_names
const int LOAD_TIMEOUT_MS = 60_000;

/// Budget configuration for one mutant run.
final class RunClockOptions {
  const RunClockOptions({
    required this.timeoutMs,
    required this.stallMs,
    required this.countLoading,
    required this.files,
    this.loadTimeoutMs = LOAD_TIMEOUT_MS,
  });

  final double timeoutMs;
  final double? stallMs;
  final bool countLoading;
  final int files;
  final int loadTimeoutMs;
}

/// Tracks total, stall, and loading deadlines for a single run.
// mutator-critical
final class RunClock {
  RunClock(this.options, {int Function()? nowMicros})
    : _remainingMs = options.timeoutMs,
      _stallRemainingMs = options.stallMs ?? 0,
      _injectedNowMicros = nowMicros {
    if (!options.timeoutMs.isFinite || options.timeoutMs < 0) {
      throw ArgumentError.value(options.timeoutMs, 'timeoutMs');
    }
    if (options.files < 0) {
      throw ArgumentError.value(options.files, 'files');
    }
    _expired = Completer<String>();
    _update();
  }

  final RunClockOptions options;
  final int Function()? _injectedNowMicros;
  final Stopwatch _wallClock = Stopwatch()..start();
  final Set<String> _executing = <String>{};
  final Set<String> _ended = <String>{};
  late final Completer<String> _expired;
  double _remainingMs;
  double _stallRemainingMs;
  int? _runningSinceMicros;
  int? _stallSinceMicros;
  Timer? _total;
  Timer? _stall;
  Timer? _load;
  bool _running = false;
  bool _stopped = false;

  int get _nowMicros =>
      _injectedNowMicros?.call() ?? _wallClock.elapsedMicroseconds;

  /// A read-only view of the timer state for internal conformance tests.
  RunClockObservation get observation => RunClockObservation(
    countLoading: options.countLoading,
    activeFiles: _executing.length,
    endedFiles: _ended.length,
    remainingMs: _remainingNow,
    stallRemainingMs: _stallRemainingNow,
  );

  double get _remainingNow => _running
      ? (_remainingMs - (_nowMicros - _runningSinceMicros!) / 1000).clamp(
          0,
          double.infinity,
        )
      : _remainingMs;

  double get _stallRemainingNow => _stallSinceMicros == null
      ? _stallRemainingMs
      : (_stallRemainingMs - (_nowMicros - _stallSinceMicros!) / 1000).clamp(
          0,
          double.infinity,
        );

  Future<String> get expired => _expired.future;

  /// Resets the stall budget when the runner reports test progress.
  void progress() {
    if (options.stallMs == null) {
      return;
    }
    if (!_running) {
      return;
    }
    if (_stopped) {
      return;
    }
    if (_isExpired) {
      return;
    }
    _stall?.cancel();
    _stall = Timer(
      Duration(milliseconds: _safeDuration(options.stallMs!)),
      _expire,
    );
    _stallRemainingMs = options.stallMs!;
    _stallSinceMicros = _nowMicros;
  }

  /// Marks a test file as loaded and ready to execute.
  void loaded(String file) {
    if (_stopped) {
      return;
    }
    if (_isExpired) {
      return;
    }
    _executing.add(file);
    _update();
  }

  /// Marks a test file as finished.
  void finished(String file) {
    if (_stopped) {
      return;
    }
    if (_isExpired) {
      return;
    }
    _executing.remove(file);
    _ended.add(file);
    _update();
  }

  /// Cancels all deadlines without marking the run expired.
  void stop() {
    if (_running) {
      _remainingMs = _remainingNow;
      _running = false;
      _runningSinceMicros = null;
    }
    _stallRemainingMs = _stallRemainingNow;
    _stallSinceMicros = null;
    _stopped = true;
    _total?.cancel();
    _stall?.cancel();
    _load?.cancel();
  }

  bool get _isExpired => _expired.isCompleted;

  void _update() {
    if (_stopped) {
      return;
    }
    if (_isExpired) {
      return;
    }
    final loading =
        !options.countLoading &&
        _executing.isEmpty &&
        _ended.length < options.files;
    if (loading) {
      if (_running) {
        _remainingMs = _remainingNow;
        _stallRemainingMs = _stallRemainingNow;
        _stallSinceMicros = null;
        _runningSinceMicros = null;
        _running = false;
        _total?.cancel();
        _stall?.cancel();
      }
      _load?.cancel();
      final loadTimeout = math.max(
        options.loadTimeoutMs.toDouble(),
        options.timeoutMs,
      );
      _load = Timer(
        Duration(milliseconds: _safeDuration(loadTimeout)),
        _expire,
      );
      return;
    }
    if (!_running) {
      _load?.cancel();
      _running = true;
      _runningSinceMicros = _nowMicros;
      _total = Timer(
        Duration(milliseconds: _safeDuration(_remainingMs)),
        _expire,
      );
      progress();
    }
  }

  void _expire() {
    if (_isExpired) {
      return;
    }
    if (_stopped) {
      return;
    }
    _total?.cancel();
    _stall?.cancel();
    _load?.cancel();
    _expired.complete('timeout');
  }
}

/// Observable timer values used by the internal production MBT adapter.
final class RunClockObservation {
  const RunClockObservation({
    required this.countLoading,
    required this.activeFiles,
    required this.endedFiles,
    required this.remainingMs,
    required this.stallRemainingMs,
  });

  final bool countLoading;
  final int activeFiles;
  final int endedFiles;
  final double remainingMs;
  final double stallRemainingMs;
}

int _safeDuration(double value) {
  if (!value.isFinite) {
    return 0;
  }
  return value.clamp(0, double.infinity).ceil();
}
