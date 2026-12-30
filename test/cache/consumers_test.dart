import 'dart:io';

import 'package:mutator_dart/src/cache/consumers.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const Position _pos = Position(line: 1, column: 0);
const Location _loc = Location(start: _pos, end: _pos);

Scope _scope(
  String id, {
  String hash = 'h',
  List<String>? refs,
  List<String>? declares,
  bool? pure,
  String? initializationHash,
}) => Scope(
  id: id,
  hash: hash,
  range: const Range(start: 0, end: 1),
  location: _loc,
  refs: refs,
  declares: declares,
  pure: pure,
  initializationHash: initializationHash,
);

SourceInfo _info({
  List<Scope> scopes = const <Scope>[],
  List<ImportBinding> imports = const <ImportBinding>[],
  List<ImportBinding> reexports = const <ImportBinding>[],
  List<String>? loads,
  List<String>? parts,
  String? partOf,
}) => SourceInfo(
  scopes: scopes,
  imports: imports,
  reexports: reexports,
  loads: loads,
  parts: parts,
  partOf: partOf,
);

void main() {
  group('importGraph', () {
    test('records mutated imports and re-exports by target file', () {
      const root = '/p';
      final sources = <String, SourceInfo>{
        '/p/lib/a.dart': _info(
          imports: const <ImportBinding>[
            ImportBinding(local: '*', imported: '*', source: 'b.dart'),
            ImportBinding(local: 'ns', imported: '*', source: 'missing.dart'),
          ],
          reexports: const <ImportBinding>[
            ImportBinding(local: 'X', imported: 'X', source: 'c.dart'),
          ],
        ),
        '/p/lib/b.dart': _info(),
        '/p/lib/c.dart': _info(),
      };
      String? resolve(String from, String specifier) => switch (specifier) {
        'b.dart' => '/p/lib/b.dart',
        'c.dart' => '/p/lib/c.dart',
        _ => null,
      };

      final graph = importGraph(root: root, sources: sources, resolve: resolve);

      expect(graph.keys.toSet(), equals(<String>{'lib/b.dart', 'lib/c.dart'}));
      final intoB = graph['lib/b.dart']!;
      expect(intoB, hasLength(1));
      expect(intoB.single.from, equals('lib/a.dart'));
      expect(intoB.single.reexport, isFalse);
      expect(intoB.single.mutated, isTrue);
      expect(
        intoB.single.binding,
        equals(
          const ImportBinding(local: '*', imported: '*', source: 'b.dart'),
        ),
      );
      final intoC = graph['lib/c.dart']!.single;
      expect(intoC.reexport, isTrue);
      expect(intoC.mutated, isTrue);
      expect(intoC.binding.local, equals('X'));
      expect(intoC.from.toString(), equals('lib/a.dart'));
      expect(sources['/p/lib/a.dart'].toString(), contains('scopes: 0'));
      expect(intoC.toString(), contains('Importer('));
    });

    test('scans non-mutated other Dart files from disk and deduplicates', () {
      final dir = Directory.systemTemp.createTempSync('consumers_graph_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = dir.path;
      File(p.join(root, 'test', 'helper.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
import '../lib/a.dart';
export '../lib/a.dart' show thing;
import 'missing.dart';
''');
      File(p.join(root, 'test', 'ignored.txt'))
          .writeAsStringSync("import '../lib/a.dart';");
      File(p.join(root, 'lib', 'a.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('const thing = 1;');

      final aPath = p.join(root, 'lib', 'a.dart');
      final sources = <String, SourceInfo>{aPath: _info()};
      String? resolve(String from, String specifier) {
        final target = p.normalize(p.join(p.dirname(from), specifier));
        return target == aPath ? target : null;
      }

      final graph = importGraph(
        root: root,
        sources: sources,
        others: const <String>[
          'test/helper.dart',
          'test/helper.dart',
          'lib/a.dart',
          'test/ignored.txt',
          'test/missing.dart',
        ],
        resolve: resolve,
      );
      final intoA = graph['lib/a.dart']!;
      expect(intoA, hasLength(2));
      expect(intoA.every((i) => i.from == 'test/helper.dart'), isTrue);
      expect(intoA.every((i) => !i.mutated), isTrue);
      expect(intoA.where((i) => i.reexport), hasLength(1));
      expect(intoA.where((i) => !i.reexport), hasLength(1));
    });

    for (final directive in [
      "import 'stub.dart' if (dart.library.io) 'impl.dart' as api;",
      "export 'stub.dart' if (dart.library.io) 'impl.dart' show feature;",
      "part 'impl.dart';",
    ]) {
      test('invalidates a parent-reading test through $directive', () {
        final dir = Directory.systemTemp.createTempSync('consumers_');
        addTearDown(() => dir.deleteSync(recursive: true));
        File(p.join(dir.path, 'parent.dart')).writeAsStringSync(directive);
        final impl = p.join(dir.path, 'impl.dart');
        final graph = importGraph(
          root: dir.path,
          sources: {impl: _info()},
          others: ['parent.dart'],
          resolve: (_, uri) => uri == 'impl.dart' ? impl : null,
        );
        final edge = graph['impl.dart']!.single;
        if (directive.startsWith('import')) expect(edge.binding.local, 'api');
        if (directive.startsWith('export')) {
          expect(edge.binding.imported, 'feature');
        }
        final invalidated = followNames(
          scopes: {},
          importers: graph,
          seeds: [('impl.dart', 'feature')],
          reach: (_, _) => false,
        );
        expect(invalidated, {'parent.dart'});
        expect(
          loadersOf(invalidated.single, {
            'consumer_test.dart': ['parent.dart'],
          }, {}),
          ['consumer_test.dart'],
        );
      });
    }

    test('links main libraries and parts in both directions', () {
      const root = '/p';
      final sources = <String, SourceInfo>{
        '/p/lib/main.dart': _info(
          parts: const <String>['part.dart', 'missing.dart'],
        ),
        '/p/lib/part.dart': _info(),
        '/p/lib/other.dart': _info(parts: const <String>['sibling.dart']),
        '/p/lib/sibling.dart': _info(),
      };
      String? resolve(String from, String specifier) => switch (specifier) {
        'part.dart' => '/p/lib/part.dart',
        'sibling.dart' => '/p/lib/sibling.dart',
        _ => null,
      };

      final graph = importGraph(root: root, sources: sources, resolve: resolve);
      final partImporters = graph['lib/part.dart']!;
      expect(partImporters, hasLength(1));
      expect(partImporters.single.from, equals('lib/main.dart'));
      expect(partImporters.single.binding.local, equals('*'));
      expect(partImporters.single.binding.imported, equals('*'));
      expect(partImporters.single.reexport, isFalse);
      expect(partImporters.single.mutated, isTrue);

      final mainImporters = graph['lib/main.dart']!;
      expect(
        mainImporters.map((i) => i.from).toSet(),
        equals(<String>{'lib/part.dart'}),
      );
      for (final importer in mainImporters) {
        expect(importer.binding.imported, equals('*'));
      }
      expect(
        graph['lib/sibling.dart']!.map((i) => i.from).toSet(),
        equals(<String>{'lib/other.dart'}),
      );
      expect(
        graph['lib/other.dart']!.map((i) => i.from).toSet(),
        equals(<String>{'lib/sibling.dart'}),
      );
    });

    test('infers parts from loads and accepts explicit partOf', () {
      const root = '/p';
      final sources = <String, SourceInfo>{
        '/p/lib/main.dart': _info(
          imports: const <ImportBinding>[
            ImportBinding(local: '*', imported: '*', source: 'dep.dart'),
          ],
          loads: const <String>['dep.dart', 'part.dart'],
        ),
        '/p/lib/dep.dart': _info(),
        '/p/lib/part.dart': _info(partOf: 'main.dart'),
        '/p/lib/self.dart': _info(partOf: 'self.dart'),
        '/p/lib/outside.dart': _info(partOf: 'external.dart'),
      };
      String? resolve(String from, String specifier) => switch (specifier) {
        'dep.dart' => '/p/lib/dep.dart',
        'part.dart' => '/p/lib/part.dart',
        'main.dart' => '/p/lib/main.dart',
        'self.dart' => '/p/lib/self.dart',
        'external.dart' => '/p/lib/external.dart',
        _ => null,
      };

      final graph = importGraph(root: root, sources: sources, resolve: resolve);
      expect(graph['lib/part.dart']!.single.from, equals('lib/main.dart'));
      expect(
        graph['lib/main.dart']!.map((i) => i.from).toList(),
        equals(<String>['lib/part.dart']),
      );
      expect(
        graph['lib/dep.dart']!.map((i) => i.from).toList(),
        equals(<String>['lib/main.dart']),
      );
      expect(graph.containsKey('lib/self.dart'), isFalse);
      expect(graph.containsKey('lib/outside.dart'), isFalse);
    });

    test('reads part directives from disk when not supplied', () {
      final dir = Directory.systemTemp.createTempSync('consumers_parts_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = dir.path;
      final mainPath = p.join(root, 'lib', 'main.dart');
      final partPath = p.join(root, 'lib', 'part.dart');
      Directory(p.join(root, 'lib')).createSync(recursive: true);
      File(mainPath).writeAsStringSync("part 'part.dart';\n");
      File(partPath).writeAsStringSync("part of 'main.dart';\n");
      File(p.join(root, 'lib', 'plain.dart'))
          .writeAsStringSync('void x() {}\n');
      final sources = <String, SourceInfo>{
        mainPath: _info(loads: const <String>[]),
        partPath: _info(),
        p.join(root, 'lib', 'plain.dart'): _info(),
      };
      String? resolve(String from, String specifier) {
        if (specifier == 'part.dart') return partPath;
        if (specifier == 'main.dart') return mainPath;
        return null;
      }

      final graph = importGraph(root: root, sources: sources, resolve: resolve);
      expect(
        graph['lib/main.dart']!.map((i) => i.from).toSet(),
        equals(<String>{'lib/part.dart'}),
      );
      expect(
        graph['lib/part.dart']!.map((i) => i.from).toSet(),
        equals(<String>{'lib/main.dart'}),
      );
      expect(
        graph['lib/part.dart']!.single.binding.source,
        equals('part.dart'),
      );
      expect(
        graph['lib/main.dart']!.single.binding.source,
        equals('main.dart'),
      );
    });

    test('links explicit partOf when the main library declares no parts', () {
      final sources = <String, SourceInfo>{
        '/p/lib/main.dart': _info(),
        '/p/lib/part.dart': _info(partOf: 'main.dart'),
      };
      String? resolve(String from, String specifier) => switch (specifier) {
        'main.dart' => '/p/lib/main.dart',
        'part.dart' => '/p/lib/part.dart',
        _ => null,
      };
      final graph = importGraph(root: '/p', sources: sources, resolve: resolve);
      expect(graph['lib/part.dart']!.single.from, equals('lib/main.dart'));
      expect(graph['lib/main.dart']!.single.from, equals('lib/part.dart'));
    });

    test(
      'parses part directives from malformed files and tolerates missing files',
      () {
        final dir = Directory.systemTemp.createTempSync('consumers_broken_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final root = dir.path;
        final mainPath = p.join(root, 'lib', 'main.dart');
        final partPath = p.join(root, 'lib', 'part.dart');
        final brokenPartPath = p.join(root, 'lib', 'broken_part.dart');
        Directory(p.join(root, 'lib')).createSync(recursive: true);
        File(mainPath).writeAsStringSync("part 'part.dart';\nvoid broken(\n");
        File(partPath).writeAsStringSync('void x() {}\n');
        File(brokenPartPath)
            .writeAsStringSync("part of 'main.dart';\nvoid broken(\n");
        final missingPath = p.join(root, 'lib', 'missing.dart');
        final sources = <String, SourceInfo>{
          mainPath: _info(loads: const <String>[]),
          partPath: _info(),
          brokenPartPath: _info(),
          missingPath: _info(),
        };
        String? resolve(String from, String specifier) => switch (specifier) {
          'part.dart' => partPath,
          'main.dart' => mainPath,
          _ => null,
        };
        final graph = importGraph(
          root: root,
          sources: sources,
          resolve: resolve,
        );
        expect(
          graph['lib/part.dart']!.map((i) => i.from).toSet(),
          equals(<String>{'lib/main.dart', 'lib/broken_part.dart'}),
        );
        expect(
          graph['lib/main.dart']!.map((i) => i.from).toSet(),
          equals(<String>{'lib/part.dart', 'lib/broken_part.dart'}),
        );
      },
    );

    test('ignores self-links, unresolved targets, and non-Dart others', () {
      final graph = importGraph(
        root: '/p',
        sources: <String, SourceInfo>{'/p/lib/a.dart': _info(partOf: 'a.dart')},
        others: const <String>['test/a.txt', 'missing.dart', 'test/a.dart'],
        resolve: (String from, String specifier) =>
            specifier == 'a.dart' ? '/p/lib/a.dart' : null,
      );
      expect(graph, isEmpty);
    });
  });

  group('followNames', () {
    Map<String, Scope> scopesOf(List<Scope> list) => <String, Scope>{
      for (final scope in list) scope.id: scope,
    };

    test('follows pure top-level declarations and invalidates impure ones', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/table.dart': scopesOf(<Scope>[
          _scope(
            '<top:000001>',
            refs: const <String>['seed'],
            declares: const <String>['table'],
            pure: true,
            initializationHash: 'init',
          ),
          _scope(
            '<top:000002>',
            refs: const <String>['seed'],
            declares: const <String>['mutated'],
            pure: false,
          ),
        ]),
        'lib/use.dart': scopesOf(<Scope>[
          _scope('reader', refs: const <String>['table']),
        ]),
      };
      final reached = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: const <String, List<Importer>>{},
        seeds: const <(String, String)>[('lib/table.dart', 'seed')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return file == 'lib/use.dart' || id == 'reader';
        },
      );
      expect(invalidated, equals(<String>{'lib/table.dart'}));
      expect(reached, isEmpty);
    });

    test('offers nested scopes to reach from inner to enclosing scope', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('outer>inner', refs: const <String>['NAME']),
          _scope('outer', refs: const <String>['NAME']),
        ]),
      };
      final offered = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: const <String, List<Importer>>{},
        seeds: const <(String, String)>[('lib/a.dart', 'NAME')],
        reach: (String file, String id) {
          offered.add('$file#$id');
          return false;
        },
        skip: (String file, String id) => false,
      );
      expect(
        offered,
        equals(<String>[
          'lib/a.dart#outer>inner',
          'lib/a.dart#outer',
          'lib/a.dart#outer',
        ]),
      );
      expect(invalidated, equals(<String>{'lib/a.dart'}));
    });

    test('follows named functions by their own name unless skipped', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('target', refs: const <String>['seed']),
          _scope('skipMe', refs: const <String>['seed']),
          _scope('skipMeUser', refs: const <String>['skipMe']),
          _scope('caller', refs: const <String>['target']),
        ]),
      };
      final importers = <String, List<Importer>>{
        'lib/a.dart': const <Importer>[
          Importer(
            from: 'test/a_test.dart',
            binding: ImportBinding(
              local: '*',
              imported: 'caller',
              source: 'a.dart',
            ),
            reexport: false,
            mutated: false,
          ),
        ],
      };
      final reached = <String>[];
      final skipped = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: importers,
        seeds: const <(String, String)>[('lib/a.dart', 'seed')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return false;
        },
        skip: (String file, String id) {
          if (id == 'skipMe') {
            skipped.add(id);
            return true;
          }
          return false;
        },
      );
      expect(reached, contains('lib/a.dart#caller'));
      expect(reached, isNot(contains('lib/a.dart#skipMeUser')));
      expect(skipped, equals(<String>['skipMe']));
      expect(invalidated, equals(<String>{'test/a_test.dart'}));
    });

    test(
      'reach returning true stops propagation and reports nested parents',
      () {
        final scopes = <String, Map<String, Scope>>{
          'lib/a.dart': scopesOf(<Scope>[
            _scope('outer>inner', refs: const <String>['seed']),
          ]),
        };
        final offered = <String>[];
        final invalidated = followNames(
          scopes: scopes,
          importers: const <String, List<Importer>>{},
          seeds: const <(String, String)>[('lib/a.dart', 'seed')],
          reach: (String file, String id) {
            offered.add(id);
            return id == 'outer';
          },
        );
        expect(offered, equals(<String>['outer>inner', 'outer']));
        expect(invalidated, isEmpty);
      },
    );

    test('pure top-level declarations follow declared names and missing purity is impure', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/table.dart': scopesOf(<Scope>[
          _scope(
            '<top:aaaaaa>',
            refs: const <String>['seed'],
            declares: const <String>['derived'],
            pure: true,
          ),
        ]),
        'lib/use.dart': scopesOf(<Scope>[
          _scope('reader', refs: const <String>['derived']),
        ]),
        'lib/missing_purity.dart': scopesOf(<Scope>[
          _scope(
            '<top:bbbbbb>',
            refs: const <String>['seed'],
            declares: const <String>['other'],
          ),
        ]),
      };
      final reached = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: <String, List<Importer>>{
          'lib/table.dart': const <Importer>[
            Importer(
              from: 'lib/use.dart',
              binding: ImportBinding(
                local: '*',
                imported: '*',
                source: 'table.dart',
              ),
              reexport: false,
              mutated: true,
            ),
          ],
        },
        seeds: const <(String, String)>[('lib/table.dart', 'seed')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return file == 'lib/use.dart';
        },
      );
      expect(invalidated, isEmpty);
      expect(reached, equals(<String>['lib/use.dart#reader']));

      final missingPurity = followNames(
        scopes: scopes,
        importers: const <String, List<Importer>>{},
        seeds: const <(String, String)>[('lib/missing_purity.dart', 'seed')],
        reach: (String file, String id) => false,
        skip: (String file, String id) => true,
      );
      expect(missingPurity, equals(<String>{'lib/missing_purity.dart'}));
    });

    test('scopes with no references never consume seeds', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope(
            '<top:aaaaaa>',
            declares: const <String>['derived'],
            pure: true,
          ),
          _scope('reader', refs: const <String>['derived']),
        ]),
      };
      final reached = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: const <String, List<Importer>>{},
        seeds: const <(String, String)>[('lib/a.dart', 'seed')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return true;
        },
      );
      expect(invalidated, isEmpty);
      expect(reached, isEmpty);
    });

    test('follows simple named functions when skip is omitted', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('helper', refs: const <String>['seed']),
        ]),
      };
      final importers = <String, List<Importer>>{
        'lib/a.dart': const <Importer>[
          Importer(
            from: 'test/a_test.dart',
            binding: ImportBinding(
              local: '*',
              imported: 'helper',
              source: 'a.dart',
            ),
            reexport: false,
            mutated: false,
          ),
        ],
      };
      final invalidated = followNames(
        scopes: scopes,
        importers: importers,
        seeds: const <(String, String)>[('lib/a.dart', 'seed')],
        reach: (String file, String id) => false,
      );
      expect(invalidated, equals(<String>{'test/a_test.dart'}));
    });

    test('non-simple scope ids invalidate their file', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('outer>map', refs: const <String>['seed']),
          _scope('outer', refs: const <String>['seed']),
        ]),
      };
      final invalidated = followNames(
        scopes: scopes,
        importers: const <String, List<Importer>>{},
        seeds: const <(String, String)>[('lib/a.dart', 'seed')],
        reach: (String file, String id) => false,
        skip: (String file, String id) => false,
      );
      expect(invalidated, equals(<String>{'lib/a.dart'}));
    });

    test('propagates through mutated importers and invalidates others', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('target', refs: const <String>['seed']),
        ]),
        'lib/reexport.dart': scopesOf(<Scope>[
          _scope('reader', refs: const <String>['TARGET']),
        ]),
        'lib/alias.dart': scopesOf(<Scope>[
          _scope('reader', refs: const <String>['localAlias']),
        ]),
      };
      final importers = <String, List<Importer>>{
        'lib/a.dart': const <Importer>[
          Importer(
            from: 'test/a_test.dart',
            binding: ImportBinding(local: '*', imported: '*', source: 'a.dart'),
            reexport: false,
            mutated: false,
          ),
          Importer(
            from: 'lib/reexport.dart',
            binding: ImportBinding(local: '*', imported: '*', source: 'a.dart'),
            reexport: true,
            mutated: true,
          ),
          Importer(
            from: 'lib/alias.dart',
            binding: ImportBinding(
              local: 'localAlias',
              imported: '*',
              source: 'a.dart',
            ),
            reexport: false,
            mutated: true,
          ),
          Importer(
            from: 'lib/other.dart',
            binding: ImportBinding(
              local: 'other',
              imported: 'OTHER',
              source: 'a.dart',
            ),
            reexport: false,
            mutated: true,
          ),
        ],
      };
      final reached = <String>[];
      final invalidated = followNames(
        scopes: scopes,
        importers: importers,
        seeds: const <(String, String)>[('lib/a.dart', 'TARGET')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return false;
        },
        skip: (String file, String id) => false,
      );
      expect(reached, contains('lib/reexport.dart#reader'));
      expect(reached, contains('lib/alias.dart#reader'));
      expect(invalidated, equals(<String>{'test/a_test.dart'}));
    });

    test('follows re-exported show names and simple function names', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('publicThing', refs: const <String>['seed']),
        ]),
        'lib/show.dart': scopesOf(<Scope>[
          _scope('consumer', refs: const <String>['renamed']),
        ]),
      };
      final importers = <String, List<Importer>>{
        'lib/a.dart': const <Importer>[
          Importer(
            from: 'lib/show.dart',
            binding: ImportBinding(
              local: 'renamed',
              imported: 'publicThing',
              source: 'a.dart',
            ),
            reexport: true,
            mutated: true,
          ),
        ],
      };
      final reached = <String>[];
      followNames(
        scopes: scopes,
        importers: importers,
        seeds: const <(String, String)>[('lib/a.dart', 'seed')],
        reach: (String file, String id) {
          reached.add('$file#$id');
          return false;
        },
        skip: (String file, String id) => false,
      );
      // `publicThing` is followed by its own name to the show importer, then
      // the importer's local name reaches the consumer scope.
      expect(reached, contains('lib/show.dart#consumer'));
    });

    test('terminates on import cycles and duplicate seeds', () {
      final scopes = <String, Map<String, Scope>>{
        'lib/a.dart': scopesOf(<Scope>[
          _scope('a', refs: const <String>['x', 'loop']),
        ]),
        'lib/b.dart': scopesOf(<Scope>[
          _scope('b', refs: const <String>['a', 'loop']),
        ]),
      };
      final importers = <String, List<Importer>>{
        'lib/a.dart': const <Importer>[
          Importer(
            from: 'lib/b.dart',
            binding: ImportBinding(local: '*', imported: '*', source: 'a.dart'),
            reexport: false,
            mutated: true,
          ),
        ],
        'lib/b.dart': const <Importer>[
          Importer(
            from: 'lib/a.dart',
            binding: ImportBinding(local: '*', imported: '*', source: 'b.dart'),
            reexport: false,
            mutated: true,
          ),
        ],
      };
      final invalidated = followNames(
        scopes: scopes,
        importers: importers,
        seeds: const <(String, String)>[
          ('lib/a.dart', 'loop'),
          ('lib/a.dart', 'loop'),
        ],
        reach: (String file, String id) => false,
        skip: (String file, String id) => false,
      );
      expect(invalidated, isEmpty);
    });
  });

  group('loadersOf', () {
    test(
      'lists dependent test files in dependency order and the file itself',
      () {
        final deps = <String, List<String>>{
          'test/b_test.dart': <String>['lib/a.dart', 'lib/b.dart'],
          'test/a_test.dart': <String>['lib/a.dart'],
          'test/c_test.dart': <String>['lib/c.dart'],
        };
        final testFiles = <String, String>{
          'test/a_test.dart': 'h',
          'test/b_test.dart': 'h',
          'test/c_test.dart': 'h',
          'test/lib.dart': 'h',
        };
        expect(
          loadersOf('lib/a.dart', deps, testFiles),
          equals(<String>['test/b_test.dart', 'test/a_test.dart']),
        );
        expect(
          loadersOf('test/lib.dart', deps, testFiles),
          equals(<String>['test/lib.dart']),
        );
        expect(loadersOf('lib/missing.dart', deps, testFiles), isEmpty);
      },
    );
  });
}
