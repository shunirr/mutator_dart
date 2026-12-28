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
  RunClock(this.options) : _remainingMs = options.timeoutMs {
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
  final Set<String> _executing = <String>{};
  final Set<String> _ended = <String>{};
  final Stopwatch _elapsed = Stopwatch();
  late final Completer<String> _expired;
  double _remainingMs;
  Timer? _total;
  Timer? _stall;
  Timer? _load;
  bool _running = false;
  bool _stopped = false;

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
    _stopped = true;
    _total?.cancel();
    _stall?.cancel();
    _load?.cancel();
    _elapsed.stop();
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
        _remainingMs = (_remainingMs - _elapsed.elapsedMicroseconds / 1000)
            .clamp(0, double.infinity);
        _elapsed.stop();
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
      _elapsed
        ..reset()
        ..start();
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
    _elapsed.stop();
    _expired.complete('timeout');
  }
}

int _safeDuration(double value) {
  if (!value.isFinite) {
    return 0;
  }
  return value.clamp(0, double.infinity).ceil();
}
