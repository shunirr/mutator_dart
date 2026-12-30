// Source emission for mutation switches, coverage, and weak probes.

import 'package:analyzer/dart/ast/ast.dart';

import '../ast/walker.dart';
import '../core/span_editor.dart';
import '../core/types.dart';
import 'placement.dart';
import 'runtime_template.dart';

final class InstrumentPlacement {
  const InstrumentPlacement({
    required this.frame,
    required this.kind,
    required this.mutants,
  });

  final AstFrame frame;
  final PlacementKind kind;
  final List<Mutant> mutants;
}

/// Emits one placement wrapper into the source editor.
Set<String> emitPlacement(
  SpanEditor editor,
  String source,
  InstrumentPlacement placement,
  Map<String, int> indexOf, {
  bool weakProbes = true,
}) {
  if (placement.mutants.isEmpty) return const <String>{};
  final node = placement.frame.node;
  String mutated(Mutant mutant) =>
      source.substring(node.offset, mutant.range.start) +
      mutant.replacement +
      source.substring(mutant.range.end, node.end);
  String active(Mutant mutant) =>
      "$runtimeActive == '${_escapeDartString(mutant.key)}' && $runtimeHit()";

  final indexes = List<int>.unmodifiable(
    placement.mutants.map((Mutant mutant) => indexOf[mutant.key]!),
  );
  final coverage = '$runtimeCollect ? $runtimeCoverage(const $indexes) : null';

  late final String prefix;
  late final String suffix;
  final weakKeys = <String>{};
  switch (placement.kind) {
    case PlacementKind.expression:
      final weak = weakProbes
          ? _weakProbe(placement, mutated, indexOf, weakKeys)
          : null;
      const marker = '\u0000mutator-original\u0000';
      final value = weak == null
          ? '($marker)'
          : '$runtimeWeak(($marker), $runtimeCollect ? $weak : null)';
      var fallback = '($coverage, $value).\$2';
      for (final mutant in placement.mutants.reversed) {
        fallback = '(${active(mutant)} ? (${mutated(mutant)}) : $fallback)';
      }
      final markerAt = fallback.indexOf(marker);
      prefix = fallback.substring(0, markerAt);
      suffix = fallback.substring(markerAt + marker.length);
      editor.prependRight(node.offset, prefix);
      editor.appendLeft(node.end, suffix);
      return weakKeys;
    case PlacementKind.statement:
    case PlacementKind.body:
      final out = StringBuffer('{');
      for (var i = 0; i < placement.mutants.length; i++) {
        final mutant = placement.mutants[i];
        if (i > 0) out.write(' else ');
        out.write('if (${active(mutant)}) {${mutated(mutant)}}');
      }
      out.write(
        ' else {if ($runtimeCollect) $runtimeCoverage(const $indexes); ',
      );
      prefix = out.toString();
      suffix = '}}';
      break;
  }
  editor.prependRight(node.offset, prefix);
  editor.appendLeft(node.end, suffix);
  return weakKeys;
}

/// Adds a guard after a recognized helper call in a `for` update.
void emitStepGuards(
  SpanEditor editor,
  String source,
  Map<AstNode, AstNode> helpers,
  List<Mutant> mutants,
) {
  final byScopeStart = <int, List<String>>{};
  for (final entry in helpers.entries) {
    final function = entry.key;
    final step = entry.value;
    final active = byScopeStart.putIfAbsent(function.offset, () => <String>[]);
    for (final mutant in mutants) {
      if (mutant.ignored == null &&
          mutant.scope.range.start <= function.offset &&
          function.end <= mutant.scope.range.end) {
        active.add("$runtimeActive == '${_escapeDartString(mutant.key)}'");
      }
    }
    if (active.isEmpty) continue;
    editor.prependRight(step.offset, '(__mStepValue = ');
    editor.appendLeft(step.end, ')');
    editor.appendRight(
      step.end,
      ', (__mStepValue is num && (__mStepValue as num) <= 0) && '
      '(${active.join(' || ')}) && $runtimeHit()',
    );
  }
}

/// Chooses a header boundary after Dart directives and the language-version tag.
({int offset, String text}) headerInsertion(
  CompilationUnit unit,
  String source,
  String header,
) {
  if (unit.directives.isNotEmpty) {
    final end = unit.directives.last.end;
    return (offset: end, text: '\n$header\n');
  }
  var at = source.startsWith('#!') ? _lineEnd(source, 0) : 0;
  if (source.substring(at).startsWith('// @dart=')) at = _lineEnd(source, at);
  return (offset: at, text: '${at == 0 ? '' : '\n'}$header\n');
}

String? _weakProbe(
  InstrumentPlacement placement,
  String Function(Mutant) mutated,
  Map<String, int> indexOf,
  Set<String> weakKeys,
) {
  final node = placement.frame.node;
  if (node is! Expression || _pureValue(node) == null) return null;
  final pairs = <String>[];
  for (final mutant in placement.mutants) {
    if (!_weakMutators.contains(mutant.mutator)) continue;
    final whole =
        mutant.range.start == node.offset && mutant.range.end == node.end;
    final operator =
        node is BinaryExpression &&
        mutant.range.start == node.operator.offset &&
        mutant.range.end == node.operator.end;
    if (!whole && !operator) continue;
    if (_mayChangeNumericType(mutant, node)) continue;
    weakKeys.add(mutant.key);
    pairs.add('${indexOf[mutant.key]}, (${mutated(mutant)})');
  }
  if (pairs.isEmpty) return null;
  return '<Object?>[${pairs.join(', ')}]';
}

const Set<String> _weakMutators = <String>{
  'ArithmeticOperator',
  'ConditionalExpression',
  'EqualityOperator',
};

bool _mayChangeNumericType(Mutant mutant, Expression node) =>
    mutant.mutator == 'ArithmeticOperator' &&
    node is BinaryExpression &&
    const {'*', '/', '~/'}.contains(node.operator.lexeme);

// The parser does not resolve operators. Only admit combinations implemented
// by the primitive receiver itself, so extension operators cannot run here.
enum _Primitive { number, boolean, string, nullValue }

_Primitive? _pureValue(Expression expression) {
  switch (expression) {
    case ParenthesizedExpression(:final expression):
      return _pureValue(expression);
    case IntegerLiteral() || DoubleLiteral():
      return _Primitive.number;
    case BooleanLiteral():
      return _Primitive.boolean;
    case SimpleStringLiteral():
      return _Primitive.string;
    case NullLiteral():
      return _Primitive.nullValue;
    case PrefixExpression(:final operator, :final operand):
      final value = _pureValue(operand);
      if (operator.lexeme == '!' && value == _Primitive.boolean) return value;
      if (operator.lexeme == '-' && value == _Primitive.number) return value;
      return null;
    case BinaryExpression(
      :final operator,
      :final leftOperand,
      :final rightOperand,
    ):
      final left = _pureValue(leftOperand);
      final right = _pureValue(rightOperand);
      if (left == null || right == null) return null;
      if (operator.lexeme == '==' || operator.lexeme == '!=') {
        return _Primitive.boolean;
      }
      if (left != _Primitive.number || right != _Primitive.number) return null;
      return switch (operator.lexeme) {
        '+' || '-' || '*' || '/' || '%' || '~/' => _Primitive.number,
        '<' || '<=' || '>' || '>=' => _Primitive.boolean,
        _ => null,
      };
    default:
      return null;
  }
}

int _lineEnd(String source, int start) {
  final newline = source.indexOf('\n', start);
  if (newline.isNegative) return source.length;
  return newline + 1;
}

String _escapeDartString(String value) =>
    value.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
