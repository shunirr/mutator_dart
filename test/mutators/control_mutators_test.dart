import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

List<String> replacements(String source, String name) =>
    collectCandidates(
      parseString(content: source).unit,
      source,
      includeOptIn: true,
    ).where((candidate) => candidate.mutator == name).map((candidate) {
      final range = candidate.range;
      return source.replaceRange(range.start, range.end, candidate.replacement);
    }).toList();

void main() {
  group('ConditionalExpression', () {
    test('mutates if, ternary, and loop tests', () {
      expect(
        replacements('void f() { if (ready) run(); }', 'ConditionalExpression'),
        <String>[
          'void f() { if (true) run(); }',
          'void f() { if (false) run(); }',
        ],
      );
      expect(
        replacements('var x = ready ? 1 : 2;', 'ConditionalExpression'),
        <String>['var x = true ? 1 : 2;', 'var x = false ? 1 : 2;'],
      );
      expect(
        replacements(
          'void f() { while (ready) run(); }',
          'ConditionalExpression',
        ),
        <String>['void f() { while (false) run(); }'],
      );
      expect(
        replacements(
          'void f() { do { run(); } while (ready); }',
          'ConditionalExpression',
        ),
        <String>['void f() { do { run(); } while (false); }'],
      );
    });

    test('covers collection if and empty classic for tests', () {
      expect(
        replacements(
          'void f() { var xs = [if (ready) 1 else 2]; }',
          'ConditionalExpression',
        ),
        <String>[
          'void f() { var xs = [if (true) 1 else 2]; }',
          'void f() { var xs = [if (false) 1 else 2]; }',
        ],
      );
      expect(
        replacements('void f() { for (;;) break; }', 'ConditionalExpression'),
        <String>['void f() { for (; false;) break; }'],
      );
    });

    test(
      'does not duplicate tests or emit equivalent short-circuit constants',
      () {
        expect(
          replacements(
            'void f() { if (a && b) run(); }',
            'ConditionalExpression',
          ),
          containsAll(<String>[
            'void f() { if (true) run(); }',
            'void f() { if (false) run(); }',
          ]),
        );
        expect(
          replacements('var x = outer && (a < b);', 'ConditionalExpression'),
          contains('var x = outer && (true);'),
        );
        expect(
          replacements('var x = outer || (a < b);', 'ConditionalExpression'),
          contains('var x = outer || (false);'),
        );
        expect(
          replacements('var x = test ? a : b;', 'ConditionalExpression'),
          <String>['var x = true ? a : b;', 'var x = false ? a : b;'],
        );
        expect(
          replacements(
            'void f() { var x = a || (b == c); }',
            'ConditionalExpression',
          ),
          isNot(contains('void f() { var x = a || true; }')),
        );
      },
    );

    test(
      'unwraps parenthesized and cast conditions without duplicating them',
      () {
        const source = '''
void f() {
  if ((a && b)) run();
  while ((a && b)) run();
  do { run(); } while ((a && b));
  var value = (a && b) ? 1 : 2;
}
''';
        final candidates = collectCandidates(
          parseString(content: source).unit,
          source,
        ).where((candidate) => candidate.mutator == 'ConditionalExpression');
        var nextOffset = -1;
        for (var i = 0; i < 4; i++) {
          final offset = source.indexOf('a && b', nextOffset + 1);
          expect(offset, isNonNegative);
          expect(
            candidates.where((candidate) => candidate.range.start == offset),
            isEmpty,
          );
          nextOffset = offset;
        }
        const cast = 'var value = ((a < b) as bool);';
        expect(
          replacements(cast, 'ConditionalExpression'),
          contains('var value = ((true) as bool);'),
        );
      },
    );

    test('minimal relational mode guards short circuit equivalents', () {
      const source = 'var x = (a < b) && flag; var y = (a <= b) || flag;';
      final candidates = collectCandidates(
        parseString(content: source).unit,
        source,
        minimalRelational: true,
      ).where((candidate) => candidate.mutator == 'ConditionalExpression');
      expect(
        candidates.where(
          (candidate) => candidate.range.start == source.indexOf('a < b'),
        ),
        isEmpty,
      );
      expect(
        candidates.where(
          (candidate) => candidate.range.start == source.indexOf('a <= b'),
        ),
        isEmpty,
      );
      const branch =
          'void f(List<int> values) { if (values.length < 0) run(); }';
      final branchCandidate =
          collectCandidates(
            parseString(content: branch).unit,
            branch,
            minimalRelational: true,
          ).singleWhere(
            (candidate) => candidate.mutator == 'ConditionalExpression',
          );
      expect(branchCandidate.skip?.rule, 'lower-bound');
      expect(branchCandidate.skip?.heuristic, isTrue);
    });
  });

  group('BooleanLiteral', () {
    test('flips booleans and removes negation', () {
      expect(replacements('var x = true;', 'BooleanLiteral'), <String>[
        'var x = false;',
      ]);
      expect(replacements('var x = !ready;', 'BooleanLiteral'), <String>[
        'var x = ready;',
      ]);
    });
  });

  group('BlockStatement and ArrowFunction', () {
    test('empties non-empty blocks and expression function bodies', () {
      expect(replacements('void f() { print(1); }', 'BlockStatement'), <String>[
        'void f() {}',
      ]);
      expect(
        replacements('var f = (int x) => x + 1;', 'ArrowFunction'),
        <String>['var f = (int x) => null;'],
      );
      expect(replacements('var f = () => null;', 'ArrowFunction'), isEmpty);
      const source = 'var f = (int x) => x + 1;';
      final candidate = collectCandidates(
        parseString(content: source).unit,
        source,
      ).singleWhere((item) => item.mutator == 'ArrowFunction');
      expect(candidate.anchor.parent, isNotNull);
      expect(candidate.anchor.depth, candidate.anchor.parent!.depth + 1);
    });

    test('marks a loop body as likely hanging when it advances the loop', () {
      const source = 'void f() { var i = 0; while (i < 3) { i++; } }';
      final candidate =
          collectCandidates(
            parseString(content: source).unit,
            source,
            skipHangs: true,
          ).firstWhere(
            (item) =>
                item.mutator == 'BlockStatement' &&
                item.anchor.node.offset == source.indexOf('{ i++; }'),
          );
      expect(candidate.skip?.rule, 'loop-body');
      expect(candidate.skip?.heuristic, isTrue);
    });

    test('keeps ordinary and advancing block skip behavior distinct', () {
      const source = '''
void f() {
  if (ready) { run(); }
  do { run(); } while (ready);
  for (;;) { run(); }
}
''';
      final candidates = collectCandidates(
        parseString(content: source).unit,
        source,
        skipHangs: true,
      ).where((candidate) => candidate.mutator == 'BlockStatement');
      expect(
        candidates.where((candidate) => candidate.skip == null),
        hasLength(2),
      );
      expect(
        candidates
            .where((candidate) => candidate.skip?.rule == 'loop-body')
            .map((candidate) => candidate.skip?.heuristic),
        <bool?>[true, true],
      );
    });
  });

  group('CallExpression', () {
    test('replaces direct invocation statements with empty statements', () {
      expect(replacements('void f() { update(); }', 'CallExpression'), <String>[
        'void f() { ; }',
      ]);
    });

    test('skips non-call statements and super calls', () {
      expect(replacements('void f() { value++; }', 'CallExpression'), isEmpty);
      expect(
        replacements(
          'class A { A(); } class B extends A { B() : super(); }',
          'CallExpression',
        ),
        isEmpty,
      );
      const source = '''
class A { void run() {} }
class B extends A { @override void run() { super.run(); } }
class C { C(); }
void f(void Function() callback) { callback(); C(); }
''';
      final callback = source.replaceFirst('callback();', ';');
      final callOffset = source.lastIndexOf('C();');
      final constructor = source.replaceRange(callOffset, callOffset + 4, ';');
      expect(replacements(source, 'CallExpression'), <String>[
        callback,
        constructor,
      ]);
    });
  });
}
