import 'dart:collection';

import 'package:test/test.dart';

void main() {
  test('cache crash and resume schedules never reuse stale verdicts or publish partial snapshots', () {
    final queue = Queue<_CacheState>()..add(_CacheState.initial());
    final visited = <String>{};
    var crashStates = 0;
    var publishedStates = 0;
    while (queue.isNotEmpty) {
      final state = queue.removeFirst();
      if (!visited.add(state.key)) {
        continue;
      }
      _checkCacheInvariants(state);
      if (state.crashed) {
        crashStates++;
      }
      if (state.snapshot.isNotEmpty) {
        publishedStates++;
      }
      queue.addAll(_cacheSteps(state));
    }
    expect(visited.length, greaterThan(20));
    expect(crashStates, greaterThan(0));
    expect(publishedStates, greaterThan(0));
  });
}

const _keys = <String>['a', 'b'];

String _expected(String input, String key) => switch ((input, key)) {
  ('v1', 'a') => 'Survived',
  ('v1', 'b') => 'Killed',
  ('v2', 'a') => 'Killed',
  ('v2', 'b') => 'Survived',
  _ => throw StateError('Unknown input/key pair'),
};

final class _SavedVerdict {
  const _SavedVerdict(this.input, this.value);

  final String input;
  final String value;
}

final class _CacheState {
  _CacheState({
    required this.input,
    required this.checkpoint,
    required this.result,
    required this.reused,
    required this.temporary,
    required this.snapshot,
    required this.snapshotInput,
    required this.crashed,
    required this.resumed,
  });

  factory _CacheState.initial() => _CacheState(
    input: 'v1',
    checkpoint: <String, _SavedVerdict>{},
    result: <String, String>{},
    reused: <String>{},
    temporary: <String, String>{},
    snapshot: <String, String>{},
    snapshotInput: 'none',
    crashed: false,
    resumed: false,
  );

  String input;
  final Map<String, _SavedVerdict> checkpoint;
  final Map<String, String> result;
  final Set<String> reused;
  Map<String, String> temporary;
  Map<String, String> snapshot;
  String snapshotInput;
  bool crashed;
  bool resumed;

  _CacheState copy() => _CacheState(
    input: input,
    checkpoint: Map<String, _SavedVerdict>.of(checkpoint),
    result: Map<String, String>.of(result),
    reused: Set<String>.of(reused),
    temporary: Map<String, String>.of(temporary),
    snapshot: Map<String, String>.of(snapshot),
    snapshotInput: snapshotInput,
    crashed: crashed,
    resumed: resumed,
  );

  String get key => <Object?>[
    input,
    checkpoint.entries
        .map(
          (entry) => '${entry.key}:${entry.value.input}:${entry.value.value}',
        )
        .toList()
      ..sort(),
    result.entries.map((entry) => '${entry.key}:${entry.value}').toList()
      ..sort(),
    reused.toList()..sort(),
    temporary.entries.map((entry) => '${entry.key}:${entry.value}').toList()
      ..sort(),
    snapshot.entries.map((entry) => '${entry.key}:${entry.value}').toList()
      ..sort(),
    snapshotInput,
    crashed,
    resumed,
  ].join('|');
}

Iterable<_CacheState> _cacheSteps(_CacheState state) sync* {
  for (final key in _keys) {
    if (!state.result.containsKey(key)) {
      final next = state.copy();
      next.result[key] = _expected(state.input, key);
      yield next;
    }
    if (state.result.containsKey(key)) {
      final next = state.copy();
      next.checkpoint[key] = _SavedVerdict(state.input, state.result[key]!);
      yield next;
    }
  }
  final otherInput = state.input == 'v1' ? 'v2' : 'v1';
  final changed = state.copy()
    ..input = otherInput
    ..result.clear()
    ..reused.clear()
    ..temporary.clear()
    ..crashed = false
    ..resumed = false;
  yield changed;
  if (!state.crashed && !state.resumed) {
    final next = state.copy()
      ..result.clear()
      ..reused.clear()
      ..temporary.clear()
      ..crashed = true
      ..resumed = false;
    yield next;
  }
  if (state.crashed) {
    final next = state.copy()
      ..result.clear()
      ..reused.clear()
      ..crashed = false
      ..resumed = true;
    for (final entry in state.checkpoint.entries) {
      if (entry.value.input == state.input) {
        next.result[entry.key] = entry.value.value;
        next.reused.add(entry.key);
      }
    }
    yield next;
  }
  if (state.result.length == _keys.length) {
    final next = state.copy()..temporary = Map<String, String>.of(state.result);
    yield next;
  }
  if (state.temporary.length == _keys.length &&
      _keys.every(
        (key) => state.temporary[key] == _expected(state.input, key),
      )) {
    yield state.copy()
      ..snapshot = Map<String, String>.of(state.temporary)
      ..snapshotInput = state.input
      ..temporary.clear();
  }
}

void _checkCacheInvariants(_CacheState state) {
  for (final key in state.reused) {
    expect(state.checkpoint[key]?.input, state.input);
  }
  for (final entry in state.result.entries) {
    expect(entry.value, _expected(state.input, entry.key));
  }
  if (state.snapshot.isNotEmpty) {
    expect(state.snapshotInput, isNot('none'));
    for (final key in _keys) {
      expect(state.snapshot[key], _expected(state.snapshotInput, key));
    }
  }
}
