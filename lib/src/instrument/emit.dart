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
  final original = source.substring(node.offset, node.end);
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
          ? _weakProbe(placement, original, mutated, indexOf, weakKeys)
          : null;
      final probe = weak == null ? coverage : '($coverage, $weak)';
      const marker = '\u0000mutator-original\u0000';
      var fallback = '($probe, ($marker)).\$2';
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
    final at = _lineEnd(source, end);
    final separator = at > end ? '' : '\n';
    return (offset: at, text: '$separator$header\n');
  }
  var at = source.startsWith('#!') ? _lineEnd(source, 0) : 0;
  if (source.substring(at).startsWith('// @dart=')) at = _lineEnd(source, at);
  return (offset: at, text: '${at == 0 ? '' : '\n'}$header\n');
}

String? _weakProbe(
  InstrumentPlacement placement,
  String source,
  String Function(Mutant) mutated,
  Map<String, int> indexOf,
  Set<String> weakKeys,
) {
  final node = placement.frame.node;
  if (node is! Expression || !_isPure(node)) return null;
  final pairs = <String>[];
  for (final mutant in placement.mutants) {
    if (!_weakMutators.contains(mutant.mutator)) continue;
    if (mutant.range.start != node.offset) continue;
    if (mutant.range.end != node.end) continue;
    if (_isExcludedWeakMultiplication(mutant, node)) continue;
    weakKeys.add(mutant.key);
    pairs.add('${indexOf[mutant.key]}, (${mutated(mutant)})');
  }
  if (pairs.isEmpty) return null;
  return '$runtimeWeak(($source), <Object?>[${pairs.join(', ')}])';
}

const Set<String> _weakMutators = <String>{
  'ArithmeticOperator',
  'ConditionalExpression',
  'EqualityOperator',
};

bool _isExcludedWeakMultiplication(Mutant mutant, Expression node) =>
    mutant.mutator == 'ArithmeticOperator' &&
    node is BinaryExpression &&
    node.operator.lexeme == '*';

bool _isPure(Expression expression) => switch (expression) {
  ParenthesizedExpression(:final expression) => _isPure(expression),
  SimpleIdentifier() || ThisExpression() => true,
  IntegerLiteral() ||
  DoubleLiteral() ||
  BooleanLiteral() ||
  NullLiteral() ||
  StringLiteral() => true,
  PrefixExpression(:final operator, :final operand)
      when const <String>{'!', '+', '-', '~'}.contains(operator.lexeme) =>
    _isPure(operand),
  BinaryExpression(:final operator, :final leftOperand, :final rightOperand)
      when const <String>{
        '+',
        '-',
        '*',
        '/',
        '%',
        '<',
        '<=',
        '>',
        '>=',
        '==',
        '!=',
      }.contains(operator.lexeme) =>
    _isPure(leftOperand) && _isPure(rightOperand),
  _ => false,
};

int _lineEnd(String source, int start) {
  final newline = source.indexOf('\n', start);
  if (newline.isNegative) return source.length;
  return newline + 1;
}

String _escapeDartString(String value) =>
    value.replaceAll('\\', '\\\\').replaceAll("'", "\\'");
