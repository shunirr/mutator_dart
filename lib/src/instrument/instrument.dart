// Candidate planning, suppression, placement, and source emission.

import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import '../ast/facts.dart';
import '../ast/scope_tracker.dart';
import '../ast/walker.dart';
import '../core/arid.dart';
import '../core/disable.dart';
import '../core/hash.dart';
import '../core/plugin.dart';
import '../core/span_editor.dart';
import '../core/text.dart';
import '../core/types.dart';
import '../mutators/loop_step.dart';
import '../mutators/registry.dart';
import 'emit.dart';
import 'placement.dart';
import 'runtime_template.dart';

export '../ast/facts.dart' show scanImports;

/// Applies one mutation edit to uninstrumented [source].
String applyMutant(String source, Mutant mutant) =>
    source.substring(0, mutant.range.start) +
    mutant.replacement +
    source.substring(mutant.range.end);

/// Builds one runtime-switching schemata for [source].
InstrumentResult instrument(
  String file,
  String source, [
  InstrumentOptions? options,
]) {
  final opts = options ?? InstrumentOptions();
  final parsed = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  );
  if (parsed.errors.isNotEmpty) {
    throw FormatException(
      'Failed to parse $file: ${parsed.errors.map((e) => e.message).join('; ')}',
    );
  }
  final unit = parsed.unit;
  final starts = lineStarts(source);
  Location locate(Range range) => locationOf(starts, range);
  final customMutators = opts.mutators ?? const <MutatorDefinition>[];
  final selected = opts.enabledMutators?.toSet();
  final candidates = collectCandidates(
    unit,
    source,
    minimalRelational: opts.minimalRelational ?? false,
    skipHangs: opts.skipHangs ?? false,
    enabledMutators: selected,
    excludedMutators: <String>{...?opts.excludedMutators},
    customMutators: customMutators,
    file: file,
  );
  final scopes = ScopeTracker(source, unit, file: file).scopes;
  final calls = extractCallSites(unit, scopes);
  final imports = importBindings(unit);
  final reexports = exportBindings(unit);
  final loads = moduleLoads(unit);

  final scopeFor = <Candidate, Scope>{};
  final astPathFor = <Candidate, String>{};
  for (final candidate in candidates) {
    final scope = _scopeContaining(scopes, candidate.anchor.node);
    scopeFor[candidate] = scope;
    astPathFor[candidate] = _astPath(candidate.anchor, scope);
  }
  final keys = <Candidate, String>{};
  final keyCounts = <String, int>{};
  for (final candidate in candidates) {
    final scope = scopeFor[candidate]!;
    final base = cyrb53(
      '${opts.identity ?? file}\u0000${scope.id}\u0000'
      '${astPathFor[candidate]}\u0000${candidate.mutator}\u0000'
      '${candidate.replacement}',
    );
    final count = (keyCounts[base] ?? 0) + 1;
    keyCounts[base] = count;
    keys[candidate] = count == 1 ? base : '$base-$count';
  }

  final comments = extractComments(unit);
  final disabled = disabledBy(
    comments,
    (int offset) => position(starts, offset).line,
  );
  final criticalLinesForUnit = criticalLines(
    comments,
    (int offset) => position(starts, offset).line,
  );
  final criticalRanges = <Range>[];
  walkDartAst(unit, (AstFrame frame) {
    final node = frame.node;
    if (node is FunctionDeclaration ||
        node is MethodDeclaration ||
        node is ConstructorDeclaration ||
        node is ClassDeclaration ||
        node is MixinDeclaration ||
        node is EnumDeclaration) {
      final line = position(starts, node.offset).line;
      if (criticalLinesForUnit.remove(line)) {
        criticalRanges.add(Range(start: node.offset, end: node.end));
      }
    }
    return true;
  });
  final ignore = createIgnoreCheck(opts.ignorers ?? const [], file, source);
  final arid = createAridCheck(source, options: opts.arid);
  final loopHelpers = opts.skipHangs == true
      ? loopStepHelpers(unit)
      : const <AstNode, AstNode>{};

  final lowPriority = const <String>{'FnValue'};
  String editOf(Candidate candidate) =>
      '${candidate.range.start}:${candidate.range.end}:${candidate.replacement}';
  final primaryEdit = <String, Candidate>{};
  for (final candidate in candidates) {
    if (!lowPriority.contains(candidate.mutator)) {
      primaryEdit.putIfAbsent(editOf(candidate), () => candidate);
    }
  }
  final sameEdit = <Candidate, Candidate>{};
  final firstOfEdit = <String, Candidate>{};
  for (final candidate in candidates) {
    final edit = editOf(candidate);
    final primary = lowPriority.contains(candidate.mutator)
        ? primaryEdit[edit]
        : null;
    final first = primary ?? firstOfEdit[edit];
    if (first != null) {
      sameEdit[candidate] = first;
    } else {
      firstOfEdit[edit] = candidate;
    }
  }
  final redundant = _subsumedByInner(
    candidates,
    opts.subsumeCoarse == true
        ? const <String>{
            'CallExpression',
            'BlockStatement',
            'ArrayDeclaration',
            'ObjectLiteral',
            'ArrowFunction',
            'FnValue',
          }
        : const <String>{'CallExpression'},
  );

  bool inRange(Candidate candidate) =>
      opts.ranges == null ||
      opts.ranges!.any((Range range) => intersects(range, candidate.range));
  final mutants = <Mutant>[];
  final skipped = <SkippedCandidate>[];
  final mutantOf = <Candidate, Mutant>{};
  final pending = <({SkippedCandidate skip, Candidate? by})>[];
  final placementsByNode = <AstNode, _MutablePlacement>{};

  void addSkip(
    Candidate candidate,
    String rule,
    SkipCategory category, {
    bool heuristic = false,
    Candidate? by,
  }) {
    pending.add((
      skip: SkippedCandidate(
        key: keys[candidate]!,
        file: file,
        mutator: candidate.mutator,
        range: candidate.range,
        location: locate(candidate.range),
        original: source.substring(candidate.range.start, candidate.range.end),
        replacement: candidate.replacement,
        rule: rule,
        category: category,
        heuristic: heuristic,
      ),
      by: by,
    ));
  }

  for (final candidate in candidates) {
    if (!inRange(candidate)) continue;
    final ownSkip = candidate.skip;
    if (ownSkip != null) {
      addSkip(
        candidate,
        ownSkip.rule,
        ownSkip.category,
        heuristic: ownSkip.heuristic,
      );
      continue;
    }
    final duplicate = sameEdit[candidate];
    if (duplicate != null) {
      addSkip(candidate, 'same-edit', SkipCategory.duplicate, by: duplicate);
      continue;
    }
    final justifier = redundant[candidate];
    if (justifier != null) {
      addSkip(
        candidate,
        candidate.mutator == 'CallExpression' ? 'redundant-call' : 'solitary',
        SkipCategory.subsumed,
        heuristic: true,
        by: sameEdit[justifier] ?? justifier,
      );
      continue;
    }

    final scope = scopeFor[candidate]!;
    final mutant = Mutant(
      key: keys[candidate]!,
      file: file,
      mutator: candidate.mutator,
      range: candidate.range,
      location: locate(candidate.range),
      original: source.substring(candidate.range.start, candidate.range.end),
      replacement: candidate.replacement,
      scope: scope,
      critical: criticalRanges.any(
        (Range range) =>
            range.start <= candidate.range.start &&
            candidate.range.end <= range.end,
      ),
    );
    final disabledReason = disabled(candidate.mutator, candidate.range.start);
    final ignoreReason = ignore(candidate.anchor);
    final reason =
        disabledReason ??
        ignoreReason ??
        (arid(candidate.anchor.node) ? 'arid: logging' : null);
    if (reason != null) {
      mutants.add(_copyMutant(mutant, ignored: reason));
      mutantOf[candidate] = mutants.last;
      continue;
    }

    final placement = findPlacement(candidate.anchor);
    if (placement == null) {
      final ignored = isInConstantContext(candidate.anchor)
          ? 'const-context'
          : 'unplaceable';
      mutants.add(_copyMutant(mutant, ignored: ignored));
      mutantOf[candidate] = mutants.last;
      continue;
    }
    final entry = placementsByNode.putIfAbsent(
      placement.frame.node,
      () => _MutablePlacement(placement.frame, placement.kind),
    );
    entry.mutants.add(mutant);
    mutants.add(mutant);
    mutantOf[candidate] = mutant;
  }

  for (final item in pending) {
    final byKey = item.by == null ? null : mutantOf[item.by!]?.key;
    skipped.add(
      SkippedCandidate(
        key: item.skip.key,
        file: item.skip.file,
        mutator: item.skip.mutator,
        range: item.skip.range,
        location: item.skip.location,
        original: item.skip.original,
        replacement: item.skip.replacement,
        rule: item.skip.rule,
        category: item.skip.category,
        heuristic: item.skip.heuristic,
        by: byKey,
      ),
    );
  }

  final editor = SpanEditor(source);
  if (placementsByNode.isNotEmpty) {
    final placements =
        placementsByNode.values
            .map(
              (_MutablePlacement placement) => InstrumentPlacement(
                frame: placement.frame,
                kind: placement.kind,
                mutants: List<Mutant>.unmodifiable(placement.mutants),
              ),
            )
            .toList()
          ..sort((InstrumentPlacement left, InstrumentPlacement right) {
            final byLength = left.frame.node.end - left.frame.node.offset;
            final rightLength = right.frame.node.end - right.frame.node.offset;
            final lengthOrder = byLength.compareTo(rightLength);
            if (lengthOrder != 0) return lengthOrder;
            return left.frame.node.offset.compareTo(right.frame.node.offset);
          });
    final placedKeys = List<String>.unmodifiable(
      placements
          .expand((InstrumentPlacement placement) => placement.mutants)
          .map((Mutant mutant) => mutant.key),
    );
    final indexOf = <String, int>{
      for (var i = 0; i < placedKeys.length; i++) placedKeys[i]: i,
    };
    if (loopHelpers.isNotEmpty) {
      emitStepGuards(editor, source, loopHelpers, mutants);
    }
    final weakKeys = <String>{};
    for (final placement in placements) {
      weakKeys.addAll(
        emitPlacement(
          editor,
          source,
          placement,
          indexOf,
          weakProbes: opts.weak != false,
        ),
      );
    }
    if (weakKeys.isNotEmpty) {
      for (var i = 0; i < mutants.length; i++) {
        if (weakKeys.contains(mutants[i].key)) {
          mutants[i] = _copyMutant(mutants[i], weak: true);
        }
      }
    }
    final header = headerInsertion(unit, source, runtimeHeader(placedKeys));
    editor.prependRight(header.offset, header.text);
  }

  final code = editor.toString();
  if (customMutators.isNotEmpty) {
    _assertCustomMutantsParse(file, source, code, mutants, customMutators);
  }
  return InstrumentResult(
    code: code,
    map: editor.generateSourceMap(source: file, file: file, hires: true),
    mutants: mutants,
    skipped: skipped,
    scopes: scopes,
    calls: calls,
    imports: imports,
    loads: loads,
    reexports: reexports,
  );
}

Scope _scopeContaining(List<Scope> scopes, AstNode node) {
  Scope? best;
  for (final scope in scopes) {
    if (scope.range.start <= node.offset &&
        node.end <= scope.range.end &&
        (best == null || scope.range.length < best.range.length)) {
      best = scope;
    }
  }
  if (best != null) return best;
  if (scopes.isNotEmpty) return scopes.first;
  throw StateError('No scope found for node at offset ${node.offset}');
}

String _astPath(AstFrame anchor, Scope scope) {
  final frames = <AstFrame>[];
  for (AstFrame? current = anchor; current != null; current = current.parent) {
    frames.add(current);
  }
  final scopeIndex = frames.indexWhere(
    (AstFrame frame) =>
        frame.node.offset == scope.range.start &&
        frame.node.end == scope.range.end,
  );
  if (scopeIndex < 0) {
    return frames.reversed
        .map(
          (AstFrame frame) =>
              frame.index == null ? frame.key : '${frame.key}.${frame.index}',
        )
        .join('/');
  }
  final descendants = frames.take(scopeIndex).toList().reversed;
  return descendants
      .map(
        (AstFrame frame) =>
            frame.index == null ? frame.key : '${frame.key}.${frame.index}',
      )
      .join('/');
}

Map<Candidate, Candidate> _subsumedByInner(
  List<Candidate> candidates,
  Set<String> coarse,
) {
  final justifierCoarse = const <String>{
    'CallExpression',
    'BlockStatement',
    'ArrayDeclaration',
    'ObjectLiteral',
    'ArrowFunction',
    'FnValue',
  };
  final sorted = List<Candidate>.of(candidates)
    ..sort((Candidate left, Candidate right) {
      final byStart = left.range.start.compareTo(right.range.start);
      return byStart != 0 ? byStart : left.range.end.compareTo(right.range.end);
    });
  final result = <Candidate, Candidate>{};
  for (final outer in candidates) {
    if (!coarse.contains(outer.mutator)) continue;
    for (final inner in sorted) {
      if (inner.range.start < outer.range.start) continue;
      if (inner.range.start >= outer.range.end) break;
      final sameRange =
          inner.range.start == outer.range.start &&
          inner.range.end == outer.range.end;
      if (!identical(inner, outer) &&
          inner.skip == null &&
          !justifierCoarse.contains(inner.mutator) &&
          inner.range.end <= outer.range.end &&
          (!sameRange || outer.mutator == 'CallExpression')) {
        result[outer] = inner;
        break;
      }
    }
  }
  return result;
}

void _assertCustomMutantsParse(
  String file,
  String source,
  String code,
  List<Mutant> mutants,
  List<MutatorDefinition> customMutators,
) {
  if (parseString(
    content: code,
    path: file,
    throwIfDiagnostics: false,
  ).errors.isEmpty) {
    return;
  }
  final names = customMutators
      .map((MutatorDefinition item) => item.name)
      .toSet();
  for (final mutant in mutants) {
    if (!names.contains(mutant.mutator)) continue;
    if (mutant.ignored != null) continue;
    if (parseString(
      content: applyMutant(source, mutant),
      path: file,
      throwIfDiagnostics: false,
    ).errors.isNotEmpty) {
      throw FormatException(
        'mutator ${mutant.mutator} produced invalid code in '
        '$file:${mutant.location.start.line}: '
        '${jsonEncode(mutant.original)} -> ${jsonEncode(mutant.replacement)}',
      );
    }
  }
  throw FormatException(
    'instrumenting $file with custom mutators produced invalid code',
  );
}

Mutant _copyMutant(Mutant mutant, {String? ignored, bool? weak}) => Mutant(
  key: mutant.key,
  file: mutant.file,
  mutator: mutant.mutator,
  range: mutant.range,
  location: mutant.location,
  original: mutant.original,
  replacement: mutant.replacement,
  scope: mutant.scope,
  ignored: ignored ?? mutant.ignored,
  weak: weak ?? mutant.weak,
  critical: mutant.critical,
);

final class _MutablePlacement {
  _MutablePlacement(this.frame, this.kind);

  final AstFrame frame;
  final PlacementKind kind;
  final List<Mutant> mutants = <Mutant>[];
}
