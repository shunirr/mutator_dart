import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/ast/scope_tracker.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

Scope _scope(String source, String id) => extractScopes(
  'test.dart',
  source,
).singleWhere((Scope scope) => scope.id == id);

void main() {
  group('ScopeTracker', () {
    test('names Dart declarations, constructors, accessors, and callbacks', () {
      const source = '''
void top(int value) {
  test('adds', () => value + 1);
  void adjacent() { test('ad' 'ds', () => 1); }
  [1, 2].map((item) => item + value);
  int inner() => value;
  final callback = () => inner();
}

class Box {
  Box();
  Box.named();
  int get value => 1;
  set value(int next) {}
  void run() {}
}

extension TextOps on String { int size() => length; }
mixin Shared { void mix() {} }
enum Mode { first; void select() {} }
final boot = () => 1;
''';
      final scopes = extractScopes('test.dart', source);
      final ids = scopes.map((Scope scope) => scope.id).toSet();
      expect(
        ids,
        containsAll(<String>[
          'top',
          'top>test("adds")',
          'top>adjacent>test("adds")',
          'top>map',
          'top>inner',
          'top>callback',
          'Box',
          'Box.named',
          'Box.get value',
          'Box.set value',
          'Box.run',
          'TextOps.size',
          'Shared.mix',
          'Mode.select',
          'boot',
        ]),
      );
      expect(scopes.any((Scope scope) => scope.id.startsWith('<top:')), isTrue);
      expect(
        scopes
            .where((Scope scope) => scope.id.startsWith('<top:'))
            .every(
              (Scope scope) =>
                  scope.initializationHash != null && scope.declares != null,
            ),
        isTrue,
      );
    });

    test('disambiguates same-named sibling callbacks using their content', () {
      final scopes = extractScopes('test.dart', '''
void run() {
  [1].map((x) => x + 1);
  [2].map((x) => x + 2);
}
''');
      final maps = scopes
          .where((Scope scope) => scope.id.startsWith('run>map'))
          .toList();
      expect(maps, hasLength(2));
      expect(maps.map((Scope scope) => scope.id).toSet(), hasLength(2));
      expect(maps.first.id, 'run>map');
      expect(
        maps.last.id,
        'run>map#${maps.last.hash.padRight(6, '0').substring(0, 6)}',
      );
    });

    test('uses anonymous sibling ordinals and rejects invalid source', () {
      final scopes = extractScopes('test.dart', '''
void run() {
  (() => 1)();
  (() => 2)();
}
''');
      expect(
        scopes.map((Scope scope) => scope.id),
        containsAll(<String>['run><anon1>', 'run><anon2>']),
      );
      expect(
        () => extractScopes('bad.dart', 'void run( {'),
        throwsFormatException,
      );
    });

    test(
      'normalizes Unicode whitespace, operators, comments, strings, and holes',
      () {
        const whitespace = <int>[
          0x20,
          0x09,
          0x0a,
          0x0b,
          0x0c,
          0x0d,
          0x85,
          0xa0,
          0x1680,
          0x2000,
          0x2001,
          0x2002,
          0x2003,
          0x2004,
          0x2005,
          0x2006,
          0x2007,
          0x2008,
          0x2009,
          0x200a,
          0x2028,
          0x2029,
          0x202f,
          0x205f,
          0x3000,
        ];
        for (final codeUnit in whitespace) {
          expect(
            _normalize(
              'a${String.fromCharCode(codeUnit)}b',
              Range(start: 0, end: 3),
            ),
            'a b',
            reason:
                'U+${codeUnit.toRadixString(16)} should be layout whitespace',
          );
        }
        expect(_normalize('a\u000eb', Range(start: 0, end: 3)), 'a\u000eb');
        expect(_normalize('a + b', Range(start: 0, end: 5)), 'a+b');
        expect(_normalize('a b', Range(start: 0, end: 3)), 'a b');
        expect(_normalize('+ +', Range(start: 0, end: 3)), '+ +');
        expect(_normalize('a \$b', Range(start: 0, end: 4)), 'a \$b');
        expect(_normalize('a _b', Range(start: 0, end: 4)), 'a _b');

        const source = '/*x*/"a  b"tail';
        expect(
          normalizeDartSource(
            source,
            Range(start: 0, end: source.length),
            const <Range>[Range(start: 0, end: 5)],
            const <Range>[Range(start: 5, end: 11)],
            const <Range>[Range(start: 11, end: 15)],
          ),
          '"a  b"ƒ',
        );
      },
    );

    test(
      'keeps ranges that only partially overlap a comment, literal, or hole',
      () {
        expect(
          normalizeDartSource(
            'a/*x*/b',
            const Range(start: 1, end: 5),
            const <Range>[Range(start: 1, end: 6)],
            const <Range>[],
          ),
          '/*x*',
        );
        expect(
          normalizeDartSource(
            'x"aa  bb"y',
            const Range(start: 1, end: 8),
            const <Range>[],
            const <Range>[Range(start: 1, end: 9)],
          ),
          '"aa bb',
        );
        expect(
          normalizeDartSource(
            'aINNERb',
            const Range(start: 1, end: 5),
            const <Range>[],
            const <Range>[],
            const <Range>[Range(start: 1, end: 6)],
          ),
          'INNE',
        );
        expect(
          normalizeDartSource(
            'x/*long*/y',
            const Range(start: 0, end: 10),
            const <Range>[Range(start: 3, end: 4), Range(start: 1, end: 9)],
            const <Range>[],
          ),
          'x y',
        );
        expect(
          normalizeDartSource(
            '/*x*/',
            const Range(start: 0, end: 5),
            const <Range>[Range(start: 0, end: 5)],
            const <Range>[],
          ),
          '',
        );
        expect(
          normalizeDartSource(
            '"x"',
            const Range(start: 1, end: 2),
            const <Range>[],
            const <Range>[Range(start: 0, end: 3)],
          ),
          'x',
        );
        expect(
          normalizeDartSource(
            '"x"',
            const Range(start: 0, end: 3),
            const <Range>[],
            const <Range>[Range(start: 0, end: 3)],
          ),
          '"x"',
        );
        expect(
          normalizeDartSource(
            '"a  b"',
            const Range(start: 0, end: 6),
            const <Range>[],
            const <Range>[Range(start: 0, end: 6)],
          ),
          '"a  b"',
        );
        expect(
          normalizeDartSource(
            '"a  b""c  d"',
            const Range(start: 0, end: 12),
            const <Range>[],
            const <Range>[Range(start: 0, end: 6), Range(start: 6, end: 12)],
          ),
          '"a  b""c  d"',
        );
        expect(
          normalizeDartSource(
            'aXb',
            const Range(start: 0, end: 3),
            const <Range>[],
            const <Range>[],
            const <Range>[Range(start: 1, end: 2)],
          ),
          'aƒb',
        );
        expect(
          normalizeDartSource(
            'ab',
            const Range(start: 0, end: 2),
            const <Range>[],
            const <Range>[],
            const <Range>[Range(start: 0, end: 1), Range(start: 1, end: 2)],
          ),
          'ƒƒ',
        );
        expect(
          normalizeDartSource(
            'x/*long*/y',
            const Range(start: 0, end: 10),
            const <Range>[Range(start: 1, end: 4), Range(start: 1, end: 9)],
            const <Range>[],
          ),
          'x ong*/y',
        );
        expect(
          normalizeDartSource(
            'X',
            const Range(start: 0, end: 1),
            const <Range>[],
            const <Range>[],
            const <Range>[Range(start: 0, end: 1)],
          ),
          'ƒ',
        );
      },
    );

    test('normalization preserves string contents and strips comments and layout', () {
      const sourceA = '''
String text() {
  return 'keep  internal spacing'; // trailing comment
}
''';
      const sourceB =
          "String /* one */ text ( ) {\n\n return 'keep  internal spacing' ; /* two */\n}\n";
      expect(
        _scope(sourceA, 'text').hash,
        equals(_scope(sourceB, 'text').hash),
      );
      expect(
        _scope(sourceA, 'text').hash,
        isNot(
          equals(
            _scope(sourceB.replaceFirst('internal', 'changed'), 'text').hash,
          ),
        ),
      );
      expect(
        _scope("String text() { return 'keep  spacing'; }", 'text').hash,
        isNot(
          equals(
            _scope("String text() { return 'keep spacing'; }", 'text').hash,
          ),
        ),
      );
    });

    group('kiri_check PBT', () {
      property('comment and layout insertion leaves scope identity and hash unchanged', () {
        final trivia = constantFrom(const <String>[
          ' ',
          '\t',
          '\n\n  ',
          '/* layout */ ',
          '// layout\n',
          '/* block\ncomment */',
        ]);
        forAll(list(trivia, maxLength: 12), (List<String> gaps) {
          final values = List<String>.generate(
            10,
            (int i) => gaps.isEmpty ? ' ' : gaps[i % gaps.length],
          );
          final source =
              '${values[0]}int${values[1]}add(int${values[2]}a,${values[3]}int${values[4]}b)${values[5]}{${values[6]}return${values[7]}a${values[8]}+${values[9]}b;}';
          final base = _scope('int add(int a, int b) { return a + b; }', 'add');
          final changed = _scope(source, 'add');
          expect(changed.id, equals(base.id));
          expect(changed.hash, equals(base.hash));
        }, maxExamples: 120);
      });

      property('top-level ids and hashes ignore source layout', () {
        forAll(
          list(
            constantFrom(const <String>[' ', '\n', '/* c */']),
            maxLength: 8,
          ),
          (List<String> gaps) {
            final gap = gaps.isEmpty ? ' ' : gaps.join();
            final base = _scope(
              'final result = make(seed);',
              _topId('final result = make(seed);'),
            );
            final changedSource = <String>[
              'final',
              gap,
              'result',
              gap,
              '=',
              gap,
              'make(seed);',
            ].join();
            final changed = _scope(changedSource, _topId(changedSource));
            expect(changed.id, equals(base.id));
            expect(changed.hash, equals(base.hash));
            expect(changed.initializationHash, equals(base.initializationHash));
          },
          maxExamples: 80,
        );
      });

      property('editing a nested closure leaves its parent hash unchanged', () {
        forAll(integer(min: -1000, max: 1000), (int value) {
          final source =
              'void outer() { final callback = () => innerValue + $value; print(callback()); }';
          final scopes = extractScopes('test.dart', source);
          final outer = scopes.singleWhere(
            (Scope scope) => scope.id == 'outer',
          );
          final callback = scopes.singleWhere(
            (Scope scope) => scope.id == 'outer>callback',
          );
          expect(
            outer.hash,
            equals(
              _scope(
                'void outer() { final callback = () => innerValue + 1; print(callback()); }',
                'outer',
              ).hash,
            ),
          );
          expect(outer.refs, containsAll(<String>['print', 'callback']));
          expect(callback.refs, equals(<String>['innerValue']));
          final changedCallback = _scope(
            'void outer() { final callback = () => innerValue + ${value + 1}; print(callback()); }',
            'outer>callback',
          );
          expect(callback.hash, isNot(equals(changedCallback.hash)));
        }, maxExamples: 80);
      });

      property(
        'nested load-time callback edits change initializationHash only',
        () {
          forAll(integer(min: -1000, max: 1000), (int value) {
            final baseSource = 'final boot = () => $value;';
            final base = _scope(baseSource, _topId(baseSource));
            final changedSource = 'final boot = () => ${value + 1};';
            final changed = _scope(changedSource, _topId(changedSource));
            expect(changed.id, equals(base.id));
            expect(changed.hash, equals(base.hash));
            expect(
              changed.initializationHash,
              isNot(equals(base.initializationHash)),
            );
          }, maxExamples: 80);
        },
      );
    });
  });
}

String _topId(String source) => extractScopes(
  'test.dart',
  source,
).singleWhere((Scope scope) => scope.id.startsWith('<top:')).id;

String _normalize(String source, Range range) =>
    normalizeDartSource(source, range, const <Range>[], const <Range>[]);
