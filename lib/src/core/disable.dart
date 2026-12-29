// Comment directive parser for `mutator-disable[-next-line|-line]`,
// `mutator-enable`, `Stryker disable|restore`, and `mutator-critical`.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:meta/meta.dart';

import 'types.dart';

/// Minimal comment token representation independent of AST parser internals.
@immutable
final class CommentLike {
  const CommentLike({
    required this.value,
    required this.start,
    required this.end,
  });

  /// Raw comment lexeme (with or without `//` / `/* ... */` delimiters).
  final String value;

  /// Start UTF-16 offset in source.
  final int start;

  /// Exclusive end UTF-16 offset in source.
  final int end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CommentLike &&
          other.value == value &&
          other.start == start &&
          other.end == end;

  @override
  int get hashCode => Object.hash(value, start, end);

  @override
  String toString() => 'CommentLike(start: $start, end: $end, value: $value)';
}

/// Maps a UTF-16 source offset to a 1-based line number.
typedef LineOf = int Function(int offset);

/// Lookup returning `'disabled'` / `'disabled: <reason>'`, or `null` if active.
typedef DisableLookup = String? Function(MutatorName mutator, int offset);

enum _DirectiveKind { disable, enable }

enum _DirectiveScope { line, region }

final class _Directive {
  const _Directive({
    required this.kind,
    required this.mutators,
    required this.reason,
    required this.scope,
    required this.line,
    required this.offset,
  });

  final _DirectiveKind kind;

  /// `null` means all mutators.
  final Set<String>? mutators;
  final String? reason;

  /// `'line'` applies to [line] only; `'region'` applies from [offset] onwards.
  final _DirectiveScope scope;
  final int line;
  final int offset;
}

// mutator-disable-next-line [Names][: reason] | mutator-disable-line ... |
// mutator-disable ... | mutator-enable ...
final RegExp _ownPattern = RegExp(
  r'^\s*\*?\s*mutator-(disable-next-line|disable-line|disable|enable)\b([^:]*)(?::\s*(.*))?$',
);

// Stryker disable|restore [next-line] names[: reason]
final RegExp _strykerPattern = RegExp(
  r'^\s*\*?\s*Stryker (disable|restore)(?: (next-line))? ([a-zA-Z, ]+?)\s*(?::\s*(.*))?$',
);

// mutator-critical, on the line before a function or class declaration.
final RegExp _criticalPattern = RegExp(r'^\s*\*?\s*mutator-critical\b');

final RegExp _nameSplitPattern = RegExp(r'[\s,]+');

String _commentBody(String raw) {
  if (raw.startsWith('///')) {
    return raw.substring(3).trim();
  }
  if (raw.startsWith('//')) {
    return raw.substring(2).trim();
  }
  if (raw.startsWith('/*') && raw.endsWith('*/') && raw.length >= 4) {
    return raw.substring(2, raw.length - 2).trim();
  }
  return raw.trim();
}

Set<String>? _parseNames(String text) {
  final names = text
      .split(_nameSplitPattern)
      .map((String s) => s.trim())
      .where((String s) => s.isNotEmpty)
      .toList();
  if (names.isEmpty || names.any((String n) => n.toLowerCase() == 'all')) {
    return null;
  }
  return names.toSet();
}

String? _normalizeReason(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) {
    return null;
  }
  return trimmed;
}

_Directive? _parseDirective(CommentLike comment, LineOf lineOf) {
  final body = _commentBody(comment.value);
  final line = lineOf(comment.start);

  final own = _ownPattern.firstMatch(body);
  if (own != null) {
    final verb = own.group(1)!;
    final names = own.group(2) ?? '';
    final reason = _normalizeReason(own.group(3));
    final mutators = _parseNames(names);
    return switch (verb) {
      'disable-next-line' => _Directive(
        kind: _DirectiveKind.disable,
        mutators: mutators,
        reason: reason,
        scope: _DirectiveScope.line,
        line: lineOf(comment.end) + 1,
        offset: comment.end,
      ),
      'disable-line' => _Directive(
        kind: _DirectiveKind.disable,
        mutators: mutators,
        reason: reason,
        scope: _DirectiveScope.line,
        line: line,
        offset: comment.end,
      ),
      'disable' => _Directive(
        kind: _DirectiveKind.disable,
        mutators: mutators,
        reason: reason,
        scope: _DirectiveScope.region,
        line: line,
        offset: comment.end,
      ),
      _ => _Directive(
        kind: _DirectiveKind.enable,
        mutators: mutators,
        reason: reason,
        scope: _DirectiveScope.region,
        line: line,
        offset: comment.end,
      ),
    };
  }

  final stryker = _strykerPattern.firstMatch(body);
  if (stryker != null) {
    final verb = stryker.group(1)!;
    final nextLine = stryker.group(2);
    final names = stryker.group(3) ?? '';
    final reason = _normalizeReason(stryker.group(4));
    final mutators = _parseNames(names);
    if (verb == 'disable' && nextLine != null) {
      return _Directive(
        kind: _DirectiveKind.disable,
        mutators: mutators,
        reason: reason,
        scope: _DirectiveScope.line,
        line: lineOf(comment.end) + 1,
        offset: comment.end,
      );
    }
    return _Directive(
      kind: verb == 'disable' ? _DirectiveKind.disable : _DirectiveKind.enable,
      mutators: mutators,
      reason: reason,
      scope: _DirectiveScope.region,
      line: line,
      offset: comment.end,
    );
  }

  return null;
}

bool _matches(_Directive directive, String mutator) =>
    directive.mutators == null || directive.mutators!.contains(mutator);

String _label(_Directive directive) =>
    directive.reason != null ? 'disabled: ${directive.reason}' : 'disabled';

/// Builds a lookup returning the ignore reason (`'disabled'` /
/// `'disabled: <reason>'`) for a mutant, or `null` when it is enabled.
DisableLookup disabledBy(List<CommentLike> comments, LineOf lineOf) {
  final directives = <_Directive>[];
  for (final comment in comments) {
    final parsed = _parseDirective(comment, lineOf);
    if (parsed != null) {
      directives.add(parsed);
    }
  }
  if (directives.isEmpty) {
    return (MutatorName _, int _) => null;
  }

  final regions =
      directives
          .where((_Directive d) => d.scope == _DirectiveScope.region)
          .toList()
        ..sort((_Directive a, _Directive b) => a.offset.compareTo(b.offset));
  final lines = directives
      .where((_Directive d) => d.scope == _DirectiveScope.line)
      .toList();

  return (MutatorName mutator, int offset) {
    final line = lineOf(offset);
    for (final d in lines) {
      if (d.line == line && _matches(d, mutator)) {
        return _label(d);
      }
    }
    _Directive? active;
    for (final d in regions) {
      if (d.offset > offset) {
        break;
      }
      if (!_matches(d, mutator)) {
        continue;
      }
      active = d.kind == _DirectiveKind.disable ? d : null;
    }
    return active == null ? null : _label(active);
  };
}

/// 1-based lines that follow a `// mutator-critical` comment: the function or
/// class starting there is critical.
Set<int> criticalLines(List<CommentLike> comments, LineOf lineOf) => <int>{
  for (final comment in comments)
    if (_criticalPattern.hasMatch(_commentBody(comment.value)))
      lineOf(comment.end) + 1,
};

/// Extracts all comments in source order from a parsed Dart [CompilationUnit].
List<CommentLike> extractComments(CompilationUnit unit) {
  final out = <CommentLike>[];
  Token? token = unit.beginToken;
  while (token != null) {
    Token? comment = token.precedingComments;
    while (comment != null) {
      out.add(
        CommentLike(
          value: comment.lexeme,
          start: comment.offset,
          end: comment.end,
        ),
      );
      comment = comment.next;
    }
    if (token.isEof) {
      break;
    }
    token = token.next;
  }
  return out;
}

/// Resolves source [Range]s of functions, methods, and classes marked by a
/// preceding `// mutator-critical` comment on the line immediately before them.
List<Range> criticalDeclarationRanges(
  CompilationUnit unit,
  List<CommentLike> comments,
  LineOf lineOf,
) {
  final pending = criticalLines(comments, lineOf);
  if (pending.isEmpty) {
    return const <Range>[];
  }
  final visitor = _CriticalRangeCollector(pending: pending, lineOf: lineOf);
  unit.accept(visitor);
  return visitor.ranges;
}

final class _CriticalRangeCollector extends RecursiveAstVisitor<void> {
  _CriticalRangeCollector({required this.pending, required this.lineOf});

  final Set<int> pending;
  final LineOf lineOf;
  final List<Range> ranges = <Range>[];

  void _check(AstNode node) {
    if (pending.isEmpty) {
      return;
    }
    final startOffset = node is AnnotatedNode
        ? node.firstTokenAfterCommentAndMetadata.offset
        : node.offset;
    final candidateLines = <int>[
      lineOf(startOffset),
      lineOf(node.offset),
      if (node is AnnotatedNode && node.metadata.isNotEmpty)
        lineOf(node.metadata.first.offset),
    ];
    for (final line in candidateLines) {
      if (pending.remove(line)) {
        ranges.add(Range(start: startOffset, end: node.end));
        return;
      }
    }
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    _check(node);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    _check(node);
    super.visitFunctionExpression(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _check(node);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _check(node);
    super.visitConstructorDeclaration(node);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    _check(node);
    super.visitClassDeclaration(node);
  }

  @override
  void visitMixinDeclaration(MixinDeclaration node) {
    _check(node);
    super.visitMixinDeclaration(node);
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    _check(node);
    super.visitExtensionDeclaration(node);
  }

  @override
  void visitEnumDeclaration(EnumDeclaration node) {
    _check(node);
    super.visitEnumDeclaration(node);
  }

  @override
  void visitExtensionTypeDeclaration(ExtensionTypeDeclaration node) {
    _check(node);
    super.visitExtensionTypeDeclaration(node);
  }
}
