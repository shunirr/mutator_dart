import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/disable.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

LineOf _lineOfFor(String source) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  return (int offset) => parsed.lineInfo.getLocation(offset).lineNumber;
}

DisableLookup _lookupFor(String source) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final comments = extractComments(parsed.unit);
  return disabledBy(
    comments,
    (int offset) => parsed.lineInfo.getLocation(offset).lineNumber,
  );
}

void main() {
  group('CommentLike', () {
    test('equality, hashCode, and toString', () {
      const a = CommentLike(value: '// a', start: 0, end: 4);
      const b = CommentLike(value: '// a', start: 0, end: 4);
      const diffVal = CommentLike(value: '// b', start: 0, end: 4);
      const diffStart = CommentLike(value: '// a', start: 1, end: 4);
      const diffEnd = CommentLike(value: '// a', start: 0, end: 5);
      expect(a, equals(a));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(diffVal)));
      expect(a, isNot(equals(diffStart)));
      expect(a, isNot(equals(diffEnd)));
      expect(a, isNot(equals('not-comment')));
      expect(a.toString(), contains('// a'));
    });
  });

  group('disable comments (upstream disable.test.ts 6 cases)', () {
    test('1: disable-next-line ignores every mutant starting on the next line', () {
      const src =
          'final x = 1 + 1;\n// mutator-disable-next-line\nfinal y = 2 + 2;\nfinal z = 3 + 3;';
      final lookup = _lookupFor(src);
      expect(lookup('ArithmeticOperator', src.indexOf('1 + 1')), isNull);
      expect(
        lookup('ArithmeticOperator', src.indexOf('2 + 2')),
        equals('disabled'),
      );
      expect(
        lookup('BooleanLiteral', src.indexOf('2 + 2')),
        equals('disabled'),
      );
      expect(lookup('ArithmeticOperator', src.indexOf('3 + 3')), isNull);
    });

    test('2: disable-line applies to the comment line', () {
      const src =
          'final x = 1 + 1;\nfinal y = 2 + 2; // mutator-disable-line\nfinal z = 3 + 3;';
      final lookup = _lookupFor(src);
      expect(lookup('ArithmeticOperator', src.indexOf('1 + 1')), isNull);
      expect(
        lookup('ArithmeticOperator', src.indexOf('2 + 2')),
        equals('disabled'),
      );
      expect(lookup('ArithmeticOperator', src.indexOf('3 + 3')), isNull);
    });

    test('3: mutator names and reason', () {
      const src =
          '// mutator-disable-next-line EqualityOperator: boundary is spec\nif (a < b) {}';
      final lookup = _lookupFor(src);
      final condOffset = src.indexOf('a < b');
      expect(
        lookup('EqualityOperator', condOffset),
        equals('disabled: boundary is spec'),
      );
      expect(lookup('ConditionalExpression', condOffset), isNull);
    });

    test('4: region disable / enable', () {
      const src =
          'final a = 1 + 1;\n/* mutator-disable ArithmeticOperator */\nfinal b = 2 + 2;\nfinal c = "s";\n// mutator-enable ArithmeticOperator\nfinal d = 3 + 3;';
      final lookup = _lookupFor(src);
      expect(lookup('ArithmeticOperator', src.indexOf('1 + 1')), isNull);
      expect(
        lookup('ArithmeticOperator', src.indexOf('2 + 2')),
        equals('disabled'),
      );
      expect(lookup('StringLiteral', src.indexOf('"s"')), isNull);
      expect(lookup('ArithmeticOperator', src.indexOf('3 + 3')), isNull);
    });

    test('5: stryker comments are honoured for migration', () {
      const src =
          '// Stryker disable next-line all\nfinal y = 2 + 2;\n// Stryker disable all\nfinal z = 3 + 3;\n// Stryker restore all\nfinal w = 4 + 4;';
      final lookup = _lookupFor(src);
      expect(
        lookup('ArithmeticOperator', src.indexOf('2 + 2')),
        equals('disabled'),
      );
      expect(
        lookup('ArithmeticOperator', src.indexOf('3 + 3')),
        equals('disabled'),
      );
      expect(lookup('ArithmeticOperator', src.indexOf('4 + 4')), isNull);
    });

    test('6: empty / non-directive comments return null without overhead', () {
      const src = '// just a normal comment\nfinal y = 2 + 2;';
      final lookup = _lookupFor(src);
      expect(lookup('ArithmeticOperator', src.indexOf('2 + 2')), isNull);
    });
  });

  group('disable directive parsing details', () {
    test('supports doc comments, block comments with *, comma-separated names, and reasons', () {
      const src = '''
/// mutator-disable-next-line ArithmeticOperator, BooleanLiteral: doc reason
final a = 1 + 1;
/*
 * mutator-disable StringLiteral: hide literal
 */
final s = 'hello';
// Stryker disable next-line ArithmeticOperator: legacy
final b = 2 + 2;
// Stryker restore StringLiteral
final t = 'world';
''';
      final lookup = _lookupFor(src);
      expect(
        lookup('ArithmeticOperator', src.indexOf('1 + 1')),
        equals('disabled: doc reason'),
      );
      expect(
        lookup('BooleanLiteral', src.indexOf('1 + 1')),
        equals('disabled: doc reason'),
      );
      expect(lookup('StringLiteral', src.indexOf('1 + 1')), isNull);
      expect(
        lookup('StringLiteral', src.indexOf("'hello'")),
        equals('disabled: hide literal'),
      );
      expect(
        lookup('ArithmeticOperator', src.indexOf('2 + 2')),
        equals('disabled: legacy'),
      );
      expect(lookup('StringLiteral', src.indexOf("'world'")), isNull);
    });

    test(
      'empty reason after colon normalizes to disabled without trailing colon',
      () {
        const src = '// mutator-disable-next-line:   \nfinal a = 1 + 1;';
        final lookup = _lookupFor(src);
        expect(
          lookup('ArithmeticOperator', src.indexOf('1 + 1')),
          equals('disabled'),
        );
      },
    );

    test('raw CommentLike values without // prefix work directly', () {
      const comments = <CommentLike>[
        CommentLike(value: 'mutator-disable all', start: 0, end: 19),
        CommentLike(value: 'mutator-enable all', start: 40, end: 58),
      ];
      int lineOf(int offset) => (offset ~/ 20) + 1;
      final lookup = disabledBy(comments, lineOf);
      expect(lookup('ArithmeticOperator', 25), equals('disabled'));
      expect(lookup('ArithmeticOperator', 65), isNull);
    });

    test('short /*/ or unclosed comment text does not throw', () {
      const comments = <CommentLike>[
        CommentLike(value: '/*/', start: 0, end: 3),
      ];
      final lookup = disabledBy(comments, (int _) => 1);
      expect(lookup('ArithmeticOperator', 5), isNull);
    });
  });

  group('// mutator-critical (upstream critical.test.ts 4 directive cases)', () {
    List<Range> rangesFor(String src) {
      final parsed = parseString(content: src, throwIfDiagnostics: false);
      final comments = extractComments(parsed.unit);
      final lineOf = _lineOfFor(src);
      return criticalDeclarationRanges(parsed.unit, comments, lineOf);
    }

    test(
      '1: marks function declared on the next line, nested functions included',
      () {
        const src = '''
int free(int a) => a + 1;
// mutator-critical
int charge(int a, int b) {
  int f() => a * b;
  return f();
}
int after(int a) => a - 1;
''';
        final ranges = rangesFor(src);
        expect(ranges, hasLength(1));
        final marked = src.substring(ranges.single.start, ranges.single.end);
        expect(marked, contains('int charge(int a, int b)'));
        expect(marked, contains('int f() => a * b;'));
        expect(marked, isNot(contains('free')));
        expect(marked, isNot(contains('after')));
      },
    );

    test('2: arrow functions in variable declaration, classes, methods, constructors, mixins, extensions, enums, extension types', () {
      const src = '''
// mutator-critical
final f = (int a) => a + 1;
// mutator-critical
class K {
  // mutator-critical
  K();
  // mutator-critical
  int m(int a) => a + 1;
}
// mutator-critical
mixin M {
  int x() => 1;
}
// mutator-critical
extension E on int {
  int inc() => this + 1;
}
// mutator-critical
enum Status {
  ok;
  bool get isOk => true;
}
// mutator-critical
extension type Id(int value) {
  int doubled() => value * 2;
}
''';
      final ranges = rangesFor(src);
      expect(ranges, hasLength(8));
      expect(
        src.substring(ranges[0].start, ranges[0].end),
        equals('(int a) => a + 1'),
      );
      expect(
        src.substring(ranges[1].start, ranges[1].end),
        startsWith('class K'),
      );
      expect(src.substring(ranges[2].start, ranges[2].end), equals('K();'));
      expect(
        src.substring(ranges[3].start, ranges[3].end),
        equals('int m(int a) => a + 1;'),
      );
      expect(
        src.substring(ranges[4].start, ranges[4].end),
        startsWith('mixin M'),
      );
      expect(
        src.substring(ranges[5].start, ranges[5].end),
        startsWith('extension E'),
      );
      expect(
        src.substring(ranges[6].start, ranges[6].end),
        startsWith('enum Status'),
      );
      expect(
        src.substring(ranges[7].start, ranges[7].end),
        startsWith('extension type Id'),
      );
    });

    test('3: a comment not followed by a function or class marks nothing', () {
      const src =
          '// mutator-critical\nfinal x = 1 + 1;\nint f(int a) => a - 1;';
      expect(rangesFor(src), isEmpty);
      expect(
        criticalLines(
          extractComments(parseString(content: src).unit),
          _lineOfFor(src),
        ),
        equals(<int>{2}),
      );
    });

    test('4: critical comment handles annotated declarations and trailing comments', () {
      const src = '''
@deprecated
// mutator-critical
int annotated() => 1;
// mutator-critical
''';
      final parsed = parseString(content: src, throwIfDiagnostics: false);
      final comments = extractComments(parsed.unit);
      final ranges = criticalDeclarationRanges(
        parsed.unit,
        comments,
        _lineOfFor(src),
      );
      expect(ranges, hasLength(1));
      expect(
        src.substring(ranges.single.start, ranges.single.end),
        equals('int annotated() => 1;'),
      );
    });
  });

  group('kiri_check PBT invariants for disabledBy', () {
    final opArb = constantFrom(<String>[
      'disable',
      'enable',
      'disable-line',
      'disable-next-line',
    ]);
    final targetMutatorArb = constantFrom(<String?>[
      null,
      'ArithmeticOperator',
      'BooleanLiteral',
    ]);
    final queryMutatorArb = constantFrom(<String>[
      'ArithmeticOperator',
      'BooleanLiteral',
      'StringLiteral',
    ]);

    property('region enable/disable toggling monotonicity & line-directive override precedence', () {
      forAll(
        combine2(
          list(
            combine3(opArb, targetMutatorArb, integer(min: 0, max: 12)),
            minLength: 1,
            maxLength: 8,
          ),
          queryMutatorArb,
        ),
        ((List<(String, String?, int)>, String) input) {
          final (specs, queryMutator) = input;
          // Build deterministic non-overlapping source lines, one directive or code probe per line.
          final lines = <String>[];
          for (var i = 0; i < specs.length; i++) {
            final (op, target, _) = specs[i];
            final suffix = target == null ? '' : ' $target';
            if (op == 'disable-line') {
              lines.add(
                'final v$i = $i + 1; // mutator-disable-line$suffix: line',
              );
            } else {
              lines.add('// mutator-$op$suffix: reg$i');
              lines.add('final v$i = $i + 1;');
            }
          }
          lines.add('final endProbe = 9 + 1;');
          final source = lines.join('\n');
          final parsed = parseString(
            content: source,
            throwIfDiagnostics: false,
          );
          int lineOf(int offset) =>
              parsed.lineInfo.getLocation(offset).lineNumber;
          final comments = extractComments(parsed.unit);
          final lookup = disabledBy(comments, lineOf);

          // Check line-directive override precedence and region monotonicity between directives.
          final lineDirectedLines = <int, String>{};
          final regionBoundaries =
              <(int offset, bool isDisable, String reason)>[];

          for (final c in comments) {
            final body = c.value.substring(2).trim();
            final mutPart = body.split(':').first;
            final matchesMutator =
                !mutPart.contains('Operator') && !mutPart.contains('Literal') ||
                mutPart.contains(queryMutator);
            if (!matchesMutator) {
              continue;
            }
            final reason = 'disabled: ${body.split(':').last.trim()}';
            if (body.startsWith('mutator-disable-next-line')) {
              lineDirectedLines.putIfAbsent(lineOf(c.end) + 1, () => reason);
            } else if (body.startsWith('mutator-disable-line')) {
              lineDirectedLines.putIfAbsent(lineOf(c.start), () => reason);
            } else if (body.startsWith('mutator-disable')) {
              regionBoundaries.add((c.end, true, reason));
            } else if (body.startsWith('mutator-enable')) {
              regionBoundaries.add((c.end, false, reason));
            }
          }

          // Test every character offset at each line start + probe expression.
          for (var offset = 0; offset < source.length; offset += 5) {
            final line = lineOf(offset);
            final actual = lookup(queryMutator, offset);
            if (lineDirectedLines.containsKey(line)) {
              expect(actual, equals(lineDirectedLines[line]));
            } else {
              String? expected;
              for (final (bOffset, isDisable, reason) in regionBoundaries) {
                if (bOffset <= offset) {
                  expected = isDisable ? reason : null;
                }
              }
              expect(actual, equals(expected));
            }
          }

          // Monotonicity: within any single line with no line directive and no directive
          // offset inside [offsetA, offsetB], disabledBy returns identical status at offsetA and offsetB.
          for (var i = 0; i < lines.length; i++) {
            final lineNum = i + 1;
            if (lineDirectedLines.containsKey(lineNum)) {
              continue;
            }
            final lineStart = parsed.lineInfo.getOffsetOfLine(i);
            final lineEnd = i + 1 < lines.length
                ? parsed.lineInfo.getOffsetOfLine(i + 1) - 1
                : source.length;
            final crossesBoundary = regionBoundaries.any(
              (b) => b.$1 > lineStart && b.$1 <= lineEnd,
            );
            if (!crossesBoundary && lineStart < lineEnd) {
              expect(
                lookup(queryMutator, lineStart),
                equals(lookup(queryMutator, lineEnd)),
              );
            }
          }
        },
        maxExamples: 150,
      );
    });
  });
}
