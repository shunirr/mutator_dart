import 'dart:collection';

import 'package:test/test.dart';

void main() {
  test('run clock interleavings pause loading and expire at most once', () {
    for (final countLoading in <bool>[false, true]) {
      final queue = Queue<_ClockState>()
        ..add(_ClockState.initial(countLoading));
      final visited = <String>{};
      var pausedStates = 0;
      var expiredStates = 0;
      while (queue.isNotEmpty) {
        final state = queue.removeFirst();
        if (!visited.add(state.key)) {
          continue;
        }
        _checkClockInvariants(state);
        if (state.loading) {
          pausedStates++;
        }
        if (state.expired) {
          expiredStates++;
        }
        queue.addAll(_clockSteps(state));
      }
      expect(visited.length, greaterThan(10));
      expect(pausedStates, greaterThan(0));
      expect(expiredStates, greaterThan(0));
    }
  });
}

final class _ClockState {
  const _ClockState({
    required this.countLoading,
    required this.loading,
    required this.activeFiles,
    required this.endedFiles,
    required this.remaining,
    required this.stallRemaining,
    required this.loadTicks,
    required this.budgetAtLoad,
    required this.expired,
    required this.expiryCount,
  });

  factory _ClockState.initial(bool countLoading) => _ClockState(
    countLoading: countLoading,
    loading: true,
    activeFiles: 0,
    endedFiles: 0,
    remaining: 3,
    stallRemaining: 2,
    loadTicks: 0,
    budgetAtLoad: 3,
    expired: false,
    expiryCount: 0,
  );

  final bool countLoading;
  final bool loading;
  final int activeFiles;
  final int endedFiles;
  final int remaining;
  final int stallRemaining;
  final int loadTicks;
  final int budgetAtLoad;
  final bool expired;
  final int expiryCount;

  _ClockState copy({
    bool? countLoading,
    bool? loading,
    int? activeFiles,
    int? endedFiles,
    int? remaining,
    int? stallRemaining,
    int? loadTicks,
    int? budgetAtLoad,
    bool? expired,
    int? expiryCount,
  }) => _ClockState(
    countLoading: countLoading ?? this.countLoading,
    loading: loading ?? this.loading,
    activeFiles: activeFiles ?? this.activeFiles,
    endedFiles: endedFiles ?? this.endedFiles,
    remaining: remaining ?? this.remaining,
    stallRemaining: stallRemaining ?? this.stallRemaining,
    loadTicks: loadTicks ?? this.loadTicks,
    budgetAtLoad: budgetAtLoad ?? this.budgetAtLoad,
    expired: expired ?? this.expired,
    expiryCount: expiryCount ?? this.expiryCount,
  );

  String get key =>
      '$countLoading/$loading/$activeFiles/$endedFiles/$remaining/$stallRemaining/$loadTicks/$budgetAtLoad/$expired/$expiryCount';
}

Iterable<_ClockState> _clockSteps(_ClockState state) sync* {
  if (state.expired) {
    return;
  }
  if (state.loading) {
    yield state.copy(
      loading: false,
      activeFiles: state.activeFiles + 1,
      loadTicks: 0,
    );
    if (state.countLoading) {
      final remaining = state.remaining > 0 ? state.remaining - 1 : 0;
      final stall = state.stallRemaining > 0 ? state.stallRemaining - 1 : 0;
      final expired = state.remaining <= 1 || state.stallRemaining <= 1;
      yield state.copy(
        loadTicks: state.loadTicks + 1,
        remaining: remaining,
        stallRemaining: stall,
        expired: expired,
        expiryCount: expired ? 1 : 0,
      );
    } else {
      final loadTicks = state.loadTicks + 1;
      yield state.copy(
        loadTicks: loadTicks,
        expired: loadTicks >= 2,
        expiryCount: loadTicks >= 2 ? 1 : 0,
      );
    }
    return;
  }
  if (state.activeFiles > 0) {
    final activeFiles = state.activeFiles - 1;
    final endedFiles = state.endedFiles + 1;
    final loading = activeFiles == 0 && endedFiles < 2;
    yield state.copy(
      loading: loading,
      activeFiles: activeFiles,
      endedFiles: endedFiles,
      budgetAtLoad: loading ? state.remaining : state.budgetAtLoad,
      loadTicks: loading ? 0 : state.loadTicks,
    );
  }
  yield state.copy(stallRemaining: 2);
  final remaining = state.remaining > 0 ? state.remaining - 1 : 0;
  final stallRemaining = state.stallRemaining > 0
      ? state.stallRemaining - 1
      : 0;
  final expired = state.remaining <= 1 || state.stallRemaining <= 1;
  yield state.copy(
    remaining: remaining,
    stallRemaining: stallRemaining,
    expired: expired,
    expiryCount: expired ? 1 : 0,
  );
}

void _checkClockInvariants(_ClockState state) {
  expect(state.remaining, inInclusiveRange(0, 3));
  expect(state.stallRemaining, inInclusiveRange(0, 2));
  expect(state.expiryCount, inInclusiveRange(0, 1));
  if (state.loading && !state.countLoading) {
    expect(state.remaining, state.budgetAtLoad);
  }
  if (state.expired) {
    expect(state.expiryCount, 1);
  }
}
