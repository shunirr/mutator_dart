// Kill matrix analysis (--kill-matrix): which tests detect nothing mutation
// can observe, and which add no detection power over another single test.
// Pure functions over results.

import 'package:meta/meta.dart';

import '../core/types.dart';

/// The part of a result or report entry read by kill-matrix analysis.
@immutable
final class MatrixRow {
  MatrixRow({
    required this.key,
    required this.status,
    required List<String> killedBy,
    this.attribution,
    required List<String> coveredBy,
    this.matrix = false,
    this.reason,
  }) : killedBy = List<String>.unmodifiable(killedBy),
       coveredBy = List<String>.unmodifiable(coveredBy);

  final String key;
  final MutantStatus status;
  final List<String> killedBy;
  final KillAttribution? attribution;
  final List<String> coveredBy;

  /// Killed by a run without early exit: `killedBy` lists every failing test.
  final bool matrix;
  final String? reason;
}

/// Mutant counts partitioned by kill-matrix completeness.
@immutable
final class MatrixMutantCounts {
  const MatrixMutantCounts({
    required this.full,
    required this.timeout,
    required this.incomplete,
  });

  final int full;
  final int timeout;
  final int incomplete;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MatrixMutantCounts &&
          other.full == full &&
          other.timeout == timeout &&
          other.incomplete == incomplete;

  @override
  int get hashCode => Object.hash(full, timeout, incomplete);

  @override
  String toString() =>
      'MatrixMutantCounts(full: $full, timeout: $timeout, incomplete: $incomplete)';
}

/// A test whose kill set is a strict subset of one or more other tests.
@immutable
final class SubsumedTest {
  SubsumedTest({
    required this.test,
    required this.kills,
    required List<String> by,
  }) : by = List<String>.unmodifiable(by);

  final String test;
  final int kills;
  final List<String> by;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SubsumedTest &&
          other.test == test &&
          other.kills == kills &&
          _listEquals(other.by, by);

  @override
  int get hashCode => Object.hash(test, kills, Object.hashAll(by));

  @override
  String toString() => 'SubsumedTest(test: $test, kills: $kills, by: $by)';
}

/// Group of tests sharing an identical non-empty kill set.
@immutable
final class DuplicateTestGroup {
  DuplicateTestGroup({required List<String> tests, required this.kills})
    : tests = List<String>.unmodifiable(tests);

  final List<String> tests;
  final int kills;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DuplicateTestGroup &&
          _listEquals(other.tests, tests) &&
          other.kills == kills;

  @override
  int get hashCode => Object.hash(Object.hashAll(tests), kills);

  @override
  String toString() => 'DuplicateTestGroup(tests: $tests, kills: $kills)';
}

/// Observation status of an individual test in kill-matrix analysis.
enum TestObservationStatus {
  detected('detected'),
  noKills('noKills'),
  notReached('notReached'),
  incomplete('incomplete');

  const TestObservationStatus(this.wireName);

  final String wireName;
}

/// Per-test coverage and detection summary.
@immutable
final class TestObservation {
  const TestObservation({
    required this.test,
    required this.status,
    required this.kills,
    required this.measured,
    required this.incomplete,
  });

  final String test;
  final TestObservationStatus status;
  final int kills;
  final int measured;
  final int incomplete;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TestObservation &&
          other.test == test &&
          other.status == status &&
          other.kills == kills &&
          other.measured == measured &&
          other.incomplete == incomplete;

  @override
  int get hashCode => Object.hash(test, status, kills, measured, incomplete);

  @override
  String toString() =>
      'TestObservation(test: $test, status: ${status.wireName}, kills: $kills, measured: $measured, incomplete: $incomplete)';
}

/// Result of analyzing the kill matrix across [MatrixRow] records.
@immutable
final class KillMatrixAnalysis {
  KillMatrixAnalysis({
    required this.mutants,
    required this.tests,
    required List<String> noKills,
    required List<SubsumedTest> subsumed,
    required List<DuplicateTestGroup> duplicates,
    List<TestObservation>? observations,
  }) : noKills = List<String>.unmodifiable(noKills),
       subsumed = List<SubsumedTest>.unmodifiable(subsumed),
       duplicates = List<DuplicateTestGroup>.unmodifiable(duplicates),
       observations = observations == null
           ? null
           : List<TestObservation>.unmodifiable(observations);

  final MatrixMutantCounts mutants;
  final int tests;
  final List<String> noKills;
  final List<SubsumedTest> subsumed;
  final List<DuplicateTestGroup> duplicates;
  final List<TestObservation>? observations;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KillMatrixAnalysis &&
          other.mutants == mutants &&
          other.tests == tests &&
          _listEquals(other.noKills, noKills) &&
          _listEquals(other.subsumed, subsumed) &&
          _listEquals(other.duplicates, duplicates) &&
          _nullableListEquals(other.observations, observations);

  @override
  int get hashCode => Object.hash(
    mutants,
    tests,
    Object.hashAll(noKills),
    Object.hashAll(subsumed),
    Object.hashAll(duplicates),
    observations == null ? 0 : Object.hashAll(observations!),
  );
}

final class _MutableObservation {
  _MutableObservation(this.test);

  final String test;
  int kills = 0;
  int measured = 0;
  int incomplete = 0;
}

List<String> _killingTests(MatrixRow row) {
  if (row.status != MutantStatus.killed) {
    return const <String>[];
  }
  return row.attribution?.tests ?? row.killedBy;
}

List<TestObservation> _observeTests(List<MatrixRow> rows, List<String> tests) {
  final observations = <String, _MutableObservation>{};
  _MutableObservation getOrCreate(String test) =>
      observations.putIfAbsent(test, () => _MutableObservation(test));

  for (final test in tests) {
    getOrCreate(test);
  }
  for (final row in rows) {
    if (row.status == MutantStatus.compileError ||
        row.status == MutantStatus.ignored ||
        row.status == MutantStatus.noCoverage) {
      continue;
    }
    final full = hasFullMatrix(row);
    final killedBy = _killingTests(row).toSet();
    final touched = <String>{...row.coveredBy, ...killedBy};
    for (final test in touched) {
      if (!test.contains('#')) {
        continue;
      }
      final obs = getOrCreate(test);
      if (full) {
        obs.measured++;
      } else {
        obs.incomplete++;
      }
      if (killedBy.contains(test)) {
        obs.kills++;
      }
    }
  }

  final out = <TestObservation>[
    for (final obs in observations.values)
      TestObservation(
        test: obs.test,
        status: obs.kills > 0
            ? TestObservationStatus.detected
            : obs.incomplete > 0
            ? TestObservationStatus.incomplete
            : obs.measured > 0
            ? TestObservationStatus.noKills
            : TestObservationStatus.notReached,
        kills: obs.kills,
        measured: obs.measured,
        incomplete: obs.incomplete,
      ),
  ];
  out.sort((TestObservation a, TestObservation b) => a.test.compareTo(b.test));
  return out;
}

/// Returns true when [row] has a complete kill set for all covering tests.
bool hasFullMatrix(MatrixRow row) {
  if (row.status == MutantStatus.survived) {
    return true;
  }
  return row.status == MutantStatus.killed &&
      row.matrix &&
      row.attribution == null &&
      row.killedBy.isNotEmpty &&
      row.killedBy.every((String t) => t.contains('#'));
}

/// Analyzes [rows] (and optional collected [tests]) to find zero-kill, subsumed,
/// and duplicate tests over complete-matrix mutants.
KillMatrixAnalysis analyzeKillMatrix(
  List<MatrixRow> rows, [
  List<String>? tests,
]) {
  final observations = _observeTests(rows, tests ?? const <String>[]);
  final observed = <String, TestObservation>{
    for (final obs in observations) obs.test: obs,
  };

  var fullCount = 0;
  var timeoutCount = 0;
  var incompleteCount = 0;
  final covering = <String>{};
  final kills = <String, Set<String>>{};
  final killers = <String, List<String>>{};

  for (final r in rows) {
    if (!hasFullMatrix(r)) {
      if (r.coveredBy.isEmpty && r.killedBy.isEmpty) {
        continue;
      }
      if (r.status == MutantStatus.timeout) {
        timeoutCount++;
      } else if (r.status != MutantStatus.noCoverage &&
          r.status != MutantStatus.ignored &&
          r.status != MutantStatus.compileError) {
        incompleteCount++;
      }
      continue;
    }
    fullCount++;
    covering.addAll(r.coveredBy);
    for (final t in r.killedBy) {
      covering.add(t);
      kills.putIfAbsent(t, () => <String>{}).add(r.key);
    }
    killers[r.key] = r.killedBy;
  }

  final noKills =
      covering
          .where(
            (String t) => observed[t]?.status == TestObservationStatus.noKills,
          )
          .toList()
        ..sort();

  // Incomplete measurements cannot establish that one test's full kill set
  // includes or equals another's.
  kills.removeWhere((String test, _) => (observed[test]?.incomplete ?? 0) > 0);

  final subsumed = <SubsumedTest>[];
  for (final entry in kills.entries) {
    final test = entry.key;
    final own = entry.value;
    final sortedKeys = own.toList()
      ..sort(
        (String a, String b) =>
            killers[a]!.length.compareTo(killers[b]!.length),
      );
    Set<String>? candidates;
    for (final key in sortedKeys) {
      final next = <String>{
        for (final t in killers[key]!)
          if (candidates == null || candidates.contains(t)) t,
      };
      candidates = next;
      if (next.isEmpty) {
        break;
      }
    }
    final by = <String>[
      for (final other in candidates ?? const <String>{})
        if ((kills[other]?.length ?? 0) > own.length) other,
    ];
    if (by.isNotEmpty) {
      by.sort((String a, String b) {
        final cmp = kills[b]!.length.compareTo(kills[a]!.length);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
      subsumed.add(SubsumedTest(test: test, kills: own.length, by: by));
    }
  }
  subsumed.sort((SubsumedTest a, SubsumedTest b) => a.test.compareTo(b.test));

  final bySignature = <String, List<String>>{};
  for (final entry in kills.entries) {
    final keys = entry.value.toList()..sort();
    final signature = keys.join('\u0000');
    bySignature.putIfAbsent(signature, () => <String>[]).add(entry.key);
  }
  final duplicates =
      <DuplicateTestGroup>[
        for (final group in bySignature.values)
          if (group.length > 1)
            DuplicateTestGroup(
              tests: List<String>.of(group)..sort(),
              kills: kills[group.first]!.length,
            ),
      ]..sort(
        (DuplicateTestGroup a, DuplicateTestGroup b) =>
            a.tests.first.compareTo(b.tests.first),
      );

  return KillMatrixAnalysis(
    mutants: MatrixMutantCounts(
      full: fullCount,
      timeout: timeoutCount,
      incomplete: incompleteCount,
    ),
    tests: tests != null ? observations.length : covering.length,
    noKills: noKills,
    subsumed: subsumed,
    duplicates: duplicates,
    observations: tests != null ? observations : null,
  );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
  return _listEquals(a, b);
}
