import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/hash.dart';
import 'package:mutator_dart/src/core/text.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/instrument/instrument.dart';
import 'package:test/test.dart';

void main() {
  group('instrument skip rules', () {
    test('records same-edit candidates and lets FnValue yield', () {
      final result = instrument(
        'skip.dart',
        'int value() => 1 + 2;',
        InstrumentOptions(mutators: <MutatorDefinition>[_SameOperator()]),
      );
      expect(result.mutants, isNotEmpty);
      final duplicate = result.skipped.singleWhere(
        (SkippedCandidate item) => item.rule == 'same-edit',
      );
      expect(duplicate.category, SkipCategory.duplicate);
      expect(duplicate.by, isNotNull);
      expect(duplicate.heuristic, isFalse);
    });

    test(
      'drops redundant call statements and optional solitary coarse edits',
      () {
        final defaultResult = instrument(
          'skip.dart',
          'void target(int value) {} void value() { target(1 + 2); }',
        );
        final redundant = defaultResult.skipped.singleWhere(
          (SkippedCandidate item) => item.rule == 'redundant-call',
        );
        expect(redundant.by, isNotNull);
        expect(redundant.heuristic, isTrue);

        final coarseResult = instrument(
          'skip.dart',
          'void value() { if (target) { target = false; } }',
          InstrumentOptions(subsumeCoarse: true),
        );
        expect(
          coarseResult.skipped.any(
            (SkippedCandidate item) => item.rule == 'solitary',
          ),
          isTrue,
        );
      },
    );

    test('honors disable comments, ignorers, and arid code', () {
      final result = instrument('skip.dart', '''
// mutator-disable-next-line ArithmeticOperator: generated
int disabled() => 1 + 2;
void logOnly() { print(1 + 2); }
''');
      expect(
        result.mutants.any(
          (Mutant mutant) => mutant.ignored == 'disabled: generated',
        ),
        isTrue,
      );
      expect(
        result.mutants.any(
          (Mutant mutant) => mutant.ignored == 'arid: logging',
        ),
        isTrue,
      );

      final ignored = instrument(
        'skip.dart',
        'int value() => 1 + 2;',
        InstrumentOptions(ignorers: <MutantIgnorer>[_IgnoreAdditions()]),
      );
      expect(
        ignored.mutants.every(
          (Mutant mutant) => mutant.ignored == 'test: fixture',
        ),
        isTrue,
      );
    });

    test('range filtering retains the full-file skip decisions', () {
      const source = 'void value() { target(); target + 1; }';
      final full = instrument('skip.dart', source);
      final range = Range(
        start: source.indexOf('target();'),
        end: source.indexOf('target();') + 'target();'.length,
      );
      final partial = instrument(
        'skip.dart',
        source,
        InstrumentOptions(ranges: <Range>[range]),
      );
      final expected = full.skipped
          .where((SkippedCandidate item) => intersects(range, item.range))
          .map((SkippedCandidate item) => '${item.rule}:${item.key}')
          .toSet();
      final actual = partial.skipped
          .map((SkippedCandidate item) => '${item.rule}:${item.key}')
          .toSet();
      expect(actual, expected);
    });

    property(
      'range-independent skip decisions hold for every generated slice',
      () {
        const source =
            'void target(int value) {} void run() { target(1 + 2); }';
        final full = instrument('skip.dart', source);
        forAll(integer(min: 0, max: source.length * source.length), (int seed) {
          final start = seed % (source.length + 1);
          final end = (seed ~/ (source.length + 1)) % (source.length + 1);
          final range = Range(
            start: start < end ? start : end,
            end: start < end ? end : start,
          );
          final partial = instrument(
            'skip.dart',
            source,
            InstrumentOptions(ranges: <Range>[range]),
          );
          final expected = full.skipped
              .where((SkippedCandidate item) => intersects(range, item.range))
              .map((SkippedCandidate item) => '${item.rule}:${item.key}')
              .toSet();
          final actual = partial.skipped
              .map((SkippedCandidate item) => '${item.rule}:${item.key}')
              .toSet();
          expect(actual, expected);
        }, maxExamples: 40);
      },
    );

    property('instrumented output parses for generated Dart source shapes', () {
      const corpus = <String>[
        'int value() => 1 + 2;',
        'bool value(bool input) => input && (1 < 2);',
        'dynamic value() { final item = const <int>[1 + 2]; return item[0]; }',
        'int value() { var total = 0; for (var i = 0; i < 3; i++) { total += i; } return total; }',
        'int value() => switch (2) { 1 => 3, _ => 4 };',
      ];
      forAll(integer(min: 0, max: corpus.length - 1), (int index) {
        final result = instrument('parse.dart', corpus[index]);
        expect(parseString(content: result.code).errors, isEmpty);
      }, maxExamples: 30);
    });

    property('mutant keys ignore comments and blank lines above a function', () {
      const source = 'int stable() => 7 + 2;';
      final baseline = instrument(
        'stable.dart',
        source,
      ).mutants.map((Mutant mutant) => mutant.key).toSet();
      forAll(integer(min: 0, max: 20), (int blankLines) {
        final prefix =
            '// generated prelude\n${List<String>.filled(blankLines, '\n').join()}';
        final decorated = instrument(
          'stable.dart',
          '$prefix$source',
        ).mutants.map((Mutant mutant) => mutant.key).toSet();
        expect(decorated, baseline);
      }, maxExamples: 30);
    });

    test('validates malformed input and critical declarations', () {
      expect(
        () => instrument('broken.dart', 'int value() => ;'),
        throwsA(
          isA<FormatException>().having(
            (FormatException error) => error.message,
            'message',
            contains('Failed to parse broken.dart'),
          ),
        ),
      );

      const source = '''
// mutator-critical
int marked() => 1 + 2;
// mutator-critical
class MarkedClass {
  // mutator-critical
  int method() => 5 + 6;
}
// mutator-critical
mixin MarkedMixin {
  int method() => 7 + 8;
}
// mutator-critical
enum MarkedEnum {
  only;
  int value() => 9 + 10;
}
class MarkedConstructor {
  final int value;
  // mutator-critical
  MarkedConstructor() : value = 11 + 12;
}
int ordinary() => 3 + 4;
''';
      final result = instrument('critical.dart', source);
      final split = source.indexOf('int ordinary');
      final marked = result.mutants
          .where((Mutant mutant) => mutant.range.start < split)
          .toList();
      final ordinary = result.mutants
          .where((Mutant mutant) => mutant.range.start > split)
          .toList();
      expect(marked, isNotEmpty);
      expect(marked.every((Mutant mutant) => mutant.critical), isTrue);
      expect(ordinary, isNotEmpty);
      expect(ordinary.every((Mutant mutant) => !mutant.critical), isTrue);
    });

    test('keeps simple keys numeric and produces high-resolution maps', () {
      final result = instrument(
        'keys.dart',
        'int value() => 1 + 2;',
        InstrumentOptions(enabledMutators: <String>['ArithmeticOperator']),
      );
      expect(result.mutants, hasLength(1));
      expect(
        result.mutants.every(
          (Mutant mutant) => RegExp(r'^[0-9a-z]+$').hasMatch(mutant.key),
        ),
        isTrue,
      );
      expect(result.map.mappings.length, greaterThan(20));
      expect(result.map.mappings, contains(','));
      expect(result.map.sources, <String>['keys.dart']);
    });

    test(
      'rejects custom mutations that make generated and direct code invalid',
      () {
        expect(
          () => instrument(
            'custom.dart',
            'int value() => 1 + 2;',
            InstrumentOptions(
              mutators: <MutatorDefinition>[_InvalidOperator()],
            ),
          ),
          throwsA(
            isA<FormatException>().having(
              (FormatException error) => error.message,
              'message',
              contains('mutator InvalidOperator produced invalid code'),
            ),
          ),
        );
      },
    );

    test('uses exact scope and AST paths for whole-declaration candidates', () {
      const source = '''
int outer() {
  // mutator-critical
  int marked() => 1 + 2;
  return marked();
}
''';
      final result = instrument(
        'critical.dart',
        source,
        InstrumentOptions(
          mutators: <MutatorDefinition>[_WholeFunction()],
          enabledMutators: <String>['WholeFunction'],
        ),
      );
      final mutant = result.mutants.single;
      expect(mutant.scope.id, 'outer>marked');
      expect(mutant.critical, isTrue);
      expect(
        mutant.key,
        cyrb53(
          'critical.dart\u0000outer>marked\u0000\u0000WholeFunction\u0000'
          'int marked() => 2;',
        ),
      );
      expect(mutant.ignored, isNull);
    });

    test('honors minimal relational and loop-hang options', () {
      const relational =
          'int value(List<int> values) => values.length > -1 ? 1 : 0;';
      final normal = instrument(
        'options.dart',
        relational,
        InstrumentOptions(enabledMutators: <String>['EqualityOperator']),
      );
      final minimal = instrument(
        'options.dart',
        relational,
        InstrumentOptions(
          enabledMutators: <String>['EqualityOperator'],
          minimalRelational: true,
        ),
      );
      expect(normal.mutants, isNotEmpty);
      expect(
        normal.skipped.any(
          (SkippedCandidate item) => item.rule == 'lower-bound',
        ),
        isFalse,
      );
      expect(
        minimal.skipped.any(
          (SkippedCandidate item) => item.rule == 'lower-bound',
        ),
        isTrue,
      );

      const loop = 'void run() { while (true) { print(1); } }';
      final ordinaryLoop = instrument(
        'loop.dart',
        loop,
        InstrumentOptions(enabledMutators: <String>['BlockStatement']),
      );
      final guardedLoop = instrument(
        'loop.dart',
        loop,
        InstrumentOptions(
          enabledMutators: <String>['BlockStatement'],
          skipHangs: true,
        ),
      );
      expect(
        ordinaryLoop.skipped.any(
          (SkippedCandidate item) => item.rule == 'loop-body',
        ),
        isFalse,
      );
      expect(
        guardedLoop.skipped.any(
          (SkippedCandidate item) => item.rule == 'loop-body',
        ),
        isTrue,
      );
    });

    test('mutator-critical crosses doc comments and marks extension types', () {
      const source = '''
// mutator-critical
/// Docs above function.
int criticalFn(int x) => x + 1;

// mutator-critical
extension type Box(int value) {
  int next() => value + 1;
}
''';
      final result = instrument('critical.dart', source);
      expect(result.mutants, isNotEmpty);
      expect(result.mutants.every((Mutant m) => m.critical), isTrue);
    });
  });
}

final class _IgnoreAdditions implements MutantIgnorer {
  @override
  String get name => 'test';

  @override
  String? shouldIgnore(node, context) =>
      node is BinaryExpression ? 'fixture' : null;
}

final class _SameOperator implements MutatorDefinition {
  @override
  String get name => 'SameOperator';

  @override
  String? get cacheKey => 'same-operator-v1';

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) {
    if (node is! BinaryExpression || node.operator.lexeme != '+') return null;
    return <MutationSpec>[
      MutationSpec(
        range: Range(start: node.operator.offset, end: node.operator.end),
        replacement: '-',
      ),
    ];
  }
}

final class _InvalidOperator implements MutatorDefinition {
  @override
  String get name => 'InvalidOperator';

  @override
  String? get cacheKey => 'invalid-operator-v1';

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) {
    if (node is! BinaryExpression || node.operator.lexeme != '+') return null;
    return <MutationSpec>[
      MutationSpec(
        range: Range(start: node.operator.offset, end: node.operator.end),
        replacement: '?',
      ),
    ];
  }
}

final class _WholeFunction implements MutatorDefinition {
  @override
  String get name => 'WholeFunction';

  @override
  String? get cacheKey => 'whole-function-v1';

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) {
    if (node is! FunctionDeclaration || node.name.lexeme != 'marked') {
      return null;
    }
    return const <MutationSpec>[
      MutationSpec(replacement: 'int marked() => 2;'),
    ];
  }
}
