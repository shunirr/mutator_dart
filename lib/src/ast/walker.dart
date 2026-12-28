// Runtime AST traversal helpers for package:analyzer syntax trees.

import 'package:analyzer/dart/ast/ast.dart';

/// A node together with its parent and named child position in the AST.
final class AstFrame {
  const AstFrame({
    required this.node,
    required this.parent,
    required this.key,
    required this.index,
    required this.depth,
  });

  final AstNode node;
  final AstFrame? parent;

  /// The property name used by the parent to contain [node].
  final String key;

  /// The index in a node list, or `null` for a singular child.
  final int? index;
  final int depth;
}

/// Return `false` to visit a node without descending into its children.
typedef AstVisit = dynamic Function(AstFrame frame);

/// Called after a visited node's children have been walked.
typedef AstLeave = void Function(AstFrame frame);

/// Walk runtime Dart syntax in depth-first pre-order.
///
/// Type syntax, directives, metadata, and declarations without executable
/// bodies are omitted. Returning `false` from [visit] prunes that node's
/// children; [leave] is still called for the visited node.
void walkDartAst(CompilationUnit unit, AstVisit visit, [AstLeave? leave]) {
  _walkNode(unit, visit, leave);
}

/// Walk a subtree using the same filtering rules as [walkDartAst].
void walkDartNode(AstNode node, AstVisit visit, [AstLeave? leave]) {
  _walkNode(node, visit, leave);
}

void _walkNode(
  AstNode node,
  AstVisit visit,
  AstLeave? leave, {
  AstFrame? parent,
  String key = '',
  int? index,
  int depth = 0,
}) {
  if (_isSkipped(node)) return;
  final frame = AstFrame(
    node: node,
    parent: parent,
    key: key,
    index: index,
    depth: depth,
  );
  final descend = visit(frame) != false;
  if (descend) {
    for (final child in _childFrames(frame)) {
      _walkNode(
        child.node,
        visit,
        leave,
        parent: frame,
        key: child.key,
        index: child.index,
        depth: depth + 1,
      );
    }
  }
  leave?.call(frame);
}

final class _ChildFrame {
  const _ChildFrame(this.node, this.key, this.index);
  final AstNode node;
  final String key;
  final int? index;
}

Iterable<_ChildFrame> _childFrames(AstFrame frame) sync* {
  for (final property in _namedChildEntities(frame.node)) {
    final name = property.name as String;
    final value = property.value;
    if (value is AstNode) {
      yield _ChildFrame(value, name, null);
    } else if (value is Iterable) {
      var index = 0;
      for (final child in value) {
        if (child is AstNode) {
          yield _ChildFrame(child, name, index);
        }
        index++;
      }
    }
  }
}

Iterable<dynamic> _namedChildEntities(AstNode node) {
  try {
    final entities = (node as dynamic).namedChildEntities;
    if (entities is Iterable) return entities;
  } on Object {
    // Older analyzer ASTs expose named children directly; newer ones retain it
    // on their concrete implementation while AstNode only exposes childEntities.
  }
  return node.childEntities.map(_FallbackChild.new);
}

final class _FallbackChild {
  const _FallbackChild(this.value);
  final Object value;
  String get name => '';
}

bool _isSkipped(AstNode node) {
  if (node is Directive || node is Annotation || _isTypeNode(node)) return true;
  if (node is FunctionDeclaration) {
    return node.externalKeyword != null ||
        node.functionExpression.body is EmptyFunctionBody;
  }
  if (node is MethodDeclaration) {
    return node.externalKeyword != null || node.body is EmptyFunctionBody;
  }
  if (node is ConstructorDeclaration) {
    return node.externalKeyword != null;
  }
  return false;
}

bool _isTypeNode(AstNode node) =>
    node is TypeAnnotation ||
    node is TypeParameterList ||
    node is TypeArgumentList;
