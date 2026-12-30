// Small per-library runtime used by emitted mutation switches.

import 'dart:convert';

/// Names emitted into instrumented source. These stay stable for adapters.
const String runtimeActive = '__mA';
const String runtimeCollect = '__mC';
const String runtimeHit = '__mH';
const String runtimeCoverage = '__mCov';
const String runtimeWeak = '__mW';

/// Creates a self-contained runtime header for one instrumented Dart library.
String runtimeHeader(List<String> keys) {
  final encodedKeys = jsonEncode(keys);
  return '''
var __mS = <String, Object?>{
  'active': const String.fromEnvironment('MUTATOR_ACTIVE', defaultValue: ''),
  'collect': const bool.fromEnvironment('MUTATOR_COLLECT', defaultValue: true),
  'hitLimit': const int.fromEnvironment('MUTATOR_HIT_LIMIT', defaultValue: 1000000),
  'hits': 0,
  'keys': $encodedKeys,
  'cov': <String, Object?>{'static': <String, int>{}, 'perTest': <String, Object?>{}},
  'inf': <String, Object?>{'static': <String, int>{}, 'perTest': <String, Object?>{}},
  'testId': null,
};
dynamic __mStepValue;
String? get __mA {
  final value = __mS['active'];
  return value is String && value.isNotEmpty ? value : null;
}
bool get __mC => __mS['collect'] != false;
bool __mH() {
  final hits = ((__mS['hits'] as int?) ?? 0) + 1;
  __mS['hits'] = hits;
  final limit = (__mS['hitLimit'] as int?) ?? 1000000;
  if (hits > limit) {
    throw StateError('mutator: hit limit reached (\$hits)');
  }
  return true;
}
Map<String, int> __mBucket(String field) {
  final root = __mS[field] as Map<String, Object?>;
  final testId = __mS['testId'];
  if (testId is! String) return root['static'] as Map<String, int>;
  final perTest = root['perTest'] as Map<String, Object?>;
  return perTest.putIfAbsent(testId, () => <String, int>{}) as Map<String, int>;
}
Object? __mCov(List<int> ids) {
  if (!__mC) return null;
  final keys = __mS['keys'] as List<Object?>;
  final bucket = __mBucket('cov');
  for (final id in ids) {
    if (id >= 0 && id < keys.length) bucket[keys[id]! as String] = 1;
  }
  return null;
}
T __mW<T>(T original, List<Object?>? pairs) {
  if (pairs == null) return original;
  final keys = __mS['keys'] as List<Object?>;
  final bucket = __mBucket('inf');
  for (var i = 0; i + 1 < pairs.length; i += 2) {
    final id = pairs[i] as int;
    final mutated = pairs[i + 1];
    if (id < 0 || id >= keys.length || original == mutated) continue;
    bucket[keys[id]! as String] = 1;
  }
  return original;
}
''';
}
