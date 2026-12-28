// Mutant sampling and run ordering for large runs (pure functions).

import 'types.dart';

/// Built-in mutators, most productive first. Google's "Practical Mutation
/// Testing at Scale" reports relational and conditional operators yielding the
/// most useful survivors; literal and structural mutators come last.
const List<String> mutatorProductivity = <String>[
  'EqualityOperator',
  'ConditionalExpression',
  'ArithmeticOperator',
  'LogicalOperator',
  'UnaryOperator',
  'UpdateOperator',
  'AssignmentOperator',
  'OptionalChaining',
  'MissingAwait',
  'MethodExpression',
  'BooleanLiteral',
  'StringLiteral',
  'ArrayDeclaration',
  'ArrayElement',
  'ObjectLiteral',
  'ObjectProperty',
  'ArrowFunction',
  'CallExpression',
  'BlockStatement',
  'Regex',
  'RegexFlag',
  'FnValue',
];

/// Alias matching upstream `MUTATOR_PRODUCTIVITY` identifier.
// ignore: constant_identifier_names
const List<String> MUTATOR_PRODUCTIVITY = mutatorProductivity;

final Map<String, int> _rank = <String, int>{
  for (var i = 0; i < mutatorProductivity.length; i++)
    mutatorProductivity[i]: i,
};

/// Keys of at most [n] mutants per source line (file + start line), skipping
/// ignored mutants. Within a line: built-in mutators by productivity, then
/// custom mutators by name, ties broken by a hash of the key. Deterministic:
/// the same mutants always give the same selection, so cached results stay
/// usable across runs.
// mutator-critical
Set<String> selectPerLine(List<Mutant> mutants, int n) {
  if (n < 1) {
    throw RangeError('mutants per line must be a positive integer, got $n');
  }
  final lines = <String, List<Mutant>>{};
  for (final m in mutants) {
    if (m.ignored != null) {
      continue;
    }
    final line = '${m.file}\u0000${m.location.start.line}';
    (lines[line] ??= <Mutant>[]).add(m);
  }
  final keep = <String>{};
  for (final group in lines.values) {
    group.sort(_byProductivity);
    for (final m in group.take(n)) {
      keep.add(m.key);
    }
  }
  return keep;
}

int _byProductivity(Mutant a, Mutant b) {
  final ra = _rank[a.mutator] ?? _rank.length;
  final rb = _rank[b.mutator] ?? _rank.length;
  if (ra != rb) {
    return ra.compareTo(rb);
  }
  if (ra == _rank.length) {
    final cmpName = a.mutator.compareTo(b.mutator);
    if (cmpName != 0) {
      return cmpName;
    }
  }
  final cmpTie = _tieBreak(a.key).compareTo(_tieBreak(b.key));
  if (cmpTie != 0) {
    return cmpTie;
  }
  return a.key.compareTo(b.key);
}

String _tieBreak(String key) => _cyrb53(key).padLeft(11, '0');

/// A copy of [items], cheapest first; equal costs ordered by key (stable across runs).
// mutator-critical
List<T> orderByCost<T>(
  List<T> items,
  num Function(T item) cost,
  String Function(T item) key,
) {
  final decorated = <({T item, num cost, String key})>[
    for (final item in items) (item: item, cost: cost(item), key: key(item)),
  ];
  decorated.sort((a, b) {
    if (a.cost < b.cost) {
      return -1;
    }
    if (a.cost > b.cost) {
      return 1;
    }
    return a.key.compareTo(b.key);
  });
  return <T>[for (final entry in decorated) entry.item];
}

/// Estimated run time of a mutant: the summed durations of its selected tests.
// mutator-critical
double estimatedCost(List<String> tests, Map<String, num> durations) {
  var total = 0.0;
  for (final t in tests) {
    total += durations[t] ?? 0.0;
  }
  return total;
}

// TODO(wave2): unify with `hash.dart` (`cyrb53`) after Wave 1 merges.
int _imul32(int a, int b) => (a * b) & 0xFFFFFFFF;

String _cyrb53(String input) {
  var h1 = 0xdeadbeef;
  var h2 = 0x41c6ce57;
  for (var i = 0; i < input.length; i++) {
    final ch = input.codeUnitAt(i);
    h1 = _imul32(h1 ^ ch, 2654435761);
    h2 = _imul32(h2 ^ ch, 1597334677);
  }
  h1 =
      _imul32(h1 ^ (h1 >>> 16), 2246822507) ^
      _imul32(h2 ^ (h2 >>> 13), 3266489909);
  h2 =
      _imul32(h2 ^ (h2 >>> 16), 2246822507) ^
      _imul32(h1 ^ (h1 >>> 13), 3266489909);
  final value = 4294967296 * (2097151 & h2) + h1;
  return value.toRadixString(36);
}
