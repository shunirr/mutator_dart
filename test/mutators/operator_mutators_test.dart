import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

List<String> changes(String source, String name, {bool minimal = false}) {
  final unit = parseString(content: source).unit;
  return collectCandidates(
    unit,
    source,
    minimalRelational: minimal,
    includeOptIn: true,
  ).where((candidate) => candidate.mutator == name).map((candidate) {
    final range = candidate.range;
    return source.replaceRange(range.start, range.end, candidate.replacement);
  }).toList();
}

void main() {
  group('ArithmeticOperator', () {
    test('swaps arithmetic operators, including integer division', () {
      expect(changes('var n = a + b;', 'ArithmeticOperator'), <String>[
        'var n = a - b;',
      ]);
      expect(changes('var n = a ~/ b;', 'ArithmeticOperator'), <String>[
        'var n = a / b;',
      ]);
      expect(changes('var n = a * b;', 'ArithmeticOperator'), <String>[
        'var n = a / b;',
      ]);
    });

    test('does not mutate string concatenations', () {
      expect(changes("var s = 'a' + value;", 'ArithmeticOperator'), isEmpty);
      expect(changes('var s = a + "b";', 'ArithmeticOperator'), isEmpty);
      expect(changes("var s = a + (b + 'c');", 'ArithmeticOperator'), isEmpty);
    });
  });

  group('EqualityOperator', () {
    test('uses the standard Dart relational replacement table', () {
      expect(changes('var b = a < c;', 'EqualityOperator'), <String>[
        'var b = a <= c;',
        'var b = a >= c;',
      ]);
      expect(changes('var b = a == c;', 'EqualityOperator'), <String>[
        'var b = a != c;',
      ]);
      const table = <String, List<String>>{
        '<=': <String>['<', '>'],
        '>': <String>['>=', '<='],
        '>=': <String>['>', '<'],
        '!=': <String>['=='],
      };
      for (final entry in table.entries) {
        expect(
          changes('var b = a ${entry.key} c;', 'EqualityOperator'),
          <String>[
            for (final operator in entry.value) 'var b = a $operator c;',
          ],
          reason: entry.key,
        );
      }
    });

    test('minimal relational mode reduces the set and marks lower bounds', () {
      final source = 'var b = values.length > -1;';
      final candidates = collectCandidates(
        parseString(content: source).unit,
        source,
        minimalRelational: true,
      ).where((candidate) => candidate.mutator == 'EqualityOperator');
      expect(candidates.map((candidate) => candidate.replacement), <String>[
        '>=',
        '!=',
      ]);
      expect(candidates.first.skip?.rule, 'lower-bound');
      expect(candidates.last.skip?.rule, 'lower-bound');
    });
  });

  group('LogicalOperator', () {
    test('swaps boolean operators and wraps null-coalescing operands', () {
      expect(changes('var b = a && c;', 'LogicalOperator'), <String>[
        'var b = a || c;',
      ]);
      expect(
        changes('var b = (a ?? c) || d;', 'LogicalOperator'),
        contains('var b = ((a && c)) || d;'),
      );
    });
  });

  group('UnaryOperator and UpdateOperator', () {
    test('removes unary minus and complement', () {
      expect(changes('var n = -value;', 'UnaryOperator'), <String>[
        'var n = value;',
      ]);
      expect(changes('var n = ~value;', 'UnaryOperator'), <String>[
        'var n = value;',
      ]);
    });

    test('swaps prefix and postfix updates', () {
      expect(
        changes('void f() { var i = 0; i++; }', 'UpdateOperator'),
        <String>['void f() { var i = 0; i--; }'],
      );
      expect(
        changes('void f() { var i = 0; ++i; }', 'UpdateOperator'),
        <String>['void f() { var i = 0; --i; }'],
      );
      expect(
        changes('void f() { var i = 0; --i; }', 'UpdateOperator'),
        <String>['void f() { var i = 0; ++i; }'],
      );
      expect(
        changes('void f() { var i = 0; i--; }', 'UpdateOperator'),
        <String>['void f() { var i = 0; i++; }'],
      );
      expect(changes('var x = value!;', 'UpdateOperator'), isEmpty);
    });
  });

  group('AssignmentOperator', () {
    test('covers arithmetic, bitwise, shift and null assignment', () {
      expect(changes('void f() { x += n; }', 'AssignmentOperator'), <String>[
        'void f() { x -= n; }',
      ]);
      expect(changes('void f() { x ~/= n; }', 'AssignmentOperator'), <String>[
        'void f() { x /= n; }',
      ]);
      expect(changes('void f() { x >>>= n; }', 'AssignmentOperator'), <String>[
        'void f() { x <<= n; }',
      ]);
      expect(changes('void f() { x ??= n; }', 'AssignmentOperator'), <String>[
        'void f() { x = n; }',
      ]);
      const table = <String, String>{
        '-=': '+=',
        '*=': '/=',
        '/=': '*=',
        '%=': '*=',
        '<<=': '>>=',
        '>>=': '<<=',
        '&=': '|=',
        '|=': '&=',
        '^=': '&=',
      };
      for (final entry in table.entries) {
        expect(
          changes('void f() { x ${entry.key} n; }', 'AssignmentOperator'),
          <String>['void f() { x ${entry.value} n; }'],
          reason: entry.key,
        );
      }
    });

    test('skips non-logical assignment with a string RHS', () {
      expect(
        changes("void f() { value += 'text'; }", 'AssignmentOperator'),
        isEmpty,
      );
    });

    test('marks loop update changes as likely hangs when requested', () {
      const source = 'void f() { for (var i = 0; i < 10; i++) {} }';
      final candidates = collectCandidates(
        parseString(content: source).unit,
        source,
        skipHangs: true,
      ).where((candidate) => candidate.mutator == 'UpdateOperator');
      expect(candidates.single.skip?.rule, 'loop-advance');
      expect(candidates.single.skip?.heuristic, isTrue);
      expect(
        collectCandidates(parseString(content: source).unit, source)
            .singleWhere((candidate) => candidate.mutator == 'UpdateOperator')
            .skip,
        isNull,
      );
      const outside = 'void f() { var i = 0; i++; }';
      final outsideCandidate = collectCandidates(
        parseString(content: outside).unit,
        outside,
        skipHangs: true,
      ).singleWhere((candidate) => candidate.mutator == 'UpdateOperator');
      expect(outsideCandidate.skip, isNull);
      const assignmentSource = 'void f() { for (var i = 0; i < 3; i += 1) {} }';
      final assignment = collectCandidates(
        parseString(content: assignmentSource).unit,
        assignmentSource,
        skipHangs: true,
      ).singleWhere((candidate) => candidate.mutator == 'AssignmentOperator');
      expect(assignment.skip?.rule, 'loop-advance');
      expect(assignment.skip?.heuristic, isTrue);
    });
  });
}
