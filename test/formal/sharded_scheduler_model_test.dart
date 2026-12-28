import 'dart:collection';

import 'package:test/test.dart';

void main() {
  test('scheduler interleavings preserve settlement, precheck, matrix, and deadline invariants', () {
    for (final allShards in <bool>[false, true]) {
      final initial = _SchedulerState.initial();
      final queue = Queue<_SchedulerState>()..add(initial);
      final visited = <String>{};
      var terminalStates = 0;
      while (queue.isNotEmpty) {
        final state = queue.removeFirst();
        if (!visited.add(state.key)) {
          continue;
        }
        _checkSchedulerInvariants(state, allShards);
        final successors = _schedulerSteps(state, allShards).toList();
        if (successors.isEmpty) {
          terminalStates++;
          expect(
            state.settled.every((value) => value) ||
                (state.deadline && state.inFlight.isEmpty),
            isTrue,
          );
        }
        queue.addAll(successors);
      }
      expect(visited.length, greaterThan(20));
      expect(terminalStates, greaterThan(0));
    }
  });
}

final class _SchedulerState {
  _SchedulerState({
    required this.phase,
    required this.next,
    required this.started,
    required this.inFlight,
    required this.seen,
    required this.outcomes,
    required this.verdict,
    required this.settled,
    required this.settleCount,
    required this.deadline,
    required this.flightAtDeadline,
  });

  factory _SchedulerState.initial() => _SchedulerState(
    phase: <String>['checking', 'ready'],
    next: <int>[0, 0],
    started: <String>{},
    inFlight: <String>{},
    seen: <Set<int>>[<int>{}, <int>{}],
    outcomes: <String, String>{},
    verdict: <String>['pending', 'pending'],
    settled: <bool>[false, false],
    settleCount: <int>[0, 0],
    deadline: false,
    flightAtDeadline: <String>{},
  );

  final List<String> phase;
  final List<int> next;
  final Set<String> started;
  final Set<String> inFlight;
  final List<Set<int>> seen;
  final Map<String, String> outcomes;
  final List<String> verdict;
  final List<bool> settled;
  final List<int> settleCount;
  bool deadline;
  final Set<String> flightAtDeadline;

  _SchedulerState copy() => _SchedulerState(
    phase: List<String>.of(phase),
    next: List<int>.of(next),
    started: Set<String>.of(started),
    inFlight: Set<String>.of(inFlight),
    seen: <Set<int>>[for (final shardSet in seen) Set<int>.of(shardSet)],
    outcomes: Map<String, String>.of(outcomes),
    verdict: List<String>.of(verdict),
    settled: List<bool>.of(settled),
    settleCount: List<int>.of(settleCount),
    deadline: deadline,
    flightAtDeadline: Set<String>.of(flightAtDeadline),
  );

  String get key => <Object?>[
    phase.join(','),
    next.join(','),
    started.toList()..sort(),
    inFlight.toList()..sort(),
    seen.map((value) => value.toList()..sort()).toList(),
    outcomes.entries.map((entry) => '${entry.key}=${entry.value}').toList()
      ..sort(),
    verdict.join(','),
    settled.join(','),
    settleCount.join(','),
    deadline,
    flightAtDeadline.toList()..sort(),
  ].join('|');
}

Iterable<_SchedulerState> _schedulerSteps(
  _SchedulerState state,
  bool allShards,
) sync* {
  if (state.phase[0] == 'checking') {
    for (final skip in <bool>[false, true]) {
      final next = state.copy();
      next.phase[0] = skip ? 'settled' : 'ready';
      if (skip) {
        next.settled[0] = true;
        next.settleCount[0]++;
        next.verdict[0] = 'precheck';
      }
      yield next;
    }
  }
  if (!state.deadline && state.inFlight.length < 2) {
    for (var job = 0; job < 2; job++) {
      if (state.phase[job] != 'ready' && state.phase[job] != 'running') {
        continue;
      }
      if (state.next[job] >= 2) {
        continue;
      }
      final shard = state.next[job];
      final id = '$job/$shard';
      if (state.started.contains(id)) {
        continue;
      }
      final next = state.copy();
      next.next[job]++;
      next.phase[job] = 'running';
      next.started.add(id);
      next.inFlight.add(id);
      yield next;
    }
  }
  for (final id in state.inFlight) {
    final parts = id.split('/');
    final job = int.parse(parts[0]);
    final shard = int.parse(parts[1]);
    for (final outcome in const <String>['Survived', 'Killed', 'Timeout']) {
      final next = state.copy();
      next.inFlight.remove(id);
      if (state.settled[job]) {
        yield next;
        continue;
      }
      next.seen[job].add(shard);
      next.outcomes[id] = outcome;
      final decisive = allShards ? outcome == 'Timeout' : outcome != 'Survived';
      if (allShards && outcome != 'Timeout') {
        if (outcome == 'Killed' || next.verdict[job] == 'Killed') {
          next.verdict[job] = 'Killed';
        } else if (next.verdict[job] != 'RuntimeError') {
          next.verdict[job] = outcome;
        }
      }
      final completed =
          next.seen[job].length == 2 &&
          !next.inFlight.any((other) => other.startsWith('$job/'));
      if (!next.settled[job] && (decisive || completed)) {
        next.phase[job] = 'settled';
        next.settled[job] = true;
        next.settleCount[job]++;
        next.verdict[job] = decisive
            ? outcome
            : allShards
            ? next.verdict[job]
            : 'Survived';
      }
      yield next;
    }
  }
  if (!state.deadline) {
    final next = state.copy();
    next.deadline = true;
    next.flightAtDeadline.addAll(state.inFlight);
    yield next;
  }
}

void _checkSchedulerInvariants(_SchedulerState state, bool allShards) {
  for (var job = 0; job < 2; job++) {
    expect(state.settleCount[job], lessThanOrEqualTo(1));
    if (state.phase[job] == 'checking') {
      expect(state.inFlight.any((id) => id.startsWith('$job/')), isFalse);
    }
    if (allShards &&
        state.settled[job] &&
        state.verdict[job] != 'Timeout' &&
        state.verdict[job] != 'precheck') {
      expect(state.seen[job], <int>{0, 1});
    }
  }
  expect(state.inFlight.length, lessThanOrEqualTo(2));
  if (state.deadline) {
    expect(state.inFlight.difference(state.flightAtDeadline), isEmpty);
  }
}
