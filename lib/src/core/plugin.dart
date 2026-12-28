// Plugin contracts and adapters for built-in and user-defined mutators.

import 'package:analyzer/dart/ast/ast.dart';

import '../ast/walker.dart';
import 'types.dart';

export '../ast/walker.dart' show AstFrame;
export 'types.dart'
    show
        MutatorDefinition,
        MutantIgnorer,
        MutatorPlugin,
        MutationSpec,
        MutatorVisitContext,
        Range;

/// A rule explaining why a syntactic mutation should not be placed.
final class CandidateSkip {
  const CandidateSkip({
    required this.rule,
    required this.category,
    this.heuristic = false,
  });

  final String rule;
  final SkipCategory category;
  final bool heuristic;
}

/// A source edit proposed by a built-in or custom mutator.
final class Candidate {
  const Candidate({
    required this.mutator,
    required this.range,
    required this.replacement,
    required this.anchor,
    this.skip,
  });

  final String mutator;
  final Range range;
  final String replacement;
  final AstFrame anchor;
  final CandidateSkip? skip;
}

/// Options and source helpers shared by built-in mutators.
final class MutatorContext {
  const MutatorContext({
    required this.source,
    this.minimalRelational = false,
    this.skipHangs = false,
    this.loopStepHelpers = const <AstNode, AstNode>{},
    this.useResolvedTypes = false,
  });

  final String source;
  final bool minimalRelational;
  final bool skipHangs;
  final Map<AstNode, AstNode> loopStepHelpers;
  final bool useResolvedTypes;

  String slice(Object nodeOrRange) {
    final range = switch (nodeOrRange) {
      AstNode node => Range(start: node.offset, end: node.end),
      Range range => range,
      _ => throw ArgumentError.value(nodeOrRange, 'nodeOrRange'),
    };
    return source.substring(range.start, range.end);
  }
}

/// Whether an edit range is ordered and contained within its AST anchor.
bool isRangeWithinNode(Range range, AstNode node) =>
    range.start >= node.offset &&
    range.start <= range.end &&
    range.end <= node.end;

typedef BuiltinMutator = List<Candidate> Function(
  AstFrame frame,
  MutatorContext context,
);

typedef IgnoreCheck = String? Function(AstFrame anchor);

/// Identity helper matching the upstream plugin authoring API.
MutatorDefinition defineMutator(MutatorDefinition definition) => definition;

/// Identity helper matching the upstream plugin authoring API.
MutatorPlugin definePlugin(MutatorPlugin plugin) => plugin;

/// Identity helper matching the upstream plugin authoring API.
MutantIgnorer defineIgnorer(MutantIgnorer ignorer) => ignorer;

/// Adapt a custom mutator to the engine's internal candidate signature.
BuiltinMutator adaptMutator(MutatorDefinition definition, String file) {
  if (builtinMutatorNames.contains(definition.name)) {
    throw ArgumentError(
      'custom mutator "${definition.name}" shadows a built-in mutator',
    );
  }
  return (AstFrame frame, MutatorContext context) {
    List<MutationSpec>? specs;
    try {
      specs = definition.visit(
        frame.node,
        MutatorVisitContext(
          source: context.source,
          parent: frame.parent?.node,
          key: frame.key,
        ),
      );
    } on Object catch (error) {
      throw StateError(
        'mutator ${definition.name} failed on $file at offset '
        '${frame.node.offset}: $error',
      );
    }
    if (specs == null || specs.isEmpty) return const <Candidate>[];
    return specs.map((MutationSpec spec) {
      final range =
          spec.range ?? Range(start: frame.node.offset, end: frame.node.end);
      if (!isRangeWithinNode(range, frame.node)) {
        throw StateError(
          'mutator ${definition.name} returned range ${range.start}-'
          '${range.end} outside the visited ${frame.node.runtimeType} '
          '(${frame.node.offset}-${frame.node.end}) in $file',
        );
      }
      return Candidate(
        mutator: definition.name,
        range: range,
        replacement: spec.replacement,
        anchor: frame,
      );
    }).toList();
  };
}

/// Build a memoized ignorer lookup over each candidate's ancestor chain.
IgnoreCheck createIgnoreCheck(
  List<MutantIgnorer> ignorers,
  String file,
  String source,
) {
  if (ignorers.isEmpty) return (_) => null;
  final memo = <AstNode, String?>{};

  String? reasonFor(AstFrame frame) {
    if (memo.containsKey(frame.node)) return memo[frame.node];
    String? reason;
    for (final ignorer in ignorers) {
      try {
        final result = ignorer.shouldIgnore(
          frame.node,
          MutatorVisitContext(
            source: source,
            parent: frame.parent?.node,
            key: frame.key,
          ),
        );
        if (result != null && result.isNotEmpty) {
          reason = '${ignorer.name}: $result';
          break;
        }
      } on Object catch (error) {
        throw StateError(
          'ignorer ${ignorer.name} failed on $file at offset '
          '${frame.node.offset}: $error',
        );
      }
    }
    memo[frame.node] = reason;
    return reason;
  }

  return (AstFrame anchor) {
    AstFrame? current = anchor;
    while (current != null) {
      final reason = reasonFor(current);
      if (reason != null) return reason;
      current = current.parent;
    }
    return null;
  };
}
