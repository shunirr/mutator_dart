// Mutators for Dart operators and unary/update expressions.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import '../core/plugin.dart';
import '../core/relational.dart';
import '../core/types.dart';

Candidate _whole(AstFrame frame, String name, String replacement) => Candidate(
  mutator: name,
  range: Range(start: frame.node.offset, end: frame.node.end),
  replacement: replacement,
  anchor: frame,
);

Candidate _token(
  AstFrame frame,
  String name,
  Token token,
  String replacement,
) => Candidate(
  mutator: name,
  range: Range(start: token.offset, end: token.end),
  replacement: replacement,
  anchor: frame,
);

Expression _unwrap(Expression node) {
  var current = node;
  while (true) {
    if (current is ParenthesizedExpression) {
      current = current.expression;
    } else if (current is AsExpression) {
      current = current.expression;
    } else {
      return current;
    }
  }
}

bool _isStringy(Expression node) {
  final expression = _unwrap(node);
  if (expression is StringLiteral || expression is StringInterpolation) {
    return true;
  }
  return expression is BinaryExpression &&
      expression.operator.lexeme == '+' &&
      (_isStringy(expression.leftOperand) ||
          _isStringy(expression.rightOperand));
}

bool _inLoopUpdate(AstFrame frame) {
  var current = frame;
  while (current.parent != null) {
    final parent = current.parent!;
    if (parent.node is ForParts) return current.key == 'updaters';
    if (parent.node is FunctionExpression) return false;
    if (parent.node is Statement) return false;
    current = parent;
  }
  return false;
}

Candidate _maybeHang(Candidate candidate, MutatorContext context) =>
    context.skipHangs && _inLoopUpdate(candidate.anchor)
    ? Candidate(
        mutator: candidate.mutator,
        range: candidate.range,
        replacement: candidate.replacement,
        anchor: candidate.anchor,
        skip: const CandidateSkip(
          rule: 'loop-advance',
          category: SkipCategory.timeout,
          heuristic: true,
        ),
      )
    : candidate;

List<Candidate> arithmeticOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! BinaryExpression) return const <Candidate>[];
  final replacement = const <String, String>{
    '+': '-',
    '-': '+',
    '*': '/',
    '/': '*',
    '%': '*',
    '~/': '/',
  }[node.operator.lexeme];
  if (replacement == null) return const <Candidate>[];
  if (node.operator.lexeme == '+') {
    final left = _unwrap(node.leftOperand);
    final leftmost = left is BinaryExpression
        ? left.rightOperand
        : node.leftOperand;
    if (_isStringy(node.leftOperand) ||
        _isStringy(node.rightOperand) ||
        _isStringy(leftmost)) {
      return const <Candidate>[];
    }
  }
  return <Candidate>[
    _token(frame, 'ArithmeticOperator', node.operator, replacement),
  ];
}

List<Candidate> equalityOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! BinaryExpression) return const <Candidate>[];
  const replacements = <String, List<String>>{
    '<': <String>['<=', '>='],
    '<=': <String>['<', '>'],
    '>': <String>['>=', '<='],
    '>=': <String>['>', '<'],
    '==': <String>['!='],
    '!=': <String>['=='],
  };
  final operator = node.operator.lexeme;
  final minimal = context.minimalRelational
      ? minimalRelational[operator]
      : null;
  final choices = minimal?.operators ?? replacements[operator];
  if (choices == null) return const <Candidate>[];
  return choices.map((String replacement) {
    final candidate = _token(
      frame,
      'EqualityOperator',
      node.operator,
      replacement,
    );
    if (minimal != null && equivalentUnderBound(node, replacement)) {
      return Candidate(
        mutator: candidate.mutator,
        range: candidate.range,
        replacement: candidate.replacement,
        anchor: candidate.anchor,
        skip: const CandidateSkip(
          rule: 'lower-bound',
          category: SkipCategory.equivalent,
          heuristic: true,
        ),
      );
    }
    return candidate;
  }).toList();
}

List<Candidate> logicalOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! BinaryExpression) return const <Candidate>[];
  final replacement = const <String, String>{
    '&&': '||',
    '||': '&&',
    '??': '&&',
  }[node.operator.lexeme];
  if (replacement == null) return const <Candidate>[];
  if (node.operator.lexeme == '??') {
    final left = context.slice(node.leftOperand);
    final right = context.slice(node.rightOperand);
    final leftText = node.leftOperand is BinaryExpression ? '($left)' : left;
    final rightText = node.rightOperand is BinaryExpression
        ? '($right)'
        : right;
    return <Candidate>[
      _whole(frame, 'LogicalOperator', '($leftText && $rightText)'),
    ];
  }
  return <Candidate>[
    _token(frame, 'LogicalOperator', node.operator, replacement),
  ];
}

List<Candidate> unaryOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! PrefixExpression) return const <Candidate>[];
  final operator = node.operator.lexeme;
  if (operator == '~' || operator == '-') {
    return <Candidate>[
      _whole(frame, 'UnaryOperator', context.slice(node.operand)),
    ];
  }
  return const <Candidate>[];
}

List<Candidate> updateOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  Token? token;
  if (node is PrefixExpression &&
      (node.operator.lexeme == '++' || node.operator.lexeme == '--')) {
    token = node.operator;
  } else if (node is PostfixExpression &&
      (node.operator.lexeme == '++' || node.operator.lexeme == '--')) {
    token = node.operator;
  }
  if (token == null) return const <Candidate>[];
  final candidate = _token(
    frame,
    'UpdateOperator',
    token,
    token.lexeme == '++' ? '--' : '++',
  );
  return <Candidate>[_maybeHang(candidate, context)];
}

List<Candidate> assignmentOperator(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! AssignmentExpression) return const <Candidate>[];
  const replacements = <String, String>{
    '+=': '-=',
    '-=': '+=',
    '*=': '/=',
    '/=': '*=',
    '%=': '*=',
    '~/=': '/=',
    '<<=': '>>=',
    '>>=': '<<=',
    '>>>=': '<<=',
    '&=': '|=',
    '|=': '&=',
    '^=': '&=',
    '??=': '=',
  };
  final operator = node.operator.lexeme;
  final replacement = replacements[operator];
  if (replacement == null) return const <Candidate>[];
  if (operator != '??=' && _isStringy(node.rightHandSide)) {
    return const <Candidate>[];
  }
  final candidate = _token(
    frame,
    'AssignmentOperator',
    node.operator,
    replacement,
  );
  return <Candidate>[_maybeHang(candidate, context)];
}
