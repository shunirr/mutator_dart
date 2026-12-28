// Registry and traversal entry point for all built-in Dart mutators.

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';

import '../ast/walker.dart';
import '../core/plugin.dart';
import 'control_mutators.dart';
import 'literal_mutators.dart';
import 'loop_step.dart';
import 'operator_mutators.dart';
import 'semantic_mutators.dart';

/// Built-in mutators enabled only when named in `enabledMutators`.
const Set<String> optInMutators = <String>{'ArrayElement', 'ObjectProperty'};

/// Alias matching upstream `OPT_IN_MUTATORS`.
// ignore: constant_identifier_names
const Set<String> OPT_IN_MUTATORS = optInMutators;

/// The implementation table is deliberately in stable upstream order.
final Map<String, BuiltinMutator> builtinMutators =
    Map<String, BuiltinMutator>.unmodifiable(<String, BuiltinMutator>{
      'ArithmeticOperator': arithmeticOperator,
      'ArrayDeclaration': arrayDeclaration,
      'ArrowFunction': arrowFunction,
      'AssignmentOperator': assignmentOperator,
      'BlockStatement': blockStatement,
      'BooleanLiteral': booleanLiteral,
      'CallExpression': callExpression,
      'ConditionalExpression': conditionalExpression,
      'EqualityOperator': equalityOperator,
      'LogicalOperator': logicalOperator,
      'MethodExpression': methodExpression,
      'ObjectLiteral': objectLiteral,
      'OptionalChaining': optionalChaining,
      'Regex': regex,
      'StringLiteral': stringLiteral,
      'UnaryOperator': unaryOperator,
      'UpdateOperator': updateOperator,
      'MissingAwait': missingAwait,
      'ArrayElement': arrayElement,
      'ObjectProperty': objectProperty,
      'RegexFlag': regexFlag,
      'FnValue': fnValue,
    });

/// Alias matching upstream `mutators`.
final List<BuiltinMutator> mutators = List<BuiltinMutator>.unmodifiable(
  builtinMutators.values,
);

/// Collect mutation candidates for one Dart compilation unit.
List<Candidate> collectCandidates(
  CompilationUnit unit,
  String source, {
  bool minimalRelational = false,
  bool skipHangs = false,
  bool includeOptIn = false,
  Set<String>? enabledMutators,
  Set<String> excludedMutators = const <String>{},
  List<MutatorDefinition> customMutators = const <MutatorDefinition>[],
  ResolvedUnitResult? resolvedUnit,
  String file = '<source>',
}) {
  final selected = <String>{
    ...(enabledMutators ??
        <String>{
          for (final name in builtinMutators.keys)
            if (!optInMutators.contains(name)) name,
          if (includeOptIn) ...optInMutators,
          for (final definition in customMutators) definition.name,
        }),
  }..removeAll(excludedMutators);
  for (final name in selected) {
    if (!builtinMutators.containsKey(name) &&
        !customMutators.any(
          (MutatorDefinition definition) => definition.name == name,
        )) {
      throw ArgumentError.value(name, 'enabledMutators', 'Unknown mutator');
    }
  }
  final helpers = skipHangs
      ? loopStepHelpers(unit)
      : const <AstNode, AstNode>{};
  final context = MutatorContext(
    source: source,
    minimalRelational: minimalRelational,
    skipHangs: skipHangs,
    loopStepHelpers: helpers,
    useResolvedTypes: resolvedUnit != null,
  );
  final candidates = <Candidate>[];
  final custom = <String, BuiltinMutator>{
    for (final definition in customMutators)
      if (selected.contains(definition.name))
        definition.name: adaptMutator(definition, file),
  };
  walkDartAst(unit, (AstFrame frame) {
    for (final entry in builtinMutators.entries) {
      if (!selected.contains(entry.key)) continue;
      candidates.addAll(entry.value(frame, context));
    }
    for (final mutator in custom.values) {
      candidates.addAll(mutator(frame, context));
    }
    return true;
  });
  for (final candidate in candidates) {
    final node = candidate.anchor.node;
    if (!isRangeWithinNode(candidate.range, node)) {
      throw StateError(
        '${candidate.mutator} candidate range ${candidate.range.start}-'
        '${candidate.range.end} is outside ${node.runtimeType} '
        '${node.offset}-${node.end} in $file',
      );
    }
  }
  return List<Candidate>.unmodifiable(candidates);
}

/// Compatibility spelling for callers that describe this pass as generation.
List<Candidate> generateCandidates(
  CompilationUnit unit,
  String source, {
  bool minimalRelational = false,
  bool skipHangs = false,
  bool includeOptIn = false,
  Set<String>? enabledMutators,
  Set<String> excludedMutators = const <String>{},
  List<MutatorDefinition> customMutators = const <MutatorDefinition>[],
  ResolvedUnitResult? resolvedUnit,
  String file = '<source>',
}) => collectCandidates(
  unit,
  source,
  minimalRelational: minimalRelational,
  skipHangs: skipHangs,
  includeOptIn: includeOptIn,
  enabledMutators: enabledMutators,
  excludedMutators: excludedMutators,
  customMutators: customMutators,
  resolvedUnit: resolvedUnit,
  file: file,
);
