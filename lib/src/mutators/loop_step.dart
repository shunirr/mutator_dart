// Conservative recognition of helper functions used as forward loop steps.

import 'package:analyzer/dart/ast/ast.dart';

import '../ast/walker.dart';

/// Map a step helper's function node to the call expression in a for update.
///
/// Only simple `var i = 0; i < bound; i += step()` loops are recognized. The
/// loop body must not have effects that could alter the counter or bound, exit
/// early, suspend, or invoke user code.
Map<AstNode, AstNode> loopStepHelpers(CompilationUnit unit) {
  final functions = <String, AstNode>{};
  final loops = <ForStatement>[];

  walkDartAst(unit, (AstFrame frame) {
    final node = frame.node;
    if (node is FunctionDeclaration) {
      functions[node.name.lexeme] = node;
    } else if (node is VariableDeclaration &&
        node.initializer is FunctionExpression &&
        frame.parent?.node is VariableDeclarationList) {
      functions[node.name.lexeme] = node.initializer!;
    } else if (node is ForStatement) {
      loops.add(node);
    }
    return true;
  });

  final result = <AstNode, AstNode>{};
  for (final loop in loops) {
    final parts = loop.forLoopParts;
    if (parts is! ForPartsWithDeclarations) continue;
    final variables = parts.variables.variables;
    if (variables.length != 1) continue;
    final declaration = variables.single;
    final counter = declaration.name.lexeme;
    if (declaration.initializer is! IntegerLiteral ||
        (declaration.initializer as IntegerLiteral).value != 0) {
      continue;
    }
    final condition = parts.condition;
    if (condition is! BinaryExpression ||
        condition.operator.lexeme != '<' ||
        condition.leftOperand is! SimpleIdentifier ||
        (condition.leftOperand as SimpleIdentifier).name != counter ||
        condition.rightOperand is! SimpleIdentifier ||
        (condition.rightOperand as SimpleIdentifier).name == counter) {
      continue;
    }
    if (parts.updaters.length != 1) continue;
    final update = parts.updaters.single;
    if (update is! AssignmentExpression ||
        update.operator.lexeme != '+=' ||
        update.leftHandSide is! SimpleIdentifier ||
        (update.leftHandSide as SimpleIdentifier).name != counter) {
      continue;
    }
    final call = update.rightHandSide;
    final helperName = switch (call) {
      MethodInvocation(target: null, methodName: final name) => name.name,
      FunctionExpressionInvocation(function: SimpleIdentifier(:final name)) =>
        name,
      _ => null,
    };
    if (helperName == null || !functions.containsKey(helperName)) continue;
    if (_bodyCanChangeStep(loop.body, counter, condition.rightOperand)) {
      continue;
    }
    result[functions[helperName]!] = call;
  }
  return Map<AstNode, AstNode>.unmodifiable(result);
}

bool _bodyCanChangeStep(AstNode body, String counter, Expression bound) {
  final boundName = bound is SimpleIdentifier ? bound.name : null;
  var unsafe = false;
  walkDartNode(body, (AstFrame frame) {
    final node = frame.node;
    if (node is FunctionExpression) return false;
    if (node is FunctionDeclaration) return false;
    if (node is BreakStatement ||
        node is ContinueStatement ||
        node is ReturnStatement ||
        node is ThrowExpression ||
        node is ForStatement && node.forLoopParts is ForEachParts ||
        node is PropertyAccess ||
        node is PrefixedIdentifier ||
        node is IndexExpression ||
        node is SpreadElement ||
        node is MethodInvocation ||
        node is FunctionExpressionInvocation ||
        node is InstanceCreationExpression ||
        node is AwaitExpression ||
        node is YieldStatement) {
      unsafe = true;
    }
    final updateOperand = switch (node) {
      PrefixExpression(:final operand) => operand,
      PostfixExpression(:final operand) => operand,
      _ => null,
    };
    if (updateOperand != null) {
      final operand = updateOperand;
      if (operand is! SimpleIdentifier ||
          operand.name == counter ||
          operand.name == boundName) {
        unsafe = true;
      }
    }
    if (node is AssignmentExpression) {
      final target = node.leftHandSide;
      if (target is! SimpleIdentifier ||
          target.name == counter ||
          target.name == boundName) {
        unsafe = true;
      }
    }
    return true;
  });
  return unsafe;
}
