import 'dart:collection';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/cache/coverage_cache.dart';
import 'package:mutator_dart/src/cache/snapshot_store.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide TestLocation;

const String _root = '/p';
const Position _pos = Position(line: 1, column: 0);
const Location _loc = Location(start: _pos, end: _pos);
const Range _range = Range(start: 0, end: 1);

Mutant _mutant(
  String key,
  String scopeId, {
  String file = '$_root/src/a.dart',
  String hash = 'h',
  String? ignored,
}) => Mutant(
  key: key,
  file: file,
  mutator: 'StringLiteral',
  range: _range,
  location: _loc,
  original: '"x"',
  replacement: '""',
  scope: Scope(id: scopeId, hash: hash, range: _range, location: _loc),
  ignored: ignored,
);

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
  range: _range,
  location: _loc,
  refs: refs,
  declares: declares,
  pure: pure,
  initializationHash: initializationHash,
);

SourceInfo _source({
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

CliSnapshot _snapshot({
  String toolVersion = 'v',
  String envHash = 'e',
  List<MutantResult> results = const <MutantResult>[],
  List<TestInfo> tests = const <TestInfo>[],
  Map<String, Object?> extra = const <String, Object?>{},
}) => CliSnapshot(
  toolVersion: toolVersion,
  envHash: envHash,
  results: results,
  tests: tests,
  extra: extra,
);

DryRunResult _dry({
  List<TestInfo> tests = const <TestInfo>[],
  Map<String, List<String>> coverage = const <String, List<String>>{},
  Set<String> staticKeys = const <String>{},
  Map<String, int> hits = const <String, int>{},
  Map<String, TestLocation> index = const <String, TestLocation>{},
  Map<String, Set<String>> staticByFile = const <String, Set<String>>{},
  Map<String, List<String>> deps = const <String, List<String>>{},
  Map<String, List<SpawnedCommand>>? spawns,
  Map<String, List<String>>? reads,
  Map<String, List<String>>? env,
  Map<String, List<String>>? sourceCoverage,
  Set<String>? sourceCoverageIncomplete,
}) => DryRunResult(
  tests: tests,
  coverage: coverage,
  staticKeys: staticKeys,
  failed: const <String>[],
  hits: hits,
  index: index,
  staticByFile: staticByFile,
  deps: deps,
  spawns: spawns,
  reads: reads,
  env: env,
  sourceCoverage: sourceCoverage,
  sourceCoverageIncomplete: sourceCoverageIncomplete,
);

Map<String, String> _testFilesOf(CliSnapshot snapshot) => <String, String>{
  for (final entry
      in (snapshot.extra['testFiles'] as Map<Object?, Object?>).entries)
    entry.key! as String: entry.value! as String,
};

CliSnapshot _observedSnapshot() => _snapshot(
  tests: <TestInfo>[
    for (final name in const <String>['a', 'b', 'c'])
      TestInfo(id: 'test/${name}_test.dart#t', fingerprint: 'f', durationMs: 1),
  ],
  extra: <String, Object?>{
    'testFiles': <String, Object?>{
      for (final name in const <String>['a', 'b', 'c'])
        'test/${name}_test.dart': 'h',
    },
    'index': <String, Object?>{
      for (final name in const <String>['a', 'b', 'c'])
        'test/${name}_test.dart#t': <String, Object?>{
          'module': 'test/${name}_test.dart',
          'taskId': 't',
        },
    },
    'staticByFile': <String, Object?>{},
    'deps': <String, Object?>{
      for (final name in const <String>['a', 'b', 'c'])
        'test/${name}_test.dart': <String>['src/a.dart'],
    },
    'hits': <String, Object?>{},
    'scopes': <String, Object?>{
      'src/a.dart': <String, Object?>{
        'identity': <String, Object?>{'hash': 'before'},
      },
    },
    'sourceCoverage': <String, Object?>{
      'src/a.dart#identity': <String>[
        'test/a_test.dart#t',
        'test/c_test.dart#t',
      ],
    },
    'sourceCoverageIncomplete': <String>['test/c_test.dart#t'],
  },
);

String? Function(String from, String specifier) _resolveAgainst(
  Map<String, SourceInfo> sources,
) => (String from, String specifier) {
  final target = p.normalize(p.join(p.dirname(from), specifier));
  return sources.containsKey(target) ? target : null;
};

void main() {
  group('scopeTable', () {
    test(
      'records top-level declarations and omits empty initialization hashes',
      () {
        final sources = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(
            scopes: <Scope>[
              _scope(
                '<top:000001>',
                hash: 'h1',
                declares: const <String>['x'],
                pure: true,
                initializationHash: 'init',
              ),
              _scope('fn', hash: 'h2'),
              _scope(
                '<top:000002>',
                hash: 'h3',
                declares: const <String>[],
                pure: null,
                initializationHash: '',
              ),
            ],
          ),
        };
        expect(
          scopeTable(_root, sources),
          equals(<String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:000001>': <String, Object?>{
                'hash': 'h1',
                'declares': const <String>['x'],
                'pure': true,
                'initializationHash': 'init',
              },
              'fn': <String, Object?>{'hash': 'h2'},
              '<top:000002>': <String, Object?>{
                'hash': 'h3',
                'declares': const <String>[],
                'pure': false,
              },
            },
          }),
        );
      },
    );
  });

  group('statementsReordered', () {
    ScopeEntry entry({
      String hash = 'h',
      List<String>? declares,
      bool? pure,
      String? init,
    }) => ScopeEntry(
      hash: hash,
      declares: declares,
      pure: pure,
      initializationHash: init,
    );

    test(
      'detects reordered statements and bindings present in both versions',
      () {
        final before = <ScopeEntry>[
          entry(declares: const <String>['A'], init: 'i1'),
          entry(declares: const <String>['B'], init: 'i2'),
        ];
        expect(statementsReordered(before, before), isFalse);
        final reordered = <ScopeEntry>[
          entry(declares: const <String>['B'], init: 'i2'),
          entry(declares: const <String>['A'], init: 'i1'),
        ];
        expect(statementsReordered(before, reordered), isTrue);
        final movedBinding = <ScopeEntry>[
          entry(declares: const <String>['B', 'A'], init: 'i2'),
          entry(declares: const <String>['A'], init: 'i9'),
        ];
        expect(statementsReordered(before, movedBinding), isTrue);
      },
    );

    test('ignores edited initializers and inserted statements when relative order is kept', () {
      final before = <ScopeEntry>[
        entry(declares: const <String>['A'], init: 'i1'),
        entry(declares: const <String>['B'], init: 'i2'),
      ];
      expect(
        statementsReordered(before, <ScopeEntry>[
          entry(declares: const <String>['A'], init: 'newI1'),
          entry(declares: const <String>['B'], init: 'i2'),
        ]),
        isFalse,
      );
      expect(
        statementsReordered(before, <ScopeEntry>[
          entry(declares: const <String>['A'], init: 'i1'),
          entry(declares: const <String>['C'], init: 'i3'),
          entry(declares: const <String>['B'], init: 'i2'),
        ]),
        isFalse,
      );
      final splitBefore = <ScopeEntry>[
        entry(declares: const <String>['A', 'B'], init: 'i1'),
      ];
      final splitAfter = <ScopeEntry>[
        entry(declares: const <String>['A'], init: 'iA'),
        entry(declares: const <String>['B'], init: 'iB'),
      ];
      expect(statementsReordered(splitBefore, splitAfter), isFalse);
    });

    test('skips entries without initialization hashes', () {
      final before = <ScopeEntry>[
        entry(hash: 'h1'),
        entry(declares: const <String>['A'], init: 'i1'),
        entry(declares: const <String>['B'], init: 'i2'),
      ];
      final after = <ScopeEntry>[
        entry(hash: 'h2'),
        entry(declares: const <String>['B'], init: 'i2'),
        entry(declares: const <String>['A'], init: 'i1'),
      ];
      expect(statementsReordered(before, after), isTrue);
    });

    test('scope entries compare and stringify deterministically', () {
      expect(
        entry(declares: const <String>['A'], init: 'i'),
        equals(entry(declares: const <String>['A'], init: 'i')),
      );
      expect(
        entry(declares: const <String>['A']).hashCode,
        equals(entry(declares: const <String>['A']).hashCode),
      );
      expect(entry(declares: const <String>['A']).toString(), contains('A'));
      expect(ScopeEntry.fromMap(<String, Object?>{}).hash, isEmpty);
      expect(ScopeEntry(hash: 'x').hashCode, isA<int>());
    });
  });

  group('planDryRun', () {
    test('an edited scope without mutants re-collects observed and incomplete tests', () {
      final previous = _observedSnapshot();
      final m = _mutant('unused', 'identity');
      final sources = <String, SourceInfo>{
        m.file: _source(scopes: <Scope>[m.scope]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: _testFilesOf(previous),
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(
        plan,
        equals(
          DryRunPlan.partial(
            files: const <String>['test/a_test.dart', 'test/c_test.dart'],
            stale: const <String>[],
            impacted: const <String>[],
            affectedTests: const <String>[
              'test/a_test.dart#t',
              'test/c_test.dart#t',
            ],
          ),
        ),
      );
      expect(plan.all, isFalse);
      expect(plan.toJson(), containsPair('all', false));
      expect(
        plan.toJson()['affectedTests'],
        equals(const <String>['test/a_test.dart#t', 'test/c_test.dart#t']),
      );
      expect(
        const DryRunPlan.all().toJson(),
        equals(<String, Object?>{'all': true}),
      );
      expect(const DryRunPlan.all().toString(), contains('all'));
      expect(plan.toString(), contains('files'));
      final noAffected = DryRunPlan.partial(
        files: const <String>['a'],
        stale: const <String>['s'],
        impacted: const <String>['i'],
      );
      expect(noAffected.toJson().containsKey('affectedTests'), isFalse);
      expect(noAffected.hashCode, isA<int>());
      expect(const DryRunPlan.all().hashCode, isA<int>());
      expect(
        noAffected,
        equals(
          DryRunPlan.partial(
            files: const <String>['a'],
            stale: const <String>['s'],
            impacted: const <String>['i'],
          ),
        ),
      );
      expect(
        noAffected,
        isNot(
          equals(
            DryRunPlan.partial(
              files: const <String>['a'],
              stale: const <String>['s'],
              impacted: const <String>['i'],
              affectedTests: const <String>['t'],
            ),
          ),
        ),
      );
      expect(
        noAffected,
        isNot(
          equals(
            DryRunPlan.partial(
              files: const <String>['a', 'b'],
              stale: const <String>['s'],
              impacted: const <String>['i'],
            ),
          ),
        ),
      );
      expect(
        noAffected,
        isNot(
          equals(
            DryRunPlan.partial(
              files: const <String>['b'],
              stale: const <String>['s'],
              impacted: const <String>['i'],
            ),
          ),
        ),
      );
    });

    test('a new source file has no historical dependencies and re-collects all E2Es', () {
      final previous = _observedSnapshot();
      final added = _mutant('new', 'newFunction', file: '$_root/src/new.dart');
      final before = _mutant('old', 'identity', hash: 'before');
      final sources = <String, SourceInfo>{
        before.file: _source(scopes: <Scope>[before.scope]),
        added.file: _source(scopes: <Scope>[added.scope]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: _testFilesOf(previous),
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(
        plan.files,
        equals(const <String>[
          'test/a_test.dart',
          'test/b_test.dart',
          'test/c_test.dart',
        ]),
      );
      expect(plan.stale, equals(plan.files));
      expect(plan.impacted, isEmpty);
    });

    test('a new function in a known source keeps all historical dependents as candidates', () {
      final previous = _observedSnapshot();
      final before = _mutant('old', 'identity', hash: 'before');
      final added = _mutant('new', 'newFunction');
      final sources = <String, SourceInfo>{
        before.file: _source(scopes: <Scope>[before.scope, added.scope]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: _testFilesOf(previous),
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(
        plan,
        equals(
          DryRunPlan.partial(
            files: const <String>[
              'test/a_test.dart',
              'test/b_test.dart',
              'test/c_test.dart',
            ],
            stale: const <String>[
              'test/a_test.dart',
              'test/b_test.dart',
              'test/c_test.dart',
            ],
            impacted: const <String>[],
          ),
        ),
      );
    });

    test('a scope holding only ignored mutants is not treated as changed', () {
      final previous = _snapshot(
        results: <MutantResult>[
          MutantResult(
            key: 'i1',
            file: '$_root/src/a.dart',
            scopeId: 'onlyIgnored',
            scopeHash: 'h',
            status: MutantStatus.ignored,
            killedBy: const <String>[],
            coveredBy: const <String>[],
          ),
        ],
        tests: const <TestInfo>[
          TestInfo(id: 'test/a_test.dart#t', fingerprint: 'f', durationMs: 1),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'x'},
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['src/a.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': <String, Object?>{
            'src/a.dart': <String, Object?>{
              'onlyIgnored': <String, Object?>{'hash': 'h'},
            },
          },
        },
      );
      final m = _mutant('i1', 'onlyIgnored', ignored: 'arid: logging');
      final sources = <String, SourceInfo>{
        m.file: _source(scopes: <Scope>[m.scope]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'x'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(
        plan,
        equals(
          DryRunPlan.partial(
            files: const <String>[],
            stale: const <String>[],
            impacted: const <String>[],
          ),
        ),
      );
    });

    test(
      'returns all for missing/invalid previous snapshots or no scope table',
      () {
        final previous = _observedSnapshot();
        final sources = <String, SourceInfo>{};
        expect(
          planDryRun(
            root: _root,
            previous: null,
            valid: true,
            testFiles: _testFilesOf(previous),
            sources: sources,
            resolve: _resolveAgainst(sources),
          ),
          equals(const DryRunPlan.all()),
        );
        expect(
          planDryRun(
            root: _root,
            previous: previous,
            valid: false,
            testFiles: _testFilesOf(previous),
            sources: sources,
            resolve: _resolveAgainst(sources),
          ),
          equals(const DryRunPlan.all()),
        );
        final noScopes = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          },
        );
        expect(
          planDryRun(
            root: _root,
            previous: noScopes,
            valid: true,
            testFiles: const <String, String>{'test/a_test.dart': 'h'},
            sources: sources,
            resolve: _resolveAgainst(sources),
          ),
          equals(const DryRunPlan.all()),
        );
      },
    );

    test('empty scope table and no changes yield an empty partial plan', () {
      final previous = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'scopes': <String, Object?>{},
        },
      );
      expect(
        planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: const <String, SourceInfo>{},
          resolve: (String from, String specifier) => null,
        ),
        equals(
          DryRunPlan.partial(
            files: const <String>[],
            stale: const <String>[],
            impacted: const <String>[],
          ),
        ),
      );
    });

    test('changed test file hash re-collects only that test file', () {
      final previous = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'old',
            'test/b_test.dart': 'h',
            'test/removed_test.dart': 'h',
          },
          'scopes': <String, Object?>{},
        },
      );
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{
          'test/a_test.dart': 'new',
          'test/b_test.dart': 'h',
        },
        sources: const <String, SourceInfo>{},
        resolve: (String from, String specifier) => null,
      );
      expect(
        plan,
        equals(
          DryRunPlan.partial(
            files: const <String>['test/a_test.dart'],
            stale: const <String>[],
            impacted: const <String>[],
          ),
        ),
      );
    });

    test('editing a pure top-level table follows names into covered readers and helpers', () {
      final prevScopes = <String, Object?>{
        'lib/table.dart': <String, Object?>{
          '<top:aaaaaa>': <String, Object?>{
            'hash': 'old',
            'declares': <String>['TABLE'],
            'pure': true,
            'initializationHash': 'init1',
          },
        },
        'lib/reader.dart': <String, Object?>{
          'readTable': <String, Object?>{'hash': 'rh'},
        },
      };
      final previous = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 'test/a_test.dart#t', fingerprint: 'f', durationMs: 1),
          TestInfo(id: 'test/b_test.dart#t', fingerprint: 'f', durationMs: 1),
          TestInfo(
            id: 'test/helper_test.dart#t',
            fingerprint: 'f',
            durationMs: 1,
          ),
        ],
        results: <MutantResult>[
          MutantResult(
            key: 'm1',
            file: '$_root/lib/reader.dart',
            scopeId: 'readTable',
            scopeHash: 'rh',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['test/a_test.dart#t'],
          ),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'h',
            'test/b_test.dart': 'h',
            'test/helper_test.dart': 'h',
          },
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
            'test/b_test.dart#t': <String, Object?>{
              'module': 'test/b_test.dart',
              'taskId': 't',
            },
            'test/helper_test.dart#t': <String, Object?>{
              'module': 'test/helper_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/reader.dart'],
            'test/b_test.dart': <String>['test/helper.dart'],
            'test/helper_test.dart': <String>['test/helper.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': prevScopes,
        },
      );
      final table = _scope(
        '<top:aaaaaa>',
        hash: 'new',
        refs: const <String>['seed'],
        declares: const <String>['TABLE'],
        pure: true,
        initializationHash: 'init2',
      );
      final reader = _scope(
        'readTable',
        hash: 'rh',
        refs: const <String>['TABLE'],
      );
      final sources = <String, SourceInfo>{
        '$_root/lib/table.dart': _source(scopes: <Scope>[table]),
        '$_root/lib/reader.dart': _source(
          scopes: <Scope>[reader],
          imports: const <ImportBinding>[
            ImportBinding(local: '*', imported: '*', source: 'table.dart'),
          ],
        ),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: _testFilesOf(previous),
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(plan.files, equals(const <String>['test/a_test.dart']));
      expect(plan.stale, isEmpty);
      expect(
        plan.impacted,
        equals(const <String>['$_root/lib/reader.dart#readTable']),
      );
      expect(plan.affectedTests, isNull);
    });

    test('editing a pure top-level table invalidates non-mutated importers through disk scan', () {
      final dir = Directory.systemTemp.createTempSync('plan_dry_helper_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = dir.path;
      final tablePath = p.join(root, 'lib', 'table.dart');
      final helperPath = p.join(root, 'test', 'helper.dart');
      File(helperPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync("import '../lib/table.dart' show TABLE;\n");
      File(tablePath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('const TABLE = 1;\n');
      final previous = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 'test/a_test.dart#t', fingerprint: 'f', durationMs: 1),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['test/helper.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/table.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'old',
                'declares': <String>['TABLE'],
                'pure': true,
                'initializationHash': 'i1',
              },
            },
          },
        },
      );
      final table = _scope(
        '<top:aaaaaa>',
        hash: 'new',
        declares: const <String>['TABLE'],
        pure: true,
        initializationHash: 'i2',
      );
      final sources = <String, SourceInfo>{
        tablePath: _source(scopes: <Scope>[table]),
      };
      final plan = planDryRun(
        root: root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: (String from, String specifier) {
          final target = p.normalize(p.join(p.dirname(from), specifier));
          return target == tablePath ? target : null;
        },
      );
      expect(plan.files, equals(const <String>['test/a_test.dart']));
      expect(plan.stale, equals(const <String>['test/a_test.dart']));
      expect(plan.impacted, isEmpty);
    });

    test('re-exports propagate names through mutated barrels and invalidate helper re-exports', () {
      final dir = Directory.systemTemp.createTempSync('plan_dry_reexport_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final root = dir.path;
      final tablePath = p.join(root, 'lib', 'table.dart');
      final barrelPath = p.join(root, 'lib', 'barrel.dart');
      final helperPath = p.join(root, 'test', 'helper.dart');
      File(barrelPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync("export 'table.dart' show TABLE;\n");
      File(helperPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync("import '../lib/barrel.dart' show TABLE;\n");
      File(tablePath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('const TABLE = 1;\n');
      final previous = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 'test/a_test.dart#t', fingerprint: 'f', durationMs: 1),
        ],
        results: <MutantResult>[
          MutantResult(
            key: 'mr',
            file: barrelPath,
            scopeId: 'readTable',
            scopeHash: 'rh',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['test/a_test.dart#t'],
          ),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['test/helper.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/table.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'old',
                'declares': <String>['TABLE'],
                'pure': true,
                'initializationHash': 'i1',
              },
            },
            'lib/barrel.dart': <String, Object?>{
              'readTable': <String, Object?>{'hash': 'rh'},
            },
          },
        },
      );
      final table = _scope(
        '<top:aaaaaa>',
        hash: 'new',
        declares: const <String>['TABLE'],
        pure: true,
        initializationHash: 'i2',
      );
      final reader = _scope(
        'readTable',
        hash: 'rh',
        refs: const <String>['TABLE'],
      );
      final sources = <String, SourceInfo>{
        tablePath: _source(scopes: <Scope>[table]),
        barrelPath: _source(
          scopes: <Scope>[reader],
          reexports: const <ImportBinding>[
            ImportBinding(
              local: 'TABLE',
              imported: 'TABLE',
              source: 'table.dart',
            ),
          ],
        ),
      };
      final plan = planDryRun(
        root: root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: (String from, String specifier) {
          final target = p.normalize(p.join(p.dirname(from), specifier));
          return sources.containsKey(target) ? target : null;
        },
      );
      expect(plan.files, contains('test/a_test.dart'));
      expect(plan.impacted, contains('$barrelPath#readTable'));
    });

    test(
      'statement reordering and module load order changes invalidate loaders',
      () {
        final previous = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'hits': <String, Object?>{},
            'moduleLoads': <String, Object?>{
              'lib/a.dart': <String>['a.dart', 'b.dart'],
            },
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                '<top:111111>': <String, Object?>{
                  'hash': 'h1',
                  'declares': <String>['A'],
                  'pure': true,
                  'initializationHash': 'i1',
                },
                '<top:222222>': <String, Object?>{
                  'hash': 'h2',
                  'declares': <String>['B'],
                  'pure': true,
                  'initializationHash': 'i2',
                },
              },
            },
          },
        );
        final a = _scope(
          '<top:111111>',
          hash: 'h1',
          declares: const <String>['A'],
          pure: true,
          initializationHash: 'i1',
        );
        final b = _scope(
          '<top:222222>',
          hash: 'h2',
          declares: const <String>['B'],
          pure: true,
          initializationHash: 'i2',
        );
        final reordered = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(
            scopes: <Scope>[b, a],
            loads: const <String>['a.dart', 'b.dart'],
          ),
        };
        final plan = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: reordered,
          resolve: _resolveAgainst(reordered),
        );
        expect(plan.files, equals(const <String>['test/a_test.dart']));
        expect(plan.stale, equals(const <String>['test/a_test.dart']));

        final loadChanged = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(
            scopes: <Scope>[a, b],
            loads: const <String>['b.dart', 'a.dart'],
          ),
        };
        final loadPlan = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: loadChanged,
          resolve: _resolveAgainst(loadChanged),
        );
        expect(loadPlan.stale, equals(const <String>['test/a_test.dart']));

        final same = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(
            scopes: <Scope>[a, b],
            loads: const <String>['a.dart', 'b.dart'],
          ),
        };
        expect(
          planDryRun(
            root: _root,
            previous: previous,
            valid: true,
            testFiles: const <String, String>{'test/a_test.dart': 'h'},
            sources: same,
            resolve: _resolveAgainst(same),
          ),
          equals(
            DryRunPlan.partial(
              files: const <String>[],
              stale: const <String>[],
              impacted: const <String>[],
            ),
          ),
        );
      },
    );

    test('callback edits invalidate only impure top-level scopes with changed initialization hashes', () {
      CliSnapshot snapshotFor({
        required String hash,
        required bool pure,
        required String init,
      }) => _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': hash,
                'declares': <String>[],
                'pure': pure,
                'initializationHash': init,
              },
            },
          },
        },
      );

      final impureBefore = snapshotFor(hash: 'same', pure: false, init: 'old');
      final impureAfter = _source(
        scopes: <Scope>[
          _scope(
            '<top:aaaaaa>',
            hash: 'same',
            declares: const <String>[],
            pure: false,
            initializationHash: 'new',
          ),
        ],
      );
      final changed = planDryRun(
        root: _root,
        previous: impureBefore,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: <String, SourceInfo>{'$_root/lib/a.dart': impureAfter},
        resolve: _resolveAgainst(<String, SourceInfo>{
          '$_root/lib/a.dart': impureAfter,
        }),
      );
      expect(changed.stale, equals(const <String>['test/a_test.dart']));

      final impureSame = _source(
        scopes: <Scope>[
          _scope(
            '<top:aaaaaa>',
            hash: 'same',
            declares: const <String>[],
            pure: false,
            initializationHash: 'old',
          ),
        ],
      );
      expect(
        planDryRun(
          root: _root,
          previous: impureBefore,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: <String, SourceInfo>{'$_root/lib/a.dart': impureSame},
          resolve: _resolveAgainst(<String, SourceInfo>{
            '$_root/lib/a.dart': impureSame,
          }),
        ).stale,
        isEmpty,
      );

      final pureBefore = snapshotFor(hash: 'same', pure: true, init: 'old');
      final pureAfter = _source(
        scopes: <Scope>[
          _scope(
            '<top:aaaaaa>',
            hash: 'same',
            declares: const <String>[],
            pure: true,
            initializationHash: 'new',
          ),
        ],
      );
      expect(
        planDryRun(
          root: _root,
          previous: pureBefore,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: <String, SourceInfo>{'$_root/lib/a.dart': pureAfter},
          resolve: _resolveAgainst(<String, SourceInfo>{
            '$_root/lib/a.dart': pureAfter,
          }),
        ).stale,
        isEmpty,
      );
    });

    test(
      'edited functions re-collect covering and static-loading test files',
      () {
        final previous = _snapshot(
          results: <MutantResult>[
            MutantResult(
              key: 'm',
              file: '$_root/lib/a.dart',
              scopeId: 'fn',
              scopeHash: 'old',
              status: MutantStatus.survived,
              killedBy: const <String>[],
              coveredBy: const <String>['test/a_test.dart#t'],
            ),
          ],
          extra: <String, Object?>{
            'testFiles': <String, Object?>{
              'test/a_test.dart': 'h',
              'test/static_test.dart': 'h',
            },
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{
              'test/static_test.dart': <String>['m'],
            },
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'hits': <String, Object?>{},
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'fn': <String, Object?>{'hash': 'old'},
              },
            },
          },
        );
        final fnNow = _scope('fn', hash: 'new');
        final sources = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(scopes: <Scope>[fnNow]),
        };
        final plan = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{
            'test/a_test.dart': 'h',
            'test/static_test.dart': 'h',
          },
          sources: sources,
          resolve: _resolveAgainst(sources),
        );
        expect(
          plan.files,
          equals(const <String>['test/a_test.dart', 'test/static_test.dart']),
        );
        expect(plan.stale, isEmpty);
        expect(plan.affectedTests, isNull);
      },
    );

    test(
      'removed scopes re-collect with coverage and invalidate without it',
      () {
        final previousWithCoverage = _snapshot(
          results: <MutantResult>[
            MutantResult(
              key: 'm',
              file: '$_root/lib/a.dart',
              scopeId: 'gone',
              scopeHash: 'h',
              status: MutantStatus.survived,
              killedBy: const <String>[],
              coveredBy: const <String>['test/a_test.dart#t'],
            ),
          ],
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'hits': <String, Object?>{},
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'gone': <String, Object?>{'hash': 'h'},
              },
            },
          },
        );
        final empty = <String, SourceInfo>{'$_root/lib/a.dart': _source()};
        final coveredPlan = planDryRun(
          root: _root,
          previous: previousWithCoverage,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: empty,
          resolve: _resolveAgainst(empty),
        );
        expect(coveredPlan.files, equals(const <String>['test/a_test.dart']));
        expect(coveredPlan.stale, isEmpty);

        final noCoverage = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'gone': <String, Object?>{'hash': 'h'},
              },
            },
          },
        );
        final stalePlan = planDryRun(
          root: _root,
          previous: noCoverage,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: empty,
          resolve: _resolveAgainst(empty),
        );
        expect(stalePlan.files, equals(const <String>['test/a_test.dart']));
        expect(stalePlan.stale, equals(const <String>['test/a_test.dart']));
      },
    );

    test('removed top-level statements follow purity and new functions honor coverage mode', () {
      final previous = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'h',
                'declares': <String>['X'],
                'pure': false,
                'initializationHash': 'i',
              },
            },
          },
        },
      );
      final empty = <String, SourceInfo>{'$_root/lib/a.dart': _source()};
      final removedImpure = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: empty,
        resolve: _resolveAgainst(empty),
      );
      expect(removedImpure.stale, equals(const <String>['test/a_test.dart']));

      final newScope = _scope('fresh', hash: 'h');
      final sources = <String, SourceInfo>{
        '$_root/lib/a.dart': _source(scopes: <Scope>[newScope]),
      };
      final noSourceCov = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'scopes': <String, Object?>{'lib/a.dart': <String, Object?>{}},
        },
      );
      expect(
        planDryRun(
          root: _root,
          previous: noSourceCov,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: sources,
          resolve: _resolveAgainst(sources),
        ),
        equals(
          DryRunPlan.partial(
            files: const <String>[],
            stale: const <String>[],
            impacted: const <String>[],
          ),
        ),
      );
      final withSourceCov = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'scopes': <String, Object?>{'lib/a.dart': <String, Object?>{}},
          'sourceCoverage': <String, Object?>{},
        },
      );
      final newPlan = planDryRun(
        root: _root,
        previous: withSourceCov,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(newPlan.stale, equals(const <String>['test/a_test.dart']));
    });

    test(
      'owns filters owned mutants while observed source coverage still counts',
      () {
        final previous = _snapshot(
          results: <MutantResult>[
            MutantResult(
              key: 'other',
              file: '$_root/lib/a.dart',
              scopeId: 'fn',
              scopeHash: 'old',
              status: MutantStatus.survived,
              killedBy: const <String>[],
              coveredBy: const <String>['test/a_test.dart#t'],
            ),
          ],
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'fn': <String, Object?>{'hash': 'old'},
              },
            },
          },
        );
        final fnNow = _scope('fn', hash: 'new');
        final sources = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(scopes: <Scope>[fnNow]),
        };
        final notOwned = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: sources,
          resolve: _resolveAgainst(sources),
          owns: (String key) => false,
        );
        expect(notOwned.stale, equals(const <String>['test/a_test.dart']));

        final owned = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: sources,
          resolve: _resolveAgainst(sources),
          owns: (String key) => key == 'other',
        );
        expect(owned.files, equals(const <String>['test/a_test.dart']));
        expect(owned.stale, isEmpty);

        final observed = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            'sourceCoverage': <String, Object?>{
              'lib/a.dart#fn': <String>['test/a_test.dart#t'],
            },
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'fn': <String, Object?>{'hash': 'old'},
              },
            },
          },
        );
        final observedPlan = planDryRun(
          root: _root,
          previous: observed,
          valid: true,
          testFiles: const <String, String>{'test/a_test.dart': 'h'},
          sources: sources,
          resolve: _resolveAgainst(sources),
          owns: (String key) => false,
        );
        expect(observedPlan.files, equals(const <String>['test/a_test.dart']));
        expect(
          observedPlan.affectedTests,
          equals(const <String>['test/a_test.dart#t']),
        );
      },
    );

    test(
      'source coverage incomplete and loader fallback filter dependencies',
      () {
        final previous = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{
              'test/a_test.dart': 'h',
              'test/b_test.dart': 'h',
              'test/c_test.dart': 'h',
            },
            'index': <String, Object?>{
              'test/a_test.dart#t': <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 't',
              },
              'test/b_test.dart#t': <String, Object?>{
                'module': 'test/b_test.dart',
                'taskId': 't',
              },
              'test/c_test.dart#t': <String, Object?>{
                'module': 'test/c_test.dart',
                'taskId': 't',
              },
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/a.dart'],
              'test/b_test.dart': <String>['lib/other.dart'],
            },
            'sourceCoverage': <String, Object?>{
              'lib/a.dart#identity': <String>['test/a_test.dart#t'],
            },
            'sourceCoverageIncomplete': <String>[
              'test/a_test.dart#t',
              'test/b_test.dart#t',
              'test/c_test.dart#t',
            ],
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                'identity': <String, Object?>{'hash': 'old'},
              },
            },
          },
        );
        final now = _scope('identity', hash: 'new');
        final sources = <String, SourceInfo>{
          '$_root/lib/a.dart': _source(scopes: <Scope>[now]),
        };
        final plan = planDryRun(
          root: _root,
          previous: previous,
          valid: true,
          testFiles: const <String, String>{
            'test/a_test.dart': 'h',
            'test/b_test.dart': 'h',
            'test/c_test.dart': 'h',
          },
          sources: sources,
          resolve: _resolveAgainst(sources),
        );
        expect(plan.files, equals(const <String>['test/a_test.dart']));
        expect(plan.stale, isEmpty);
        expect(
          plan.affectedTests,
          equals(const <String>['test/a_test.dart#t']),
        );
      },
    );

    test('impure top-level edits invalidate loaders and fall back to all tests without loaders', () {
      final previous = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'h',
            'test/removed_test.dart': 'h',
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
            'test/removed_test.dart': <String>['lib/a.dart'],
          },
          'sourceCoverage': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'old',
                'declares': <String>[],
                'pure': false,
                'initializationHash': 'i',
              },
            },
          },
        },
      );
      final top = _scope(
        '<top:aaaaaa>',
        hash: 'new',
        declares: const <String>[],
        pure: false,
        initializationHash: 'i2',
      );
      final sources = <String, SourceInfo>{
        '$_root/lib/a.dart': _source(scopes: <Scope>[top]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(plan.files, equals(const <String>['test/a_test.dart']));
      expect(plan.stale, equals(const <String>['test/a_test.dart']));

      final noLoaders = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'h',
            'test/b_test.dart': 'h',
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{},
          'sourceCoverage': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'old',
                'declares': <String>[],
                'pure': false,
                'initializationHash': 'i',
              },
            },
          },
        },
      );
      final fallback = planDryRun(
        root: _root,
        previous: noLoaders,
        valid: true,
        testFiles: const <String, String>{
          'test/a_test.dart': 'h',
          'test/b_test.dart': 'h',
        },
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(
        fallback.stale,
        equals(const <String>['test/a_test.dart', 'test/b_test.dart']),
      );
    });

    test('pure top-level edits follow readers without coverage and with covered non-simple scopes', () {
      CliSnapshot tableSnapshot({
        List<MutantResult> results = const <MutantResult>[],
      }) => _snapshot(
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'index': <String, Object?>{
            'test/a_test.dart#t': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 't',
            },
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/reader.dart', 'lib/table.dart'],
          },
          'hits': <String, Object?>{},
          'scopes': <String, Object?>{
            'lib/table.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{
                'hash': 'old',
                'declares': <String>['TABLE'],
                'pure': true,
                'initializationHash': 'i1',
              },
            },
            'lib/reader.dart': <String, Object?>{
              'suite>case': <String, Object?>{'hash': 'rh'},
            },
          },
        },
      );
      final table = _scope(
        '<top:aaaaaa>',
        hash: 'new',
        declares: const <String>['TABLE'],
        pure: true,
        initializationHash: 'i2',
      );
      final reader = _scope(
        'suite>case',
        hash: 'rh',
        refs: const <String>['TABLE'],
      );
      final sources = <String, SourceInfo>{
        '$_root/lib/table.dart': _source(scopes: <Scope>[table]),
        '$_root/lib/reader.dart': _source(
          scopes: <Scope>[reader],
          imports: const <ImportBinding>[
            ImportBinding(local: '*', imported: '*', source: 'table.dart'),
          ],
        ),
      };
      final uncovered = planDryRun(
        root: _root,
        previous: tableSnapshot(),
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(uncovered.files, equals(const <String>['test/a_test.dart']));
      expect(uncovered.stale, equals(const <String>['test/a_test.dart']));
      expect(uncovered.impacted, isEmpty);

      final covered = planDryRun(
        root: _root,
        previous: tableSnapshot(
          results: <MutantResult>[
            MutantResult(
              key: 'm',
              file: '$_root/lib/reader.dart',
              scopeId: 'suite>case',
              scopeHash: 'rh',
              status: MutantStatus.survived,
              killedBy: const <String>[],
              coveredBy: const <String>['test/a_test.dart#t'],
            ),
          ],
        ),
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      expect(covered.files, equals(const <String>['test/a_test.dart']));
      expect(covered.stale, isEmpty);
      expect(
        covered.impacted,
        equals(const <String>['$_root/lib/reader.dart#suite>case']),
      );
    });

    test('missing purity on top-level scopes is treated as impure in both directions', () {
      final previous = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              '<top:aaaaaa>': <String, Object?>{'hash': 'old'},
            },
          },
        },
      );
      final updated = _source(
        scopes: <Scope>[
          _scope(
            '<top:aaaaaa>',
            hash: 'new',
            declares: const <String>['X'],
            pure: true,
            initializationHash: 'i2',
          ),
        ],
      );
      final changed = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: <String, SourceInfo>{'$_root/lib/a.dart': updated},
        resolve: _resolveAgainst(<String, SourceInfo>{
          '$_root/lib/a.dart': updated,
        }),
      );
      expect(changed.files, equals(const <String>['test/a_test.dart']));
      expect(changed.stale, equals(const <String>['test/a_test.dart']));

      final emptyPrevious = _snapshot(
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          },
          'scopes': <String, Object?>{'lib/a.dart': <String, Object?>{}},
        },
      );
      final newTop = _source(
        scopes: <Scope>[
          _scope('<top:bbbbbb>', hash: 'new', declares: const <String>[]),
        ],
      );
      final added = planDryRun(
        root: _root,
        previous: emptyPrevious,
        valid: true,
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        sources: <String, SourceInfo>{'$_root/lib/a.dart': newTop},
        resolve: _resolveAgainst(<String, SourceInfo>{
          '$_root/lib/a.dart': newTop,
        }),
      );
      expect(added.files, equals(const <String>['test/a_test.dart']));
      expect(added.stale, equals(const <String>['test/a_test.dart']));
    });

    test(
      'invalidation without source coverage or loaders touches no test files',
      () {
        final previous = _snapshot(
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'h'},
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              'test/a_test.dart': <String>['lib/other.dart'],
            },
            'scopes': <String, Object?>{
              'lib/a.dart': <String, Object?>{
                '<top:aaaaaa>': <String, Object?>{
                  'hash': 'old',
                  'declares': <String>[],
                  'pure': false,
                  'initializationHash': 'i',
                },
              },
            },
          },
        );
        final changed = _source(
          scopes: <Scope>[
            _scope(
              '<top:aaaaaa>',
              hash: 'new',
              declares: const <String>[],
              pure: false,
              initializationHash: 'i2',
            ),
          ],
        );
        expect(
          planDryRun(
            root: _root,
            previous: previous,
            valid: true,
            testFiles: const <String, String>{'test/a_test.dart': 'h'},
            sources: <String, SourceInfo>{'$_root/lib/a.dart': changed},
            resolve: _resolveAgainst(<String, SourceInfo>{
              '$_root/lib/a.dart': changed,
            }),
          ),
          equals(
            DryRunPlan.partial(
              files: const <String>[],
              stale: const <String>[],
              impacted: const <String>[],
            ),
          ),
        );
      },
    );
  });

  group('testFileHashes with run-time inputs', () {
    late Directory dir;
    late String root;
    late List<String> files;

    Map<String, String> hashes(TestInputs inputs) => testFileHashes(
      root,
      files,
      const <String, List<String>>{},
      <String>{},
      inputs,
    );

    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('mutator_inputs_');
      root = dir.path;
      files = <String>['test/a_test.dart', 'test/b_test.dart'];
      Directory(p.join(root, 'test')).createSync();
      Directory(p.join(root, 'fixtures', 'cases')).createSync(recursive: true);
      File(p.join(root, 'test', 'a_test.dart')).writeAsStringSync('a');
      File(p.join(root, 'test', 'b_test.dart')).writeAsStringSync('b');
      File(p.join(root, 'fixtures', 'data.json')).writeAsStringSync('{"n":1}');
    });

    tearDownAll(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('a file a test read changes only that test file hash', () {
      final reads = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/data.json'],
      };
      final before = hashes(TestInputs(reads: reads));
      File(p.join(root, 'fixtures', 'data.json')).writeAsStringSync('{"n":2}');
      final after = hashes(TestInputs(reads: reads));
      expect(after['test/a_test.dart'], isNot(before['test/a_test.dart']));
      expect(after['test/b_test.dart'], equals(before['test/b_test.dart']));
    });

    test(
      'a read directory is keyed on entries and a missing file on absence',
      () {
        final reads = <String, List<String>>{
          'test/a_test.dart': <String>[
            'fixtures/cases',
            'fixtures/missing.json',
          ],
        };
        final before = hashes(TestInputs(reads: reads));
        File(p.join(root, 'fixtures', 'cases', 'one.txt'))
            .writeAsStringSync('');
        final added = hashes(TestInputs(reads: reads));
        expect(added['test/a_test.dart'], isNot(before['test/a_test.dart']));
        File(p.join(root, 'fixtures', 'missing.json')).writeAsStringSync('');
        expect(
          hashes(TestInputs(reads: reads))['test/a_test.dart'],
          isNot(added['test/a_test.dart']),
        );
      },
    );

    test('an environment variable a test read is keyed on its value, unset included', () {
      final env = <String, List<String>>{
        'test/a_test.dart': <String>['API_URL'],
      };
      final unset = hashes(
        TestInputs(env: env, environment: const <String, String?>{}),
      );
      final set = hashes(
        TestInputs(
          env: env,
          environment: const <String, String?>{'API_URL': 'http://a'},
        ),
      );
      expect(set['test/a_test.dart'], isNot(unset['test/a_test.dart']));
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{'API_URL': 'http://b'},
          ),
        )['test/a_test.dart'],
        isNot(set['test/a_test.dart']),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'API_URL': 'http://a',
              'OTHER': 'x',
            },
          ),
        ),
        equals(set),
      );
    });

    test('listing every variable keys on the whole environment except per-shell ones', () {
      final env = <String, List<String>>{
        'test/a_test.dart': <String>['*'],
      };
      final base = hashes(
        TestInputs(
          env: env,
          environment: const <String, String?>{
            'A': '1',
            'PWD': '/x',
            'SHLVL': '1',
          },
        ),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '1',
              'PWD': '/y',
              'SHLVL': '2',
              'OLDPWD': '/z',
            },
          ),
        ),
        equals(base),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '2',
              'PWD': '/x',
              'SHLVL': '1',
            },
          ),
        )['test/a_test.dart'],
        isNot(base['test/a_test.dart']),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '1',
              'B': '',
              'PWD': '/x',
            },
          ),
        )['test/a_test.dart'],
        isNot(base['test/a_test.dart']),
      );
    });

    test('listing every variable leaves out per-job GitHub Actions values unless read by name', () {
      Map<String, String?> job(String id) => <String, String?>{
        'A': '1',
        'CI': 'true',
        'GITHUB_RUN_ID': id,
        'GITHUB_ARTIFACTS': '/tmp/artifacts_$id',
        'GITHUB_ARTIFACTS_LIST': '/tmp/artifacts_list_$id',
        'GITHUB_ENV': '/tmp/set_env_$id',
        'RUNNER_TRACKING_ID': id,
        'ACTIONS_RUNTIME_TOKEN': id,
        'INVOCATION_ID': id,
        'HCA_CLOUD_PROVIDER': id == '1' ? 'azure' : 'aws',
        if (id == '1') 'SGX_AESM_ADDR': '1',
      };
      final listed = <String, List<String>>{
        'test/a_test.dart': <String>['*'],
      };
      expect(
        hashes(TestInputs(env: listed, environment: job('2'))),
        equals(hashes(TestInputs(env: listed, environment: job('1')))),
      );
      for (final other in const <Map<String, String?>>[
        <String, String?>{'GITHUB_REF': 'refs/heads/b'},
        <String, String?>{'GITHUB_EVENT_NAME': 'push'},
        <String, String?>{'RUNNER_OS': 'macOS'},
        <String, String?>{'GITHUB_CUSTOM': '1'},
        <String, String?>{'GITHUB_SHA': 'abc'},
      ]) {
        expect(
          hashes(
            TestInputs(
              env: listed,
              environment: <String, String?>{...job('1'), ...other},
            ),
          ),
          isNot(equals(hashes(TestInputs(env: listed, environment: job('1'))))),
        );
      }
      final written = <String, List<String>>{
        'test/a_test.dart': <String>['GITHUB_ARTIFACTS', 'GITHUB_ENV'],
      };
      expect(
        hashes(TestInputs(env: written, environment: job('2'))),
        equals(hashes(TestInputs(env: written, environment: job('1')))),
      );
      expect(
        hashes(
          TestInputs(env: written, environment: const <String, String?>{}),
        ),
        isNot(equals(hashes(TestInputs(env: written, environment: job('1'))))),
      );
      final named = <String, List<String>>{
        'test/a_test.dart': <String>['*', 'GITHUB_RUN_ID'],
      };
      expect(
        hashes(
          TestInputs(env: named, environment: job('2')),
        )['test/a_test.dart'],
        isNot(
          hashes(
            TestInputs(env: named, environment: job('1')),
          )['test/a_test.dart'],
        ),
      );
    });

    test('a recursive directory read is keyed on every descendant', () {
      Directory(p.join(root, 'fixtures', 'tree', 'sub'))
          .createSync(recursive: true);
      final plain = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/tree'],
      };
      final recursive = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/tree$RECURSIVE_READ'],
      };
      final beforePlain = hashes(TestInputs(reads: plain));
      final beforeRecursive = hashes(TestInputs(reads: recursive));
      File(p.join(root, 'fixtures', 'tree', 'sub', 'nested.txt'))
          .writeAsStringSync('');
      expect(hashes(TestInputs(reads: plain)), equals(beforePlain));
      expect(
        hashes(TestInputs(reads: recursive))['test/a_test.dart'],
        isNot(beforeRecursive['test/a_test.dart']),
      );
    });

    test('a recursive read follows directory symlinks and stops at cycles', () {
      Directory(p.join(root, 'fixtures', 'sym_tree')).createSync();
      Directory(p.join(root, 'fixtures', 'sym_target')).createSync();
      Link(p.join(root, 'fixtures', 'sym_tree', 'link'))
          .createSync('../sym_target');
      Link(p.join(root, 'fixtures', 'sym_target', 'up')).createSync('..');
      final reads = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/sym_tree$RECURSIVE_READ'],
      };
      final before = hashes(TestInputs(reads: reads));
      File(p.join(root, 'fixtures', 'sym_target', 'new.case'))
          .writeAsStringSync('');
      expect(
        hashes(TestInputs(reads: reads))['test/a_test.dart'],
        isNot(before['test/a_test.dart']),
      );
    });

    test(
      'recursive listings descend into nested real and symlinked directories',
      () {
        Directory(p.join(root, 'fixtures', 'deep_real', 'a', 'b'))
            .createSync(recursive: true);
        Directory(p.join(root, 'fixtures', 'deep_link_src', 'a', 'b'))
            .createSync(recursive: true);
        Directory(p.join(root, 'fixtures', 'deep_link_tree'))
            .createSync(recursive: true);
        Link(p.join(root, 'fixtures', 'deep_link_tree', 'lnk'))
            .createSync('../deep_link_src');
        final realReads = <String, List<String>>{
          'test/a_test.dart': <String>['fixtures/deep_real$RECURSIVE_READ'],
        };
        final beforeReal = hashes(TestInputs(reads: realReads));
        File(p.join(root, 'fixtures', 'deep_real', 'a', 'b', 'deep.txt'))
            .writeAsStringSync('');
        expect(
          hashes(TestInputs(reads: realReads))['test/a_test.dart'],
          isNot(beforeReal['test/a_test.dart']),
        );
        final linkReads = <String, List<String>>{
          'test/a_test.dart': <String>[
            'fixtures/deep_link_tree$RECURSIVE_READ',
          ],
        };
        final beforeLink = hashes(TestInputs(reads: linkReads));
        File(p.join(root, 'fixtures', 'deep_link_src', 'a', 'b', 'link.txt'))
            .writeAsStringSync('');
        expect(
          hashes(TestInputs(reads: linkReads))['test/a_test.dart'],
          isNot(beforeLink['test/a_test.dart']),
        );
      },
    );

    test('symlinks to the project root are shown relative to that root', () {
      final other = Directory.systemTemp.createTempSync('mutator_inputs_c_');
      addTearDown(() => other.deleteSync(recursive: true));
      Directory(p.join(other.path, 'test')).createSync(recursive: true);
      File(p.join(other.path, 'test', 'a_test.dart')).writeAsStringSync('a');
      Directory(p.join(root, 'root_link_tree')).createSync();
      Link(p.join(root, 'root_link_tree', 'up')).createSync(root);
      Directory(p.join(other.path, 'root_link_tree')).createSync();
      Link(p.join(other.path, 'root_link_tree', 'up')).createSync(other.path);
      final hashA = hashes(
        TestInputs(
          reads: const <String, List<String>>{
            'test/a_test.dart': <String>['root_link_tree'],
          },
        ),
      )['test/a_test.dart'];
      final hashB = testFileHashes(
        other.path,
        const <String>['test/a_test.dart'],
        const <String, List<String>>{},
        const <String>{},
        TestInputs(
          reads: const <String, List<String>>{
            'test/a_test.dart': <String>['root_link_tree'],
          },
        ),
      )['test/a_test.dart'];
      expect(hashA, equals(hashB));
    });

    test(
      'retargeting a symlink between two visited directories changes the key',
      () {
        Directory(p.join(root, 'fixtures', 'alias', 'a'))
            .createSync(recursive: true);
        Directory(p.join(root, 'fixtures', 'alias', 'b'))
            .createSync(recursive: true);
        File(p.join(root, 'fixtures', 'alias', 'a', 'x')).writeAsStringSync('');
        File(p.join(root, 'fixtures', 'alias', 'b', 'y')).writeAsStringSync('');
        final linkPath = p.join(root, 'fixtures', 'alias', 'link');
        final link = Link(linkPath)..createSync('a');
        final reads = <String, List<String>>{
          'test/a_test.dart': <String>['fixtures/alias$RECURSIVE_READ'],
        };
        final before = hashes(TestInputs(reads: reads));
        link.deleteSync();
        Link(linkPath).createSync('b');
        expect(
          hashes(TestInputs(reads: reads))['test/a_test.dart'],
          isNot(before['test/a_test.dart']),
        );
      },
    );

    test('the project root directory is keyed on its entries', () {
      for (final read in <String>['.', '.$RECURSIVE_READ']) {
        final reads = <String, List<String>>{
          'test/a_test.dart': <String>[read],
        };
        final before = hashes(TestInputs(reads: reads));
        File(p.join(root, 'root-${read.length}.case')).writeAsStringSync('');
        expect(
          hashes(TestInputs(reads: reads))['test/a_test.dart'],
          isNot(before['test/a_test.dart']),
        );
      }
    });

    test(
      'directory keys follow entry types and ignore node_modules and .mutator',
      () {
        Directory(p.join(root, 'fixtures', 'typed', 'deep'))
            .createSync(recursive: true);
        File(p.join(root, 'fixtures', 'typed', 'deep', 'x'))
            .writeAsStringSync('');
        for (final read in <String>[
          'fixtures/typed',
          'fixtures/typed$RECURSIVE_READ',
        ]) {
          final reads = <String, List<String>>{
            'test/a_test.dart': <String>[read],
          };
          final target = read == 'fixtures/typed'
              ? p.join(root, 'fixtures', 'typed', 'deep')
              : p.join(root, 'fixtures', 'typed', 'deep', 'x');
          final before = hashes(TestInputs(reads: reads));
          Directory(p.join(root, 'fixtures', 'typed', 'node_modules', '.vite'))
              .createSync(recursive: true);
          Directory(p.join(root, 'fixtures', 'typed', 'deep', '.mutator'))
              .createSync(recursive: true);
          expect(hashes(TestInputs(reads: reads)), equals(before));
          final wasDirectory = read == 'fixtures/typed';
          final targetEntity = FileSystemEntity.typeSync(
            target,
            followLinks: false,
          );
          if (targetEntity == FileSystemEntityType.directory) {
            Directory(target).deleteSync(recursive: true);
          } else if (targetEntity != FileSystemEntityType.notFound) {
            File(target).deleteSync();
          }
          if (wasDirectory) {
            File(target).writeAsStringSync('');
          } else {
            Directory(target).createSync();
          }
          expect(
            hashes(TestInputs(reads: reads))['test/a_test.dart'],
            isNot(before['test/a_test.dart']),
          );
          final deep = p.join(root, 'fixtures', 'typed', 'deep');
          final deepType = FileSystemEntity.typeSync(deep, followLinks: false);
          if (deepType == FileSystemEntityType.directory) {
            Directory(deep).deleteSync(recursive: true);
          } else if (deepType == FileSystemEntityType.file) {
            File(deep).deleteSync();
          }
          Directory(deep).createSync();
          File(p.join(deep, 'x')).writeAsStringSync('');
        }
      },
    );

    test(
      'literal backslash and double-star names are not separators or markers',
      () {
        Directory(p.join(root, 'fixtures', 'slash', 'a'))
            .createSync(recursive: true);
        final slashPath = p.join(root, 'fixtures', 'slash', 'a', 'b');
        File(slashPath).writeAsStringSync('');
        final recursive = <String, List<String>>{
          'test/a_test.dart': <String>['fixtures/slash$RECURSIVE_READ'],
        };
        final before = hashes(TestInputs(reads: recursive));
        File(slashPath).deleteSync();
        File(p.join(root, 'fixtures', 'slash', 'a\\b')).writeAsStringSync('');
        expect(
          hashes(TestInputs(reads: recursive))['test/a_test.dart'],
          isNot(before['test/a_test.dart']),
        );
        final literal = <String, List<String>>{
          'test/a_test.dart': <String>['fixtures/slash/**'],
        };
        final literalPath = p.join(root, 'fixtures', 'slash', '**');
        File(literalPath).writeAsStringSync('1');
        final one = hashes(TestInputs(reads: literal));
        File(literalPath).writeAsStringSync('2');
        expect(
          hashes(TestInputs(reads: literal))['test/a_test.dart'],
          isNot(one['test/a_test.dart']),
        );
      },
    );

    test('file contents are keyed on bytes apart from directory and missing markers', () {
      final blob = p.join(root, 'fixtures', 'blob.bin');
      File(blob).writeAsBytesSync(<int>[0x80]);
      final reads = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/blob.bin'],
      };
      final before = hashes(TestInputs(reads: reads));
      File(blob).writeAsBytesSync(<int>[0x81]);
      expect(
        hashes(TestInputs(reads: reads))['test/a_test.dart'],
        isNot(before['test/a_test.dart']),
      );
      final markerReads = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/marker'],
      };
      final missing = hashes(TestInputs(reads: markerReads));
      File(p.join(root, 'fixtures', 'marker'))
          .writeAsStringSync('\u0000missing');
      expect(
        hashes(TestInputs(reads: markerReads))['test/a_test.dart'],
        isNot(missing['test/a_test.dart']),
      );
    });

    test('dangling symlinks are listed distinctly and become valid when their target appears', () {
      Directory(p.join(root, 'fixtures', 'dead_tree')).createSync();
      final target = p.join(root, 'fixtures', 'appears_later');
      Link(p.join(root, 'fixtures', 'dead_tree', 'dangling'))
          .createSync(target);
      final reads = <String, List<String>>{
        'test/a_test.dart': <String>['fixtures/dead_tree$RECURSIVE_READ'],
      };
      final before = hashes(TestInputs(reads: reads));
      File(target).writeAsStringSync('x');
      expect(
        hashes(TestInputs(reads: reads))['test/a_test.dart'],
        isNot(before['test/a_test.dart']),
      );
    });

    test('self-referential symlinks are shown relative to a location-independent root', () {
      final other = Directory.systemTemp.createTempSync('mutator_inputs_b_');
      addTearDown(() => other.deleteSync(recursive: true));
      Directory(p.join(other.path, 'test')).createSync();
      File(p.join(other.path, 'test', 'a_test.dart')).writeAsStringSync('a');
      String makeTree(String base) {
        final tree = p.join(base, 'self');
        Directory(tree).createSync(recursive: true);
        Link(p.join(tree, 'root')).createSync(tree);
        return tree;
      }

      final treeA = makeTree(root);
      final treeB = makeTree(other.path);
      final aReads = <String, List<String>>{
        'test/a_test.dart': <String>[p.relative(treeA, from: root)],
      };
      final bReads = <String, List<String>>{
        'test/a_test.dart': <String>[p.relative(treeB, from: other.path)],
      };
      final hashA = hashes(TestInputs(reads: aReads))['test/a_test.dart'];
      final hashB = testFileHashes(
        other.path,
        const <String>['test/a_test.dart'],
        const <String, List<String>>{},
        const <String>{},
        TestInputs(reads: bReads),
      )['test/a_test.dart'];
      expect(hashA, equals(hashB));
    });

    test('listing every variable keys on npm configuration, not per-invocation npm variables', () {
      final env = <String, List<String>>{
        'test/a_test.dart': <String>['*'],
      };
      final base = hashes(
        TestInputs(
          env: env,
          environment: const <String, String?>{
            'A': '1',
            'npm_config_feature': 'x',
            'npm_lifecycle_event': 'test',
            'npm_package_version': '1.0.0',
            'VITEST_WORKER_ID': '1',
          },
        ),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '1',
              'npm_config_feature': 'x',
              'npm_lifecycle_event': 'mutate',
              'npm_package_version': '1.0.1',
              'VITEST_WORKER_ID': '2',
            },
          ),
        ),
        equals(base),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '1',
              'npm_config_feature': 'y',
              'npm_lifecycle_event': 'test',
              'npm_package_version': '1.0.0',
              'VITEST_WORKER_ID': '1',
            },
          ),
        )['test/a_test.dart'],
        isNot(base['test/a_test.dart']),
      );
      expect(
        hashes(
          TestInputs(
            env: env,
            environment: const <String, String?>{
              'A': '1',
              'npm_config_feature': 'x',
              'npm_lifecycle_event': 'test',
              'npm_package_version': '1.0.0',
              'VITEST_WORKER_ID': '1',
              'VITEST_MODE': 'x',
            },
          ),
        )['test/a_test.dart'],
        isNot(base['test/a_test.dart']),
      );
    });

    test('without run-time inputs the hash is unchanged', () {
      expect(
        hashes(
          const TestInputs(
            reads: <String, List<String>>{},
            env: <String, List<String>>{},
          ),
        ),
        equals(
          testFileHashes(
            root,
            files,
            const <String, List<String>>{},
            const <String>{},
          ),
        ),
      );
    });

    test('deps hash non-mutated helpers, skip mutated sources, and default to the process environment', () {
      File(p.join(root, 'test', 'dep_test.dart')).writeAsStringSync('dep');
      File(p.join(root, 'fixtures', 'helper.dart')).writeAsStringSync('1');
      File(p.join(root, 'fixtures', 'mutated.dart')).writeAsStringSync('1');
      Map<String, String> depHashes() => testFileHashes(
        root,
        const <String>['test/dep_test.dart', 'test/missing_test.dart'],
        const <String, List<String>>{
          'test/dep_test.dart': <String>[
            'fixtures/helper.dart',
            'fixtures/mutated.dart',
            'fixtures/missing_helper.dart',
          ],
        },
        const <String>{'fixtures/mutated.dart'},
        const TestInputs(
          env: <String, List<String>>{
            'test/dep_test.dart': <String>['*'],
          },
        ),
      );
      final before = depHashes();
      File(p.join(root, 'fixtures', 'mutated.dart')).writeAsStringSync('2');
      expect(depHashes(), equals(before));
      File(p.join(root, 'fixtures', 'helper.dart')).writeAsStringSync('2');
      expect(
        depHashes()['test/dep_test.dart'],
        isNot(before['test/dep_test.dart']),
      );
      expect(
        depHashes()['test/missing_test.dart'],
        equals(before['test/missing_test.dart']),
      );
    });
  });

  group('mergeDryRun', () {
    final root = '/project';
    final command = SpawnedCommand(
      argv: const <String>['git', 'status'],
      cwd: root,
    );
    Map<String, Object?> commandJson() => <String, Object?>{
      'argv': <String>['git', 'status'],
      'cwd': root,
    };

    test('merges partial re-collection with preserved snapshot entries', () {
      final previous = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'old', durationMs: 1),
          TestInfo(id: 't2', fingerprint: 'old', durationMs: 1),
          TestInfo(id: 't3', fingerprint: 'old', durationMs: 1),
          TestInfo(id: 't_missing', fingerprint: 'old', durationMs: 1),
        ],
        results: <MutantResult>[
          MutantResult(
            key: 'k1',
            file: '$root/lib/a.dart',
            scopeId: 's1',
            scopeHash: 'h1',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['t1', 't2'],
          ),
          MutantResult(
            key: 'k2',
            file: '$root/lib/b.dart',
            scopeId: 's2',
            scopeHash: 'h2',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['t2'],
          ),
          MutantResult(
            key: 'k3',
            file: '$root/lib/c.dart',
            scopeId: 's3',
            scopeHash: 'h3',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['t3'],
          ),
          MutantResult(
            key: 'k5',
            file: '$root/lib/a.dart',
            scopeId: 's1',
            scopeHash: 'h1',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['t1'],
          ),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'old',
            'test/b_test.dart': 'h',
            'test/c_test.dart': 'h',
          },
          'index': <String, Object?>{
            't1': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 'a',
            },
            't2': <String, Object?>{
              'module': 'test/b_test.dart',
              'taskId': 'b',
              'projectName': 'p',
            },
            't3': <String, Object?>{
              'module': 'test/c_test.dart',
              'taskId': 'c',
            },
          },
          'staticByFile': <String, Object?>{
            'test/a_test.dart': <String>['k1'],
            'test/b_test.dart': <String>['k2', 'dead'],
            'test/c_test.dart': <String>['k3'],
          },
          'deps': <String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
            'test/b_test.dart': <String>['lib/b.dart'],
            'test/c_test.dart': <String>['lib/c.dart'],
          },
          'reads': <String, Object?>{
            'test/a_test.dart': <String>['old.txt'],
            'test/b_test.dart': <String>['b.txt'],
            'test/c_test.dart': <String>['c.txt'],
          },
          'env': <String, Object?>{
            'test/a_test.dart': <String>['OLD'],
            'test/b_test.dart': <String>['B'],
            'test/c_test.dart': <String>['C'],
          },
          'hits': <String, Object?>{'k1': 5, 'k2': 7, 'k3': 9, 'dead': 11},
          'spawns': <String, Object?>{
            't1': <Object?>[commandJson()],
            't2': <Object?>[commandJson()],
            't3': <Object?>[commandJson()],
          },
          'sourceCoverage': <String, Object?>{
            'lib/a.dart#s1': <String>['t1', 't2', 't3'],
            'lib/b.dart#s2': <String>['t2', 't3'],
          },
          'sourceCoverageIncomplete': <String>['t2', 't3'],
        },
      );
      final mutants = <Mutant>[
        _mutant('k1', 's1', file: '$root/lib/a.dart', hash: 'h1'),
        _mutant('k2', 's2', file: '$root/lib/b.dart', hash: 'h2'),
        _mutant('k3', 's3', file: '$root/lib/c.dart', hash: 'h3'),
        _mutant('k4', 's4', file: '$root/lib/a.dart', hash: 'h4'),
        _mutant('k5', 's1', file: '$root/lib/a.dart', hash: 'h1'),
      ];
      final dry = _dry(
        tests: const <TestInfo>[
          TestInfo(id: 't1_new', fingerprint: 'new', durationMs: 2),
        ],
        coverage: const <String, List<String>>{
          'k1': <String>['t1_new'],
          'k2': <String>['t1_new'],
        },
        staticByFile: const <String, Set<String>>{
          'test/a_test.dart': <String>{'k1'},
        },
        hits: const <String, int>{'k1': 3, 'k2': 9, 'k4': 4},
        index: <String, TestLocation>{
          't1_new': TestLocation(
            moduleId: p.join(root, 'test/a_test.dart'),
            taskId: 'a',
          ),
        },
        deps: const <String, List<String>>{
          'test/a_test.dart': <String>['lib/a_new.dart'],
        },
        spawns: <String, List<SpawnedCommand>>{
          't1_new': <SpawnedCommand>[command],
        },
        reads: const <String, List<String>>{
          'test/a_test.dart': <String>['new.txt'],
          'test/b_test.dart': <String>['stale-b.txt'],
        },
        env: const <String, List<String>>{
          'test/a_test.dart': <String>['NEW'],
        },
        sourceCoverage: const <String, List<String>>{
          'lib/a.dart#s1': <String>['t1_new', 't2'],
          'lib/c.dart#s3': <String>['t1_new'],
        },
        sourceCoverageIncomplete: const <String>{'t1_new'},
      );

      final merged = mergeDryRun(
        root: root,
        previous: previous,
        dry: dry,
        dryFiles: const <String>{'test/a_test.dart'},
        testFiles: const <String, String>{
          'test/a_test.dart': 'new',
          'test/b_test.dart': 'h',
          'test/c_test.dart': 'h',
        },
        mutants: mutants,
      );

      expect(
        merged.tests.map((TestInfo t) => t.id).toList(),
        equals(<String>['t1_new', 't2', 't3']),
      );
      expect(
        merged.index['t2'],
        equals(
          TestLocation(
            moduleId: '$root/test/b_test.dart',
            taskId: 'b',
            projectName: 'p',
          ),
        ),
      );
      expect(
        merged.index['t1_new'],
        equals(TestLocation(moduleId: '$root/test/a_test.dart', taskId: 'a')),
      );
      expect(
        merged.coverage,
        equals(<String, List<String>>{
          'k1': const <String>['t2', 't1_new'],
          'k2': const <String>['t2', 't1_new'],
          'k3': const <String>['t3'],
        }),
      );
      expect(
        merged.staticByFile,
        equals(<String, Set<String>>{
          'test/a_test.dart': const <String>{'k1'},
          'test/b_test.dart': const <String>{'k2'},
          'test/c_test.dart': const <String>{'k3'},
        }),
      );
      expect(merged.staticKeys, equals(<String>{'k1', 'k2', 'k3'}));
      expect(
        merged.deps,
        equals(<String, List<String>>{
          'test/a_test.dart': const <String>['lib/a_new.dart'],
          'test/b_test.dart': const <String>['lib/b.dart'],
          'test/c_test.dart': const <String>['lib/c.dart'],
        }),
      );
      expect(
        merged.reads,
        equals(<String, List<String>>{
          'test/a_test.dart': const <String>['new.txt'],
          'test/b_test.dart': const <String>['b.txt'],
          'test/c_test.dart': const <String>['c.txt'],
        }),
      );
      expect(
        merged.env,
        equals(<String, List<String>>{
          'test/a_test.dart': const <String>['NEW'],
          'test/b_test.dart': const <String>['B'],
          'test/c_test.dart': const <String>['C'],
        }),
      );
      expect(
        merged.hits,
        equals(<String, int>{'k1': 5, 'k2': 9, 'k3': 9, 'k4': 4}),
      );
      expect(
        merged.spawns.keys.toSet(),
        equals(<String>{'t1_new', 't2', 't3'}),
      );
      expect(
        merged.sourceCoverage,
        equals(<String, List<String>>{
          'lib/a.dart#s1': const <String>['t2', 't3', 't1_new'],
          'lib/b.dart#s2': const <String>['t2', 't3'],
          'lib/c.dart#s3': const <String>['t1_new'],
        }),
      );
      expect(
        merged.sourceCoverageIncomplete,
        equals(<String>{'t1_new', 't2', 't3'}),
      );
    });

    test('merges without a previous snapshot and filters dry reads/env to dry files', () {
      final dry = _dry(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'f', durationMs: 1),
        ],
        coverage: const <String, List<String>>{
          'k1': <String>['t1'],
          'empty': <String>[],
        },
        staticByFile: const <String, Set<String>>{
          'test/a_test.dart': <String>{'k1'},
        },
        hits: const <String, int>{'k1': 2},
        index: <String, TestLocation>{
          't1': TestLocation(
            moduleId: p.join(root, 'test/a_test.dart'),
            taskId: 't',
          ),
        },
        deps: const <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
        },
        spawns: <String, List<SpawnedCommand>>{
          't1': <SpawnedCommand>[command],
        },
        reads: const <String, List<String>>{
          'test/a_test.dart': <String>['a.txt'],
          'test/b_test.dart': <String>['b.txt'],
        },
        env: const <String, List<String>>{
          'test/a_test.dart': <String>['A'],
          'test/b_test.dart': <String>['B'],
        },
      );
      final merged = mergeDryRun(
        root: root,
        previous: null,
        dry: dry,
        dryFiles: const <String>{'test/a_test.dart'},
        testFiles: const <String, String>{
          'test/a_test.dart': 'h',
          'test/b_test.dart': 'h',
        },
        mutants: <Mutant>[
          _mutant('k1', 's1', file: '$root/lib/a.dart'),
          _mutant('empty', 's2', file: '$root/lib/a.dart'),
        ],
      );
      expect(merged.tests, equals(dry.tests));
      expect(
        merged.coverage,
        equals(<String, List<String>>{
          'k1': const <String>['t1'],
        }),
      );
      expect(merged.staticKeys, equals(<String>{'k1'}));
      expect(merged.hits, equals(<String, int>{'k1': 2}));
      expect(
        merged.reads,
        equals(<String, List<String>>{
          'test/a_test.dart': const <String>['a.txt'],
        }),
      );
      expect(
        merged.env,
        equals(<String, List<String>>{
          'test/a_test.dart': const <String>['A'],
        }),
      );
      expect(merged.spawns.keys, equals(<String>['t1']));
      expect(merged.sourceCoverage, isNull);
      expect(merged.sourceCoverageIncomplete, isNull);
    });

    test('tracks source coverage presence and marks dry tests incomplete when absent', () {
      final previous = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'f', durationMs: 1),
        ],
        extra: <String, Object?>{
          'index': <String, Object?>{
            't1': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 'a',
            },
          },
          'sourceCoverage': <String, Object?>{},
          'sourceCoverageIncomplete': <String>['t1'],
        },
      );
      final dry = _dry(
        tests: const <TestInfo>[
          TestInfo(id: 't2', fingerprint: 'f', durationMs: 1),
        ],
        index: <String, TestLocation>{
          't2': TestLocation(
            moduleId: p.join(root, 'test/b_test.dart'),
            taskId: 'b',
          ),
        },
      );
      final merged = mergeDryRun(
        root: root,
        previous: previous,
        dry: dry,
        dryFiles: const <String>{'test/b_test.dart'},
        testFiles: const <String, String>{
          'test/a_test.dart': 'h',
          'test/b_test.dart': 'h',
        },
        mutants: const <Mutant>[],
      );
      expect(merged.sourceCoverage, equals(const <String, List<String>>{}));
      expect(merged.sourceCoverageIncomplete, equals(<String>{'t1', 't2'}));
      expect(
        merged.tests.map((TestInfo t) => t.id).toList(),
        equals(<String>['t2', 't1']),
      );

      final withDryCoverage = mergeDryRun(
        root: root,
        previous: null,
        dry: _dry(
          tests: const <TestInfo>[
            TestInfo(id: 't3', fingerprint: 'f', durationMs: 1),
          ],
          sourceCoverage: const <String, List<String>>{
            'lib/a.dart#s': <String>['t3'],
          },
        ),
        dryFiles: const <String>{'test/a_test.dart'},
        testFiles: const <String, String>{'test/a_test.dart': 'h'},
        mutants: const <Mutant>[],
      );
      expect(
        withDryCoverage.sourceCoverage,
        equals(<String, List<String>>{
          'lib/a.dart#s': const <String>['t3'],
        }),
      );
      expect(
        withDryCoverage.sourceCoverageIncomplete,
        equals(const <String>{}),
      );
    });
  });

  group('kiri_check PBT invariants', () {
    const testModules = <String>[
      'test/a_test.dart',
      'test/b_test.dart',
      'test/c_test.dart',
      'test/d_test.dart',
    ];

    property('dry-run soundness: edited covered functions include covering and static loaders', () {
      forAll(
        combine4(
          constantFrom(const <String>['fn', 'outer>inner', 'run']),
          list(constantFrom(testModules), minLength: 1, maxLength: 4),
          list(constantFrom(testModules), maxLength: 3),
          boolean(),
        ),
        (tuple) {
          final scopeId = tuple.$1;
          final covered = tuple.$2.toSet().toList();
          final staticLoaders = tuple.$3.toSet().toList();
          final useObserved = tuple.$4;
          const source = 'lib/a.dart';
          final file = '$_root/$source';
          final coveredIds = <String>[
            for (final module in covered) '$module#t',
          ];
          final snapshot = _snapshot(
            tests: <TestInfo>[
              for (final module in testModules)
                TestInfo(id: '$module#t', fingerprint: 'f', durationMs: 1),
            ],
            results: <MutantResult>[
              MutantResult(
                key: 'm',
                file: file,
                scopeId: scopeId,
                scopeHash: 'old',
                status: MutantStatus.survived,
                killedBy: const <String>[],
                coveredBy: useObserved ? const <String>[] : coveredIds,
              ),
            ],
            extra: <String, Object?>{
              'testFiles': <String, Object?>{
                for (final module in testModules) module: 'h',
              },
              'index': <String, Object?>{
                for (final module in testModules)
                  '$module#t': <String, Object?>{
                    'module': module,
                    'taskId': 't',
                  },
              },
              'staticByFile': <String, Object?>{
                for (final module in staticLoaders) module: <String>['m'],
              },
              'deps': <String, Object?>{
                for (final module in testModules) module: <String>[source],
              },
              'hits': <String, Object?>{},
              'scopes': <String, Object?>{
                source: <String, Object?>{
                  scopeId: <String, Object?>{'hash': 'old'},
                },
              },
              if (useObserved)
                'sourceCoverage': <String, Object?>{
                  '$source#$scopeId': coveredIds,
                },
            },
          );
          final current = _source(
            scopes: <Scope>[_scope(scopeId, hash: 'new')],
          );
          final sources = <String, SourceInfo>{file: current};
          final plan = planDryRun(
            root: _root,
            previous: snapshot,
            valid: true,
            testFiles: <String, String>{
              for (final module in testModules) module: 'h',
            },
            sources: sources,
            resolve: _resolveAgainst(sources),
          );
          expect(plan.all, isFalse);
          for (final module in covered) {
            expect(plan.files, contains(module));
          }
          for (final module in staticLoaders) {
            expect(plan.files, contains(module));
          }
          if (useObserved) {
            expect(plan.affectedTests, equals(coveredIds.toList()..sort()));
          }
        },
        maxExamples: 80,
      );
    });

    property('dry-run soundness: editing an impure top-level statement stales every loader', () {
      forAll(
        combine2(
          list(constantFrom(testModules), minLength: 1, maxLength: 4),
          list(constantFrom(testModules), maxLength: 4),
        ),
        (tuple) {
          final loaderTests = tuple.$1.toSet().toList();
          final otherTests = tuple.$2.toSet().toList();
          final allTests = <String>{...loaderTests, ...otherTests}.toList();
          final previous = _snapshot(
            extra: <String, Object?>{
              'testFiles': <String, Object?>{
                for (final module in allTests) module: 'h',
              },
              'index': <String, Object?>{
                for (final module in allTests)
                  '$module#t': <String, Object?>{
                    'module': module,
                    'taskId': 't',
                  },
              },
              'staticByFile': <String, Object?>{},
              'deps': <String, Object?>{
                for (final module in loaderTests)
                  module: <String>['lib/a.dart'],
                for (final module in otherTests)
                  if (!loaderTests.contains(module))
                    module: <String>['lib/other.dart'],
              },
              'hits': <String, Object?>{},
              'scopes': <String, Object?>{
                'lib/a.dart': <String, Object?>{
                  '<top:aaaaaa>': <String, Object?>{
                    'hash': 'old',
                    'declares': <String>['X'],
                    'pure': false,
                    'initializationHash': 'i1',
                  },
                },
              },
            },
          );
          final top = _scope(
            '<top:aaaaaa>',
            hash: 'new',
            declares: const <String>['X'],
            pure: false,
            initializationHash: 'i2',
          );
          final sources = <String, SourceInfo>{
            '$_root/lib/a.dart': _source(scopes: <Scope>[top]),
          };
          final plan = planDryRun(
            root: _root,
            previous: previous,
            valid: true,
            testFiles: <String, String>{
              for (final module in allTests) module: 'h',
            },
            sources: sources,
            resolve: _resolveAgainst(sources),
          );
          for (final loader in loaderTests) {
            expect(plan.stale, contains(loader));
            expect(plan.files, contains(loader));
          }
          for (final module in otherTests) {
            if (!loaderTests.contains(module)) {
              expect(plan.stale, isNot(contains(module)));
            }
          }
        },
        maxExamples: 80,
      );
    });

    property('no-op stability: unchanged scopes, test hashes, and load order returns an empty partial plan', () {
      const scopeIds = <String>[
        '<top:aaaaaa>',
        '<top:bbbbbb>',
        'fn',
        'outer>inner',
      ];
      forAll(
        combine4(
          list(constantFrom(scopeIds), maxLength: 4),
          list(constantFrom(testModules), minLength: 0, maxLength: 4),
          list(constantFrom(const <String>['a.dart', 'b.dart']), maxLength: 3),
          boolean(),
        ),
        (tuple) {
          final rawIds = tuple.$1.toSet().toList();
          final testMods = tuple.$2.toSet().toList();
          final loads = tuple.$3.toSet().toList();
          final withSourceCoverage = tuple.$4;
          final scopes = <Scope>[
            for (final id in rawIds)
              if (id.startsWith('<top'))
                _scope(
                  id,
                  hash: 'h$id',
                  declares: const <String>['X'],
                  pure: id == '<top:aaaaaa>',
                  initializationHash: 'init$id',
                )
              else
                _scope(id, hash: 'h$id', refs: const <String>['X']),
          ];
          final info = _source(
            scopes: scopes,
            imports: const <ImportBinding>[
              ImportBinding(local: '*', imported: '*', source: 'dep.dart'),
            ],
            loads: loads,
          );
          final sources = <String, SourceInfo>{'$_root/lib/a.dart': info};
          final testFiles = <String, String>{
            for (final module in testMods) module: 'hash-$module',
          };
          final extra = <String, Object?>{
            'testFiles': <String, Object?>{
              for (final module in testMods) module: 'hash-$module',
            },
            'index': <String, Object?>{
              for (final module in testMods)
                '$module#t': <String, Object?>{'module': module, 'taskId': 't'},
            },
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{
              for (final module in testMods) module: <String>['lib/a.dart'],
            },
            'moduleLoads': <String, Object?>{'lib/a.dart': loads},
            'hits': <String, Object?>{},
            'scopes': scopeTable(_root, sources),
            if (withSourceCoverage)
              'sourceCoverage': <String, Object?>{
                'lib/a.dart#fn': <String>[
                  if (testMods.isNotEmpty) '${testMods.first}#t',
                ],
              },
          };
          final plan = planDryRun(
            root: _root,
            previous: _snapshot(extra: extra),
            valid: true,
            testFiles: testFiles,
            sources: sources,
            resolve: _resolveAgainst(sources),
          );
          expect(
            plan,
            equals(
              DryRunPlan.partial(
                files: const <String>[],
                stale: const <String>[],
                impacted: const <String>[],
              ),
            ),
          );
        },
        maxExamples: 100,
      );
    });

    property('mergeDryRun hit counts are monotonically non-decreasing', () {
      const keyPool = <String>['k1', 'k2', 'k3', 'k4'];
      final hitListArb = list(
        combine2(constantFrom(keyPool), integer(min: 0, max: 100)),
        maxLength: 4,
      );
      forAll(combine2(hitListArb, hitListArb), (tuple) {
        final previousHits = <String, int>{};
        for (final (key, value) in tuple.$1) {
          previousHits[key] = value;
        }
        final dryHits = <String, int>{};
        for (final (key, value) in tuple.$2) {
          dryHits[key] = value;
        }
        final alive = <String>{...previousHits.keys, ...dryHits.keys}.toList();
        final mutants = <Mutant>[
          for (final key in alive) _mutant(key, 's', file: '$_root/lib/a.dart'),
        ];
        final previous = _snapshot(
          results: const <MutantResult>[],
          extra: <String, Object?>{
            'testFiles': <String, Object?>{},
            'index': <String, Object?>{},
            'staticByFile': <String, Object?>{},
            'deps': <String, Object?>{},
            'hits': <String, Object?>{
              for (final entry in previousHits.entries) entry.key: entry.value,
            },
          },
        );
        final merged = mergeDryRun(
          root: _root,
          previous: previous,
          dry: _dry(hits: dryHits),
          dryFiles: const <String>{},
          testFiles: const <String, String>{},
          mutants: mutants,
        );
        for (final key in keyPool) {
          final previousValue = previousHits[key] ?? 0;
          expect(merged.hits[key] ?? 0, greaterThanOrEqualTo(previousValue));
          final dryValue = dryHits[key] ?? 0;
          expect(merged.hits[key] ?? 0, greaterThanOrEqualTo(dryValue));
        }
      }, maxExamples: 100);
    });
  });

  group('IncrementalCache TLA transition model', () {
    test('cache crash and resume schedules never reuse stale verdicts or publish partial snapshots', () {
      final queue = Queue<_CacheState>()..add(_CacheState.initial());
      final visited = <String>{};
      var crashStates = 0;
      var publishedStates = 0;
      while (queue.isNotEmpty) {
        final state = queue.removeFirst();
        if (!visited.add(state.key)) continue;
        _checkCacheInvariants(state);
        if (state.crashed) crashStates++;
        if (state.snapshot.isNotEmpty) publishedStates++;
        queue.addAll(_cacheSteps(state));
      }
      expect(visited.length, greaterThan(20));
      expect(crashStates, greaterThan(0));
      expect(publishedStates, greaterThan(0));
    });

    test('partial dry-run acceleration agrees with the no-stale-reuse transition invariant', () {
      // Model: version v1 is the unchanged source; v2 edits `fn` so any test
      // that loaded or covered it must be re-collected (and cannot reuse).
      const testA = 'test/a_test.dart';
      const testB = 'test/b_test.dart';
      final previous = _snapshot(
        results: <MutantResult>[
          MutantResult(
            key: 'm',
            file: '$_root/lib/a.dart',
            scopeId: 'fn',
            scopeHash: 'h1',
            status: MutantStatus.survived,
            killedBy: const <String>[],
            coveredBy: const <String>['$testA#t'],
          ),
        ],
        extra: <String, Object?>{
          'testFiles': <String, Object?>{testA: 'h', testB: 'h'},
          'index': <String, Object?>{
            '$testA#t': <String, Object?>{'module': testA, 'taskId': 't'},
            '$testB#t': <String, Object?>{'module': testB, 'taskId': 't'},
          },
          'staticByFile': <String, Object?>{},
          'deps': <String, Object?>{
            testA: <String>['lib/a.dart'],
            testB: <String>['lib/b.dart'],
          },
          'hits': <String, Object?>{'m': 3},
          'scopes': <String, Object?>{
            'lib/a.dart': <String, Object?>{
              'fn': <String, Object?>{'hash': 'h1'},
            },
          },
        },
      );
      final sources = <String, SourceInfo>{
        '$_root/lib/a.dart': _source(scopes: <Scope>[_scope('fn', hash: 'h2')]),
      };
      final plan = planDryRun(
        root: _root,
        previous: previous,
        valid: true,
        testFiles: const <String, String>{testA: 'h', testB: 'h'},
        sources: sources,
        resolve: _resolveAgainst(sources),
      );
      // A reused verdict is sound only when its input version is unchanged.
      // Editing fn changes its version, so no test covering or loading it may
      // be skipped by the dry-run planner.
      expect(plan.files, contains(testA));
      expect(plan.stale, isEmpty);

      final merged = mergeDryRun(
        root: _root,
        previous: previous,
        dry: _dry(
          tests: const <TestInfo>[
            TestInfo(id: '$testA#t', fingerprint: 'f2', durationMs: 1),
          ],
          coverage: const <String, List<String>>{
            'm': <String>['$testA#t'],
          },
          hits: const <String, int>{'m': 1},
          index: <String, TestLocation>{
            '$testA#t': TestLocation(
              moduleId: p.join(_root, testA),
              taskId: 't',
            ),
          },
        ),
        dryFiles: const <String>{testA},
        testFiles: const <String, String>{testA: 'f2', testB: 'h'},
        mutants: <Mutant>[
          _mutant('m', 'fn', file: '$_root/lib/a.dart', hash: 'h2'),
        ],
      );
      expect(merged.coverage['m'], equals(<String>['$testA#t']));
      expect(merged.hits['m'], equals(3));
    });
  });
}

// ---- IncrementalCache.tla executable transition model ----------------------

const List<String> _tlaKeys = <String>['a', 'b'];

String _tlaExpected(String input, String key) => switch ((input, key)) {
  ('v1', 'a') => 'Survived',
  ('v1', 'b') => 'Killed',
  ('v2', 'a') => 'Killed',
  ('v2', 'b') => 'Survived',
  _ => throw StateError('Unknown input/key pair'),
};

final class _SavedVerdict {
  const _SavedVerdict(this.input, this.value);

  final String input;
  final String value;
}

final class _CacheState {
  _CacheState({
    required this.input,
    required this.checkpoint,
    required this.result,
    required this.reused,
    required this.temporary,
    required this.snapshot,
    required this.snapshotInput,
    required this.crashed,
    required this.resumed,
  });

  factory _CacheState.initial() => _CacheState(
    input: 'v1',
    checkpoint: <String, _SavedVerdict>{},
    result: <String, String>{},
    reused: <String>{},
    temporary: <String, String>{},
    snapshot: <String, String>{},
    snapshotInput: 'none',
    crashed: false,
    resumed: false,
  );

  String input;
  final Map<String, _SavedVerdict> checkpoint;
  final Map<String, String> result;
  final Set<String> reused;
  Map<String, String> temporary;
  Map<String, String> snapshot;
  String snapshotInput;
  bool crashed;
  bool resumed;

  _CacheState copy() => _CacheState(
    input: input,
    checkpoint: Map<String, _SavedVerdict>.of(checkpoint),
    result: Map<String, String>.of(result),
    reused: Set<String>.of(reused),
    temporary: Map<String, String>.of(temporary),
    snapshot: Map<String, String>.of(snapshot),
    snapshotInput: snapshotInput,
    crashed: crashed,
    resumed: resumed,
  );

  String get key => <Object?>[
    input,
    checkpoint.entries
        .map(
          (MapEntry<String, _SavedVerdict> e) =>
              '${e.key}:${e.value.input}:${e.value.value}',
        )
        .toList()
      ..sort(),
    result.entries
        .map((MapEntry<String, String> e) => '${e.key}:${e.value}')
        .toList()
      ..sort(),
    reused.toList()..sort(),
    temporary.entries
        .map((MapEntry<String, String> e) => '${e.key}:${e.value}')
        .toList()
      ..sort(),
    snapshot.entries
        .map((MapEntry<String, String> e) => '${e.key}:${e.value}')
        .toList()
      ..sort(),
    snapshotInput,
    crashed,
    resumed,
  ].join('|');
}

Iterable<_CacheState> _cacheSteps(_CacheState state) sync* {
  for (final key in _tlaKeys) {
    if (!state.result.containsKey(key)) {
      final next = state.copy();
      next.result[key] = _tlaExpected(state.input, key);
      yield next;
    }
    if (state.result.containsKey(key)) {
      final next = state.copy();
      next.checkpoint[key] = _SavedVerdict(state.input, state.result[key]!);
      yield next;
    }
  }
  final otherInput = state.input == 'v1' ? 'v2' : 'v1';
  yield state.copy()
    ..input = otherInput
    ..result.clear()
    ..reused.clear()
    ..temporary.clear()
    ..crashed = false
    ..resumed = false;
  if (!state.crashed && !state.resumed) {
    yield state.copy()
      ..result.clear()
      ..reused.clear()
      ..temporary.clear()
      ..crashed = true
      ..resumed = false;
  }
  if (state.crashed) {
    final next = state.copy()
      ..result.clear()
      ..reused.clear()
      ..crashed = false
      ..resumed = true;
    for (final entry in state.checkpoint.entries) {
      if (entry.value.input == state.input) {
        next.result[entry.key] = entry.value.value;
        next.reused.add(entry.key);
      }
    }
    yield next;
  }
  if (state.result.length == _tlaKeys.length) {
    yield state.copy()..temporary = Map<String, String>.of(state.result);
  }
  if (state.temporary.length == _tlaKeys.length &&
      _tlaKeys.every(
        (String key) => state.temporary[key] == _tlaExpected(state.input, key),
      )) {
    yield state.copy()
      ..snapshot = Map<String, String>.of(state.temporary)
      ..snapshotInput = state.input
      ..temporary.clear();
  }
}

void _checkCacheInvariants(_CacheState state) {
  // NoStaleVerdictReuse
  for (final key in state.reused) {
    expect(state.checkpoint[key]?.input, equals(state.input));
  }
  // CrashResumeEquivalence
  for (final entry in state.result.entries) {
    expect(entry.value, equals(_tlaExpected(state.input, entry.key)));
  }
  // AtomicPublishConsistency
  if (state.snapshot.isNotEmpty) {
    expect(state.snapshotInput, isNot('none'));
    for (final key in _tlaKeys) {
      expect(
        state.snapshot[key],
        equals(_tlaExpected(state.snapshotInput, key)),
      );
    }
  }
}
