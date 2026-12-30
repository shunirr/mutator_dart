import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/ast/callgraph.dart';
import 'package:mutator_dart/src/ast/facts.dart';
import 'package:mutator_dart/src/ast/scope_tracker.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

CallGraphSource _source(String file, String source) {
  final unit = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  ).unit;
  final scopes = ScopeTracker(source, unit, file: file).scopes;
  return CallGraphSource(
    file: file,
    scopes: scopes,
    calls: extractCallSites(unit, scopes),
    imports: importBindings(unit),
  );
}

void main() {
  group('buildCallGraph', () {
    final sources = <CallGraphSource>[
      _source('/p/a.dart', '''
import 'b.dart' as b;
void top() { mid(); b.helper(); }
void mid() { b.helper(); }
void lonely() {}
class Box { void first() { this.second(); second(); } void second() {} }
'''),
      _source('/p/b.dart', 'void helper() {} void unused() {}'),
    ];
    final graph = buildCallGraph(
      sources,
      (String from, String specifier) =>
          specifier == 'b.dart' ? '/p/b.dart' : null,
    );

    test('resolves same-file, imported, and this-qualified calls', () {
      expect(
        graph['/p/a.dart#top'],
        equals(<String>{'/p/a.dart#mid', '/p/b.dart#helper'}),
      );
      expect(graph['/p/a.dart#mid'], equals(<String>{'/p/b.dart#helper'}));
      expect(
        graph['/p/a.dart#Box.first'],
        equals(<String>{'/p/a.dart#Box.second'}),
      );
    });

    test(
      'relates transitive reachability in either direction and top-level code',
      () {
        final related = relatedScopes(graph);
        expect(related('/p/a.dart#top', '/p/b.dart#helper'), isTrue);
        expect(related('/p/b.dart#helper', '/p/a.dart#top'), isTrue);
        expect(related('/p/a.dart#lonely', '/p/b.dart#helper'), isFalse);
        expect(related('/p/a.dart#Box.first', '/p/a.dart#Box.second'), isTrue);
        expect(related('/p/a.dart#<top:abc>', '/p/a.dart#lonely'), isTrue);
        expect(related('/p/a.dart#lonely', '/p/a.dart#<top:abc>'), isTrue);
        expect(related('/p/a.dart#<top:abc>', '/p/b.dart#helper'), isFalse);
        expect(related('/p/a.dart#lonely', '/p/a.dart#lonely'), isTrue);
      },
    );

    test('applies all import combinators before resolving a call', () {
      for (final prefix in ['', ' as p']) {
        final call = prefix.isEmpty ? 'f' : 'p.f';
        for (final combinators in [
          'hide f',
          'show f, g hide f',
          'show f, g show g',
        ]) {
          final graph = buildCallGraph([
            _source(
              'main.dart',
              "import 'a.dart'$prefix $combinators; import 'b.dart'$prefix; void run() => $call();",
            ),
            _source('a.dart', 'void f() {}'),
            _source('b.dart', 'void f() {}'),
          ], (_, path) => path);
          expect(graph['main.dart#run'], {'b.dart#f'});
        }
      }
    });

    test('resolves unprefixed imported declarations by exported name', () {
      final graph = buildCallGraph(
        <CallGraphSource>[
          _source('/p/a.dart', "import 'b.dart'; void run() { helper(); }"),
          _source('/p/b.dart', 'void helper() {}'),
        ],
        (String from, String specifier) =>
            specifier == 'b.dart' ? '/p/b.dart' : null,
      );
      expect(graph['/p/a.dart#run'], equals(<String>{'/p/b.dart#helper'}));
    });

    test(
      'resolves nested local declarations and keeps same-name file parts',
      () {
        final graph = buildCallGraph(<CallGraphSource>[
          _source(
            '/p/nested.dart',
            'void outer() { void helper() {} void inner() { helper(); } inner(); }',
          ),
        ], (String from, String specifier) => null);
        expect(
          graph['/p/nested.dart#outer'],
          equals(<String>{'/p/nested.dart#outer>inner'}),
        );
        expect(
          graph['/p/nested.dart#outer>inner'],
          equals(<String>{'/p/nested.dart#outer>helper'}),
        );
        final related = relatedScopes(graph);
        expect(related('#<top:abc>', '#lonely'), isTrue);
      },
    );

    test('resolves a member whose owner separator is the first character', () {
      final scopes = <Scope>[_stubScope('.first'), _stubScope('.second')];
      final graph = buildCallGraph(<CallGraphSource>[
        CallGraphSource(
          file: 'f.dart',
          scopes: scopes,
          calls: const <CallSite>[
            CallSite(scope: '.first', callee: 'second'),
            CallSite(scope: '.first', callee: 'this.second'),
          ],
          imports: const <ImportBinding>[],
        ),
      ], (String from, String specifier) => null);
      expect(graph['f.dart#.first'], equals(<String>{'f.dart#.second'}));
    });

    test('does not resolve a qualified callee as an unqualified member', () {
      final graph = buildCallGraph(<CallGraphSource>[
        CallGraphSource(
          file: 'f.dart',
          scopes: <Scope>[
            _stubScope('Box.first'),
            _stubScope('Box.second.foo'),
          ],
          calls: const <CallSite>[
            CallSite(scope: 'Box.first', callee: 'second.foo'),
          ],
          imports: const <ImportBinding>[],
        ),
      ], (String from, String specifier) => null);
      expect(graph, isEmpty);
    });

    property(
      'relatedScopes is symmetric and reflexive for arbitrary directed graphs',
      () {
        final pairArbitrary = combine2(
          integer(min: 0, max: 5),
          integer(min: 0, max: 5),
        );
        forAll(list(pairArbitrary, maxLength: 24), (List<(int, int)> pairs) {
          final graph = <String, Set<String>>{};
          for (final pair in pairs) {
            graph
                .putIfAbsent('f#s${pair.$1}', () => <String>{})
                .add('f#s${pair.$2}');
          }
          final related = relatedScopes(graph);
          for (var left = 0; left < 6; left++) {
            final a = 'f#s$left';
            expect(related(a, a), isTrue);
            for (var right = 0; right < 6; right++) {
              final b = 'f#s$right';
              expect(related(a, b), equals(related(b, a)));
            }
          }
        }, maxExamples: 120);
      },
    );
  });
}

Scope _stubScope(String id) => Scope(
  id: id,
  hash: 'hash',
  range: const Range(start: 0, end: 1),
  location: const Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  ),
);
