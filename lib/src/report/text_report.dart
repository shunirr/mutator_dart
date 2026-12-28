// Text summary and GitHub Actions annotations for mutation reports.

import 'package:meta/meta.dart';

import '../core/paths.dart';
import '../core/types.dart';
import '../policy/accepted.dart';
import '../policy/config.dart';
import '../policy/critical.dart';
import '../policy/gate.dart';
import '../policy/kill_matrix.dart';
import '../policy/status.dart';

/// Where the tests stopped short of an undetected mutant, in the order a
/// fault must pass: reach, infect, reveal.
enum Gap {
  notDetected('notDetected'),
  notInfected('notInfected'),
  notReached('notReached');

  const Gap(this.wireName);

  final String wireName;
}

/// A skipped or todo test on changed lines of a test file.
@immutable
final class SkippedTest {
  const SkippedTest({
    required this.file,
    required this.line,
    required this.text,
  });

  final String file;
  final int line;
  final String text;
}

/// A test whose child process runs project files.
@immutable
final class ChildProcessTest {
  const ChildProcessTest({
    required this.test,
    required this.command,
    required this.entries,
  });

  final String test;
  final String command;
  final List<String> entries;
}

/// Retry counters for timeouts or runtime errors.
@immutable
final class RetryCounts {
  const RetryCounts({required this.retried, required this.confirmed});

  final int retried;
  final int confirmed;
}

/// Accepted-mutant maintenance lists recorded by the run.
@immutable
final class AcceptanceSummary {
  const AcceptanceSummary({
    required this.killed,
    required this.stale,
    required this.compileError,
  });

  final List<String> killed;
  final List<String> stale;
  final List<String> compileError;

  Map<String, Object?> toJson() => <String, Object?>{
    'killed': killed,
    'stale': stale,
    'compileError': compileError,
  };
}

/// Why a mutant was selected for a changed test.
@immutable
final class SelectionReason {
  const SelectionReason({
    required this.key,
    this.reason = 'changedTest',
    required this.tests,
  });

  final String key;
  final String reason;
  final List<String> tests;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'reason': reason,
    'tests': tests,
  };
}

/// Test ids added, changed, or removed between runs.
@immutable
final class TestChanges {
  const TestChanges({
    required this.added,
    required this.changed,
    required this.removed,
  });

  final List<String> added;
  final List<String> changed;
  final List<String> removed;

  Map<String, Object?> toJson() => <String, Object?>{
    'added': added,
    'changed': changed,
    'removed': removed,
  };
}

/// Previously killed mutant in unchanged code that is undetected now.
@immutable
final class RegressionInfo {
  const RegressionInfo({
    required this.key,
    required this.status,
    required this.previousKillers,
    this.previousFiles,
  });

  final String key;
  final String status;
  final List<String> previousKillers;
  final List<String>? previousFiles;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'status': status,
    'previousKillers': previousKillers,
    if (previousFiles != null) 'previousFiles': previousFiles,
  };
}

/// Estimate made before mutant execution.
@immutable
final class RunEstimateInfo {
  const RunEstimateInfo({
    required this.durationMs,
    required this.workers,
    required this.mutants,
    required this.historySamples,
  });

  final double durationMs;
  final int workers;
  final int mutants;
  final int historySamples;

  Map<String, Object?> toJson() => <String, Object?>{
    'durationMs': durationMs,
    'workers': workers,
    'mutants': mutants,
    'historySamples': historySamples,
  };
}

/// Optional report metadata not carried by the core [Report] record yet.
@immutable
final class ReportExtras {
  const ReportExtras({
    this.timeoutRetries,
    this.runtimeErrorRetries,
    this.uncollectedTests,
    this.noCoverage = false,
    this.skippedTests,
    this.acceptance,
    this.selectionOnly = false,
    this.unknownKeys,
    this.childProcessTests,
    this.selectionReasons,
    this.regressions,
    this.testChanges,
    this.comparison = 'unavailable',
    this.estimate,
  });

  final RetryCounts? timeoutRetries;
  final RetryCounts? runtimeErrorRetries;
  final List<String>? uncollectedTests;
  final bool noCoverage;
  final List<SkippedTest>? skippedTests;
  final AcceptanceSummary? acceptance;
  final bool selectionOnly;
  final List<String>? unknownKeys;
  final List<ChildProcessTest>? childProcessTests;
  final List<SelectionReason>? selectionReasons;
  final List<RegressionInfo>? regressions;
  final TestChanges? testChanges;
  final String comparison;
  final RunEstimateInfo? estimate;
}

const int _maxListed = 20;

const String _noCoverageMessage =
    'the tests ran but reached no mutant: check that `include` matches the code they run (with Playwright: the Vite plugin and the fixture import), rather than writing tests';

/// Alias matching upstream `NO_COVERAGE_MESSAGE`.
// ignore: constant_identifier_names
const String NO_COVERAGE_MESSAGE = _noCoverageMessage;

/// The warning heading the list of spawning tests.
// ignore: constant_identifier_names
const String CHILD_PROCESS_WARNING =
    'these tests run code in a child process; mutator cannot observe mutants there';

/// The label of an undetected mutant in a file such a process may load.
// ignore: constant_identifier_names
const String POSSIBLY_IN_CHILD_PROCESS = 'possibly reached in a child process';

const List<(Gap, String)> _gapHeadings = <(Gap, String)>[
  (Gap.notDetected, 'not detected - tests run it, but none fails:'),
  (
    Gap.notInfected,
    'not infected - tests run it, but never with a value it changes:',
  ),
  (Gap.notReached, 'not reached - no test runs it:'),
];

String _gapTitle(Gap gap, {required bool critical}) {
  switch (gap) {
    case Gap.notDetected:
      return critical ? 'Critical mutant not detected' : 'Mutant not detected';
    case Gap.notInfected:
      return critical ? 'Critical mutant not infected' : 'Mutant not infected';
    case Gap.notReached:
      return critical ? 'Critical mutant not reached' : 'Mutant not reached';
  }
}

/// Why a changed test file that the runner does not collect matters.
String uncollectedMessage(String file) =>
    '$file changed, but the test runner does not collect it: it kills nothing, so mutants only it would kill are reported as undetected (check the runner\'s include patterns, projects or env-based filters)';

/// Why a skipped test in the change matters.
String skippedMessage(SkippedTest s) =>
    '${s.file}:${s.line} skips a test in the change, so it checks nothing: ${oneLine(s.text)}';

/// Why one spawning test matters (JSON and agent reports).
String childProcessMessage(String command) =>
    'this test runs `$command` in a child process, where mutator cannot observe mutants: undetected mutants in the files it loads are $POSSIBLY_IN_CHILD_PROCESS and do not fail --fail-on-survived';

/// One line per test file: how many of its tests spawn, and the project files
/// they run.
List<String> spawningSummary(List<ChildProcessTest> tests) {
  final byFile = <String, _SpawningGroup>{};
  for (final t in tests) {
    final file = t.test.split('#').first;
    final group = byFile.putIfAbsent(file, _SpawningGroup.new);
    group.tests.add(t.test);
    group.entries.addAll(t.entries);
  }
  return <String>[
    for (final entry in byFile.entries)
      '${entry.key} (${entry.value.tests.length} test${entry.value.tests.length == 1 ? '' : 's'})  ${(entry.value.entries.toList()..sort()).join(', ')}',
  ];
}

final class _SpawningGroup {
  final Set<String> tests = <String>{};
  final Set<String> entries = <String>{};
}

/// The gap an undetected report entry represents, if any.
Gap? gapOf(ReportEntry e) {
  if (e.status == MutantStatus.noCoverage) {
    return Gap.notReached;
  }
  if (e.status == MutantStatus.survived) {
    return e.reason == 'notInfected' ? Gap.notInfected : Gap.notDetected;
  }
  return null;
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String _location(ReportEntry e, String root) =>
    '${relativePath(root, e.mutant.file)}:${e.mutant.location.start.line}:${e.mutant.location.start.column + 1}';

/// Truncates and flattens [text] to a single bounded line.
String oneLine(String text, [int max = 60]) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ');
  return flat.length > max ? '${flat.substring(0, max - 1)}…' : flat;
}

/// Text summary of a mutation [report].
String formatSummary(
  Report report,
  String root, {
  Thresholds thresholds = DEFAULT_THRESHOLDS,
  ReportExtras? extras,
}) {
  final diff = report.scope == ReportScope.diff;
  final selectionOnly = extras?.selectionOnly ?? false;
  final main = diff
      ? report.entries.where((ReportEntry e) => e.focus == ReportFocus.diff)
      : report.entries;
  final rechecked = report.entries.where(
    (ReportEntry e) => e.focus == ReportFocus.recheck,
  );
  final counts = <String, int>{};
  for (final e in main) {
    final key = e.status.wireName;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final notInfected = main
      .where((ReportEntry e) => gapOf(e) == Gap.notInfected)
      .length;
  final reused = report.entries
      .where((ReportEntry e) => e.source == ReportSource.reuse)
      .length;
  final total = 'executed ${report.executed}, reused $reused';
  final lines = <String>[];
  final shard = report.shard;
  if (shard != null) {
    lines.add('shard: ${shard.index}/${shard.total} (score covers this shard)');
  }
  if (diff) {
    final selectLabel = selectionOnly ? 'selected with --only' : 'in the diff';
    final recheckPart = rechecked.isNotEmpty
        ? ', ${rechecked.length} rechecked'
        : '';
    lines.add(
      'mutants: ${main.length} $selectLabel$recheckPart (${report.entries.length} in total; $total)',
    );
  } else {
    lines.add('mutants: ${report.entries.length} ($total)');
  }
  final statusOrder = <String>[
    'Killed',
    'Timeout',
    'RuntimeError',
    'Survived',
    'NoCoverage',
    'CompileError',
    'Ignored',
    'Pending',
  ];
  lines.add(
    statusOrder
        .where(counts.containsKey)
        .map(
          (String s) =>
              '$s ${counts[s]}${s == 'Survived' && notInfected > 0 ? ' ($notInfected not infected)' : ''}',
        )
        .join(' · '),
  );
  final scoreSuffix = selectionOnly
      ? ' (selected)'
      : diff
      ? ' (changed code)'
      : '';
  final population = scorePopulation(report);
  final scored = hasScore(population.map((ReportEntry e) => e.status));
  final scoreValue = scored
      ? '${(report.score * 100).toStringAsFixed(1)}% [${scoreLevel(report.score, thresholds).wireName}]'
      : 'n/a (no mutants to score)';
  final pending = counts['Pending'] ?? 0;
  final pendingSuffix = !diff && pending > 0
      ? ' (excluding $pending pending)'
      : '';
  final duration = (report.durationMs / 1000).toStringAsFixed(1);
  lines.add('score$scoreSuffix: $scoreValue$pendingSuffix  (${duration}s)');
  final notRun = <String>[
    if (report.notRun.sampled > 0)
      '${report.notRun.sampled} sampled out (--mutants-per-line)',
    if (report.notRun.budget > 0)
      '${report.notRun.budget} over the time budget (--time-budget)',
  ];
  if (notRun.isNotEmpty) {
    lines.add('not run: ${notRun.join(', ')}');
  }
  final runtimeRetries = extras?.runtimeErrorRetries;
  if (runtimeRetries != null) {
    lines.add(
      'runtime errors re-run to confirm them: ${runtimeRetries.retried} (${runtimeRetries.confirmed} failed again)',
    );
  }
  final timeoutRetries = extras?.timeoutRetries;
  if (timeoutRetries != null) {
    lines.add(
      'timeouts re-run with a longer budget: ${timeoutRetries.retried} (${timeoutRetries.confirmed} timed out again)',
    );
  }
  if (extras?.noCoverage ?? false) {
    lines.add('warning: $NO_COVERAGE_MESSAGE');
  }
  for (final file in extras?.uncollectedTests ?? const <String>[]) {
    lines.add('warning: ${uncollectedMessage(file)}');
  }
  for (final s in extras?.skippedTests ?? const <SkippedTest>[]) {
    lines.add('warning: ${skippedMessage(s)}');
  }
  final spawning = extras?.childProcessTests ?? const <ChildProcessTest>[];
  if (spawning.isNotEmpty) {
    lines.add('warning: $CHILD_PROCESS_WARNING:');
    for (final line in spawningSummary(spawning)) {
      lines.add('  $line');
    }
  }
  final equivalent = main
      .where((ReportEntry e) => e.reason?.startsWith('equivalent:') ?? false)
      .length;
  if (equivalent > 0) {
    lines.add('equivalent by types: $equivalent');
  }
  final accepted = main.where((ReportEntry e) => e.accepted != null).length;
  if (accepted > 0) {
    lines.add(
      'accepted: $accepted undetected mutant${accepted == 1 ? '' : 's'} ($acceptedFileName)',
    );
  }
  final critical = criticalSummary(report);
  if (critical != null) {
    final detected = critical.detected.length;
    final undetected = critical.undetected.length;
    final acceptedCount = critical.accepted.length;
    final run = detected + undetected;
    final score = run == 0
        ? '-'
        : '${((detected / run) * 100).toStringAsFixed(1)}%';
    final notRunPart = critical.notRun.isNotEmpty
        ? ', ${critical.notRun.length} not run'
        : '';
    lines.add(
      'critical regions: $score ($detected detected, $undetected undetected, $acceptedCount accepted$notRunPart)',
    );
  }
  final listedCritical = <String>{
    for (final e in critical?.undetected ?? const <ReportEntry>[]) e.mutant.key,
  };
  List<ReportEntry> rest(Iterable<ReportEntry> entries) => entries
      .where((ReportEntry e) => !listedCritical.contains(e.mutant.key))
      .toList();
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  _list(
    lines,
    'undetected in critical regions - kill or accept each:',
    critical?.undetected ?? const <ReportEntry>[],
    root,
  );
  final spawnedCritical =
      critical?.undetected
          .where((ReportEntry e) => childProcess.contains(e.mutant.key))
          .length ??
      0;
  if (spawnedCritical > 0) {
    lines.add(
      '  ($spawnedCritical $POSSIBLY_IN_CHILD_PROCESS: they still count, critical code must be tested in process)',
    );
  }
  for (final (gap, heading) in _gapHeadings) {
    _list(
      lines,
      heading,
      rest(main).where(
        (ReportEntry e) =>
            gapOf(e) == gap && !childProcess.contains(e.mutant.key),
      ),
      root,
    );
  }
  _list(
    lines,
    '$POSSIBLY_IN_CHILD_PROCESS - no in-process test detects it:',
    rest(main).where(
      (ReportEntry e) =>
          gapOf(e) != null && childProcess.contains(e.mutant.key),
    ),
    root,
  );
  _list(
    lines,
    'killed before, undetected now (their killing test is gone):',
    rest(rechecked).where((ReportEntry e) => gapOf(e) != null),
    root,
  );
  if (critical != null && critical.accepted.isNotEmpty) {
    lines.add('');
    lines.add('accepted in critical regions:');
    for (final e in critical.accepted) {
      lines.add(
        '  ${_location(e, root)}  ${oneLine(e.mutant.original)} -> ${oneLine(e.mutant.replacement)}  (${e.accepted})',
      );
    }
  }
  final acceptance = extras?.acceptance;
  if (acceptance != null) {
    final killed = acceptance.killed.toSet();
    _list(
      lines,
      'accepted, but detected now - remove from $acceptedFileName:',
      report.entries.where((ReportEntry e) => killed.contains(e.mutant.key)),
      root,
      withKey: true,
      more: 'acceptance.killed in --reporter agent',
    );
    final noLongerTypes = acceptance.compileError.toSet();
    _list(
      lines,
      'accepted, but it no longer type-checks - remove from $acceptedFileName or update its type:',
      report.entries.where(
        (ReportEntry e) => noLongerTypes.contains(e.mutant.key),
      ),
      root,
      withKey: true,
      more: 'acceptance.compileError in --reporter agent',
    );
    if (acceptance.stale.isNotEmpty) {
      lines.add('');
      lines.add(
        'accepted, but the mutant no longer exists - remove from $acceptedFileName:',
      );
      for (final key in acceptance.stale) {
        lines.add('  $key');
      }
    }
  }
  final killMatrix = report.killMatrix;
  if (killMatrix != null) {
    _killMatrixSection(lines, killMatrix);
  }
  final regressions = extras?.regressions ?? const <RegressionInfo>[];
  if (regressions.isNotEmpty) {
    lines.add('');
    lines.add(
      'detection regressed - unchanged code was detected before, review the tests:',
    );
    for (final r in regressions.take(_maxListed)) {
      final detectors = <String>[...r.previousKillers, ...?r.previousFiles];
      final by = detectors.isNotEmpty
          ? ' by ${detectors.join(', ')}'
          : ' (detector unknown)';
      lines.add('  ${r.key}  ${r.status}, previously killed$by');
    }
  }
  return lines.join('\n');
}

void _list(
  List<String> lines,
  String heading,
  Iterable<ReportEntry> entries,
  String root, {
  bool withKey = false,
  String more = '--reporter json or html',
}) {
  final list = entries.toList();
  if (list.isEmpty) {
    return;
  }
  lines.add('');
  lines.add(heading);
  for (final e in list.take(_maxListed)) {
    final keySuffix = withKey ? '  ${e.mutant.key}' : '';
    lines.add(
      '  ${_location(e, root)}  ${e.status.wireName.padRight(10)} ${oneLine(e.mutant.original)} -> ${oneLine(e.mutant.replacement)}$keySuffix',
    );
  }
  if (list.length > _maxListed) {
    lines.add('  … ${list.length - _maxListed} more (see $more)');
  }
}

void _killMatrixSection(List<String> lines, KillMatrixAnalysis k) {
  final full = k.mutants.full;
  final timeout = k.mutants.timeout;
  final incomplete = k.mutants.incomplete;
  final excluded = <String>[
    if (timeout > 0) '$timeout timed out',
    if (incomplete > 0)
      '$incomplete without one (not run, killed with early exit, or a test file failing to load)',
  ];
  final excludedPart = excluded.isNotEmpty
      ? '; excluded: ${excluded.join(', ')}'
      : '';
  final testWord = k.observations != null ? 'collected test' : 'covering test';
  lines.add('');
  lines.add(
    'kill matrix: ${_plural(full, 'mutant')} with a full matrix, ${_plural(k.tests, testWord)}$excludedPart',
  );
  void section(String heading, Iterable<String> items) {
    final list = items.toList();
    if (list.isEmpty) {
      return;
    }
    lines.add('');
    lines.add(heading);
    for (final item in list.take(_maxListed)) {
      lines.add('  $item');
    }
    if (list.length > _maxListed) {
      lines.add(
        '  … ${list.length - _maxListed} more (see --reporter json or agent)',
      );
    }
  }

  section(
    'detects nothing - covers mutants, but kills none of them:',
    k.noKills,
  );
  final observations = k.observations ?? const <TestObservation>[];
  section(
    'no viable mutant reached - detection power is not measured:',
    observations
        .where(
          (TestObservation o) => o.status == TestObservationStatus.notReached,
        )
        .map((TestObservation o) => o.test),
  );
  section(
    'measurement incomplete - no conclusion about detection power:',
    observations
        .where(
          (TestObservation o) => o.status == TestObservationStatus.incomplete,
        )
        .map((TestObservation o) => o.test),
  );
  section(
    'subsumed - another test kills every mutant it kills, and more:',
    k.subsumed.map(
      (SubsumedTest s) =>
          '${s.test}  subsumed by ${s.by.first}${s.by.length > 1 ? ' (+${s.by.length - 1} more)' : ''}  (${_plural(s.kills, 'kill')})',
    ),
  );
  section(
    'duplicates - the same kill set:',
    k.duplicates.map(
      (DuplicateTestGroup d) =>
          '${d.tests.join(' = ')}  (${_plural(d.kills, 'kill')})',
    ),
  );
}

/// GitHub Actions workflow commands for undetected mutants, titled by gap
/// (errors in critical regions). Unreached code is annotated only with
/// `--since` (critical ones always).
String formatAnnotations(Report report, String root, {ReportExtras? extras}) {
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  final critical = report.criticalMutants?.toSet() ?? const <String>{};
  final out = <String>[];
  for (final file in extras?.uncollectedTests ?? const <String>[]) {
    out.add(
      '::warning file=$file,title=Test file not collected::${uncollectedMessage(file)}',
    );
  }
  for (final s in extras?.skippedTests ?? const <SkippedTest>[]) {
    out.add(
      '::warning file=${s.file},line=${s.line},title=Skipped test::${skippedMessage(s)}',
    );
  }
  for (final e in reported(report)) {
    final gap = gapOf(e);
    if (gap == null) {
      continue;
    }
    final isCritical = critical.contains(e.mutant.key);
    if (gap == Gap.notReached &&
        report.scope != ReportScope.diff &&
        !isCritical) {
      continue;
    }
    final start = e.mutant.location.start;
    final end = e.mutant.location.end;
    final key = e.mutant.key;
    final childPart = childProcess.contains(key)
        ? '$POSSIBLY_IN_CHILD_PROCESS; '
        : '';
    final message =
        '${e.mutant.mutator}: ${oneLine(e.mutant.original)} -> ${oneLine(e.mutant.replacement)} ($childPart'
        'if equivalent: mutator accept $key --reason ...)';
    final level = isCritical ? 'error' : 'warning';
    final title = _gapTitle(gap, critical: isCritical);
    out.add(
      '::$level file=${relativePath(root, e.mutant.file)},line=${start.line},col=${start.column + 1},endLine=${end.line},endColumn=${end.column + 1},title=$title::$message',
    );
  }
  return out.join('\n');
}
