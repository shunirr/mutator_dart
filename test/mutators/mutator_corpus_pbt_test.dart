import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

const List<String> _corpus = <String>[
  '''
int arithmetic(int a, int b) => (a + b) * (a ~/ (b + 1));
bool compare(List<int> values, int limit) => values.length < limit && limit != 0;
''',
  '''
typedef Point = ({int x, int y});
Point move(Point p) => (x: p.x + 1, y: p.y - 1);
int read(Point p) => switch (p.x) { 0 => 1, _ => 2 };
''',
  '''
Future<String> load() async {
  final value = await fetch();
  return value ?? 'fallback';
}
''',
  '''
List<int> collect(Iterable<int>? input) => [
  if (input case final values?) for (final value in values) value,
  ...?input,
];
''',
  '''
String render(Object? value) => value?.toString() ?? 'none';
String cascade(String? value) => value?..trim();
''',
  '''
RegExp expression() => RegExp(r'\\d+', caseSensitive: false, multiLine: true);
''',
  '''
int loop(int bound) {
  var total = 0;
  for (var i = 0; i < bound; i += 1) { total += i; }
  return total;
}
''',
  '''
class Box {
  final int value;
  Box(this.value);
  int get doubled => value * 2;
  bool accepts(int x) => x >= value ? true : false;
}
''',
];

String _apply(String source, CandidateLike candidate) =>
    source.replaceRange(candidate.start, candidate.end, candidate.replacement);

void _assertLaws(String source) {
  final unit = parseString(content: source).unit;
  final candidates = collectCandidates(unit, source, includeOptIn: true);
  for (final candidate in candidates) {
    expect(candidate.range.start, greaterThanOrEqualTo(0));
    expect(candidate.range.start, lessThanOrEqualTo(candidate.range.end));
    expect(candidate.range.end, lessThanOrEqualTo(source.length));
    expect(
      candidate.range.start,
      greaterThanOrEqualTo(candidate.anchor.node.offset),
    );
    expect(candidate.range.end, lessThanOrEqualTo(candidate.anchor.node.end));
    final changed = _apply(
      source,
      CandidateLike(
        candidate.range.start,
        candidate.range.end,
        candidate.replacement,
      ),
    );
    expect(changed, isNot(source), reason: candidate.mutator);
    final errors = parseString(
      content: changed,
      throwIfDiagnostics: false,
    ).errors;
    expect(errors, isEmpty, reason: '${candidate.mutator}: $changed');
  }
}

void main() {
  group('all built-in candidates', () {
    test('registry has all 22 public built-in names', () {
      expect(builtinMutators.keys.toSet(), builtinMutatorNames.toSet());
      expect(builtinMutators, hasLength(22));
    });

    property('range, syntax, and non-identity laws hold on Dart 3 corpus', () {
      forAll(integer(min: 0, max: _corpus.length - 1), (int index) {
        _assertLaws(_corpus[index]);
      }, maxExamples: _corpus.length * 3);
    });

    test('every curated corpus sample satisfies the same laws', () {
      for (final source in _corpus) {
        _assertLaws(source);
      }
    });

    test('candidate inventory stays stable across safety options', () {
      String summary(String source, {bool minimal = false, bool skip = false}) {
        final candidates = collectCandidates(
          parseString(content: source).unit,
          source,
          includeOptIn: true,
          minimalRelational: minimal,
          skipHangs: skip,
        );
        final counts = <String, int>{};
        final skipped = <String, int>{};
        for (final candidate in candidates) {
          counts.update(
            candidate.mutator,
            (value) => value + 1,
            ifAbsent: () => 1,
          );
          final rule = candidate.skip?.rule;
          if (rule != null) {
            skipped.update(rule, (value) => value + 1, ifAbsent: () => 1);
          }
        }
        String encode(Map<String, int> values) {
          final keys = values.keys.toList()..sort();
          return keys.map((key) => '$key:${values[key]}').join(',');
        }

        return '${encode(counts)}|${encode(skipped)}';
      }

      const expected = <(int, bool, bool, String)>[
        (
          0,
          false,
          false,
          'ArithmeticOperator:4,ArrowFunction:2,ConditionalExpression:4,EqualityOperator:3,FnValue:5,LogicalOperator:1|',
        ),
        (
          0,
          true,
          false,
          'ArithmeticOperator:4,ArrowFunction:2,ConditionalExpression:3,EqualityOperator:3,FnValue:5,LogicalOperator:1|',
        ),
        (
          0,
          false,
          true,
          'ArithmeticOperator:4,ArrowFunction:2,ConditionalExpression:4,EqualityOperator:3,FnValue:5,LogicalOperator:1|',
        ),
        (1, false, false, 'ArithmeticOperator:2,ArrowFunction:2,FnValue:3|'),
        (1, true, false, 'ArithmeticOperator:2,ArrowFunction:2,FnValue:3|'),
        (1, false, true, 'ArithmeticOperator:2,ArrowFunction:2,FnValue:3|'),
        (
          2,
          false,
          false,
          'BlockStatement:1,FnValue:2,LogicalOperator:1,MissingAwait:1,StringLiteral:1|',
        ),
        (
          2,
          true,
          false,
          'BlockStatement:1,FnValue:2,LogicalOperator:1,MissingAwait:1,StringLiteral:1|',
        ),
        (
          2,
          false,
          true,
          'BlockStatement:1,FnValue:2,LogicalOperator:1,MissingAwait:1,StringLiteral:1|',
        ),
        (
          3,
          false,
          false,
          'ArrayDeclaration:1,ArrayElement:2,ArrowFunction:1,ConditionalExpression:2,FnValue:1,OptionalChaining:1|',
        ),
        (
          3,
          true,
          false,
          'ArrayDeclaration:1,ArrayElement:2,ArrowFunction:1,ConditionalExpression:2,FnValue:1,OptionalChaining:1|',
        ),
        (
          3,
          false,
          true,
          'ArrayDeclaration:1,ArrayElement:2,ArrowFunction:1,ConditionalExpression:2,FnValue:1,OptionalChaining:1|',
        ),
        (
          4,
          false,
          false,
          'ArrowFunction:2,FnValue:4,LogicalOperator:1,OptionalChaining:2,StringLiteral:1|',
        ),
        (
          4,
          true,
          false,
          'ArrowFunction:2,FnValue:4,LogicalOperator:1,OptionalChaining:2,StringLiteral:1|',
        ),
        (
          4,
          false,
          true,
          'ArrowFunction:2,FnValue:4,LogicalOperator:1,OptionalChaining:2,StringLiteral:1|',
        ),
        (
          5,
          false,
          false,
          'ArrowFunction:1,BooleanLiteral:2,Regex:2,RegexFlag:2,StringLiteral:1|',
        ),
        (
          5,
          true,
          false,
          'ArrowFunction:1,BooleanLiteral:2,Regex:2,RegexFlag:2,StringLiteral:1|',
        ),
        (
          5,
          false,
          true,
          'ArrowFunction:1,BooleanLiteral:2,Regex:2,RegexFlag:2,StringLiteral:1|',
        ),
        (
          6,
          false,
          false,
          'AssignmentOperator:2,BlockStatement:2,ConditionalExpression:1,EqualityOperator:2,FnValue:3|',
        ),
        (
          6,
          true,
          false,
          'AssignmentOperator:2,BlockStatement:2,ConditionalExpression:1,EqualityOperator:2,FnValue:3|',
        ),
        (
          6,
          false,
          true,
          'AssignmentOperator:2,BlockStatement:2,ConditionalExpression:1,EqualityOperator:2,FnValue:3|loop-advance:1',
        ),
        (
          7,
          false,
          false,
          'ArithmeticOperator:1,ArrowFunction:2,BooleanLiteral:2,ConditionalExpression:2,EqualityOperator:2,FnValue:2|',
        ),
        (
          7,
          true,
          false,
          'ArithmeticOperator:1,ArrowFunction:2,BooleanLiteral:2,ConditionalExpression:1,EqualityOperator:2,FnValue:2|',
        ),
        (
          7,
          false,
          true,
          'ArithmeticOperator:1,ArrowFunction:2,BooleanLiteral:2,ConditionalExpression:2,EqualityOperator:2,FnValue:2|',
        ),
      ];
      for (final (index, minimal, skip, expectedSummary) in expected) {
        expect(
          summary(_corpus[index], minimal: minimal, skip: skip),
          expectedSummary,
          reason: 'sample $index, minimal=$minimal, skipHangs=$skip',
        );
      }
    });
  });
}

final class CandidateLike {
  const CandidateLike(this.start, this.end, this.replacement);
  final int start;
  final int end;
  final String replacement;
}
