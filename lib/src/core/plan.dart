// Planner: decides per mutant whether to reuse a cached result, skip, or run
// (and with which tests). Pure functions only; inputs are the contract types
// from types.dart.

import 'package:meta/meta.dart';

import 'classify.dart';
import 'types.dart';

const double _defaultTimeoutFactor = 1.5;
const double _defaultTimeoutMs = 5000.0;

/// Creates a [MutantResult] copying identity metadata from [mutant].
MutantResult toResult(
  Mutant mutant,
  MutantStatus status,
  List<String> killedBy,
  List<String> coveredBy, [
  double? durationMs,
]) => MutantResult(
  key: mutant.key,
  file: mutant.file,
  scopeId: mutant.scope.id,
  scopeHash: mutant.scope.hash,
  status: status,
  killedBy: killedBy,
  coveredBy: coveredBy,
  durationMs: durationMs,
);

/// A runner with one private suite per mutant uses the same stamp for the
/// suite and the enclosing scope. Only confirmed kills and misses qualify.
@immutable
final class AggregateSite {
  const AggregateSite({
    required this.file,
    required this.scopeId,
    required this.stamp,
    this.previous,
  });

  final String file;
  final String scopeId;
  final String stamp;
  final String? previous;
}

/// Specialization of [plan] for independent aggregate verdicts (matching
/// `crates/mutator-core` `reusable_aggregates`). With exactly one covering
/// suite, an unchanged stamp proves both the killer and the complete coverage
/// set. Keeps the last stamp per scope for mixed inputs.
List<bool> reusableAggregates(List<AggregateSite> sites) {
  var uniform = true;
  for (var i = 1; i < sites.length; i++) {
    if (sites[i - 1].stamp != sites[i].stamp) {
      uniform = false;
      break;
    }
  }
  if (uniform) {
    return <bool>[for (final s in sites) s.previous == s.stamp];
  }
  final current = <String, String>{
    for (final s in sites) _scopeKey(s.file, s.scopeId): s.stamp,
  };
  return <bool>[
    for (final s in sites)
      s.previous == s.stamp && current[_scopeKey(s.file, s.scopeId)] == s.stamp,
  ];
}

String _scopeKey(String file, String scopeId) => '$file#$scopeId';

RunSnapshot? _validPrevious(
  RunSnapshot? previous,
  String toolVersion,
  String envHash,
) =>
    previous != null &&
        previous.toolVersion == toolVersion &&
        previous.envHash == envHash
    ? previous
    : null;

/// Tests that are new, removed, or whose fingerprint changed.
Set<String> _changedTests(RunSnapshot previous, List<TestInfo> tests) {
  final before = <String, String>{
    for (final t in previous.tests) t.id: t.fingerprint,
  };
  final now = <String>{for (final t in tests) t.id};
  final changed = <String>{};
  for (final t in tests) {
    if (before[t.id] != t.fingerprint) {
      changed.add(t.id);
    }
  }
  for (final id in before.keys) {
    if (!now.contains(id)) {
      changed.add(id);
    }
  }
  return changed;
}

/// Test -> changed scopes (hash changed, disappeared, or externally impacted)
/// it previously covered.
Map<String, Set<String>> _changedScopesByTest(
  RunSnapshot previous,
  List<Mutant> mutants,
  Set<String>? impacted,
) {
  final current = <String, String>{
    for (final m in mutants) _scopeKey(m.file, m.scope.id): m.scope.hash,
  };
  final out = <String, Set<String>>{};
  for (final r in previous.results) {
    final sk = _scopeKey(r.file, r.scopeId);
    final isImpacted = impacted != null && impacted.contains(sk);
    if (current[sk] == r.scopeHash && !isImpacted) {
      continue;
    }
    for (final t in r.coveredBy) {
      (out[t] ??= <String>{}).add(sk);
    }
  }
  return out;
}

/// Computes an incremental execution plan: one [PlanEntry] per input mutant in
/// input order.
// mutator-critical
List<PlanEntry> plan(PlanInput input) {
  final mutants = input.mutants;
  final tests = input.tests;
  final coverage = input.coverage;
  final staticKeys = input.staticKeys;

  final previous = _validPrevious(
    input.previous,
    input.toolVersion,
    input.envHash,
  );
  final factor = input.options?.timeoutFactor ?? _defaultTimeoutFactor;
  final timeoutConst = input.options?.timeoutMs ?? _defaultTimeoutMs;

  final testById = <String, TestInfo>{for (final t in tests) t.id: t};
  final prevByKey = <String, MutantResult>{
    if (previous != null)
      for (final r in previous.results) r.key: r,
  };
  final changed = previous != null
      ? _changedTests(previous, tests)
      : <String>{};
  final affectedTests = input.affected?.tests;
  if (affectedTests != null) {
    changed.addAll(affectedTests);
  }
  final touched = previous != null
      ? _changedScopesByTest(previous, mutants, input.affected?.scopes)
      : <String, Set<String>>{};
  final anyAffected = changed.isNotEmpty || touched.isNotEmpty;

  // A test that ran changed code affects a mutant; with `related`, only when
  // the mutant's scope and the changed scope are connected (experimental call graph).
  bool affects(String t, Mutant m) {
    if (changed.contains(t)) {
      return true;
    }
    final scopes = touched[t];
    if (scopes == null) {
      return false;
    }
    final related = input.related;
    if (related == null) {
      return true;
    }
    final own = _scopeKey(m.file, m.scope.id);
    return scopes.any((String c) => related(own, c));
  }

  // test -> number of mutants it killed, per scope (for sibling-killer ordering).
  final killsByScope = <String, Map<String, int>>{};
  if (previous != null) {
    for (final r in previous.results) {
      if (r.status != MutantStatus.killed) {
        continue;
      }
      final sk = _scopeKey(r.file, r.scopeId);
      final counts = killsByScope[sk] ??= <String, int>{};
      for (final t in killingTests(r)) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
  }

  // Every covering test is unaffected and none is new: running again would
  // give the same outcome for each test, not only the same verdict.
  bool sameTests(Mutant m, MutantResult prev, bool isStatic) {
    // A static mutant influences every test through module loading, so any
    // affected test invalidates it.
    if (isStatic && anyAffected) {
      return false;
    }
    if (prev.coveredBy.any((String t) => affects(t, m))) {
      return false;
    }
    if (prev.status == MutantStatus.timeout ||
        prev.status == MutantStatus.runtimeError) {
      return true;
    }
    final now = coverage?[m.key];
    if (now == null || now.isEmpty) {
      return true;
    }
    if (prev.status == MutantStatus.noCoverage) {
      return false;
    }
    final before = prev.coveredBy.toSet();
    return now.every(before.contains);
  }

  bool canReuse(Mutant m, MutantResult prev, bool isStatic) {
    if (prev.scopeHash != m.scope.hash || prev.file != m.file) {
      return false;
    }
    if (prev.status == MutantStatus.killed) {
      return killingTests(prev)
          .any((String t) => testById.containsKey(t) && !affects(t, m));
    }
    // Re-checked every run: cheap, and the types it depends on may live in other files.
    if (prev.status == MutantStatus.ignored ||
        prev.status == MutantStatus.pending ||
        prev.status == MutantStatus.compileError) {
      return false;
    }
    return sameTests(m, prev, isStatic);
  }

  // A reusable kill: still a full matrix only while its covering tests are all unaffected.
  PlanEntry? reuse(Mutant m, MutantResult prev, bool isStatic) {
    if (prev.status != MutantStatus.killed) {
      return ReusePlanEntry(mutant: m, result: prev);
    }
    final full =
        prev.matrix && prev.attribution == null && sameTests(m, prev, isStatic);
    if (input.killMatrix && !full) {
      return null;
    }
    if (full || !prev.matrix) {
      return ReusePlanEntry(mutant: m, result: prev);
    }
    return ReusePlanEntry(
      mutant: m,
      result: MutantResult(
        key: prev.key,
        file: prev.file,
        scopeId: prev.scopeId,
        scopeHash: prev.scopeHash,
        status: prev.status,
        killedBy: prev.killedBy,
        attribution: prev.attribution,
        coveredBy: prev.coveredBy,
        durationMs: prev.durationMs,
        reason: prev.reason,
      ),
    );
  }

  List<String> selectTests(Mutant m, MutantResult? prev, bool isStatic) {
    // A static mutant also keeps the tests that reached it while running (code
    // a beforeAll hook of one file and a test of another both call): either may
    // be the one that kills it.
    if (isStatic) {
      final loaded =
          input.staticTests?[m.key] ?? <String>[for (final t in tests) t.id];
      final runtime = coverage?[m.key] ?? const <String>[];
      return <String>{...loaded, ...runtime}.toList();
    }
    if (coverage != null) {
      return <String>{...?coverage[m.key]}.toList();
    }
    if (previous != null) {
      if (prev == null) {
        return const <String>[];
      }
      return <String>{
        for (final t in prev.coveredBy)
          if (testById.containsKey(t)) t,
      }.toList();
    }
    return <String>{for (final t in tests) t.id}.toList();
  }

  List<String> order(Mutant m, MutantResult? prev, List<String> selected) {
    if (selected.length < 2) {
      return selected;
    }

    final own = prev != null ? killingTests(prev) : const <String>[];
    final killers = own.isEmpty
        ? null
        : <String, int>{for (var i = 0; i < own.length; i++) own[i]: i};
    final siblings = killsByScope[_scopeKey(m.file, m.scope.id)];

    // Compute each rank once. Only non-killers tie on the last position,
    // so the sibling count never changes the order of this mutant's killers.
    final ranked =
        <({String id, int killerIndex, int siblingKills, double duration})>[
          for (final id in selected)
            (
              id: id,
              killerIndex: killers?[id] ?? own.length,
              siblingKills: siblings?[id] ?? 0,
              duration: testById[id]?.durationMs ?? double.infinity,
            ),
        ];

    ranked.sort((a, b) {
      final cmpKiller = a.killerIndex.compareTo(b.killerIndex);
      if (cmpKiller != 0) {
        return cmpKiller;
      }
      final cmpSibling = b.siblingKills.compareTo(a.siblingKills);
      if (cmpSibling != 0) {
        return cmpSibling;
      }
      if (a.duration < b.duration) {
        return -1;
      }
      if (a.duration > b.duration) {
        return 1;
      }
      // Dart String.compareTo compares UTF-16 code units, matching JavaScript.
      return a.id.compareTo(b.id);
    });
    return <String>[for (final entry in ranked) entry.id];
  }

  return <PlanEntry>[
    for (final m in mutants)
      () {
        final ignored = m.ignored;
        if (ignored != null) {
          return IgnoredPlanEntry(mutant: m, reason: ignored);
        }
        final isStatic = staticKeys.contains(m.key);
        final prev = prevByKey[m.key];
        final reused = prev != null && canReuse(m, prev, isStatic)
            ? reuse(m, prev, isStatic)
            : null;
        if (reused != null) {
          return reused;
        }
        var selected = selectTests(m, prev, isStatic);
        if (selected.isEmpty) {
          return NoCoveragePlanEntry(mutant: m);
        }
        final infection = input.infection;
        if (m.weak == true && !isStatic && infection != null) {
          final infecting = (infection.infected[m.key] ?? const <String>[])
              .toSet();
          selected = <String>[
            for (final t in selected)
              if (!infection.observed.contains(t) || infecting.contains(t)) t,
          ];
          if (selected.isEmpty) {
            return NotInfectedPlanEntry(mutant: m);
          }
        }
        final ordered = order(m, prev, selected);
        var total = 0.0;
        for (final t in ordered) {
          total += testById[t]?.durationMs ?? 0.0;
        }
        final scaled = total * factor;
        final rounded = scaled.ceilToDouble() - scaled == 0.5
            ? scaled.ceilToDouble()
            : scaled.roundToDouble();
        return RunPlanEntry(
          mutant: m,
          tests: ordered,
          isStatic: isStatic,
          timeoutMs: rounded + timeoutConst,
        );
      }(),
  ];
}

/// Full current coverage = previous coverage (for unchanged mutants, minus
/// re-measured tests) U freshly recollected coverage. The caller is responsible
/// for validating [previous] (tool/env) and for dropping tests that no longer
/// exist.
// mutator-critical
Map<String, List<String>> mergeCoverage(
  RunSnapshot? previous,
  Map<String, List<String>> recollected,
  Iterable<String> recollectedTests,
  List<Mutant> mutants,
) {
  final remeasured = recollectedTests.toSet();
  final prevByKey = <String, MutantResult>{
    if (previous != null)
      for (final r in previous.results) r.key: r,
  };
  final out = <String, List<String>>{};
  for (final m in mutants) {
    if (m.ignored != null) {
      continue;
    }
    final prev = prevByKey[m.key];
    final kept =
        prev != null && prev.scopeHash == m.scope.hash && prev.file == m.file
        ? prev.coveredBy.where((String t) => !remeasured.contains(t))
        : const <String>[];
    out[m.key] = <String>{...kept, ...?recollected[m.key]}.toList();
  }
  return out;
}
