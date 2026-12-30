import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/relational.dart';
import 'package:test/test.dart';

BinaryExpression _firstComparison(String exprSource) {
  final parsed = parseString(
    content:
        'bool _probe(dynamic a, dynamic b, String s, List<int> xs) => $exprSource;',
    throwIfDiagnostics: false,
  );
  BinaryExpression? found;
  parsed.unit.accept(
    _FirstBinaryVisitor((BinaryExpression node) {
      found ??= node;
    }),
  );
  return found!;
}

Expression _parseExpr(String exprSource) {
  final parsed = parseString(
    content:
        'dynamic _probe(dynamic a, dynamic b, String s, List<int> xs) => $exprSource;',
    throwIfDiagnostics: false,
  );
  final fn = parsed.unit.declarations.first as FunctionDeclaration;
  final body = fn.functionExpression.body as ExpressionFunctionBody;
  return body.expression;
}

final class _FirstBinaryVisitor extends RecursiveAstVisitor<void> {
  _FirstBinaryVisitor(this.onNode);
  final void Function(BinaryExpression) onNode;

  @override
  void visitBinaryExpression(BinaryExpression node) {
    onNode(node);
    super.visitBinaryExpression(node);
  }
}

List<String> _minimalReplacements(String exprSource, {required bool minimal}) {
  final node = _firstComparison(exprSource);
  final op = node.operator.lexeme;
  final orig = node.toSource();
  final left = node.leftOperand.toSource();
  final right = node.rightOperand.toSource();
  final results = <String>[];

  if (!minimal) {
    final ops = switch (op) {
      '<' => <String>['<=', '>='],
      '<=' => <String>['<', '>'],
      '>' => <String>['>=', '<='],
      '>=' => <String>['>', '<'],
      '==' => <String>['!='],
      '!=' => <String>['=='],
      _ => <String>[],
    };
    for (final repl in ops) {
      results.add('$orig -> $left $repl $right');
    }
    results.add('$orig -> false');
    results.add('$orig -> true');
    results.sort();
    return results;
  }

  if (isRelational(op)) {
    final entry = MINIMAL[op]!;
    for (final repl in entry.operators) {
      if (!equivalentUnderBound(node, repl)) {
        results.add('$orig -> $left $repl $right');
      }
    }
    if (!equivalentUnderBound(node, entry.constant)) {
      results.add('$orig -> ${entry.constant}');
    }
  } else {
    final repl = op == '==' ? '!=' : '==';
    if (!equivalentUnderBound(node, repl)) {
      results.add('$orig -> $left $repl $right');
    }
    results.add('$orig -> false');
    results.add('$orig -> true');
  }
  results.sort();
  return results;
}

List<String> _skippedMinimal(String exprSource) {
  final node = _firstComparison(exprSource);
  final op = node.operator.lexeme;
  final orig = node.toSource();
  final left = node.leftOperand.toSource();
  final right = node.rightOperand.toSource();
  final skipped = <String>[];
  if (isRelational(op)) {
    final entry = MINIMAL[op]!;
    for (final repl in entry.operators) {
      if (equivalentUnderBound(node, repl)) {
        skipped.add('$orig -> $left $repl $right (lower-bound, equivalent)');
      }
    }
    if (equivalentUnderBound(node, entry.constant)) {
      skipped.add('$orig -> ${entry.constant} (lower-bound, equivalent)');
    }
  }
  skipped.sort();
  return skipped;
}

bool _evalOp(String op, int x, num c) => switch (op) {
  '<' => x < c,
  '<=' => x <= c,
  '>' => x > c,
  '>=' => x >= c,
  '==' => x == c,
  '!=' => x != c,
  'true' => true,
  'false' => false,
  _ => throw ArgumentError(op),
};

void main() {
  group('MINIMAL relational table & value semantics', () {
    test('MINIMAL contains exact Kaminski-Ammann-Offutt minimal sets', () {
      expect(MINIMAL.keys.toSet(), equals(<String>{'<', '<=', '>', '>='}));
      expect(MINIMAL['<']!.operators, equals(<String>['<=', '!=']));
      expect(MINIMAL['<']!.constant, equals('false'));
      expect(MINIMAL['<=']!.operators, equals(<String>['<', '==']));
      expect(MINIMAL['<=']!.constant, equals('true'));
      expect(MINIMAL['>']!.operators, equals(<String>['>=', '!=']));
      expect(MINIMAL['>']!.constant, equals('false'));
      expect(MINIMAL['>=']!.operators, equals(<String>['>', '==']));
      expect(MINIMAL['>=']!.constant, equals('true'));
      expect(identical(MINIMAL, minimalRelational), isTrue);
    });

    test('MinimalRelational equality, hashCode, and toString', () {
      const a = MinimalRelational(
        operators: <String>['<', '=='],
        constant: 'true',
      );
      const b = MinimalRelational(
        operators: <String>['<', '=='],
        constant: 'true',
      );
      const diffConst = MinimalRelational(
        operators: <String>['<', '=='],
        constant: 'false',
      );
      const diffOps = MinimalRelational(
        operators: <String>['>', '=='],
        constant: 'true',
      );
      const diffLen = MinimalRelational(
        operators: <String>['<'],
        constant: 'true',
      );
      expect(a, equals(a));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(diffConst)));
      expect(a, isNot(equals(diffOps)));
      expect(a, isNot(equals(diffLen)));
      expect(a, isNot(equals('other')));
      expect(a.toString(), contains('true'));
    });

    test('isRelational identifies <, <=, >, >= only', () {
      expect(isRelational('<'), isTrue);
      expect(isRelational('<='), isTrue);
      expect(isRelational('>'), isTrue);
      expect(isRelational('>='), isTrue);
      expect(isRelational('=='), isFalse);
      expect(isRelational('!='), isFalse);
      expect(isRelational('+'), isFalse);
    });
  });

  group('upstream relational.test.ts (10 cases)', () {
    test('1: default has both neighbours and both constants', () {
      expect(
        _minimalReplacements('a < b', minimal: false),
        equals(<String>[
          'a < b -> a <= b',
          'a < b -> a >= b',
          'a < b -> false',
          'a < b -> true',
        ]),
      );
    });

    test('2: minimal a < b', () {
      expect(
        _minimalReplacements('a < b', minimal: true),
        equals(<String>[
          'a < b -> a != b',
          'a < b -> a <= b',
          'a < b -> false',
        ]),
      );
    });

    test('3: minimal a <= b', () {
      expect(
        _minimalReplacements('a <= b', minimal: true),
        equals(<String>[
          'a <= b -> a < b',
          'a <= b -> a == b',
          'a <= b -> true',
        ]),
      );
    });

    test('4: minimal a > b', () {
      expect(
        _minimalReplacements('a > b', minimal: true),
        equals(<String>[
          'a > b -> a != b',
          'a > b -> a >= b',
          'a > b -> false',
        ]),
      );
    });

    test('5: minimal a >= b', () {
      expect(
        _minimalReplacements('a >= b', minimal: true),
        equals(<String>[
          'a >= b -> a == b',
          'a >= b -> a > b',
          'a >= b -> true',
        ]),
      );
    });

    test('6: minimal leaves equality operators as they are', () {
      expect(
        _minimalReplacements('a == b', minimal: true),
        equals(_minimalReplacements('a == b', minimal: false)),
      );
    });

    test('7: minimal constant equal to comparison under lower bound is skipped as equivalent', () {
      expect(
        _minimalReplacements('s.length >= 0', minimal: true),
        equals(<String>[
          's.length >= 0 -> s.length == 0',
          's.length >= 0 -> s.length > 0',
        ]),
      );
      expect(
        _skippedMinimal('s.length >= 0'),
        equals(<String>['s.length >= 0 -> true (lower-bound, equivalent)']),
      );
    });

    test('8: indexOf(x) > -1 -> != -1 is equivalent; others are not', () {
      expect(
        _skippedMinimal('xs.indexOf(x) > -1'),
        equals(<String>[
          'xs.indexOf(x) > -1 -> xs.indexOf(x) != -1 (lower-bound, equivalent)',
        ]),
      );
      expect(
        _minimalReplacements('xs.indexOf(x) > -1', minimal: true),
        equals(<String>[
          'xs.indexOf(x) > -1 -> false',
          'xs.indexOf(x) > -1 -> xs.indexOf(x) >= -1',
        ]),
      );
    });

    test('9: bound applies with literal on the left too', () {
      expect(
        _skippedMinimal('0 <= s.length'),
        equals(<String>['0 <= s.length -> true (lower-bound, equivalent)']),
      );
    });

    test(
      '10: only a proven nonempty String separator implies a positive length',
      () {
        expect(_skippedMinimal('"".split("").length > 1'), isEmpty);
        expect(_skippedMinimal('s.split(",").length > 1'), isEmpty);
        expect(
          _skippedMinimal('"s".split("@").length > 1'),
          equals(<String>[
            '"s".split("@").length > 1 -> "s".split("@").length != 1 (lower-bound, equivalent)',
          ]),
        );
      },
    );
  });

  group('Dart lowerBound & equivalentUnderBound edge cases', () {
    test(
      'lowerBound recognizes length, size, split.length, and index methods',
      () {
        expect(lowerBound(_parseExpr('s.length')), equals(0));
        expect(lowerBound(_parseExpr('s.split(",").length')), isNull);
        expect(lowerBound(_parseExpr('"".split("").length')), 0);
        expect(lowerBound(_parseExpr('"".split(pattern).length')), 0);
        expect(lowerBound(_parseExpr('s.size')), equals(0));
        expect(lowerBound(_parseExpr('s.trim().length')), equals(0));
        expect(lowerBound(_parseExpr('s.trim().size')), equals(0));
        expect(lowerBound(_parseExpr('"s".split(",").length')), equals(1));
        expect(lowerBound(_parseExpr('("s".split(",")).length')), equals(1));
        expect(lowerBound(_parseExpr('xs.indexOf(1)')), equals(-1));
        expect(lowerBound(_parseExpr('xs.lastIndexOf(1)')), equals(-1));
        expect(
          lowerBound(_parseExpr('xs.indexWhere((e) => e > 0)')),
          equals(-1),
        );
        expect(
          lowerBound(_parseExpr('xs.lastIndexWhere((e) => e > 0)')),
          equals(-1),
        );
        expect(lowerBound(_parseExpr('s.foo')), isNull);
        expect(lowerBound(_parseExpr('s.trim().foo')), isNull);
        expect(lowerBound(_parseExpr('xs.first()')), isNull);
      },
    );

    test('unwraps parentheses, !, and as expressions while rejecting null-aware chains', () {
      expect(lowerBound(_parseExpr('(s.length)!')), equals(0));
      expect(lowerBound(_parseExpr('s.length as int')), equals(0));
      expect(lowerBound(_parseExpr('s?.length')), isNull);
      expect(lowerBound(_parseExpr('s?.split(",").length')), isNull);
      expect(lowerBound(_parseExpr('s?.trim().length')), isNull);
      expect(lowerBound(_parseExpr('xs?.indexOf(1)')), isNull);
      expect(lowerBound(_parseExpr('xs?[0].length')), isNull);
    });

    test('handles unary - literals, double literals, and invalid inputs', () {
      expect(
        equivalentUnderBound(_firstComparison('xs.indexOf(1) >= -1'), 'true'),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length >= -0'), 'true'),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length >= -0.5'), 'true'),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length < 0.5'), '=='),
        isFalse,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length <= 0.5'), '=='),
        isFalse,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length < -0.5'), 'false'),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('s.length + 1'), 'true'),
        isFalse,
      );
      expect(equivalentUnderBound(_parseExpr('s.length'), 'true'), isFalse);
      expect(
        equivalentUnderBound(_firstComparison('s.length < a'), 'false'),
        isFalse,
      );
      expect(equivalentUnderBound(_firstComparison('a < b'), 'false'), isFalse);
    });

    test('isEquivalentUnderBound rejects invalid operators, NaN, infinity, and huge numbers', () {
      expect(isEquivalentUnderBound(0, '+', 1, '-'), isFalse);
      expect(isEquivalentUnderBound(0, '<', 1, 'bad'), isFalse);
      expect(isEquivalentUnderBound(0, '<', double.nan, 'false'), isFalse);
      expect(isEquivalentUnderBound(0, '<', double.infinity, 'true'), isFalse);
      expect(isEquivalentUnderBound(0, '<', 1e20, 'true'), isFalse);
      expect(
        () => isEquivalentUnderBound(0, '<', 1, 'invalid'),
        returnsNormally,
      );
    });

    test('mirrored operators work when literal is on the left', () {
      expect(
        equivalentUnderBound(_firstComparison('-1 <= xs.indexOf(1)'), 'true'),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('0 < s.length'), '!='),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('0 == s.length'), '>='),
        isTrue,
      );
      expect(
        equivalentUnderBound(_firstComparison('0 >= s.length'), '=='),
        isTrue,
      );
      expect(
        equivalentUnderBound(
          _firstComparison('1 < "s".split(",").length'),
          '!=',
        ),
        isTrue,
      );
    });
  });

  group('kiri_check PBT exhaustive relational equivalence proof', () {
    final loArb = integer(min: -10, max: 10);
    final opArb = constantFrom(<String>['<', '<=', '>', '>=', '==', '!=']);
    final toArb = constantFrom(<String>[
      '<',
      '<=',
      '>',
      '>=',
      '==',
      '!=',
      'true',
      'false',
    ]);
    final cArb = constantFrom(<num>[
      -12,
      -2,
      -1.5,
      -1,
      -0.5,
      0,
      0.5,
      1,
      1.5,
      2,
      5,
      10,
      11.5,
    ]);

    property('whenever isEquivalentUnderBound(lo, op, c, to) is true, op(x, c) == to(x, c) over [lo, lo + 200] U [c - 5, c + 5]', () {
      forAll(combine4(loArb, opArb, cArb, toArb), (
        (int, String, num, String) v,
      ) {
        final (lo, op, c, to) = v;
        if (!isEquivalentUnderBound(lo, op, c, to)) {
          return;
        }
        final candidates = <int>{
          for (var x = lo; x <= lo + 200; x++) x,
          for (var x = c.floor() - 5; x <= c.ceil() + 5; x++)
            if (x >= lo) x,
        };
        for (final x in candidates) {
          expect(
            _evalOp(op, x, c),
            equals(_evalOp(to, x, c)),
            reason: 'Disagreed at x=$x for lo=$lo op=$op c=$c to=$to',
          );
        }
      }, maxExamples: 500);
    });
  });
}
