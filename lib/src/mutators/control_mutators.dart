// Mutators for conditions, statement bodies, arrows, and call statements.

import 'package:analyzer/dart/ast/ast.dart';

import '../core/plugin.dart';
import '../core/relational.dart';
import '../core/types.dart';

Candidate _whole(AstFrame frame, String name, String replacement) => Candidate(
  mutator: name,
  range: Range(start: frame.node.offset, end: frame.node.end),
  replacement: replacement,
  anchor: frame,
);

Candidate _insert(AstFrame frame, int offset, String replacement) => Candidate(
  mutator: 'ConditionalExpression',
  range: Range(start: offset, end: offset),
  replacement: replacement,
  anchor: frame,
);

AstFrame _outermost(AstFrame frame) {
  var current = frame;
  while (current.parent != null) {
    final parent = current.parent!.node;
    if (parent is ParenthesizedExpression || parent is AsExpression) {
      current = current.parent!;
    } else {
      break;
    }
  }
  return current;
}

bool _isLoopCondition(AstFrame frame) {
  final parent = frame.parent?.node;
  if (parent is ForParts) return identical(parent.condition, frame.node);
  if (parent is WhileStatement) return identical(parent.condition, frame.node);
  if (parent is DoStatement) return identical(parent.condition, frame.node);
  return false;
}

bool _isBranchCondition(AstFrame frame) {
  final parent = frame.parent?.node;
  if (parent is IfStatement) return identical(parent.expression, frame.node);
  if (parent is IfElement) return identical(parent.expression, frame.node);
  if (parent is ConditionalExpression) {
    return identical(parent.condition, frame.node);
  }
  return false;
}

List<Candidate> conditionalExpression(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  final loopParts = switch (node) {
    ForStatement(:final forLoopParts) => forLoopParts,
    ForElement(:final forLoopParts) => forLoopParts,
    _ => null,
  };
  if (loopParts is ForParts) {
    final parts = loopParts;
    if (parts.condition == null) {
      return <Candidate>[_insert(frame, parts.leftSeparator.end, ' false')];
    }
  }
  if (node is Expression) {
    if (_isLoopCondition(frame)) {
      return <Candidate>[_whole(frame, 'ConditionalExpression', 'false')];
    }
    if (_isBranchCondition(frame)) {
      if (node is BinaryExpression &&
          context.minimalRelational &&
          const <String>{'<', '<=', '>', '>='}.contains(node.operator.lexeme)) {
        final constant = minimalRelational[node.operator.lexeme]!.constant;
        final candidate = _whole(frame, 'ConditionalExpression', constant);
        return <Candidate>[
          if (equivalentUnderBound(node, constant))
            Candidate(
              mutator: candidate.mutator,
              range: candidate.range,
              replacement: candidate.replacement,
              anchor: candidate.anchor,
              skip: const CandidateSkip(
                rule: 'lower-bound',
                category: SkipCategory.equivalent,
                heuristic: true,
              ),
            )
          else
            candidate,
        ];
      }
      return <Candidate>[
        _whole(frame, 'ConditionalExpression', 'true'),
        _whole(frame, 'ConditionalExpression', 'false'),
      ];
    }
    final comparison =
        node is BinaryExpression &&
        const <String>{
          '<',
          '<=',
          '>',
          '>=',
          '==',
          '!=',
        }.contains(node.operator.lexeme);
    final logical =
        node is BinaryExpression &&
        const <String>{'&&', '||'}.contains(node.operator.lexeme);
    if (!comparison && !logical) return const <Candidate>[];
    final outer = _outermost(frame);
    final parent = outer.parent?.node;
    if (parent is ForParts ||
        parent is WhileStatement ||
        parent is DoStatement) {
      return const <Candidate>[];
    }
    if (parent is IfStatement || parent is IfElement) {
      return const <Candidate>[];
    }
    if (parent is ConditionalExpression) {
      return const <Candidate>[];
    }
    final parentOperator = parent is BinaryExpression
        ? parent.operator.lexeme
        : null;
    if (comparison &&
        context.minimalRelational &&
        const <String>{'<', '<=', '>', '>='}.contains(node.operator.lexeme)) {
      final constant = minimalRelational[node.operator.lexeme]!.constant;
      if ((constant == 'true' && parentOperator == '||') ||
          (constant == 'false' && parentOperator == '&&')) {
        return const <Candidate>[];
      }
      final candidate = _whole(frame, 'ConditionalExpression', constant);
      return <Candidate>[
        if (equivalentUnderBound(node, constant))
          Candidate(
            mutator: candidate.mutator,
            range: candidate.range,
            replacement: candidate.replacement,
            anchor: candidate.anchor,
            skip: const CandidateSkip(
              rule: 'lower-bound',
              category: SkipCategory.equivalent,
              heuristic: true,
            ),
          )
        else
          candidate,
      ];
    }
    return <Candidate>[
      if (parentOperator != '||')
        _whole(frame, 'ConditionalExpression', 'true'),
      if (parentOperator != '&&')
        _whole(frame, 'ConditionalExpression', 'false'),
    ];
  }
  return const <Candidate>[];
}

List<Candidate> booleanLiteral(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is BooleanLiteral) {
    return <Candidate>[
      _whole(frame, 'BooleanLiteral', node.value ? 'false' : 'true'),
    ];
  }
  if (node is PrefixExpression && node.operator.lexeme == '!') {
    return <Candidate>[
      _whole(frame, 'BooleanLiteral', context.slice(node.operand)),
    ];
  }
  return const <Candidate>[];
}

bool _advancingLoopBody(AstFrame frame) {
  if (frame.key != 'body') return false;
  final parent = frame.parent?.node;
  if (parent is WhileStatement || parent is DoStatement) return true;
  if (parent is ForStatement && parent.forLoopParts is ForParts) {
    return (parent.forLoopParts as ForParts).updaters.isEmpty;
  }
  return false;
}

List<Candidate> blockStatement(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! Block || node.statements.isEmpty) {
    return const <Candidate>[];
  }
  final candidate = _whole(frame, 'BlockStatement', '{}');
  if (context.skipHangs && _advancingLoopBody(frame)) {
    return <Candidate>[
      Candidate(
        mutator: candidate.mutator,
        range: candidate.range,
        replacement: candidate.replacement,
        anchor: candidate.anchor,
        skip: const CandidateSkip(
          rule: 'loop-body',
          category: SkipCategory.timeout,
          heuristic: true,
        ),
      ),
    ];
  }
  return <Candidate>[candidate];
}

List<Candidate> arrowFunction(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! ExpressionFunctionBody) return const <Candidate>[];
  final expression = node.expression;
  if (expression is NullLiteral) return const <Candidate>[];
  final anchor = AstFrame(
    node: expression,
    parent: frame,
    key: 'expression',
    index: null,
    depth: frame.depth + 1,
  );
  return <Candidate>[
    Candidate(
      mutator: 'ArrowFunction',
      range: Range(start: expression.offset, end: expression.end),
      replacement: 'null',
      anchor: anchor,
    ),
  ];
}

bool _isSuperInvocation(Expression expression) {
  if (expression is MethodInvocation && expression.target is SuperExpression) {
    return true;
  }
  return false;
}

List<Candidate> callExpression(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! ExpressionStatement) return const <Candidate>[];
  final expression = node.expression;
  if (expression is! MethodInvocation &&
      expression is! FunctionExpressionInvocation &&
      expression is! InstanceCreationExpression) {
    return const <Candidate>[];
  }
  if (_isSuperInvocation(expression)) return const <Candidate>[];
  return <Candidate>[_whole(frame, 'CallExpression', ';')];
}
