// Simplify reporter: code that may be unnecessary because no test observes
// its removal. A separate view of some undetected mutants.

import 'dart:io';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../core/paths.dart';
import '../core/types.dart';
import '../policy/gate.dart';
import 'text_report.dart';

/// Kind of code-removal mutation for simplify candidates.
enum RemovalKind {
  statement('statement'),
  block('block'),
  condition('condition'),
  optionalChain('optionalChain'),
  methodCall('methodCall');

  const RemovalKind(this.wireName);

  final String wireName;
}

/// Returns the removal kind for [mutant], or `null` when it changes a value.
RemovalKind? removalKind(Mutant mutant) {
  switch (mutant.mutator) {
    case 'CallExpression':
      return RemovalKind.statement;
    case 'BlockStatement':
      return RemovalKind.block;
    case 'ConditionalExpression':
      return mutant.replacement == 'true' || mutant.replacement == 'false'
          ? RemovalKind.condition
          : null;
    case 'OptionalChaining':
      return RemovalKind.optionalChain;
    case 'MethodExpression':
      return mutant.replacement.isNotEmpty &&
              mutant.original.length > mutant.replacement.length &&
              mutant.original.startsWith(mutant.replacement)
          ? RemovalKind.methodCall
          : null;
    default:
      return null;
  }
}

/// One removal-type survivor.
@immutable
final class SimplifyCandidate {
  const SimplifyCandidate({
    required this.key,
    required this.kind,
    required this.line,
    required this.column,
    required this.mutator,
    required this.original,
    required this.replacement,
    this.code,
    this.notInfected = false,
  });

  final String key;
  final RemovalKind kind;
  final int line;
  final int column;
  final String mutator;
  final String original;
  final String replacement;

  /// The source line, when the removed text alone says little (`?.`).
  final String? code;

  /// Survived without a run: no covering test reaches it with a value it changes.
  final bool notInfected;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'kind': kind.wireName,
    'line': line,
    'column': column,
    'mutator': mutator,
    'original': original,
    'replacement': replacement,
    if (code != null) 'code': code,
    if (notInfected) 'notInfected': true,
  };
}

/// Simplification candidates grouped by enclosing function.
@immutable
final class SimplifyGroup {
  SimplifyGroup({
    required this.file,
    required this.scope,
    required this.startLine,
    required this.endLine,
    required this.candidates,
  });

  final String file;
  final String scope;
  final int startLine;
  final int endLine;
  final List<SimplifyCandidate> candidates;

  Map<String, Object?> toJson() => <String, Object?>{
    'file': file,
    'scope': scope,
    'startLine': startLine,
    'endLine': endLine,
    'candidates': <Map<String, Object?>>[
      for (final candidate in candidates) candidate.toJson(),
    ],
  };
}

/// Whether [entry] is a covered survivor of a removal mutant that a child
/// process cannot observe.
bool isSimplifyCandidate(ReportEntry entry, Set<String> childProcess) =>
    entry.status == MutantStatus.survived &&
    !childProcess.contains(entry.mutant.key) &&
    removalKind(entry.mutant) != null;

List<String>? _defaultReadLines(String file) {
  try {
    return File(file).readAsStringSync().split('\n');
  } on FileSystemException {
    return null;
  }
}

/// Covered survivors of removal mutants, grouped by enclosing function.
List<SimplifyGroup> simplifyCandidates(
  Report report,
  String root, {
  ReportExtras? extras,
  List<String>? Function(String file)? readLines,
}) {
  final childProcess = report.childProcessMutants?.toSet() ?? const <String>{};
  final read = readLines ?? _defaultReadLines;
  final cache = <String, List<String>?>{};
  List<String>? linesOf(String file) {
    if (!cache.containsKey(file)) {
      cache[file] = read(file);
    }
    return cache[file];
  }

  final entries =
      reported(report)
          .where((ReportEntry e) => isSimplifyCandidate(e, childProcess))
          .toList()
        ..sort((ReportEntry a, ReportEntry b) {
          final byFile = a.mutant.file.compareTo(b.mutant.file);
          if (byFile != 0) {
            return byFile;
          }
          final byRange = a.mutant.range.start.compareTo(b.mutant.range.start);
          if (byRange != 0) {
            return byRange;
          }
          final byLine = a.mutant.location.start.line.compareTo(
            b.mutant.location.start.line,
          );
          if (byLine != 0) {
            return byLine;
          }
          return a.mutant.key.compareTo(b.mutant.key);
        });
  final groups = <String, SimplifyGroup>{};
  for (final entry in entries) {
    final mutant = entry.mutant;
    final id = '${mutant.file}\u0000${mutant.scope.id}';
    var group = groups[id];
    if (group == null) {
      group = SimplifyGroup(
        file: relativePath(root, mutant.file),
        scope: mutant.scope.id,
        startLine: mutant.scope.location.start.line,
        endLine: mutant.scope.location.end.line,
        candidates: <SimplifyCandidate>[],
      );
      groups[id] = group;
    }
    final kind = removalKind(mutant)!;
    final line = mutant.location.start.line;
    String? code;
    if (kind == RemovalKind.optionalChain) {
      final lines = linesOf(mutant.file);
      if (lines != null && line >= 1 && line <= lines.length) {
        code = lines[line - 1].trim();
      }
    }
    final notInfected = entry.reason == 'notInfected';
    group.candidates.add(
      SimplifyCandidate(
        key: mutant.key,
        kind: kind,
        line: line,
        column: mutant.location.start.column + 1,
        mutator: mutant.mutator,
        original: mutant.original,
        replacement: mutant.replacement,
        code: code == null || code.isEmpty ? null : code,
        notInfected: notInfected,
      ),
    );
  }
  return groups.values.toList();
}

const int _labelWidth = 22;

String _label(SimplifyCandidate c) {
  switch (c.kind) {
    case RemovalKind.statement:
      return 'statement removed';
    case RemovalKind.block:
      return 'block emptied';
    case RemovalKind.condition:
      return 'condition always ${c.replacement}';
    case RemovalKind.optionalChain:
      return c.replacement == '.' ? '?. replaced by .' : '?. removed';
    case RemovalKind.methodCall:
      return 'call dropped';
  }
}

String _removed(SimplifyCandidate c) {
  if (c.kind == RemovalKind.methodCall) {
    return oneLine(c.original.substring(c.replacement.length).trim(), 80);
  }
  return oneLine(c.code ?? c.original, 80);
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

/// Formats simplify groups for the `simplify` reporter.
String formatSimplify(List<SimplifyGroup> groups) {
  var total = 0;
  for (final group in groups) {
    total += group.candidates.length;
  }
  if (total == 0) {
    return 'may be unnecessary - no candidates: every removal is observed by a test, or not covered';
  }
  final lines = <String>[
    'may be unnecessary - no test observes the removal of this code (${_plural(total, 'candidate')} in ${_plural(groups.length, 'function')}):',
    'each is also listed as a test gap in the summary; remove the code, or add a test that needs it.',
  ];
  for (final g in groups) {
    lines.add('');
    lines.add('${g.file}  ${g.scope} (lines ${g.startLine}-${g.endLine})');
    var width = 0;
    for (final c in g.candidates) {
      width = math.max(width, '${c.line}:${c.column}'.length);
    }
    for (final c in g.candidates) {
      final note = c.notInfected
          ? '  (no test reaches it with a value it changes)'
          : '';
      lines.add(
        '  ${'${c.line}:${c.column}'.padRight(width)}  ${_label(c).padRight(_labelWidth)}  ${_removed(c)}$note',
      );
    }
  }
  return lines.join('\n');
}
