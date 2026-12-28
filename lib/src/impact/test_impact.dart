// Test-change selection and detection-regression review. Test edits select
// mutation work; regressions compare verdicts only for unchanged code.

import 'package:meta/meta.dart';

import '../core/classify.dart' show killingTests;
import '../core/paths.dart' show relativePath;
import '../core/runner_contract.dart' show testFileOf;
import '../core/types.dart';
import '../policy/gate.dart';
import '../policy/status.dart' show isUndetected;
import '../report/text_report.dart' show SelectionReason, TestChanges;

export '../report/text_report.dart' show SelectionReason, TestChanges;

/// Previously killed mutant in unchanged code that is undetected now.
@immutable
final class DetectionRegression {
  DetectionRegression({
    required this.key,
    required this.status,
    required List<String> previousKillers,
    List<String>? previousFiles,
  }) : previousKillers = List<String>.unmodifiable(previousKillers),
       previousFiles = previousFiles == null
           ? null
           : List<String>.unmodifiable(previousFiles);

  final String key;
  final MutantStatus status;
  final List<String> previousKillers;

  /// Whole-file detections that could not be attributed to a named test.
  final List<String>? previousFiles;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'status': status.wireName,
    'previousKillers': previousKillers,
    if (previousFiles != null) 'previousFiles': previousFiles,
  };
}

/// A earlier detection kept for rechecking or regression tracking.
@immutable
final class PriorDetection {
  PriorDetection({
    required this.key,
    required List<String> previousKillers,
    List<String>? previousFiles,
    required this.scopeHash,
    this.status,
  }) : previousKillers = List<String>.unmodifiable(previousKillers),
       previousFiles = previousFiles == null
           ? null
           : List<String>.unmodifiable(previousFiles);

  final String key;
  final List<String> previousKillers;
  final List<String>? previousFiles;
  final String scopeHash;

  /// Present for a recorded regression, absent for a pending recheck.
  final MutantStatus? status;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    if (status != null) 'status': status!.wireName,
    'previousKillers': previousKillers,
    if (previousFiles != null) 'previousFiles': previousFiles,
    'scopeHash': scopeHash,
  };
}

/// Regressions and pending rechecks persisted between runs.
@immutable
final class DetectionHistory {
  DetectionHistory({
    required List<PriorDetection> regressions,
    required List<PriorDetection> pendingRechecks,
  }) : regressions = List<PriorDetection>.unmodifiable(regressions),
       pendingRechecks = List<PriorDetection>.unmodifiable(pendingRechecks);

  final List<PriorDetection> regressions;
  final List<PriorDetection> pendingRechecks;
}

/// New regressions plus the history to save for the next run.
@immutable
final class DetectionReview {
  DetectionReview({
    required List<DetectionRegression> regressions,
    required this.history,
  }) : regressions = List<DetectionRegression>.unmodifiable(regressions);

  final List<DetectionRegression> regressions;
  final DetectionHistory history;
}

/// New, changed, and removed test IDs between two runs.
TestChanges compareTests(List<TestInfo> before, List<TestInfo> after) {
  final old = <String, String>{
    for (final test in before) test.id: test.fingerprint,
  };
  final current = <String, String>{
    for (final test in after) test.id: test.fingerprint,
  };
  final added = <String>[
    for (final id in current.keys)
      if (!old.containsKey(id)) id,
  ]..sort();
  final changed = <String>[
    for (final id in current.keys)
      if (old.containsKey(id) && old[id] != current[id]) id,
  ]..sort();
  final removed = <String>[
    for (final id in old.keys)
      if (!current.containsKey(id)) id,
  ]..sort();
  return TestChanges(added: added, changed: changed, removed: removed);
}

/// New, removed or edited tests (helper changes are part of fingerprints).
Set<String> changedTestIds(List<TestInfo> before, List<TestInfo> after) {
  final changes = compareTests(before, after);
  return <String>{...changes.added, ...changes.changed, ...changes.removed};
}

/// Coverage first; tests without reached mutants fall back to their observed
/// import graph.
List<SelectionReason> testChangeSelection({
  required String root,
  required Set<String> changed,
  required List<Mutant> mutants,
  required Map<String, List<String>> coverage,
  required List<MutantResult> previous,
  required Map<String, List<String>> deps,
  List<SelectionReason> prior = const <SelectionReason>[],
}) {
  final reasons = <String, Set<String>>{};
  final reached = <String>{};
  final alive = <String>{for (final mutant in mutants) mutant.key};

  void add(String key, Iterable<String> tests) {
    if (!alive.contains(key)) {
      return;
    }
    for (final test in tests) {
      if (changed.contains(test)) {
        (reasons[key] ??= <String>{}).add(test);
        reached.add(test);
      }
    }
  }

  for (final entry in coverage.entries) {
    add(entry.key, entry.value);
  }
  for (final result in previous) {
    add(result.key, result.coveredBy);
  }
  for (final reason in prior) {
    add(reason.key, reason.tests);
  }

  final byFile = <String, List<String>>{};
  for (final mutant in mutants) {
    final file = relativePath(root, mutant.file);
    (byFile[file] ??= <String>[]).add(mutant.key);
  }

  for (final test in changed) {
    if (reached.contains(test)) {
      continue;
    }
    for (final file in deps[testFileOf(test)] ?? const <String>[]) {
      for (final key in byFile[file] ?? const <String>[]) {
        add(key, <String>[test]);
      }
    }
  }

  final keys = reasons.keys.toList()..sort();
  return <SelectionReason>[
    for (final key in keys)
      SelectionReason(
        key: key,
        reason: 'changedTest',
        tests: List<String>.unmodifiable(reasons[key]!.toList()..sort()),
      ),
  ];
}

/// Keep review targets while their files remain in the Git diff, including
/// deleted tests.
TestChanges reviewTestChanges(
  List<TestInfo> before,
  List<TestInfo> after,
  Set<String> changedFiles, [
  TestChanges? prior,
]) {
  final changes = compareTests(before, after);
  final present = <String>{for (final test in after) test.id};
  bool inDiff(String id) => changedFiles.contains(testFileOf(id));

  bool uniqueContains(Set<String> seen, String id) => seen.add(id);

  final addedSeen = <String>{};
  final added = <String>[
    for (final id in <String>[...changes.added, ...?prior?.added])
      if (uniqueContains(addedSeen, id) && inDiff(id) && present.contains(id))
        id,
  ]..sort();
  final newTests = added.toSet();

  final changedSeen = <String>{};
  final changed = <String>[
    for (final id in <String>[...changes.changed, ...?prior?.changed])
      if (uniqueContains(changedSeen, id) &&
          inDiff(id) &&
          present.contains(id) &&
          !newTests.contains(id))
        id,
  ]..sort();

  final removedSeen = <String>{};
  final removed = <String>[
    for (final id in <String>[...changes.removed, ...?prior?.removed])
      if (uniqueContains(removedSeen, id) &&
          inDiff(id) &&
          !present.contains(id))
        id,
  ]..sort();

  return TestChanges(added: added, changed: changed, removed: removed);
}

/// A renamed or edited function is not evidence that a test became weaker.
/// [replaced] means previous verdicts are not carried over, so what was
/// detected is kept for every mutant this run leaves pending.
DetectionReview reviewDetections(
  List<MutantResult> previous,
  List<ReportEntry> entries, [
  List<PriorDetection> history = const <PriorDetection>[],
  bool replaced = false,
]) {
  final before = <String, MutantResult>{
    for (final result in previous) result.key: result,
  };
  final known = <String, PriorDetection>{
    for (final result in history) result.key: result,
  };
  final regressions = <DetectionRegression>[];
  final saved = <PriorDetection>[];
  final pendingRechecks = <PriorDetection>[];

  for (final entry in entries) {
    if (entry.status != MutantStatus.pending && !isUndetected(entry.status)) {
      continue;
    }
    final old = before[entry.mutant.key];
    final existing = known[entry.mutant.key];
    if (entry.status == MutantStatus.pending &&
        entry.focus == null &&
        existing == null &&
        !replaced) {
      continue;
    }
    final PriorDetection? prior;
    if (old != null &&
        old.status == MutantStatus.killed &&
        old.scopeHash == entry.mutant.scope.hash &&
        old.file == entry.mutant.file) {
      prior = PriorDetection(
        key: old.key,
        previousKillers: killingTests(old),
        previousFiles: old.attribution?.files,
        scopeHash: old.scopeHash,
      );
    } else if (existing != null &&
        existing.scopeHash == entry.mutant.scope.hash) {
      prior = existing;
    } else {
      prior = null;
    }
    if (prior == null) {
      continue;
    }
    final previousFiles = prior.previousFiles;
    final hasFiles = previousFiles != null && previousFiles.isNotEmpty;
    final scopeHash = entry.mutant.scope.hash;
    if (entry.status == MutantStatus.pending) {
      pendingRechecks.add(
        PriorDetection(
          key: entry.mutant.key,
          previousKillers: prior.previousKillers,
          previousFiles: hasFiles ? previousFiles : null,
          scopeHash: scopeHash,
        ),
      );
    } else {
      final regression = DetectionRegression(
        key: entry.mutant.key,
        status: entry.status,
        previousKillers: prior.previousKillers,
        previousFiles: hasFiles ? previousFiles : null,
      );
      regressions.add(regression);
      saved.add(
        PriorDetection(
          key: regression.key,
          status: regression.status,
          previousKillers: regression.previousKillers,
          previousFiles: regression.previousFiles,
          scopeHash: scopeHash,
        ),
      );
    }
  }
  return DetectionReview(
    regressions: regressions,
    history: DetectionHistory(
      regressions: saved,
      pendingRechecks: pendingRechecks,
    ),
  );
}
