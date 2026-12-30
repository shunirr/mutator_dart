// --since: which mutants the diff touches, which outside it must be rechecked,
// and warnings for changed test files the runner ignores or skips.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/walker.dart';
import '../core/classify.dart' show killingTests;
import '../core/diff.dart';
import '../core/text.dart';
import '../core/types.dart';
import '../git/git_client.dart';
import '../report/text_report.dart' show SkippedTest;
import 'test_impact.dart' show PriorDetection;

/// Changed new-side lines by file (`null` for an untracked whole file) and old
/// paths removed by a deletion or rename.
final class SinceChanges {
  SinceChanges({
    required Map<String, List<int>?> lines,
    required List<String> removed,
  }) : lines = _freezeLines(lines),
       removed = List<String>.unmodifiable(removed);

  final Map<String, List<int>?> lines;
  final List<String> removed;

  @override
  String toString() =>
      'SinceChanges(lines: ${lines.length}, removed: ${removed.length})';
}

Map<String, List<int>?> _freezeLines(Map<String, List<int>?> lines) {
  final out = <String, List<int>?>{};
  for (final entry in lines.entries) {
    final numbers = entry.value;
    out[entry.key] = numbers == null ? null : List<int>.unmodifiable(numbers);
  }
  return Map<String, List<int>?>.unmodifiable(out);
}

/// Changed lines and removed paths since the merge base of [since] and HEAD.
SinceChanges changesSince(String root, String since) {
  final lines = <String, List<int>?>{};
  final removed = <String>[];
  bool isFile(String rel) => FileSystemEntity.isFileSync(p.join(root, rel));
  for (final fileDiff in parseUnifiedDiff(gitDiff(root, since))) {
    final oldPath = fileDiff.oldPath;
    if (oldPath != null && oldPath != fileDiff.newPath) {
      removed.add(oldPath);
    }
    final newPath = fileDiff.newPath;
    if (newPath != null && isFile(newPath)) {
      lines[newPath] = changedLines(fileDiff);
    }
  }
  for (final rel in changedFiles(root, since, untracked: true)) {
    if (!lines.containsKey(rel) && isFile(rel)) {
      lines[rel] = null;
    }
  }
  return SinceChanges(lines: lines, removed: removed);
}

/// Keys of mutants touched by [lines] at [mode] granularity.
Set<String> diffTouched(
  String root,
  Map<String, List<int>?> lines,
  Iterable<Mutant> mutants,
  SelectMode mode,
) {
  final mutantFiles = <String>{
    for (final mutant in mutants)
      p.isAbsolute(mutant.file)
          ? p.normalize(mutant.file)
          : p.normalize(p.join(root, mutant.file)),
  };
  final changed = <String, List<Range>>{};
  for (final entry in lines.entries) {
    final abs = p.normalize(p.join(root, entry.key));
    if (!mutantFiles.contains(abs)) {
      continue;
    }
    final String source;
    try {
      source = File(abs).readAsStringSync();
    } on FileSystemException {
      continue;
    }
    final numbers = entry.value;
    changed[abs] = numbers == null
        ? <Range>[Range(start: 0, end: source.length)]
        : lineRanges(source, numbers);
  }
  return <String>{
    for (final mutant in selectMutants(mutants, changed, mode)) mutant.key,
  };
}

/// The mutants a --since run reports: those in the diff, and those outside it
/// that were killed before by tests that are all gone now, so a deleted test
/// cannot hide. Code a changed test merely covers is left out.
Map<String, String> sinceFocus(
  Set<String> touched,
  List<MutantResult> previous,
  List<TestInfo> tests, [
  List<PriorDetection> history = const <PriorDetection>[],
]) {
  final focus = <String, String>{for (final key in touched) key: 'diff'};
  final present = <String>{for (final test in tests) test.id};
  for (final result in previous) {
    if (focus.containsKey(result.key) || result.status != MutantStatus.killed) {
      continue;
    }
    if (killingTests(result).every((String test) => !present.contains(test))) {
      focus[result.key] = 'recheck';
    }
  }
  for (final result in history) {
    if (!focus.containsKey(result.key) &&
        result.previousKillers.every(
          (String test) => !present.contains(test),
        )) {
      focus[result.key] = 'recheck';
    }
  }
  return focus;
}

/// Dart test file pattern: *_test.dart anywhere, *.test.dart / *.spec.dart,
/// or files under a `__tests__` directory.
final RegExp testFilePattern = RegExp(
  r'(^|/)__tests__/|(^|/)[^/]+_test\.dart$|\.(?:test|spec)\.dart$',
);

/// Whether [file] follows a conventional Dart test filename.
bool isTestFile(String file) => testFilePattern.hasMatch(file);

/// Changed files that look like tests but are not among the runner's test
/// files: they kill nothing, so the mutants only they would kill look
/// undetected.
List<String> uncollectedTests(
  List<String> changed,
  Set<String> collected, [
  bool Function(String file) excluded = _neverExcluded,
]) => <String>[
  for (final file in changed)
    if (isTestFile(file) && !collected.contains(file) && !excluded(file)) file,
]..sort();

bool _neverExcluded(String file) => false;

const Set<String> _testCallNames = <String>{'test', 'group', 'testWidgets'};

bool _isSkippedValue(Expression value) {
  if (value is BooleanLiteral) {
    return value.value;
  }
  if (value is NullLiteral) {
    return false;
  }
  return true;
}

void _collectSkipLines(
  ArgumentList arguments,
  List<int> starts,
  Set<int> skipLines,
) {
  for (final argument in arguments.arguments) {
    if (argument is! NamedArgument) {
      continue;
    }
    if (argument.name.lexeme != 'skip') {
      continue;
    }
    if (!_isSkippedValue(argument.argumentExpression)) {
      continue;
    }
    skipLines.add(position(starts, argument.offset).line);
  }
}

/// Skipped tests on the given 1-based [lines] of a Dart test file: a test
/// added with `skip:` checks nothing.
List<SkippedTest> skippedTests(
  String file,
  String source,
  Iterable<int> lines,
) {
  if (!isTestFile(file)) {
    return const <SkippedTest>[];
  }
  final parsed = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  );
  final starts = lineStarts(source);
  final prefixes = parsed.unit.directives
      .whereType<ImportDirective>()
      .map((d) => d.prefix?.name)
      .nonNulls
      .toSet();
  final skipLines = <int>{};
  walkDartAst(parsed.unit, (frame) {
    final node = frame.node;
    if (node is MethodInvocation &&
        (node.target == null || prefixes.contains(node.target?.toSource())) &&
        _testCallNames.contains(node.methodName.name)) {
      _collectSkipLines(node.argumentList, starts, skipLines);
    } else if (node is FunctionExpressionInvocation &&
        node.function is SimpleIdentifier &&
        _testCallNames.contains((node.function as SimpleIdentifier).name)) {
      _collectSkipLines(node.argumentList, starts, skipLines);
    }
    return true;
  });
  final sourceLines = source.split('\n');
  return <SkippedTest>[
    for (final line in lines)
      if (skipLines.contains(line) && line >= 1 && line <= sourceLines.length)
        SkippedTest(file: file, line: line, text: sourceLines[line - 1].trim()),
  ];
}

/// Skipped tests among the changed lines of changed test files.
List<SkippedTest> skippedInDiff(String root, Map<String, List<int>?> lines) {
  final out = <SkippedTest>[];
  for (final entry in lines.entries) {
    if (!isTestFile(entry.key)) {
      continue;
    }
    final String source;
    try {
      source = File(p.join(root, entry.key)).readAsStringSync();
    } on FileSystemException {
      continue;
    }
    final numbers = entry.value;
    final changedLines =
        numbers ??
        List<int>.generate(source.split('\n').length, (int i) => i + 1);
    out.addAll(skippedTests(entry.key, source, changedLines));
  }
  return out;
}
