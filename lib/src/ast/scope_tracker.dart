// Position-independent scope extraction and source normalization.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import '../core/hash.dart';
import '../core/text.dart';
import '../core/types.dart';
import 'facts.dart';
import 'walker.dart';

/// True for ids assigned to executable code at the top level of a library.
bool isTopLevelScope(String scopeId) => scopeId.startsWith('<top');

/// Remove comments and irrelevant layout while retaining token boundaries,
/// string contents, and optional nested-function holes.
String normalizeDartSource(
  String source,
  Range range,
  List<Range> comments,
  List<Range> literals, [
  List<Range> holes = const <Range>[],
]) {
  final skippedComments =
      comments
          .where(
            (Range item) => item.start >= range.start && item.end <= range.end,
          )
          .toList()
        ..sort(_compareRanges);
  final keptLiterals =
      literals
          .where(
            (Range item) => item.start >= range.start && item.end <= range.end,
          )
          .toList()
        ..sort(_compareRanges);
  final nestedHoles =
      holes
          .where(
            (Range item) => item.start >= range.start && item.end <= range.end,
          )
          .toList()
        ..sort(_compareRanges);

  final out = StringBuffer();
  var pendingSpace = false;
  var lastCodeUnit = -1;

  void emit(String text) {
    if (text.isEmpty) return;
    final firstCodeUnit = text.codeUnitAt(0);
    if (pendingSpace && _needsSeparator(lastCodeUnit, firstCodeUnit)) {
      out.write(' ');
    }
    pendingSpace = false;
    out.write(text);
    lastCodeUnit = text.codeUnitAt(text.length - 1);
  }

  var offset = range.start;
  var commentIndex = 0;
  var literalIndex = 0;
  var holeIndex = 0;
  while (offset < range.end) {
    while (commentIndex < skippedComments.length &&
        skippedComments[commentIndex].end <= offset) {
      commentIndex++;
    }
    while (literalIndex < keptLiterals.length &&
        keptLiterals[literalIndex].end <= offset) {
      literalIndex++;
    }
    while (holeIndex < nestedHoles.length &&
        nestedHoles[holeIndex].end <= offset) {
      holeIndex++;
    }

    final hole = holeIndex < nestedHoles.length ? nestedHoles[holeIndex] : null;
    if (hole != null && hole.start == offset) {
      emit('\u0192');
      offset = hole.end;
      continue;
    }
    final comment = commentIndex < skippedComments.length
        ? skippedComments[commentIndex]
        : null;
    if (comment != null && comment.start == offset) {
      pendingSpace = true;
      offset = comment.end;
      continue;
    }
    final literal = literalIndex < keptLiterals.length
        ? keptLiterals[literalIndex]
        : null;
    if (literal != null && literal.start == offset) {
      emit(source.substring(literal.start, literal.end));
      offset = literal.end;
      continue;
    }

    final codeUnit = source.codeUnitAt(offset);
    if (_isWhitespace(codeUnit)) {
      pendingSpace = true;
    } else {
      emit(String.fromCharCode(codeUnit));
    }
    offset++;
  }
  return out.toString();
}

/// Compatibility name for callers ported from the upstream source package.
String normalize(
  String source,
  Range range,
  List<Range> comments,
  List<Range> literals, [
  List<Range> holes = const <Range>[],
]) => normalizeDartSource(source, range, comments, literals, holes);

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 ||
    (codeUnit >= 0x09 && codeUnit <= 0x0d) ||
    codeUnit == 0x85 ||
    codeUnit == 0xa0 ||
    codeUnit == 0x1680 ||
    (codeUnit >= 0x2000 && codeUnit <= 0x200a) ||
    codeUnit == 0x2028 ||
    codeUnit == 0x2029 ||
    codeUnit == 0x202f ||
    codeUnit == 0x205f ||
    codeUnit == 0x3000;

bool _needsSeparator(int left, int right) {
  if (left.isNegative) return false;
  if (_isWord(left) && _isWord(right)) return true;
  const operatorChars = '=<>!~?+-*/%&|^.';
  final leftChar = String.fromCharCode(left);
  final rightChar = String.fromCharCode(right);
  return operatorChars.contains(leftChar) && operatorChars.contains(rightChar);
}

bool _isWord(int codeUnit) {
  if (codeUnit == 0x24 || codeUnit == 0x5f) return true;
  final character = String.fromCharCode(codeUnit);
  return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(character);
}

int _compareRanges(Range left, Range right) {
  if (left.start < right.start) return -1;
  if (left.start > right.start) return 1;
  return left.end.compareTo(right.end);
}

/// Tracks scope identity, content hashes, references, and initialization hashes.
final class ScopeTracker {
  ScopeTracker(this.source, this.unit, {this.file = '<source>'})
    : _comments = _commentRanges(unit),
      _literals = _literalRanges(unit);

  final String source;
  final CompilationUnit unit;
  final String file;
  final List<Range> _comments;
  final List<Range> _literals;
  List<Scope>? _cachedScopes;

  /// The scopes in source order. The result is cached after the first call.
  List<Scope> get scopes => _cachedScopes ??= _collectScopes();

  /// Returns all scopes in source order.
  List<Scope> track() => scopes;

  /// Returns all scopes in source order.
  List<Scope> extract() => scopes;

  /// Hash normalized source for [node], including nested functions only when
  /// [includeNested] is true.
  String hashOf(AstNode node, {bool includeNested = false}) {
    final holes = includeNested ? const <Range>[] : _nestedScopeRanges(node);
    final normalized = normalizeDartSource(
      source,
      Range(start: node.offset, end: node.end),
      _comments,
      _literals,
      holes,
    );
    return cyrb53(normalized);
  }

  List<Scope> _collectScopes() {
    final starts = lineStarts(source);
    final scopes = <Scope>[];
    final stack = <_ScopeBuild>[];
    final usedIds = <String>{};
    final anonCounts = <String, int>{};

    walkDartAst(
      unit,
      (AstFrame frame) {
        final functionScope = _isFunctionScope(frame);
        final topLevel =
            frame.parent?.node is CompilationUnit &&
            stack.isEmpty &&
            !functionScope;
        final startsScope = functionScope || topLevel;
        if (startsScope) {
          final baseId = _scopeName(frame, stack, anonCounts, hashOf);
          var id = baseId;
          if (usedIds.contains(id)) {
            final stem =
                '$id#${hashOf(frame.node).padRight(6, '0').substring(0, 6)}';
            id = stem;
            for (var suffix = 2; usedIds.contains(id); suffix++) {
              id = '$stem#$suffix';
            }
          }
          usedIds.add(id);
          final build = _ScopeBuild(
            id: id,
            node: frame.node,
            topLevel: topLevel,
            depth: frame.depth,
          );
          stack.add(build);
        }

        if (isReference(frame)) {
          final name = _identifierName(frame.node);
          if (name != null) stack.last.refs.add(name);
        }
        return true;
      },
      (AstFrame frame) {
        if (stack.isEmpty) return;
        if (stack.last.depth != frame.depth ||
            !identical(stack.last.node, frame.node)) {
          return;
        }
        final build = stack.removeLast();
        final topInfo = build.topLevel ? topLevelInfo(build.node) : null;
        final range = Range(start: build.node.offset, end: build.node.end);
        scopes.add(
          Scope(
            id: build.id,
            hash: hashOf(build.node),
            range: range,
            location: Location(
              start: position(starts, range.start),
              end: position(starts, range.end),
            ),
            refs: build.refs.toList()..sort(),
            declares: topInfo?.declares,
            pure: topInfo?.pure,
            initializationHash: build.topLevel
                ? hashOf(build.node, includeNested: true)
                : null,
          ),
        );
      },
    );
    scopes.sort(
      (Scope left, Scope right) => _compareRanges(left.range, right.range),
    );
    return List<Scope>.unmodifiable(scopes);
  }

  List<Range> _nestedScopeRanges(AstNode root) {
    final ranges = <Range>[];
    void visit(AstNode node) {
      for (final child in _childrenOf(node)) {
        final declarationWrapper =
            child is FunctionExpression && node is FunctionDeclaration;
        if (_isFunctionScopeNode(child) &&
            !declarationWrapper &&
            !identical(child, root)) {
          ranges.add(Range(start: child.offset, end: child.end));
        } else {
          visit(child);
        }
      }
    }

    visit(root);
    ranges.sort(_compareRanges);
    return ranges;
  }
}

final class _ScopeBuild {
  _ScopeBuild({
    required this.id,
    required this.node,
    required this.topLevel,
    required this.depth,
  });

  final String id;
  final AstNode node;
  final bool topLevel;
  final int depth;
  final Set<String> refs = <String>{};
}

bool _isFunctionScope(AstFrame frame) {
  if (!_isFunctionScopeNode(frame.node)) return false;
  return frame.node is! FunctionExpression ||
      frame.parent?.node is! FunctionDeclaration;
}

bool _isFunctionScopeNode(AstNode node) => switch (node) {
  FunctionDeclaration() ||
  MethodDeclaration() ||
  ConstructorDeclaration() ||
  FunctionExpression() => true,
  _ => false,
};

String _scopeName(
  AstFrame frame,
  List<_ScopeBuild> stack,
  Map<String, int> anonCounts,
  String Function(AstNode node, {bool includeNested}) hashOf,
) {
  if (frame.parent?.node is CompilationUnit && !_isFunctionScope(frame)) {
    final hash = hashOf(frame.node);
    return '<top:${hash.padRight(6, '0').substring(0, 6)}>';
  }
  final node = frame.node;
  final parentScope = stack.isNotEmpty && !isTopLevelScope(stack.last.id)
      ? stack.last.id
      : '';
  var localName = _functionName(frame);
  if (localName == null) {
    final count = (anonCounts[parentScope] ?? 0) + 1;
    anonCounts[parentScope] = count;
    localName = '<anon$count>';
  }
  if (node is MethodDeclaration || node is ConstructorDeclaration) {
    final owner = _ownerName(frame);
    if (owner != null) {
      localName = node is ConstructorDeclaration && node.name == null
          ? owner
          : '$owner.$localName';
    }
  }
  if (parentScope.isNotEmpty) return '$parentScope>$localName';
  return localName;
}

String? _functionName(AstFrame frame) {
  final node = frame.node;
  if (node is FunctionDeclaration) {
    final name = node.name.lexeme;
    if (node.isGetter) return 'get $name';
    if (node.isSetter) return 'set $name';
    return name;
  }
  if (node is MethodDeclaration) {
    final name = node.name.lexeme;
    if (node.isGetter) return 'get $name';
    if (node.isSetter) return 'set $name';
    if (node.isOperator) return 'operator $name';
    return name;
  }
  if (node is ConstructorDeclaration) {
    final constructorName = node.name?.lexeme;
    return constructorName == null || constructorName.isEmpty
        ? ''
        : constructorName;
  }
  final parent = frame.parent?.node;
  if (parent is VariableDeclaration) return parent.name.lexeme;
  if (parent is AssignmentExpression) return parent.leftHandSide.toSource();
  ArgumentList? argumentList;
  AstNode? invocation;
  if (parent is ArgumentList) {
    argumentList = parent;
    invocation = frame.parent?.parent?.node;
  } else if (parent is Argument) {
    final argumentParent = frame.parent?.parent;
    if (argumentParent?.node is ArgumentList) {
      argumentList = argumentParent!.node as ArgumentList;
      invocation = argumentParent.parent?.node;
    }
  }
  if (argumentList != null) {
    final call = _callNameForNode(invocation);
    if (call != null) {
      final label = argumentList.arguments.isEmpty
          ? null
          : _stringValue(argumentList.arguments.first);
      return label == null ? call : '$call("${_escapeLabel(label)}")';
    }
  }
  return null;
}

String? _ownerName(AstFrame frame) {
  for (
    var ancestor = frame.parent;
    ancestor != null;
    ancestor = ancestor.parent
  ) {
    final node = ancestor.node;
    if (node is ClassDeclaration ||
        node is MixinDeclaration ||
        node is EnumDeclaration ||
        node is ExtensionDeclaration ||
        node is ExtensionTypeDeclaration) {
      return _enclosingTypeName(ancestor);
    }
  }
  return null;
}

String _enclosingTypeName(AstFrame frame) {
  final node = frame.node;
  if (node is ClassDeclaration) return node.namePart.typeName.lexeme;
  if (node is MixinDeclaration) return node.name.lexeme;
  if (node is EnumDeclaration) return node.namePart.typeName.lexeme;
  if (node is ExtensionTypeDeclaration) return node.namePart.typeName.lexeme;
  if (node is ExtensionDeclaration) {
    final name = node.name?.lexeme;
    if (name != null && name.isNotEmpty) return name;
    final extendedType = node.onClause?.extendedType.toSource() ?? 'Object';
    return 'extension on $extendedType';
  }
  return '<unknown>';
}

String? _callNameForNode(AstNode? node) {
  if (node is MethodInvocation) {
    return node.methodName.name;
  }
  if (node is FunctionExpressionInvocation) return node.function.toSource();
  return null;
}

String? _stringValue(AstNode node) {
  if (node is SimpleStringLiteral) return node.value;
  if (node is AdjacentStrings) {
    final values = node.strings.map(_stringValue).toList();
    if (values.every((String? value) => value != null)) {
      return values.cast<String>().join();
    }
  }
  return null;
}

String _escapeLabel(String value) => value
    .replaceAll('\\', '\\\\')
    .replaceAll('"', '\\"')
    .replaceAll('\n', '\\n')
    .replaceAll('\r', '\\r');

String? _identifierName(AstNode node) =>
    node is SimpleIdentifier ? node.name : null;

Iterable<AstNode> _childrenOf(AstNode node) sync* {
  yield* node.childEntities.whereType<AstNode>();
}

List<Range> _commentRanges(CompilationUnit unit) {
  final ranges = <Range>[];
  Token? token = unit.beginToken;
  while (token != null) {
    for (
      Token? comment = token.precedingComments;
      comment != null;
      comment = comment.next
    ) {
      ranges.add(Range(start: comment.offset, end: comment.end));
    }
    if (token.isEof) break;
    token = token.next;
  }
  ranges.sort(_compareRanges);
  return List<Range>.unmodifiable(ranges);
}

List<Range> _literalRanges(CompilationUnit unit) {
  final ranges = <Range>[];
  walkDartAst(unit, (AstFrame frame) {
    final node = frame.node;
    if (node is SimpleStringLiteral) {
      ranges.add(Range(start: node.offset, end: node.end));
    } else if (node is InterpolationString) {
      ranges.add(Range(start: node.contentsOffset, end: node.contentsEnd));
    }
    return true;
  });
  ranges.sort(_compareRanges);
  return List<Range>.unmodifiable(ranges);
}

/// Parse [source] and extract its position-independent scopes.
List<Scope> extractScopes(String file, String source) {
  final parsed = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  );
  if (parsed.errors.isNotEmpty) {
    throw FormatException(
      'Failed to parse $file: ${parsed.errors.first.message}',
    );
  }
  return ScopeTracker(source, parsed.unit, file: file).scopes;
}
