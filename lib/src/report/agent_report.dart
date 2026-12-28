// Agent reporter: JSON on stdout for a tool or coding agent that writes the
// next test. One record per undetected mutant with context and fix guidance.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../core/paths.dart';
import '../policy/gate.dart';
import '../policy/status.dart';
import 'simplify_report.dart';
import 'text_report.dart';
import 'workflow_findings.dart';

/// Scopes longer than this many lines are cut to [context] lines each side.
const int maxScopeLines = 80;
const int context = 40;

/// Covering tests listed per mutant; the rest are only counted.
const int maxTests = 10;

String _fixFor(Gap gap) {
  switch (gap) {
    case Gap.notDetected:
      return 'Tests run this code, but none fails when it changes: assert on the observable result that differs (return value, thrown error, state, calls). If no input can tell the two versions apart, accept the mutant instead.';
    case Gap.notInfected:
      return 'Tests reach this code, but never with an input for which the original and the mutated expression differ: add a test input that separates them: a boundary value, or one just outside the range the condition checks.';
    case Gap.notReached:
      return 'No test executes this code: add a test case that reaches it.';
  }
}

/// Tests whose name mentions the function (the last segment of its scope id)
/// first, otherwise in order.
List<String> rankTests(List<String> tests, String scopeId) {
  final name = scopeId.split(RegExp(r'[>.]')).last.toLowerCase();
  bool names(String t) =>
      !name.startsWith('<') &&
      t.substring(t.indexOf('#') + 1).toLowerCase().contains(name);
  return <String>[
    ...tests.where(names),
    ...tests.where((String t) => !names(t)),
  ];
}

String _sliceSource(List<String> lines, int startLine, int endLine) {
  final from = math.min(math.max(0, startLine - 1), lines.length);
  final to = math.min(endLine, lines.length);
  final safeFrom = math.min(from, to);
  return lines.sublist(safeFrom, to).join('\n');
}

/// Builds the structured agent report map.
Map<String, Object?> buildAgentReport(
  Report report,
  String root, {
  ReportExtras? extras,
}) {
  final entries = reported(report);
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  final critical = report.criticalMutants?.toSet() ?? const <String>{};
  final counts = <String, int>{};
  for (final e in entries) {
    final key = e.status.wireName;
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final lines = <String, List<String>>{};
  List<String> linesOf(String file) =>
      lines.putIfAbsent(file, () => File(file).readAsStringSync().split('\n'));
  final gaps = <Map<String, Object?>>[];
  for (final e in entries) {
    final gap = gapOf(e);
    if (gap == null) {
      continue;
    }
    final mutant = e.mutant;
    final key = mutant.key;
    final line = mutant.location.start.line;
    var startLine = mutant.scope.location.start.line;
    var endLine = mutant.scope.location.end.line;
    if (endLine - startLine > maxScopeLines) {
      startLine = math.max(startLine, line - context);
      endLine = math.min(endLine, line + context);
    }
    final scopeId = mutant.scope.id;
    gaps.add(<String, Object?>{
      'key': key,
      'gap': gap.wireName,
      if (e.focus == ReportFocus.recheck) 'recheck': true,
      if (critical.contains(key)) 'critical': true,
      if (childProcess.contains(key)) 'childProcess': true,
      if (isSimplifyCandidate(e, childProcess))
        'simplify': removalKind(mutant)!.wireName,
      'file': relativePath(root, mutant.file),
      'line': line,
      'column': mutant.location.start.column + 1,
      'mutator': mutant.mutator,
      'original': mutant.original,
      'replacement': mutant.replacement,
      'scope': <String, Object?>{
        'id': scopeId,
        'startLine': startLine,
        'endLine': endLine,
        'source': _sliceSource(linesOf(mutant.file), startLine, endLine),
      },
      'coveredBy': rankTests(e.coveredBy, scopeId).take(maxTests).toList(),
      'coveredByCount': e.coveredBy.length,
      'fix': _fixFor(gap),
    });
  }

  final warnings = <Map<String, Object?>>[
    if (extras?.noCoverage ?? false)
      <String, Object?>{'kind': 'noCoverage', 'message': NO_COVERAGE_MESSAGE},
    for (final file in extras?.uncollectedTests ?? const <String>[])
      <String, Object?>{
        'kind': 'uncollectedTest',
        'file': file,
        'message': uncollectedMessage(file),
      },
    for (final skipped in extras?.skippedTests ?? const <SkippedTest>[])
      <String, Object?>{
        'kind': 'skippedTest',
        'file': skipped.file,
        'line': skipped.line,
        'message': skippedMessage(skipped),
      },
    for (final key in extras?.unknownKeys ?? const <String>[])
      <String, Object?>{
        'kind': 'unknownKey',
        'key': key,
        'message': '--only: no mutant with key $key',
      },
    for (final spawning
        in extras?.childProcessTests ?? const <ChildProcessTest>[])
      <String, Object?>{
        'kind': 'childProcessTest',
        'test': spawning.test,
        'command': spawning.command,
        'message': childProcessMessage(spawning.command),
      },
  ];
  final selectionReasons = extras?.selectionReasons;
  final testChanges = extras?.testChanges;
  final estimate = extras?.estimate;
  final acceptance = extras?.acceptance;
  final shard = report.shard;
  final killMatrix = report.killMatrix;
  final scored = hasScore(
    scorePopulation(report).map((ReportEntry e) => e.status),
  );
  return <String, Object?>{
    'version': 1,
    if (shard != null)
      'shard': <String, Object?>{'index': shard.index, 'total': shard.total},
    if (estimate != null) 'estimate': estimate.toJson(),
    'scope': report.scope.wireName,
    'comparison': extras?.comparison ?? 'unavailable',
    'findings': <Map<String, Object?>>[
      for (final finding in workflowFindings(report, extras: extras))
        finding.toJson(),
    ],
    if (selectionReasons != null)
      'selectionReasons': <Map<String, Object?>>[
        for (final reason in selectionReasons) reason.toJson(),
      ],
    if (testChanges != null) 'testChanges': testChanges.toJson(),
    if (extras?.selectionOnly ?? false) 'selection': 'only',
    'score': scored ? report.score : null,
    'counts': counts,
    'gaps': gaps,
    'warnings': warnings,
    if (acceptance != null) 'acceptance': acceptance.toJson(),
    if (killMatrix != null) 'killMatrix': killMatrixToJson(killMatrix),
  };
}

/// Compact single-document JSON for the agent reporter.
String formatAgentReport(Report report, String root, {ReportExtras? extras}) =>
    jsonEncode(buildAgentReport(report, root, extras: extras));
