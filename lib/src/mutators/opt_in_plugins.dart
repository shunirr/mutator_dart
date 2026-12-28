// Optional nullish-default and numeric fault-model plugins.

import 'package:analyzer/dart/ast/ast.dart';

import '../core/plugin.dart';

typedef _Visit = List<MutationSpec>? Function(
  AstNode node,
  MutatorVisitContext context,
);

final class _Mutator implements MutatorDefinition {
  const _Mutator(this.name, this._visit, {this.cacheKey});

  @override
  final String name;

  @override
  final String? cacheKey;

  final _Visit _visit;

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) =>
      _visit(node, context);
}

/// Configuration for nullish default mutations.
final class NullishMutationOptions {
  const NullishMutationOptions({
    this.logicalOr = false,
    this.alwaysFallback = false,
    this.skipFalsyDefaults = false,
  });

  final bool logicalOr;
  final bool alwaysFallback;
  final bool skipFalsyDefaults;
}

/// Opt-in mutations for `??` fallback behavior.
MutatorPlugin nullishMutations({
  bool logicalOr = false,
  bool alwaysFallback = false,
  bool skipFalsyDefaults = false,
}) {
  final mutators = <MutatorDefinition>[];
  if (logicalOr) {
    mutators.add(
      _Mutator('NullishToOr', (AstNode node, MutatorVisitContext context) {
        if (node is! BinaryExpression || node.operator.lexeme != '??') {
          return null;
        }
        if (skipFalsyDefaults && _isFalsyDefault(node.rightOperand)) {
          return null;
        }
        String operand(Expression value) {
          final text = context.text(Range(start: value.offset, end: value.end));
          return value is BinaryExpression ? '($text)' : text;
        }

        return <MutationSpec>[
          MutationSpec(
            replacement:
                '(${operand(node.leftOperand)} || '
                '${operand(node.rightOperand)})',
          ),
        ];
      }, cacheKey: '$skipFalsyDefaults'),
    );
  }
  if (alwaysFallback) {
    mutators.add(
      _Mutator('AlwaysFallback', (AstNode node, MutatorVisitContext context) {
        if (node is! BinaryExpression || node.operator.lexeme != '??') {
          return null;
        }
        return <MutationSpec>[
          MutationSpec(
            replacement:
                '(${context.text(Range(start: node.rightOperand.offset, end: node.rightOperand.end))})',
          ),
        ];
      }),
    );
  }
  return MutatorPlugin(name: 'nullish', mutators: mutators);
}

bool _isFalsyDefault(Expression expression) {
  var current = expression;
  while (current is ParenthesizedExpression) {
    current = current.expression;
  }
  if (current is IntegerLiteral) return current.value == 0;
  if (current is DoubleLiteral) return current.value == 0;
  if (current is BooleanLiteral) return !current.value;
  if (current is StringLiteral) return current.stringValue == '';
  return false;
}

/// One numeric constant and its alternate source values.
final class NumericConstantRule {
  NumericConstantRule({required this.from, required List<num> to})
    : to = List<num>.unmodifiable(to);

  final num from;
  final List<num> to;
}

/// Optional rounding-method swaps and project-supplied numeric constants.
MutatorPlugin numericMutations({
  bool rounding = false,
  List<NumericConstantRule> constants = const <NumericConstantRule>[],
}) {
  for (final rule in constants) {
    if (!rule.from.isFinite || rule.to.any((num value) => !value.isFinite)) {
      throw ArgumentError('numeric mutations require finite constants');
    }
  }
  final mutators = <MutatorDefinition>[];
  if (rounding) {
    mutators.add(
      _Mutator('MathRounding', (AstNode node, MutatorVisitContext context) {
        if (node is! MethodInvocation || node.target == null) return null;
        const methods = <String>['floor', 'ceil', 'round', 'truncate'];
        if (!methods.contains(node.methodName.name)) return null;
        return <MutationSpec>[
          for (final method in methods)
            if (method != node.methodName.name)
              MutationSpec(
                range: Range(
                  start: node.methodName.offset,
                  end: node.methodName.end,
                ),
                replacement: method,
              ),
        ];
      }),
    );
  }
  if (constants.isNotEmpty) {
    final table = <String, Set<String>>{};
    for (final rule in constants) {
      final from = _numberText(rule.from);
      final values = table.putIfAbsent(from, () => <String>{});
      for (final value in rule.to) {
        if (value != rule.from) values.add(_numberText(value));
      }
    }
    mutators.add(
      _Mutator(
        'NumericConstant',
        (AstNode node, MutatorVisitContext context) {
          num? value;
          if (node is PrefixExpression && node.operator.lexeme == '-') {
            final operand = node.operand;
            if (operand is IntegerLiteral) {
              final operandValue = operand.value;
              if (operandValue != null) {
                value = -operandValue;
              }
            } else if (operand is DoubleLiteral) {
              final operandValue = operand.value;
              value = -operandValue;
            }
          } else if (node is IntegerLiteral) {
            if (node.parent is PrefixExpression) return null;
            value = node.value;
          } else if (node is DoubleLiteral) {
            if (node.parent is PrefixExpression) return null;
            value = node.value;
          }
          if (value == null) return null;
          return <MutationSpec>[
            for (final replacement
                in table[_numberText(value)] ?? const <String>{})
              MutationSpec(replacement: replacement),
          ];
        },
        cacheKey: table.entries
            .map(
              (MapEntry<String, Set<String>> entry) =>
                  '${entry.key}:${entry.value.join(',')}',
            )
            .join(';'),
      ),
    );
  }
  return MutatorPlugin(name: 'numeric', mutators: mutators);
}

String _numberText(num value) {
  if (value == 0 && value.isNegative) return '-0';
  return value.toString();
}
