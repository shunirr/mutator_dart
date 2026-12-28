// Sound nullability equivalence proofs powered by Dart's sound type system.
// Proves `?.`, `?[]`, `?..`, and `??` (fallback-removal) equivalences whenever
// the receiver / left-hand expression is statically non-nullable.

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';

import 'diagnostic_diff.dart';

/// Proves null-aware mutants in [mutants] equivalent against [resolvedUnit]
/// using Dart sound null safety (`TypeSystem.isNonNullable`).
///
/// Returns a map from `mutant.key` to `'equivalent: <expr> is never nullish'`
/// for every mutant proven behaviourally identical to the original code:
/// - `a?.b` / `a?.m()` -> `a.b` / `a.m()` when `a` is non-nullable.
/// - `a?[k]` -> `a[k]` when `a` is non-nullable.
/// - `a?..b` / `a?..m()` / `a?..[k]` -> `a..b` / `a..m()` / `a..[k]` when `a` is non-nullable.
/// - `a ?? b` -> `a` (or `(a)`) when `a` is non-nullable.
///
/// Mutants that change `??` into `&&` / `||` or replace `a ?? b` with `b` are
/// never marked equivalent because they change runtime behaviour.
Map<String, String> provenEquivalent(
  Iterable<TypecheckMutant> mutants,
  ResolvedUnitResult resolvedUnit,
) {
  if (mutants.isEmpty) {
    return <String, String>{};
  }

  final source = resolvedUnit.content;
  final typeSystem = resolvedUnit.typeSystem;
  final collector = _NullAwareCollector();
  resolvedUnit.unit.accept(collector);

  final result = <String, String>{};
  for (final mutant in mutants) {
    final target = _matchNullAwareTarget(mutant, source, collector);
    if (target == null) {
      continue;
    }
    if (_isNeverNullish(target.staticType, typeSystem)) {
      final exprText = _formatExpr(source, target);
      result[mutant.key] = 'equivalent: $exprText is never nullish';
    }
  }
  return result;
}

bool _isNeverNullish(DartType? type, TypeSystem typeSystem) {
  if (type == null || type is InvalidType) {
    return false;
  }
  return typeSystem.isNonNullable(type);
}

String _formatExpr(String source, Expression target) =>
    source.substring(target.offset, target.end).replaceAll(RegExp(r'\s+'), ' ');

Expression? _matchNullAwareTarget(
  TypecheckMutant mutant,
  String source,
  _NullAwareCollector collector,
) {
  final start = mutant.range.start;
  final end = mutant.range.end;
  if (start < 0 || end > source.length || start > end) {
    return null;
  }

  final original = source.substring(start, end);
  final replacement = mutant.replacement;

  // 1. Null-aware member access / method call / cascade: `?.` -> `.`, `?..` -> `..`, or `?` -> ``.
  final memberSite = collector.operatorSites[start];
  if (memberSite != null && memberSite.matches(original, replacement, end)) {
    return memberSite.target;
  }

  // 2. Null-coalescing `a ?? b` reduced to `a` (dropping the dead fallback).
  final fullMatches = collector.coalesceByFullStart[start];
  if (fullMatches != null) {
    for (final coalesceNode in fullMatches) {
      if (end == coalesceNode.end) {
        final leftText = source
            .substring(
              coalesceNode.leftOperand.offset,
              coalesceNode.leftOperand.end,
            )
            .trim();
        final trimmedReplacement = replacement.trim();
        if (trimmedReplacement == leftText ||
            trimmedReplacement == '($leftText)') {
          return coalesceNode.leftOperand;
        }
      }
    }
  }

  // Also allow deleting the trailing `?? b` slice directly (leaving `a`).
  final trailingMatches = collector.coalesceByEnd[end];
  if (trailingMatches != null && replacement.trim().isEmpty) {
    for (final trailingNode in trailingMatches) {
      if (start >= trailingNode.leftOperand.end &&
          start <= trailingNode.operator.offset) {
        return trailingNode.leftOperand;
      }
    }
  }

  return null;
}

final class _OperatorSite {
  const _OperatorSite({
    required this.target,
    required this.tokenEnd,
    required this.originalToken,
    required this.nonNullToken,
  });

  final Expression target;
  final int tokenEnd;
  final String originalToken;
  final String nonNullToken;

  bool matches(String original, String replacement, int rangeEnd) {
    if (rangeEnd == tokenEnd &&
        original == originalToken &&
        replacement.trim() == nonNullToken) {
      return true;
    }
    if (original == '?' && replacement.isEmpty) {
      return true;
    }
    return false;
  }
}

final class _NullAwareCollector extends RecursiveAstVisitor<void> {
  final Map<int, _OperatorSite> operatorSites = <int, _OperatorSite>{};
  final Map<int, List<BinaryExpression>> coalesceByFullStart =
      <int, List<BinaryExpression>>{};
  final Map<int, List<BinaryExpression>> coalesceByEnd =
      <int, List<BinaryExpression>>{};

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.isNullAware) {
      _recordTokenSite(node.operator, node.realTarget);
    }
    super.visitPropertyAccess(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final target = node.realTarget;
    final op = node.operator;
    if (node.isNullAware && target != null && op != null) {
      _recordTokenSite(op, target);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitIndexExpression(IndexExpression node) {
    if (node.isNullAware) {
      final target = node.realTarget;
      final period = node.period;
      if (period != null) {
        _recordTokenSite(period, target);
      }
      final question = node.question;
      if (question != null) {
        operatorSites[question.offset] = _OperatorSite(
          target: target,
          tokenEnd: node.leftBracket.end,
          originalToken: '?[',
          nonNullToken: '[',
        );
      }
    }
    super.visitIndexExpression(node);
  }

  @override
  void visitBinaryExpression(BinaryExpression node) {
    if (node.operator.type == TokenType.QUESTION_QUESTION) {
      coalesceByFullStart
          .putIfAbsent(node.offset, () => <BinaryExpression>[])
          .add(node);
      coalesceByEnd.putIfAbsent(node.end, () => <BinaryExpression>[]).add(node);
    }
    super.visitBinaryExpression(node);
  }

  void _recordTokenSite(Token operator, Expression target) {
    if (operator.type == TokenType.QUESTION_PERIOD) {
      operatorSites[operator.offset] = _OperatorSite(
        target: target,
        tokenEnd: operator.end,
        originalToken: '?.',
        nonNullToken: '.',
      );
    } else if (operator.type == TokenType.QUESTION_PERIOD_PERIOD) {
      operatorSites[operator.offset] = _OperatorSite(
        target: target,
        tokenEnd: operator.end,
        originalToken: '?..',
        nonNullToken: '..',
      );
    }
  }
}
