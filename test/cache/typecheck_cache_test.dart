import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cache/typecheck_cache.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/typecheck/checker.dart'
    show TypecheckInputs, TypecheckSearch;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const Range _range = Range(start: 0, end: 1);
const Position _pos = Position(line: 1, column: 0);
const Location _loc = Location(start: _pos, end: _pos);

Mutant _mutant(String key, String file) => Mutant(
  key: key,
  file: file,
  mutator: 'ArithmeticOperator',
  range: _range,
  location: _loc,
  original: '+',
  replacement: '-',
  scope: Scope(id: 's', hash: 'h', range: _range, location: _loc),
);

TypecheckInputs _inputs({
  List<String> files = const <String>[],
  List<String> directories = const <String>[],
  List<String> directoryChecks = const <String>[],
  List<TypecheckSearch> searches = const <TypecheckSearch>[],
}) => TypecheckInputs(
  files: files,
  directories: directories,
  directoryChecks: directoryChecks,
  searches: searches,
);

Directory _tempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

void _write(Directory dir, String relative, String content) {
  final file = File(p.join(dir.path, relative));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}

String _norm(String path) => p.normalize(path);

void main() {
  group('typeInputHash', () {
    test(
      'adding an ambient declaration invalidates compiler discovery inputs',
      () {
        final dir = _tempDir('mutator_types_search_');
        Directory(p.join(dir.path, 'src')).createSync();
        final inputs = _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(
              directory: 'src',
              extensions: <String>['.dart'],
              excludes: <String>[],
              includes: <String>['**/*'],
            ),
          ],
        );
        final before = typeInputHash(dir.path, inputs);
        expect(before, isA<String>());
        _write(dir, 'src/global.dart', 'const version = 1;\n');
        expect(typeInputHash(dir.path, inputs), isNot(equals(before)));
      },
    );

    test(
      'newly resolvable imports invalidate previously missing file inputs',
      () {
        final dir = _tempDir('mutator_types_missing_');
        final inputs = _inputs(files: const <String>['missing.dart']);
        final before = typeInputHash(dir.path, inputs);
        expect(before, isA<String>());
        _write(dir, 'missing.dart', 'const value = 1;\n');
        final after = typeInputHash(dir.path, inputs);
        expect(after, isNot(equals(before)));
        _write(dir, 'missing.dart', 'const value = 2;\n');
        expect(typeInputHash(dir.path, inputs), isNot(equals(after)));
      },
    );

    test('file inputs hash raw bytes and treat directories as missing', () {
      final dir = _tempDir('mutator_types_bytes_');
      final binary = File(p.join(dir.path, 'bin.dat'));
      binary.writeAsBytesSync(<int>[0, 255, 1]);
      final inputs = _inputs(files: const <String>['bin.dat']);
      final first = typeInputHash(dir.path, inputs);
      binary.writeAsBytesSync(<int>[0, 255, 2]);
      expect(typeInputHash(dir.path, inputs), isNot(equals(first)));

      final directoryInputs = _inputs(files: const <String>['thing']);
      final missing = typeInputHash(dir.path, directoryInputs);
      Directory(p.join(dir.path, 'thing')).createSync();
      expect(typeInputHash(dir.path, directoryInputs), equals(missing));
    });

    test('absolute input paths resolve files, directories and searches', () {
      final dir = _tempDir('mutator_types_abs_');
      _write(dir, 'lib/a.dart', 'void main() {}\n');
      _write(dir, 'src/a.dart', 'const a = 1;\n');
      Directory(p.join(dir.path, 'resolution')).createSync();
      final absolute = _inputs(
        files: <String>[_norm(p.join(dir.path, 'lib/a.dart'))],
        directories: <String>[_norm(p.join(dir.path, 'src'))],
        directoryChecks: <String>[_norm(p.join(dir.path, 'resolution'))],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: _norm(p.join(dir.path, 'src')),
            includes: const <String>['**/*.dart'],
          ),
        ],
      );
      final before = typeInputHash(dir.path, absolute);
      expect(before, isA<String>());

      _write(dir, 'lib/a.dart', 'void main() { return; }\n');
      expect(typeInputHash(dir.path, absolute), isNot(equals(before)));
      final afterFile = typeInputHash(dir.path, absolute);

      _write(dir, 'src/b.dart', 'const b = 1;\n');
      expect(typeInputHash(dir.path, absolute), isNot(equals(afterFile)));
      final afterSearch = typeInputHash(dir.path, absolute);

      Directory(p.join(dir.path, 'resolution')).deleteSync(recursive: true);
      expect(typeInputHash(dir.path, absolute), isNot(equals(afterSearch)));
    });

    test(
      'compiler searches respect explicit includes, excludes and extensions',
      () {
        final dir = _tempDir('mutator_types_scope_');
        _write(dir, 'src/a.dart', 'const a = 1;\n');
        _write(dir, 'src/sub/b.dart', 'const b = 1;\n');
        final inputs = _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(
              directory: 'src',
              extensions: <String>['.dart'],
              excludes: <String>['**/skip/**'],
              includes: <String>['**/*.dart'],
            ),
          ],
        );
        final before = typeInputHash(dir.path, inputs);
        _write(dir, 'src/unrelated.txt', 'ignored');
        expect(typeInputHash(dir.path, inputs), equals(before));
        _write(dir, 'src/skip/new.dart', 'ignored');
        expect(typeInputHash(dir.path, inputs), equals(before));
        _write(dir, 'src/sub/new.dart', 'const c = 1;\n');
        final after = typeInputHash(dir.path, inputs);
        expect(after, isNot(equals(before)));

        final onlySub = _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(
              directory: 'src',
              includes: <String>['sub/**/*.dart'],
            ),
          ],
        );
        final subBefore = typeInputHash(dir.path, onlySub);
        _write(dir, 'src/top.dart', 'const top = 1;\n');
        expect(typeInputHash(dir.path, onlySub), equals(subBefore));
        _write(dir, 'src/sub/other.dart', 'const d = 1;\n');
        expect(typeInputHash(dir.path, onlySub), isNot(equals(subBefore)));
      },
    );

    test('null or empty search filters match every file by default', () {
      final dir = _tempDir('mutator_types_default_');
      _write(dir, 'src/a.dart', 'const a = 1;\n');
      final nullFilters = _inputs(
        searches: <TypecheckSearch>[TypecheckSearch(directory: 'src')],
      );
      final before = typeInputHash(dir.path, nullFilters);
      _write(dir, 'src/b.txt', 'text');
      final afterText = typeInputHash(dir.path, nullFilters);
      expect(afterText, isNot(equals(before)));

      final emptyFilters = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'src',
            extensions: <String>[],
            excludes: <String>[],
            includes: <String>[],
          ),
        ],
      );
      final emptyBefore = typeInputHash(dir.path, emptyFilters);
      _write(dir, 'src/c.txt', 'more text');
      expect(typeInputHash(dir.path, emptyFilters), isNot(equals(emptyBefore)));

      // Extensions filter excludes non-matching suffixes even when the include
      // glob matches every file.
      final dartOnly = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'src',
            extensions: const <String>['.dart'],
          ),
        ],
      );
      final dartBefore = typeInputHash(dir.path, dartOnly);
      _write(dir, 'src/d.txt', 'still not dart');
      expect(typeInputHash(dir.path, dartOnly), equals(dartBefore));
      _write(dir, 'src/d.dart', 'const d = 1;\n');
      expect(typeInputHash(dir.path, dartOnly), isNot(equals(dartBefore)));
    });

    test(
      'recursive excludes and symlinked directories follow compiler rules',
      () {
        final dir = _tempDir('mutator_types_traversal_');
        _write(dir, 'src/skip/a.dart', 'const a = 1;\n');
        final recursiveExclude = _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(directory: 'src', excludes: const <String>['skip']),
          ],
        );
        final beforeExclude = typeInputHash(dir.path, recursiveExclude);
        _write(dir, 'src/skip/b.dart', 'const b = 1;\n');
        expect(
          typeInputHash(dir.path, recursiveExclude),
          equals(beforeExclude),
        );

        final linked = _tempDir('mutator_types_symlink_');
        Directory(p.join(linked.path, 'src')).createSync();
        final target = Directory(p.join(linked.path, 'target'))..createSync();
        File(p.join(target.path, 'x.dart')).writeAsStringSync('const x = 1;\n');
        Link(p.join(linked.path, 'src', 'link')).createSync(target.path);
        final inputs = _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(
              directory: 'src',
              extensions: const <String>['.dart'],
            ),
          ],
        );
        final beforeLink = typeInputHash(linked.path, inputs);
        File(p.join(target.path, 'y.dart')).writeAsStringSync('const y = 1;\n');
        expect(typeInputHash(linked.path, inputs), equals(beforeLink));
      },
    );

    test('search depth limits directory descent', () {
      final dir = _tempDir('mutator_types_depth_');
      _write(dir, 'src/a.dart', 'const a = 1;\n');
      _write(dir, 'src/sub/b.dart', 'const b = 1;\n');
      final shallow = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'src',
            extensions: <String>['.dart'],
            depth: 0,
          ),
        ],
      );
      final shallowBefore = typeInputHash(dir.path, shallow);
      _write(dir, 'src/sub/deeper.dart', 'const deep = 1;\n');
      expect(typeInputHash(dir.path, shallow), equals(shallowBefore));
      _write(dir, 'src/top.dart', 'const top = 1;\n');
      final shallowAfter = typeInputHash(dir.path, shallow);
      expect(shallowAfter, isNot(equals(shallowBefore)));

      final depthOne = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'src',
            extensions: <String>['.dart'],
            depth: 1,
          ),
        ],
      );
      final oneBefore = typeInputHash(dir.path, depthOne);
      _write(dir, 'src/sub/two.dart', 'const two = 1;\n');
      expect(typeInputHash(dir.path, depthOne), isNot(equals(oneBefore)));
      _write(dir, 'src/sub/deeper/three.dart', 'const three = 1;\n');
      final oneAfter = typeInputHash(dir.path, depthOne);
      _write(dir, 'src/sub/deeper/four.dart', 'const four = 1;\n');
      expect(typeInputHash(dir.path, depthOne), equals(oneAfter));
    });

    test('missing search directories are deterministic and recover', () {
      final dir = _tempDir('mutator_types_missing_search_');
      final inputs = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'not_there',
            extensions: <String>['.dart'],
          ),
        ],
      );
      final first = typeInputHash(dir.path, inputs);
      expect(first, isA<String>());
      expect(typeInputHash(dir.path, inputs), equals(first));
      _write(dir, 'not_there/a.dart', 'const a = 1;\n');
      expect(typeInputHash(dir.path, inputs), isNot(equals(first)));
    });

    test(
      'search option values change the fingerprint even with equal files',
      () {
        final dir = _tempDir('mutator_types_options_');
        _write(dir, 'src/a.dart', 'const a = 1;\n');
        String hashOf(TypecheckSearch search) => typeInputHash(
          dir.path,
          _inputs(searches: <TypecheckSearch>[search]),
        )!;
        expect(
          hashOf(
            TypecheckSearch(directory: 'src', extensions: <String>['.dart']),
          ),
          isNot(
            equals(
              hashOf(
                TypecheckSearch(
                  directory: 'src',
                  extensions: <String>['.dart', '.txt'],
                ),
              ),
            ),
          ),
        );
        expect(
          hashOf(
            TypecheckSearch(directory: 'src', excludes: <String>['skip/**']),
          ),
          isNot(
            equals(
              hashOf(
                TypecheckSearch(
                  directory: 'src',
                  excludes: <String>['other/**'],
                ),
              ),
            ),
          ),
        );
        expect(
          hashOf(
            TypecheckSearch(directory: 'src', includes: <String>['**/*.dart']),
          ),
          isNot(
            equals(
              hashOf(
                TypecheckSearch(directory: 'src', includes: <String>['**/*']),
              ),
            ),
          ),
        );
        expect(
          hashOf(TypecheckSearch(directory: 'src', depth: 1)),
          isNot(equals(hashOf(TypecheckSearch(directory: 'src', depth: 2)))),
        );
        expect(
          hashOf(TypecheckSearch(directory: 'src')),
          isNot(equals(hashOf(TypecheckSearch(directory: 'other')))),
        );
      },
    );

    test('invalid glob patterns make the fingerprint unavailable', () {
      final dir = _tempDir('mutator_types_bad_glob_');
      Directory(p.join(dir.path, 'src')).createSync();
      final inputs = _inputs(
        searches: <TypecheckSearch>[
          TypecheckSearch(directory: 'src', includes: <String>['[']),
        ],
      );
      expect(typeInputHash(dir.path, inputs), isNull);
      expect(
        storeTypechecks(
          dir.path,
          <TypecheckInputs>[inputs],
          const <Mutant>[],
          const <String, String>{},
          const <String, String>{},
        ),
        isNull,
      );
    });

    test('enumerated directories invalidate when entries change', () {
      final dir = _tempDir('mutator_types_directories_');
      _write(dir, 'a.dart', 'const a = 1;\n');
      final inputs = _inputs(directories: const <String>['.']);
      final before = typeInputHash(dir.path, inputs);
      _write(dir, 'new.dart', 'const newFile = 1;\n');
      expect(typeInputHash(dir.path, inputs), isNot(equals(before)));
    });

    test('internal directories and entries are ignored', () {
      final rootA = _tempDir('mutator_types_internal_a_');
      final rootB = _tempDir('mutator_types_internal_b_');
      _write(rootA, 'a.dart', 'const a = 1;\n');
      _write(rootA, '.git/config', 'git');
      _write(rootA, '.mutator/state.json', '{}');
      _write(rootB, 'a.dart', 'const a = 1;\n');
      final inputs = _inputs(directories: const <String>['.']);
      expect(
        typeInputHash(rootA.path, inputs),
        equals(typeInputHash(rootB.path, inputs)),
      );

      // Internal directory input paths are filtered out completely.
      final withInternal = _inputs(
        directories: const <String>['.git/objects', 'lib/.mutator/x'],
      );
      expect(
        typeInputHash(rootA.path, withInternal),
        equals(typeInputHash(rootA.path, _inputs())),
      );
      final windowsInternal = _inputs(
        directories: const <String>['lib\\.mutator\\x'],
      );
      expect(
        typeInputHash(rootA.path, windowsInternal),
        equals(typeInputHash(rootA.path, _inputs())),
      );
    });

    test(
      'directory listings distinguish file, directory and symlink entries',
      () {
        final rootA = _tempDir('mutator_types_kind_a_');
        final rootB = _tempDir('mutator_types_kind_b_');
        final rootC = _tempDir('mutator_types_kind_c_');
        _write(rootA, 'entry', 'file');
        Directory(p.join(rootB.path, 'entry')).createSync();
        Link(p.join(rootC.path, 'entry'))
            .createSync(p.join(rootA.path, 'entry'));
        final inputs = _inputs(directories: const <String>['.']);
        final hashA = typeInputHash(rootA.path, inputs);
        final hashB = typeInputHash(rootB.path, inputs);
        final hashC = typeInputHash(rootC.path, inputs);
        expect(hashA, isNot(equals(hashB)));
        expect(hashA, isNot(equals(hashC)));
        expect(hashB, isNot(equals(hashC)));
      },
    );

    test(
      'missing enumerated directories hash deterministically and recover',
      () {
        final dir = _tempDir('mutator_types_missing_dir_');
        final inputs = _inputs(directories: const <String>['missing']);
        final before = typeInputHash(dir.path, inputs);
        expect(before, isA<String>());
        expect(typeInputHash(dir.path, inputs), equals(before));
        Directory(p.join(dir.path, 'missing')).createSync();
        final emptyDir = typeInputHash(dir.path, inputs);
        expect(emptyDir, isNot(equals(before)));
      },
    );

    test('existence probes ignore entries but notice disappearance', () {
      final dir = _tempDir('mutator_types_checks_');
      Directory(p.join(dir.path, 'resolution')).createSync();
      final inputs = _inputs(directoryChecks: const <String>['resolution']);
      final before = typeInputHash(dir.path, inputs);
      _write(dir, 'resolution/unrelated.dart', 'const x = 1;\n');
      expect(typeInputHash(dir.path, inputs), equals(before));
      Directory(p.join(dir.path, 'resolution')).deleteSync(recursive: true);
      final missing = typeInputHash(dir.path, inputs);
      expect(missing, isNot(equals(before)));
      File(p.join(dir.path, 'resolution')).writeAsStringSync('not a directory');
      expect(typeInputHash(dir.path, inputs), equals(missing));
    });
  });

  group('portableTypeInputs', () {
    test('relativizes, sorts, deduplicates and preserves searches', () {
      final dir = _tempDir('mutator_types_portable_');
      final root = dir.path;
      final absoluteA = _norm(p.join(root, 'lib', 'a.dart'));
      final absoluteB = _norm(p.join(root, 'lib', 'b.dart'));
      final inputsA = _inputs(
        files: <String>[absoluteB, absoluteA],
        directories: <String>[_norm(p.join(root, 'source'))],
        directoryChecks: <String>[_norm(p.join(root, 'resolution'))],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: _norm(p.join(root, 'source')),
            extensions: const <String>['.dart'],
            excludes: const <String>['skip/**'],
            includes: const <String>['**/*.dart'],
            depth: 2,
          ),
        ],
      );
      final inputsB = _inputs(
        files: <String>[absoluteA, 'relative.dart'],
        directories: const <String>['source'],
        directoryChecks: const <String>['resolution'],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'source',
            extensions: <String>['.dart'],
            excludes: <String>['skip/**'],
            includes: <String>['**/*.dart'],
            depth: 2,
          ),
          TypecheckSearch(directory: 'other'),
        ],
      );
      final portable = portableTypeInputs(root, <TypecheckInputs>[
        inputsA,
        inputsB,
      ]);
      expect(
        portable.files,
        equals(<String>['lib/a.dart', 'lib/b.dart', 'relative.dart']),
      );
      expect(portable.directories, equals(<String>['source']));
      expect(portable.directoryChecks, equals(<String>['resolution']));
      expect(portable.searches, hasLength(2));
      expect(portable.searches[0].directory, equals('source'));
      expect(portable.searches[0].extensions, equals(<String>['.dart']));
      expect(portable.searches[0].excludes, equals(<String>['skip/**']));
      expect(portable.searches[0].includes, equals(<String>['**/*.dart']));
      expect(portable.searches[0].depth, equals(2));
      expect(portable.searches[1], equals(TypecheckSearch(directory: 'other')));

      final again = portableTypeInputs(root, <TypecheckInputs>[portable]);
      expect(again, equals(portable));

      // Searches that differ only in options are kept separate.
      final distinct = portableTypeInputs(root, <TypecheckInputs>[
        _inputs(
          searches: <TypecheckSearch>[
            TypecheckSearch(directory: 'src', extensions: <String>['.dart']),
            TypecheckSearch(directory: 'src', extensions: <String>['.txt']),
          ],
        ),
      ]);
      expect(distinct.searches, hasLength(2));
      expect(distinct.searches[0].extensions, equals(<String>['.dart']));
    });

    test('folders from two roots fingerprint identically', () {
      final rootA = _tempDir('mutator_types_root_a_');
      final rootB = _tempDir('mutator_types_root_b_');
      for (final root in <Directory>[rootA, rootB]) {
        _write(root, 'lib/a.dart', 'const a = 1;\n');
        _write(root, 'lib/b.dart', 'const b = 2;\n');
        Directory(p.join(root.path, 'resolution')).createSync();
      }
      final inputsA = _inputs(
        files: <String>[_norm(p.join(rootA.path, 'lib/a.dart'))],
        directories: <String>[_norm(p.join(rootA.path, 'lib'))],
        directoryChecks: <String>[_norm(p.join(rootA.path, 'resolution'))],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: _norm(p.join(rootA.path, 'lib')),
            extensions: const <String>['.dart'],
          ),
        ],
      );
      final inputsB = _inputs(
        files: <String>[_norm(p.join(rootB.path, 'lib/a.dart'))],
        directories: <String>[_norm(p.join(rootB.path, 'lib'))],
        directoryChecks: <String>[_norm(p.join(rootB.path, 'resolution'))],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: _norm(p.join(rootB.path, 'lib')),
            extensions: const <String>['.dart'],
          ),
        ],
      );
      final portableA = portableTypeInputs(rootA.path, <TypecheckInputs>[
        inputsA,
      ]);
      final portableB = portableTypeInputs(rootB.path, <TypecheckInputs>[
        inputsB,
      ]);
      expect(portableA, equals(portableB));
      expect(
        typeInputHash(rootA.path, portableA),
        equals(typeInputHash(rootB.path, portableB)),
      );
      _write(rootB, 'lib/c.dart', 'const c = 3;\n');
      expect(
        typeInputHash(rootA.path, portableA),
        isNot(equals(typeInputHash(rootB.path, portableB))),
      );
    });
  });

  group('storeTypechecks and cachedTypechecks', () {
    test('stores errors/equivalents and round-trips the cache JSON', () {
      final dir = _tempDir('mutator_types_store_');
      final root = dir.path;
      _write(dir, 'lib/a.dart', 'int a() => 1;\n');
      _write(dir, 'lib/b.dart', 'int b() => 2;\n');
      final aFile = _norm(p.join(root, 'lib/a.dart'));
      final bFile = _norm(p.join(root, 'lib/b.dart'));
      final m1 = _mutant('m1', aFile);
      final m2 = _mutant('m2', aFile);
      final m3 = _mutant('m3', bFile);
      final inputs = _inputs(
        files: <String>[
          _norm(p.join(root, 'lib/a.dart')),
          _norm(p.join(root, 'pubspec.yaml')),
        ],
        directories: <String>[_norm(p.join(root, 'lib'))],
        searches: <TypecheckSearch>[
          TypecheckSearch(
            directory: 'lib',
            extensions: <String>['.dart'],
            includes: <String>['**/*.dart'],
          ),
        ],
      );
      final cache = storeTypechecks(
        root,
        <TypecheckInputs>[inputs],
        <Mutant>[m1, m2, m3],
        const <String, String>{'m1': 'error: bad return'},
        const <String, String>{'m2': 'equivalent: x is never nullish'},
      )!;
      expect(cache.fingerprint, equals(typeInputHash(root, cache.inputs)));
      expect(
        cache.inputs.files,
        equals(<String>['lib/a.dart', 'pubspec.yaml']),
      );
      expect(cache.inputs.searches.single.directory, equals('lib'));
      expect(cache.results.keys.toSet(), equals(<String>{'m1', 'm2', 'm3'}));
      expect(cache.results['m1']!.error, equals('error: bad return'));
      expect(cache.results['m1']!.equivalent, isNull);
      expect(cache.results['m2']!.error, isNull);
      expect(
        cache.results['m2']!.equivalent,
        equals('equivalent: x is never nullish'),
      );
      expect(cache.results['m3']!.error, isNull);
      expect(cache.results['m3']!.equivalent, isNull);
      expect(cache.results['m1']!.source, equals(cache.results['m2']!.source));
      expect(cache.results['m1']!.source, isNot(cache.results['m3']!.source));

      final json = jsonDecode(jsonEncode(cache.toJson()));
      final restored = TypecheckCache.fromJson(json as Map<String, Object?>);
      expect(restored, equals(cache));
      expect(restored.hashCode, equals(cache.hashCode));
      expect(restored.toString(), contains('TypecheckCache'));
      expect(cache.results['m1'].toString(), contains('error: bad return'));

      // Entries serialize only defined optional fields.
      expect(
        cache.results['m3']!.toJson(),
        equals(<String, Object?>{'source': cache.results['m3']!.source}),
      );
      expect(
        TypecheckCacheEntry.fromJson(cache.results['m1']!.toJson()),
        equals(cache.results['m1']),
      );
    });

    test('storeTypechecks preserves previous results when merging', () {
      final dir = _tempDir('mutator_types_merge_');
      final root = dir.path;
      _write(dir, 'lib/a.dart', 'const a = 1;\n');
      final aFile = _norm(p.join(root, 'lib/a.dart'));
      final previous = TypecheckCache(
        inputs: _inputs(),
        fingerprint: typeInputHash(root, _inputs())!,
        results: <String, TypecheckCacheEntry>{
          'old': const TypecheckCacheEntry(source: 'old-source'),
          'm1': const TypecheckCacheEntry(source: 'stale', error: 'old error'),
        },
      );
      final cache = storeTypechecks(
        root,
        <TypecheckInputs>[_inputs()],
        <Mutant>[_mutant('m1', aFile)],
        const <String, String>{},
        const <String, String>{},
        previous,
      )!;
      expect(cache.results.keys.toSet(), equals(<String>{'old', 'm1'}));
      expect(cache.results['old'], equals(previous.results['old']));
      expect(cache.results['m1']!.source, isNot(equals('stale')));
      expect(cache.results['m1']!.error, isNull);
      expect(cache.results['m1']!.equivalent, isNull);
    });

    test('storeTypechecks caches missing mutant files consistently', () {
      final dir = _tempDir('mutator_types_missing_mutant_');
      final root = dir.path;
      final missingFile = _norm(p.join(root, 'lib/missing.dart'));
      final cache = storeTypechecks(
        root,
        <TypecheckInputs>[_inputs()],
        <Mutant>[_mutant('m1', missingFile)],
        const <String, String>{},
        const <String, String>{},
      )!;
      final looked = cachedTypechecks(root, cache, <Mutant>[
        _mutant('m1', missingFile),
      ]);
      expect(looked.valid, isTrue);
      expect(looked.hits.keys, equals(<String>{'m1'}));
      expect(looked.missing, isEmpty);
    });

    test('cachedTypechecks validates fingerprint, source content and keys', () {
      final dir = _tempDir('mutator_types_cached_');
      final root = dir.path;
      _write(dir, 'lib/a.dart', 'const a = 1;\n');
      final aFile = _norm(p.join(root, 'lib/a.dart'));
      final m1 = _mutant('m1', aFile);
      final m2 = _mutant('m2', aFile);
      final m3 = _mutant('m3', aFile);
      final cache = storeTypechecks(
        root,
        <TypecheckInputs>[
          _inputs(files: const <String>['lib/a.dart']),
        ],
        <Mutant>[m1, m2],
        const <String, String>{'m1': 'error: bad'},
        const <String, String>{'m2': 'equivalent: x'},
      )!;

      expect(cachedTypechecks(root, null, <Mutant>[m1, m2]).valid, isFalse);
      final tampered = TypecheckCache(
        inputs: cache.inputs,
        fingerprint: 'wrong',
        results: cache.results,
      );
      final invalid = cachedTypechecks(root, tampered, <Mutant>[m1, m2]);
      expect(invalid.valid, isFalse);
      expect(invalid.hits, isEmpty);
      expect(invalid.missing, hasLength(2));

      final valid = cachedTypechecks(root, cache, <Mutant>[m1, m2, m3]);
      expect(valid.valid, isTrue);
      expect(valid.hits.keys.toSet(), equals(<String>{'m1', 'm2'}));
      expect(valid.hits['m1']!.error, equals('error: bad'));
      expect(
        valid.missing.map((Mutant m) => m.key).toList(),
        equals(<String>['m3']),
      );

      // A result recorded for different file content is ignored.
      final changedSource = TypecheckCache(
        inputs: cache.inputs,
        fingerprint: typeInputHash(root, cache.inputs)!,
        results: <String, TypecheckCacheEntry>{
          'm1': TypecheckCacheEntry(
            source: 'different',
            error: cache.results['m1']!.error,
          ),
        },
      );
      final sourceMismatch = cachedTypechecks(root, changedSource, <Mutant>[
        m1,
      ]);
      expect(sourceMismatch.valid, isTrue);
      expect(sourceMismatch.hits, isEmpty);
      expect(sourceMismatch.missing, hasLength(1));

      // Changing the source file invalidates the cached fingerprint.
      _write(dir, 'lib/a.dart', 'const a = 2;\n');
      final afterEdit = cachedTypechecks(root, cache, <Mutant>[m1, m2]);
      expect(afterEdit.valid, isFalse);
      expect(afterEdit.hits, isEmpty);
      expect(afterEdit.missing, hasLength(2));
    });

    test('cache equality is sensitive to every field', () {
      final dir = _tempDir('mutator_types_equality_');
      final root = dir.path;
      final fingerprint = typeInputHash(root, _inputs())!;
      final base = TypecheckCache(
        inputs: _inputs(files: const <String>['a.dart']),
        fingerprint: fingerprint,
        results: <String, TypecheckCacheEntry>{
          'a': const TypecheckCacheEntry(source: 's', error: 'e'),
        },
      );
      expect(
        base ==
            TypecheckCache(
              inputs: _inputs(files: const <String>['b.dart']),
              fingerprint: fingerprint,
              results: base.results,
            ),
        isFalse,
      );
      expect(
        base ==
            TypecheckCache(
              inputs: base.inputs,
              fingerprint: 'other',
              results: base.results,
            ),
        isFalse,
      );
      expect(
        base ==
            TypecheckCache(
              inputs: base.inputs,
              fingerprint: fingerprint,
              results: const <String, TypecheckCacheEntry>{},
            ),
        isFalse,
      );
      expect(
        base ==
            TypecheckCache(
              inputs: base.inputs,
              fingerprint: fingerprint,
              results: <String, TypecheckCacheEntry>{
                'b': const TypecheckCacheEntry(source: 's', error: 'e'),
              },
            ),
        isFalse,
      );
      expect(
        base ==
            TypecheckCache(
              inputs: base.inputs,
              fingerprint: fingerprint,
              results: <String, TypecheckCacheEntry>{
                'a': const TypecheckCacheEntry(source: 's', error: 'other'),
              },
            ),
        isFalse,
      );
      expect(
        base ==
            TypecheckCache(
              inputs: base.inputs,
              fingerprint: fingerprint,
              results: base.results,
            ),
        isTrue,
      );
      expect(
        const TypecheckCacheEntry(source: 's') ==
            const TypecheckCacheEntry(source: 's'),
        isTrue,
      );
      expect(
        const TypecheckCacheEntry(source: 's').hashCode,
        equals(const TypecheckCacheEntry(source: 's').hashCode),
      );
    });

    test('cache JSON decodes inputs without searches', () {
      final dir = _tempDir('mutator_types_json_');
      final fingerprint = typeInputHash(dir.path, _inputs())!;
      final cache = TypecheckCache.fromJson(<String, Object?>{
        'inputs': <String, Object?>{
          'files': <String>['a.dart'],
          'directories': <Object?>[],
          'directoryChecks': <Object?>[],
        },
        'fingerprint': fingerprint,
        'results': <String, Object?>{},
      });
      expect(cache.inputs.files, equals(<String>['a.dart']));
      expect(cache.inputs.searches, isEmpty);
      expect(cache.results, isEmpty);
    });

    test(
      'storeTypechecks drops invalid previous cache and merges valid inputs',
      () {
        final dir = _tempDir('mutator_store_tc_');
        File(p.join(dir.path, 'a.dart')).writeAsStringSync('int a = 1;');
        File(p.join(dir.path, 'b.dart')).writeAsStringSync('int b = 2;');
        final inputsA = _inputs(files: <String>['a.dart']);
        final inputsB = _inputs(files: <String>['b.dart']);

        final stale = TypecheckCache(
          inputs: inputsA,
          fingerprint: 'wrong-fingerprint',
          results: <String, TypecheckCacheEntry>{
            'old': const TypecheckCacheEntry(source: 's', error: 'err'),
          },
        );
        final dropped = storeTypechecks(
          dir.path,
          <TypecheckInputs>[inputsB],
          const <Mutant>[],
          const <String, String>{},
          const <String, String>{},
          stale,
        )!;
        expect(dropped.results, isEmpty);
        expect(dropped.inputs.files, equals(<String>['b.dart']));

        final validPrev = storeTypechecks(
          dir.path,
          <TypecheckInputs>[inputsA],
          <Mutant>[_mutant('k1', 'a.dart')],
          const <String, String>{'k1': 'err1'},
          const <String, String>{},
        )!;
        final merged = storeTypechecks(
          dir.path,
          <TypecheckInputs>[inputsB],
          <Mutant>[_mutant('k2', 'b.dart')],
          const <String, String>{},
          const <String, String>{},
          validPrev,
        )!;
        expect(merged.results.keys, containsAll(<String>['k1', 'k2']));
        expect(merged.inputs.files, equals(<String>['a.dart', 'b.dart']));
      },
    );
  });
}
