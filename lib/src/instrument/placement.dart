// Placement rules for safely switching Dart mutations at runtime.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import '../ast/walker.dart';

enum PlacementKind { expression, statement, body }

final class PlacementTarget {
  const PlacementTarget({required this.frame, required this.kind});

  final AstFrame frame;
  final PlacementKind kind;
}

/// Finds the smallest syntactic location that can host runtime switching.
///
/// Constant expressions are hoisted as a whole to the expression boundary
/// that owns the `const` keyword. Contexts such as annotations and constant
/// patterns have no runtime expression boundary and cannot be instrumented.
PlacementTarget? findPlacement(AstFrame anchor) {
  if (_canBreakPromotion(anchor.node)) return null;
  final constant = _constantExpressionBoundary(anchor);
  if (constant.blocked) return null;
  if (constant.frame case final AstFrame frame) {
    if (_expressionAllowed(frame)) {
      return PlacementTarget(frame: frame, kind: PlacementKind.expression);
    }
    return null;
  }

  for (AstFrame? frame = anchor; frame != null; frame = frame.parent) {
    final node = frame.node;
    if (node is CompilationUnit) break;

    if (node is Expression && _isVoidStatementContext(frame, node)) {
      final statementFrame = frame.parent!;
      return PlacementTarget(
        frame: statementFrame,
        kind: PlacementKind.statement,
      );
    }

    final kind = _placementKind(frame);
    if (kind != null) {
      return PlacementTarget(frame: frame, kind: kind);
    }
  }
  return null;
}

// Switching the result of a type or null test can invalidate promotions in
// a branch or after an early return. Leave these guards for direct application.
bool _canBreakPromotion(AstNode anchor) {
  for (AstNode? node = anchor; node is Expression; node = node.parent) {
    final parent = node.parent;
    final guardsBranch = switch (parent) {
      IfStatement(:final expression) ||
      IfElement(:final expression) => identical(expression, node),
      WhileStatement(:final condition) ||
      ConditionalExpression(:final condition) ||
      DoStatement(:final condition) => identical(condition, node),
      ForParts(:final condition) => identical(condition, node),
      BinaryExpression(:final operator, :final leftOperand) =>
        (operator.lexeme == '&&' || operator.lexeme == '||') &&
            identical(leftOperand, node),
      AssertStatement(:final condition) => identical(condition, node),
      _ => false,
    };
    if (!guardsBranch) continue;
    var promotes = false;
    walkDartNode(node, (frame) {
      final test = frame.node;
      final subject = switch (test) {
        IsExpression(:final expression) => expression,
        BinaryExpression(
          :final operator,
          :final leftOperand,
          :final rightOperand,
        )
            when operator.lexeme == '==' || operator.lexeme == '!=' =>
          leftOperand is NullLiteral
              ? rightOperand
              : rightOperand is NullLiteral
              ? leftOperand
              : null,
        _ => null,
      };
      if (subject == null) return true;
      final name = subject.unParenthesized.endToken;
      if (!name.isIdentifier) return true;
      final end = test.thisOrAncestorOfType<FunctionBody>()?.end ?? parent!.end;
      for (
        var token = test.endToken.next;
        token != null && token.offset < end;
        token = token.next
      ) {
        if (token.lexeme == name.lexeme) {
          promotes = true;
          break;
        }
      }
      return !promotes;
    });
    if (promotes) return true;
  }
  return false;
}

/// True when runtime code cannot be inserted anywhere inside this anchor.
bool isInConstantContext(AstFrame anchor) =>
    _constantExpressionBoundary(anchor).blocked;

PlacementKind? _placementKind(AstFrame frame) {
  final node = frame.node;
  final parent = frame.parent?.node;
  if (parent == null) return null;

  if (node is Block) {
    final owner = parent is BlockFunctionBody
        ? frame.parent?.parent?.node
        : parent;
    if (_isFunctionBodyOwner(owner)) {
      if (_hasSuperInitializer(owner)) return null;
      return PlacementKind.body;
    }
    if (parent is TryStatement || parent is CatchClause) {
      return PlacementKind.body;
    }
    return _statementAllowed(frame) ? PlacementKind.statement : null;
  }

  if (node is Statement) {
    return _statementAllowed(frame) ? PlacementKind.statement : null;
  }
  if (node is Expression && _expressionAllowed(frame)) {
    return PlacementKind.expression;
  }
  return null;
}

bool _statementAllowed(AstFrame frame) {
  final parent = frame.parent?.node;
  final node = frame.node;
  if (parent is LabeledStatement) return false;
  if (node is ExpressionStatement && _isSuperCall(node.expression)) {
    return false;
  }
  return switch (parent) {
    Block() ||
    SwitchCase() ||
    SwitchDefault() ||
    SwitchPatternCase() ||
    IfStatement() ||
    WhileStatement() ||
    DoStatement() ||
    ForStatement() => true,
    _ => parent is Never,
  };
}

bool _expressionAllowed(AstFrame frame) {
  final node = frame.node;
  final parent = frame.parent!.node;

  if (parent is AdjacentStrings) return false;
  if (node is SuperExpression) return false;
  if (_insideNamedArgument(frame) || _insideInitializerSuperCall(frame)) {
    return false;
  }
  if (_isCascadeTarget(frame)) return false;
  if (_isAssignmentTarget(frame)) return false;
  if (_isCallTarget(frame) || _isUpdateOperand(frame)) return false;

  if (parent is PropertyAccess && frame.key == 'propertyName') return false;
  if (parent is PrefixedIdentifier && frame.key == 'identifier') return false;
  if (parent is MethodInvocation && frame.key == 'methodName') return false;
  return true;
}

bool _isVoidStatementContext(AstFrame frame, Expression node) {
  final parent = frame.parent?.node;
  if (parent is! ExpressionStatement || !identical(parent.expression, node)) {
    return false;
  }
  return node is MethodInvocation ||
      node is FunctionExpressionInvocation ||
      node is AwaitExpression;
}

({AstFrame? frame, bool blocked}) _constantExpressionBoundary(AstFrame anchor) {
  AstFrame? boundary;
  for (AstFrame? frame = anchor; frame != null; frame = frame.parent) {
    final node = frame.node;
    if (node is ConstructorDeclaration &&
        node.constKeyword != null &&
        node.initializers.any(
          (initializer) => _containsNode(initializer, anchor.node),
        )) {
      return (frame: null, blocked: true);
    }
    if (node is Annotation ||
        node is DartPattern ||
        node is EnumConstantDeclaration ||
        node is FormalParameter &&
            node.defaultClause != null &&
            _containsNode(node.defaultClause!, anchor.node)) {
      return (frame: null, blocked: true);
    }
    if (node is VariableDeclarationList &&
        node.keyword?.type == Keyword.CONST &&
        _containsNode(node, anchor.node)) {
      return (frame: null, blocked: true);
    }
    if (node is Expression && _hasConstKeyword(node)) {
      boundary = frame;
    }
  }
  return (frame: boundary, blocked: false);
}

bool _hasConstKeyword(Expression expression) => switch (expression) {
  InstanceCreationExpression(:final isConst) => isConst,
  RecordLiteral(:final constKeyword) => constKeyword != null,
  ListLiteral(:final constKeyword) => constKeyword != null,
  SetOrMapLiteral(:final constKeyword) => constKeyword != null,
  _ => false,
};

bool _containsNode(AstNode outer, AstNode inner) =>
    outer.offset <= inner.offset && inner.end <= outer.end;

bool _insideNamedArgument(AstFrame frame) {
  for (AstFrame? current = frame; current != null; current = current.parent) {
    final node = current.node;
    if (node is NamedArgument) return true;
    if (node is ArgumentList ||
        node is ExpressionStatement ||
        node is Statement ||
        node is FunctionExpression ||
        node is FunctionDeclaration ||
        node is MethodDeclaration) {
      return false;
    }
  }
  return frame.parent?.node is Never;
}

bool _insideInitializerSuperCall(AstFrame frame) {
  for (AstFrame? current = frame; current != null; current = current.parent) {
    if (current.node is SuperConstructorInvocation) return true;
    if (current.node is ConstructorDeclaration) return false;
  }
  return frame.parent?.node is Never;
}

bool _isSuperCall(Expression expression) =>
    expression is MethodInvocation && expression.target is SuperExpression;

bool _isCascadeTarget(AstFrame frame) {
  for (
    AstFrame? current = frame;
    current?.parent != null;
    current = current.parent
  ) {
    final parent = current!.parent!.node;
    if (parent is CascadeExpression) {
      if (identical(parent.target, current.node)) return true;
    }
  }
  return false;
}

bool _isAssignmentTarget(AstFrame frame) {
  var current = frame;
  while (current.parent != null) {
    final parent = current.parent!.node;
    if (parent is ParenthesizedExpression) {
      current = current.parent!;
      continue;
    }
    if (parent is AsExpression) {
      current = current.parent!;
      continue;
    }
    if (parent is PropertyAccess && identical(parent.target, current.node)) {
      current = current.parent!;
      continue;
    }
    if (parent is IndexExpression && identical(parent.target, current.node)) {
      current = current.parent!;
      continue;
    }
    if (parent is AssignmentExpression &&
        identical(parent.leftHandSide, current.node)) {
      return true;
    }
    return false;
  }
  return frame.parent?.node is Never;
}

bool _isCallTarget(AstFrame frame) {
  var current = frame;
  while (current.parent != null) {
    final parent = current.parent!.node;
    if (parent is ParenthesizedExpression) {
      current = current.parent!;
      continue;
    }
    if (parent is AsExpression) {
      current = current.parent!;
      continue;
    }
    return parent is FunctionExpressionInvocation &&
        identical(parent.function, current.node);
  }
  return frame.parent?.node is Never;
}

bool _isUpdateOperand(AstFrame frame) {
  final parent = frame.parent?.node;
  if (parent is PrefixExpression) {
    return const <String>{'++', '--'}.contains(parent.operator.lexeme);
  }
  return parent is PostfixExpression;
}

bool _hasSuperInitializer(AstNode? node) {
  if (node is! ConstructorDeclaration) return false;
  return node.initializers.any(
    (ConstructorInitializer initializer) =>
        initializer is SuperConstructorInvocation,
  );
}

bool _isFunctionBodyOwner(AstNode? owner) => switch (owner) {
  FunctionDeclaration() ||
  MethodDeclaration() ||
  FunctionExpression() ||
  ConstructorDeclaration() => true,
  _ => owner is Never,
};
