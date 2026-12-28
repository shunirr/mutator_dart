import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/core/plugin.dart';
import 'package:mutator_dart/src/core/types.dart' show SkipCategory;
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

final class _ReplaceArithmetic implements MutatorDefinition {
  @override
  String get name => 'ReplaceArithmetic';

  @override
  String? get cacheKey => 'v1';

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) {
    if (node is! BinaryExpression || node.operator.lexeme != '+') return null;
    return <MutationSpec>[
      MutationSpec(
        replacement:
            '${context.text(Range(start: node.leftOperand.offset, end: node.leftOperand.end))} - '
            '${context.text(Range(start: node.rightOperand.offset, end: node.rightOperand.end))}',
      ),
    ];
  }
}

final class _NameIgnorer implements MutantIgnorer {
  @override
  String get name => 'named';

  @override
  String? shouldIgnore(AstNode node, MutatorVisitContext context) =>
      node is ExpressionStatement &&
          node.expression is MethodInvocation &&
          (node.expression as MethodInvocation).methodName.name == 'blocked'
      ? 'test policy'
      : null;
}

void main() {
  group('plugin contracts', () {
    test('keeps conservative context and skip defaults', () {
      const context = MutatorContext(source: 'x');
      const skip = CandidateSkip(
        rule: 'example',
        category: SkipCategory.equivalent,
      );
      expect(context.minimalRelational, isFalse);
      expect(context.skipHangs, isFalse);
      expect(context.loopStepHelpers, isEmpty);
      expect(context.useResolvedTypes, isFalse);
      expect(skip.heuristic, isFalse);
    });

    test('accepts only ordered ranges contained by the anchor node', () {
      const source = 'var value = 1;';
      final unit = parseString(content: source).unit;
      final frame = AstFrame(
        node: unit,
        parent: null,
        key: '',
        index: null,
        depth: 0,
      );
      expect(
        isRangeWithinNode(Range(start: 0, end: source.length), unit),
        isTrue,
      );
      expect(
        isRangeWithinNode(
          Range(start: source.length, end: source.length),
          unit,
        ),
        isTrue,
      );
      expect(isRangeWithinNode(Range(start: -1, end: 0), unit), isFalse);
      expect(
        isRangeWithinNode(Range(start: 0, end: source.length + 1), unit),
        isFalse,
      );
      expect(isRangeWithinNode(Range(start: 3, end: 2), unit), isFalse);
      expect(frame.node, same(unit));
    });

    test('adapts custom mutators and preserves range anchors', () {
      const source = 'var n = a + b;';
      final definition = defineMutator(_ReplaceArithmetic());
      final found = collectCandidates(
        parseString(content: source).unit,
        source,
        enabledMutators: <String>{definition.name},
        customMutators: <MutatorDefinition>[definition],
      ).single;
      expect(found.mutator, 'ReplaceArithmetic');
      expect(found.replacement, 'a - b');
      expect(found.range.start, greaterThanOrEqualTo(found.anchor.node.offset));
      expect(found.range.end, lessThanOrEqualTo(found.anchor.node.end));
    });

    test('generation alias preserves default selection and options', () {
      const source = 'var values = [1, 2];';
      final unit = parseString(content: source).unit;
      String inventory(List<Candidate> candidates) => candidates
          .map(
            (candidate) =>
                '${candidate.mutator}:${candidate.range.start}-${candidate.range.end}:${candidate.replacement}',
          )
          .join('|');
      expect(
        inventory(generateCandidates(unit, source)),
        inventory(collectCandidates(unit, source)),
      );
      expect(
        generateCandidates(
          unit,
          source,
        ).where((item) => item.mutator == 'ArrayElement'),
        isEmpty,
      );
      expect(
        generateCandidates(
          unit,
          source,
          includeOptIn: true,
        ).where((item) => item.mutator == 'ArrayElement'),
        hasLength(2),
      );
      expect(
        generateCandidates(
          unit,
          source,
          enabledMutators: <String>{'ArrayElement'},
        ),
        hasLength(2),
      );

      const relational = 'bool f(List<int> values) => values.length > -1;';
      final relationalUnit = parseString(content: relational).unit;
      expect(
        generateCandidates(
          relationalUnit,
          relational,
        ).where((candidate) => candidate.mutator == 'EqualityOperator'),
        hasLength(2),
      );
      final minimal = generateCandidates(
        relationalUnit,
        relational,
        minimalRelational: true,
      ).where((candidate) => candidate.mutator == 'EqualityOperator');
      expect(minimal, hasLength(2));
      expect(
        minimal.every((candidate) => candidate.skip?.heuristic ?? false),
        isTrue,
      );

      const loopSource = '''
int step() => 1;
void work(int limit) { for (var i = 0; i < limit; i += step()) {} }
''';
      final ordinary = generateCandidates(
        parseString(content: loopSource).unit,
        loopSource,
      ).where((candidate) => candidate.mutator == 'FnValue');
      expect(ordinary.every((candidate) => candidate.skip == null), isTrue);
    });

    test('supports default and explicit empty mutation specifications', () {
      final defaultRange = _ReturningMutator('DefaultRange', <MutationSpec>[
        const MutationSpec(replacement: 'changed'),
      ]);
      final empty = _ReturningMutator('Empty', const <MutationSpec>[]);
      final unit = parseString(content: 'var n = 1;').unit;
      final defaultCandidate = collectCandidates(
        unit,
        'var n = 1;',
        enabledMutators: <String>{'DefaultRange'},
        customMutators: <MutatorDefinition>[defaultRange],
      ).single;
      expect(
        defaultCandidate.range,
        Range(
          start: defaultCandidate.anchor.node.offset,
          end: defaultCandidate.anchor.node.end,
        ),
      );
      expect(
        collectCandidates(
          unit,
          'var n = 1;',
          enabledMutators: <String>{'Empty'},
          customMutators: <MutatorDefinition>[empty],
        ),
        isEmpty,
      );
      expect(
        () => collectCandidates(
          unit,
          'var n = 1;',
          enabledMutators: <String>{'Unknown'},
        ),
        throwsArgumentError,
      );
    });

    test('rejects built-in name shadowing and out-of-range edits', () {
      final shadow = _InvalidMutator('StringLiteral', <MutationSpec>[]);
      expect(() => adaptMutator(shadow, 'sample.dart'), throwsArgumentError);
      final bad = _InvalidMutator('OutOfRange', <MutationSpec>[
        const MutationSpec(range: Range(start: 0, end: 1), replacement: 'x'),
      ]);
      expect(
        () => collectCandidates(
          parseString(content: 'var x = 1;').unit,
          'var x = 1;',
          enabledMutators: <String>{'OutOfRange'},
          customMutators: <MutatorDefinition>[bad],
          file: 'sample.dart',
        ),
        throwsStateError,
      );
      final reversed = _InvalidMutator('Reversed', <MutationSpec>[
        const MutationSpec(range: Range(start: 9, end: 8), replacement: 'x'),
      ]);
      expect(
        () => collectCandidates(
          parseString(content: 'var n = 1;').unit,
          'var n = 1;',
          enabledMutators: <String>{'Reversed'},
          customMutators: <MutatorDefinition>[reversed],
        ),
        throwsStateError,
      );
    });

    test('ignore checks walk ancestors and memoize decisions', () {
      const source = 'void f() { blocked(); }';
      final unit = parseString(content: source).unit;
      final found = collectCandidates(
        unit,
        source,
      ).singleWhere((candidate) => candidate.mutator == 'CallExpression');
      final ignore = createIgnoreCheck(
        <MutantIgnorer>[_BlankIgnorer(), _NameIgnorer()],
        'a.dart',
        source,
      );
      expect(ignore(found.anchor), 'named: test policy');
      final noIgnorers = createIgnoreCheck(
        const <MutantIgnorer>[],
        'a.dart',
        source,
      );
      expect(noIgnorers(found.anchor), isNull);
      final counting = _CountingIgnorer();
      final memoized = createIgnoreCheck(
        <MutantIgnorer>[counting],
        'a.dart',
        source,
      );
      expect(memoized(found.anchor), isNull);
      final calls = counting.calls;
      expect(memoized(found.anchor), isNull);
      expect(counting.calls, calls);
      expect(definePlugin(MutatorPlugin(name: 'x')).name, 'x');
      expect(defineIgnorer(_NameIgnorer()).name, 'named');
    });

    test('wraps mutator and ignorer exceptions with their names', () {
      final throwing = _ThrowingMutator();
      expect(
        () => collectCandidates(
          parseString(content: 'var n = 1;').unit,
          'var n = 1;',
          enabledMutators: <String>{throwing.name},
          customMutators: <MutatorDefinition>[throwing],
          file: 'sample.dart',
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Throwing'),
          ),
        ),
      );
      final badIgnorer = _ThrowingIgnorer();
      final ignore = createIgnoreCheck(
        <MutantIgnorer>[badIgnorer],
        'a.dart',
        'x',
      );
      final frame = AstFrame(
        node: parseString(content: 'var x = 1;').unit,
        parent: null,
        key: '',
        index: null,
        depth: 0,
      );
      expect(
        () => ignore(frame),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('BadIgnorer'),
          ),
        ),
      );
    });
  });
}

final class _InvalidMutator implements MutatorDefinition {
  const _InvalidMutator(this.name, this.specs);

  @override
  final String name;
  final List<MutationSpec> specs;

  @override
  String? get cacheKey => null;

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) => specs;
}

final class _ReturningMutator implements MutatorDefinition {
  const _ReturningMutator(this.name, this.specs);

  @override
  final String name;
  final List<MutationSpec> specs;

  @override
  String? get cacheKey => null;

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) =>
      node is IntegerLiteral ? specs : null;
}

final class _BlankIgnorer implements MutantIgnorer {
  @override
  String get name => 'blank';

  @override
  String? shouldIgnore(AstNode node, MutatorVisitContext context) => '';
}

final class _CountingIgnorer implements MutantIgnorer {
  int calls = 0;

  @override
  String get name => 'counting';

  @override
  String? shouldIgnore(AstNode node, MutatorVisitContext context) {
    calls++;
    return null;
  }
}

final class _ThrowingMutator implements MutatorDefinition {
  @override
  String get name => 'Throwing';
  @override
  String? get cacheKey => null;
  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) =>
      throw StateError('boom');
}

final class _ThrowingIgnorer implements MutantIgnorer {
  @override
  String get name => 'BadIgnorer';
  @override
  String? shouldIgnore(AstNode node, MutatorVisitContext context) =>
      throw StateError('boom');
}
