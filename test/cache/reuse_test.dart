import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cache/reuse.dart';
import 'package:mutator_dart/src/cache/snapshot_store.dart';
import 'package:mutator_dart/src/core/runner_contract.dart' as rc;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart'
    show AridSetting, RunnerKind, TypecheckMode;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const Range _range = Range(start: 0, end: 1);
const Position _pos = Position(line: 1, column: 0);
const Location _loc = Location(start: _pos, end: _pos);

Mutant _mutant(String key, {String file = 'lib/a.dart', String hash = 'h'}) =>
    Mutant(
      key: key,
      file: file,
      mutator: 'ArithmeticOperator',
      range: _range,
      location: _loc,
      original: '+',
      replacement: '-',
      scope: Scope(id: 's', hash: hash, range: _range, location: _loc),
    );

MutantResult _result(
  String key, {
  String file = 'lib/a.dart',
  String scopeId = 's',
  String scopeHash = 'h',
  MutantStatus status = MutantStatus.killed,
  List<String> killedBy = const <String>[],
  KillAttribution? attribution,
  List<String> coveredBy = const <String>[],
  double? durationMs,
  String? reason,
  bool matrix = false,
}) => MutantResult(
  key: key,
  file: file,
  scopeId: scopeId,
  scopeHash: scopeHash,
  status: status,
  killedBy: killedBy,
  attribution: attribution,
  coveredBy: coveredBy,
  durationMs: durationMs,
  reason: reason,
  matrix: matrix,
);

CliSnapshot _snapshot({
  String toolVersion = '0.0.21',
  String envHash = 'env',
  List<TestInfo> tests = const <TestInfo>[],
  List<MutantResult> results = const <MutantResult>[],
  Map<String, Object?> extra = const <String, Object?>{},
}) => CliSnapshot(
  toolVersion: toolVersion,
  envHash: envHash,
  tests: tests,
  results: results,
  extra: extra,
);

final class _Workspace {
  _Workspace(this.repo, this.root);

  final Directory repo;
  final String root;

  void write(String file, String content) {
    final path = p.join(repo.path, file);
    File(path).parent.createSync(recursive: true);
    File(path).writeAsStringSync(content);
  }

  String fingerprint() => environmentHash(root, 'settings', ENV_FILES);
}

const String _workspaceManifest = '''
name: ws
workspace:
  - packages/*
''';

_Workspace _workspace({String marker = _workspaceManifest}) {
  final repo = Directory.systemTemp.createTempSync('mutator_env_');
  addTearDown(() => repo.deleteSync(recursive: true));
  final root = p.join(repo.path, 'packages', 'app');
  Directory(root).createSync(recursive: true);
  if (marker.isNotEmpty) {
    File(p.join(repo.path, 'pubspec.yaml')).writeAsStringSync(marker);
  }
  return _Workspace(repo, root);
}

String _settings({
  String root = '/p',
  bool callGraph = false,
  TypecheckMode? typecheck,
  String? typecheckTsconfig,
  List<String>? excludedMutators,
  List<String>? enabledMutators,
  bool skipSubsumed = false,
  bool skipHangs = false,
  bool minimalRelational = false,
  bool? playwrightSourceCoverage,
  MutationSetup setup = const MutationSetup(
    runner: RunnerKind.vitest,
    pluginsFingerprint: null,
  ),
}) => mutationSettings(
  MutationSettingsOptions(
    root: root,
    callGraph: callGraph,
    typecheck: typecheck,
    typecheckTsconfig: typecheckTsconfig,
    excludedMutators: excludedMutators,
    enabledMutators: enabledMutators,
    skipSubsumed: skipSubsumed,
    skipHangs: skipHangs,
    minimalRelational: minimalRelational,
    playwrightSourceCoverage: playwrightSourceCoverage,
  ),
  setup,
);

Map<String, Object?> _settingsMap(String settings) =>
    jsonDecode(settings) as Map<String, Object?>;

void main() {
  group('workspace environment', () {
    test('a parent lockfile change invalidates a package snapshot', () {
      final workspace = _workspace();
      workspace.write('pubspec.lock', 'before');
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'after');
      expect(workspace.fingerprint(), isNot(equals(before)));
    });

    test('notices a newly created workspace lockfile', () {
      final workspace = _workspace();
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'new');
      expect(workspace.fingerprint(), isNot(equals(before)));
    });

    test('workspace root manifest changes invalidate the snapshot', () {
      final workspace = _workspace();
      final before = workspace.fingerprint();
      workspace.write('pubspec.yaml', '$_workspaceManifest# changed\n');
      expect(workspace.fingerprint(), isNot(equals(before)));
    });

    test('a parent without a workspace directive is ignored', () {
      final workspace = _workspace(marker: 'name: plain\n');
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'new');
      workspace.write('analysis_options.yaml', 'linter:\n  rules: []\n');
      expect(workspace.fingerprint(), equals(before));
    });

    test('malformed parent manifests are ignored', () {
      final workspace = _workspace(marker: 'workspace: [unclosed\n');
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'new');
      expect(workspace.fingerprint(), equals(before));
    });

    test('does not use a workspace beyond a nested repository boundary', () {
      final workspace = _workspace();
      workspace.write('packages/app/.git', 'gitdir: somewhere\n');
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'unrelated');
      expect(workspace.fingerprint(), equals(before));
    });

    test('recognizes a .git directory as a repository boundary', () {
      final workspace = _workspace();
      Directory(p.join(workspace.root, '.git')).createSync();
      final before = workspace.fingerprint();
      workspace.write('pubspec.lock', 'unrelated');
      expect(workspace.fingerprint(), equals(before));
    });

    test('fingerprints stay portable between checkouts', () {
      final a = _workspace();
      final b = _workspace();
      a.write('pubspec.lock', 'same');
      b.write('pubspec.lock', 'same');
      expect(a.fingerprint(), equals(b.fingerprint()));
      b.write('pubspec.lock', 'different');
      expect(a.fingerprint(), isNot(equals(b.fingerprint())));
      expect(_settings(), isNot(equals(a.fingerprint())));
    });

    test('environmentFiles lists sorted relative files including extras', () {
      final workspace = _workspace();
      workspace.write('pubspec.lock', 'lock');
      final files = environmentFiles(workspace.root, const <String>[
        'zeta.yaml',
        'alpha.yaml',
      ]);
      expect(
        files,
        equals(<String>[
          '../../analysis_options.yaml',
          '../../dart_test.yaml',
          '../../pubspec.lock',
          '../../pubspec.yaml',
          'alpha.yaml',
          'analysis_options.yaml',
          'dart_test.yaml',
          'pubspec.lock',
          'pubspec.yaml',
          'zeta.yaml',
        ]),
      );

      final standalone = Directory.systemTemp.createTempSync(
        'mutator_env_flat_',
      );
      addTearDown(() => standalone.deleteSync(recursive: true));
      expect(
        environmentFiles(standalone.path),
        equals(<String>[
          'analysis_options.yaml',
          'dart_test.yaml',
          'pubspec.lock',
          'pubspec.yaml',
        ]),
      );
    });

    test('environmentHash changes with settings and file contents', () {
      final workspace = _workspace();
      workspace.write('packages/app/pubspec.yaml', 'name: app\n');
      final base = environmentHash(workspace.root, 'one', ENV_FILES);
      expect(environmentHash(workspace.root, 'two', ENV_FILES), isNot(base));
      workspace.write('packages/app/pubspec.yaml', 'name: app2\n');
      expect(environmentHash(workspace.root, 'one', ENV_FILES), isNot(base));
    });
  });

  group('mutationSettings', () {
    test('placement/coverage settings change the environment', () {
      final base = _settings();
      for (final variant in <String>[
        _settings(skipSubsumed: true),
        _settings(skipHangs: true),
        _settings(minimalRelational: true),
        _settings(enabledMutators: const <String>['ArrayElement']),
        _settings(typecheckTsconfig: 'analysis_options.mutants.yaml'),
        _settings(callGraph: true),
        _settings(excludedMutators: const <String>['ArrayElement']),
        _settings(typecheck: TypecheckMode.disabled),
        _settings(typecheck: TypecheckMode.enabled),
        _settings(
          setup: const MutationSetup(
            runner: RunnerKind.vitest,
            pluginsFingerprint: 'p1',
          ),
        ),
      ]) {
        expect(variant, isNot(equals(base)));
      }
    });

    test('an absent flag and its default give the same environment', () {
      expect(
        _settings(
          skipHangs: false,
          skipSubsumed: false,
          minimalRelational: false,
          enabledMutators: const <String>[],
          excludedMutators: const <String>[],
          typecheck: TypecheckMode.auto,
          callGraph: false,
          playwrightSourceCoverage: false,
        ),
        equals(_settings()),
      );
      // Constructor defaults match the explicit defaults.
      expect(
        mutationSettings(
          const MutationSettingsOptions(root: '/p'),
          const MutationSetup(
            runner: RunnerKind.vitest,
            pluginsFingerprint: null,
          ),
        ),
        equals(_settings()),
      );
    });

    test(
      'a named config is the same relative or absolute and leaks no root',
      () {
        expect(
          _settings(typecheckTsconfig: '/p/analysis_options.mutants.yaml'),
          equals(_settings(typecheckTsconfig: 'analysis_options.mutants.yaml')),
        );
        final encoded = _settings(
          typecheckTsconfig: '/p/analysis_options.mutants.yaml',
        );
        expect(encoded.contains('/p/'), isFalse);
        final decoded = _settingsMap(encoded);
        expect(
          decoded['typecheckTsconfig'],
          equals('analysis_options.mutants.yaml'),
        );
        expect(decoded.containsKey('typecheckConfig'), isFalse);
      },
    );

    test(
      'a default config is the same as no config and disabling skips it',
      () {
        expect(
          _settings(typecheckTsconfig: 'analysis_options.yaml'),
          equals(_settings()),
        );
        expect(
          _settings(
            typecheck: TypecheckMode.disabled,
            typecheckTsconfig: 'analysis_options.mutants.yaml',
          ),
          equals(_settings(typecheck: TypecheckMode.disabled)),
        );
      },
    );

    test('the order of enabled mutators does not matter', () {
      expect(
        _settings(
          enabledMutators: const <String>['ObjectProperty', 'ArrayElement'],
        ),
        equals(
          _settings(
            enabledMutators: const <String>['ArrayElement', 'ObjectProperty'],
          ),
        ),
      );
      final decoded = _settingsMap(
        _settings(enabledMutators: const <String>['b', 'a', 'a']),
      );
      expect(decoded['enabled'], equals(<String>['a', 'a', 'b']));
      expect(
        _settings(excludedMutators: const <String>['b', 'a']),
        isNot(equals(_settings(excludedMutators: const <String>['a', 'b']))),
      );
    });

    test('runner and arid/plugin settings are encoded', () {
      final vitest = _settings();
      expect(
        _settings(setup: const MutationSetup(runner: 'vitest')),
        equals(vitest),
      );
      expect(
        _settings(setup: const MutationSetup(runner: RunnerKind.dartTest)),
        isNot(equals(vitest)),
      );
      expect(
        _settings(setup: const MutationSetup(runner: 'dart-test')),
        equals(
          _settings(setup: const MutationSetup(runner: RunnerKind.dartTest)),
        ),
      );
      expect(
        _settings(setup: const MutationSetup()),
        equals(_settings(setup: const MutationSetup(runner: 'auto'))),
      );
      expect(
        _settings(
          setup: MutationSetup(
            runner: RunnerKind.vitest,
            arid: AridSetting.disabled(),
          ),
        ),
        isNot(equals(vitest)),
      );
      expect(
        _settings(
          setup: MutationSetup(
            runner: RunnerKind.vitest,
            arid: AridSetting.enabled(callees: const <String>['log']),
          ),
        ),
        equals(
          _settings(
            setup: MutationSetup(
              runner: RunnerKind.vitest,
              arid: AridOptions.enabled(callees: const <String>['log']),
            ),
          ),
        ),
      );
      final decoded = _settingsMap(
        _settings(
          setup: const MutationSetup(
            runner: RunnerKind.vitest,
            pluginsFingerprint: <String, Object?>{'plugin': 1},
          ),
        ),
      );
      expect(decoded['plugins'], equals(<String, Object?>{'plugin': 1}));
      expect(decoded['arid'], isNull);
    });

    test('playwright source coverage only applies to playwright', () {
      expect(
        _settings(setup: const MutationSetup(runner: RunnerKind.playwright)),
        equals(
          _settings(
            playwrightSourceCoverage: false,
            setup: const MutationSetup(runner: RunnerKind.playwright),
          ),
        ),
      );
      expect(
        _settings(
          playwrightSourceCoverage: true,
          setup: const MutationSetup(runner: RunnerKind.playwright),
        ),
        isNot(
          equals(
            _settings(
              setup: const MutationSetup(runner: RunnerKind.playwright),
            ),
          ),
        ),
      );
      expect(_settings(playwrightSourceCoverage: true), equals(_settings()));
    });

    test('typecheck modes serialize to bool or auto', () {
      expect(_settingsMap(_settings())['typecheck'], equals('auto'));
      expect(
        _settingsMap(_settings(typecheck: TypecheckMode.enabled))['typecheck'],
        isTrue,
      );
      expect(
        _settingsMap(_settings(typecheck: TypecheckMode.disabled))['typecheck'],
        isFalse,
      );
    });
  });

  group('compilerConfigKey', () {
    test('returns null for a missing config and hashes file contents', () {
      final dir = Directory.systemTemp.createTempSync('mutator_config_');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(compilerConfigKey(dir.path), isNull);
      final config = File(p.join(dir.path, 'analysis_options.yaml'))
        ..writeAsStringSync('linter:\n  rules: [a]\n');
      final first = compilerConfigKey(dir.path);
      expect(first, isNotNull);
      expect(compilerConfigKey(dir.path, config.path), equals(first));
      expect(
        compilerConfigKey(dir.path, p.join(dir.path, 'analysis_options.yaml')),
        equals(first),
      );
      config.writeAsStringSync('linter:\n  rules: [b]\n');
      expect(compilerConfigKey(dir.path), isNot(equals(first)));
    });

    test('unreadable path gets a unique run-specific key', () {
      final dir = Directory.systemTemp.createTempSync('mutator_config_dir_');
      addTearDown(() => dir.deleteSync(recursive: true));
      Directory(p.join(dir.path, 'config_dir')).createSync();
      final first = compilerConfigKey(dir.path, 'config_dir');
      final second = compilerConfigKey(dir.path, 'config_dir');
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first, isNot(equals(second)));
      expect(
        compilerConfigKey(dir.path, p.join(dir.path, 'config_dir')),
        isNotNull,
      );
    });

    test('settings include compiler config only when type checking is on', () {
      final dir = Directory.systemTemp.createTempSync(
        'mutator_config_settings_',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final config = File(p.join(dir.path, 'analysis_options.yaml'))
        ..writeAsStringSync('include: package:lints/recommended.yaml\n');
      final enabled = _settings(root: dir.path);
      final decoded = _settingsMap(enabled);
      expect(decoded['compilerConfig'], equals(compilerConfigKey(dir.path)));
      expect(
        _settings(root: dir.path, typecheckTsconfig: 'analysis_options.yaml'),
        equals(enabled),
      );

      final custom = File(p.join(dir.path, 'analysis_options.mutants.yaml'))
        ..writeAsStringSync('linter:\n  rules: [mutant]\n');
      final withCustom = _settings(
        root: dir.path,
        typecheckTsconfig: 'analysis_options.mutants.yaml',
      );
      final customDecoded = _settingsMap(withCustom);
      expect(
        customDecoded['typecheckTsconfig'],
        equals('analysis_options.mutants.yaml'),
      );
      expect(
        customDecoded['typecheckConfig'],
        equals(compilerConfigKey(dir.path, 'analysis_options.mutants.yaml')),
      );
      expect(withCustom, isNot(equals(enabled)));
      custom.writeAsStringSync('linter:\n  rules: [mutant2]\n');
      expect(
        _settings(
          root: dir.path,
          typecheckTsconfig: 'analysis_options.mutants.yaml',
        ),
        isNot(equals(withCustom)),
      );

      final disabled = _settings(
        root: dir.path,
        typecheck: TypecheckMode.disabled,
        typecheckTsconfig: 'analysis_options.mutants.yaml',
      );
      expect(_settingsMap(disabled).containsKey('compilerConfig'), isFalse);
      expect(_settingsMap(disabled).containsKey('typecheckConfig'), isFalse);
      config.writeAsStringSync('changed\n');
      expect(
        _settings(
          root: dir.path,
          typecheck: TypecheckMode.disabled,
          typecheckTsconfig: 'analysis_options.mutants.yaml',
        ),
        equals(disabled),
      );
    });
  });

  group('mergeSnapshot', () {
    test('returns current when there is no previous snapshot', () {
      final current = _snapshot(
        tests: <TestInfo>[
          const TestInfo(id: 't', fingerprint: 'fp', durationMs: 1),
        ],
        results: <MutantResult>[_result('a')],
        extra: <String, Object?>{'x': 1},
      );
      expect(mergeSnapshot(null, current, const <Mutant>[]), same(current));
    });

    test('keeps unmentioned alive results and preserves current order', () {
      final current = _snapshot(
        toolVersion: 'v2',
        envHash: 'e2',
        tests: <TestInfo>[
          const TestInfo(id: 't', fingerprint: 'fp', durationMs: 1),
        ],
        results: <MutantResult>[_result('a'), _result('b')],
        extra: <String, Object?>{'current': true},
      );
      final previous = _snapshot(
        toolVersion: 'v1',
        envHash: 'e1',
        results: <MutantResult>[
          _result('a', scopeHash: 'h'),
          _result('kept', scopeHash: 'h3'),
          _result('changed', scopeHash: 'old'),
          _result('dead', scopeHash: 'h5'),
        ],
        extra: <String, Object?>{'previous': true},
      );
      final merged = mergeSnapshot(previous, current, <Mutant>[
        _mutant('a'),
        _mutant('b'),
        _mutant('kept', hash: 'h3'),
        _mutant('changed', hash: 'new'),
      ]);
      expect(
        merged.results.map((MutantResult r) => r.key).toList(),
        equals(<String>['a', 'b', 'kept']),
      );
      expect(merged.toolVersion, equals('v2'));
      expect(merged.envHash, equals('e2'));
      expect(merged.tests, equals(current.tests));
      expect(merged.extra, equals(<String, Object?>{'current': true}));
    });
  });

  group('buildSnapshot', () {
    Scope scope(
      String id,
      String hash, {
      List<String>? declares,
      bool? pure,
      String? initializationHash,
    }) => Scope(
      id: id,
      hash: hash,
      range: _range,
      location: _loc,
      declares: declares,
      pure: pure,
      initializationHash: initializationHash,
    );

    MergedDryRun mergedDryRun({
      Map<String, List<String>>? sourceCoverage,
      Set<String>? sourceCoverageIncomplete,
      Map<String, List<String>> reads = const <String, List<String>>{},
      Map<String, List<String>> env = const <String, List<String>>{},
      Map<String, List<rc.SpawnedCommand>> spawns =
          const <String, List<rc.SpawnedCommand>>{},
    }) => MergedDryRun(
      tests: const <TestInfo>[
        TestInfo(id: 't1', fingerprint: 'fp1', durationMs: 1.5),
        TestInfo(id: 't2', fingerprint: 'fp2', durationMs: 2),
      ],
      coverage: const <String, List<String>>{
        'k': <String>['t1'],
      },
      staticKeys: const <String>{'k'},
      hits: const <String, int>{'k': 3},
      index: const <String, rc.TestLocation>{
        't1': rc.TestLocation(
          moduleId: '/project/test/a_test.dart',
          taskId: 'a',
        ),
        't2': rc.TestLocation(
          moduleId: '/project/test/b_test.dart',
          taskId: 'b',
          projectName: 'p',
        ),
      },
      staticByFile: const <String, Set<String>>{
        'test/a_test.dart': <String>{'k'},
      },
      deps: const <String, List<String>>{
        'test/a_test.dart': <String>['lib/a.dart'],
      },
      spawns: spawns,
      reads: reads,
      env: env,
      sourceCoverage: sourceCoverage,
      sourceCoverageIncomplete: sourceCoverageIncomplete,
    );

    final sources = <String, SnapshotSourceInfo>{
      '/project/lib/a.dart': SnapshotSourceInfo(
        scopes: <Scope>[
          scope(
            's',
            'h1',
            declares: const <String>['x'],
            pure: true,
            initializationHash: 'init',
          ),
          scope('s2', 'h2', initializationHash: ''),
        ],
        loads: const <String>['dart:core', 'package:foo/foo.dart'],
      ),
      '/project/lib/b.dart': SnapshotSourceInfo(
        scopes: <Scope>[
          scope('b', 'hb', declares: const <String>['y']),
        ],
        loads: const <String>[],
      ),
      '/project/lib/c.dart': SnapshotSourceInfo(scopes: const <Scope>[]),
    };

    test(
      'merges results, filters timed-out keys, and emits cache metadata',
      () {
        final previous = _snapshot(
          results: <MutantResult>[
            _result('old-kept', file: '/project/lib/a.dart', scopeHash: 'h1'),
            _result(
              'old-changed',
              file: '/project/lib/a.dart',
              scopeHash: 'old',
            ),
            _result('timed', file: '/project/lib/a.dart', scopeHash: 'h'),
            _result('old-timed', file: '/project/lib/b.dart', scopeHash: 'hb'),
          ],
        );
        final current = <MutantResult>[
          _result('cur', file: '/project/lib/a.dart', scopeHash: 'h1'),
          _result('timed', file: '/project/lib/a.dart', scopeHash: 'h'),
        ];
        final mutants = <Mutant>[
          _mutant('old-kept', file: '/project/lib/a.dart', hash: 'h1'),
          _mutant('old-changed', file: '/project/lib/a.dart', hash: 'new'),
          _mutant('timed', file: '/project/lib/a.dart', hash: 'h'),
          _mutant('old-timed', file: '/project/lib/b.dart', hash: 'hb'),
          _mutant('cur', file: '/project/lib/a.dart', hash: 'h1'),
        ];
        final snapshot = buildSnapshot(
          '/project',
          previous,
          envHash: 'env-hash',
          envFiles: const <String>['pubspec.yaml', '../pubspec.lock'],
          results: current,
          mutants: mutants,
          merged: mergedDryRun(
            sourceCoverage: const <String, List<String>>{
              'lib/a.dart#s': <String>['t1'],
              'lib/a.dart#dead': <String>['t2'],
            },
            sourceCoverageIncomplete: const <String>{'t2'},
            reads: const <String, List<String>>{
              'test/a_test.dart': <String>['lib/data.txt'],
            },
            env: const <String, List<String>>{
              'test/a_test.dart': <String>['FOO'],
            },
            spawns: <String, List<rc.SpawnedCommand>>{
              't1': <rc.SpawnedCommand>[
                rc.SpawnedCommand(
                  argv: <String>['git', 'status'],
                  cwd: '/project',
                ),
              ],
            },
          ),
          testFiles: const <String, String>{'test/a_test.dart': 'hash1'},
          sources: sources,
          typecheckTimedOut: const <String>{'timed', 'old-timed'},
        );

        expect(snapshot.toolVersion, equals(SNAPSHOT_VERSION));
        expect(snapshot.envHash, equals('env-hash'));
        expect(
          snapshot.results.map((MutantResult r) => r.key).toList(),
          equals(<String>['cur', 'old-kept']),
        );
        expect(snapshot.tests, hasLength(2));

        final extra = snapshot.extra;
        expect(
          extra['envFiles'],
          equals(<String>['pubspec.yaml', '../pubspec.lock']),
        );
        expect(
          extra['testFiles'],
          equals(<String, Object?>{'test/a_test.dart': 'hash1'}),
        );
        expect(
          extra['deps'],
          equals(<String, Object?>{
            'test/a_test.dart': <String>['lib/a.dart'],
          }),
        );
        expect(
          extra['index'],
          equals(<String, Object?>{
            't1': <String, Object?>{
              'module': 'test/a_test.dart',
              'taskId': 'a',
            },
            't2': <String, Object?>{
              'module': 'test/b_test.dart',
              'taskId': 'b',
              'projectName': 'p',
            },
          }),
        );
        expect(
          extra['staticByFile'],
          equals(<String, Object?>{
            'test/a_test.dart': <String>['k'],
          }),
        );
        expect(extra['hits'], equals(<String, Object?>{'k': 3}));
        expect(
          extra['spawns'],
          equals(<String, Object?>{
            't1': <Object?>[
              <String, Object?>{
                'argv': <String>['git', 'status'],
                'cwd': '/project',
              },
            ],
          }),
        );
        expect(
          extra['reads'],
          equals(<String, Object?>{
            'test/a_test.dart': <String>['lib/data.txt'],
          }),
        );
        expect(
          extra['env'],
          equals(<String, Object?>{
            'test/a_test.dart': <String>['FOO'],
          }),
        );
        expect(
          extra['scopes'],
          equals(<String, Object?>{
            'lib/a.dart': <String, Object?>{
              's': <String, Object?>{
                'hash': 'h1',
                'declares': <String>['x'],
                'pure': true,
                'initializationHash': 'init',
              },
              's2': <String, Object?>{'hash': 'h2'},
            },
            'lib/b.dart': <String, Object?>{
              'b': <String, Object?>{
                'hash': 'hb',
                'declares': <String>['y'],
                'pure': false,
              },
            },
            'lib/c.dart': <String, Object?>{},
          }),
        );
        expect(
          extra['moduleLoads'],
          equals(<String, Object?>{
            'lib/a.dart': <String>['dart:core', 'package:foo/foo.dart'],
          }),
        );
        expect(
          extra['sourceCoverage'],
          equals(<String, Object?>{
            'lib/a.dart#s': <String>['t1'],
          }),
        );
        expect(extra['sourceCoverageIncomplete'], equals(<String>['t2']));

        // Built snapshots round-trip through the compact store.
        final dir = Directory.systemTemp.createTempSync('mutator_build_snap_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = p.join(dir.path, 'snapshot.json');
        writeSnapshot(path, snapshot, '/project');
        expect(readSnapshot(path, '/project'), equals(snapshot));
      },
    );

    test('omits optional metadata when absent', () {
      final snapshot = buildSnapshot(
        '/project',
        null,
        envHash: 'e',
        envFiles: const <String>[],
        results: const <MutantResult>[],
        mutants: const <Mutant>[],
        merged: mergedDryRun(),
        testFiles: const <String, String>{},
        sources: const <String, SnapshotSourceInfo>{},
        typecheckTimedOut: const <String>{},
      );
      final extra = snapshot.extra;
      expect(extra.containsKey('reads'), isFalse);
      expect(extra.containsKey('env'), isFalse);
      expect(extra.containsKey('sourceCoverage'), isFalse);
      expect(extra.containsKey('sourceCoverageIncomplete'), isFalse);
      expect(extra['spawns'], equals(<String, Object?>{}));
      expect(extra['moduleLoads'], equals(<String, Object?>{}));
      expect(extra['scopes'], equals(<String, Object?>{}));
    });

    test('includes spawn commands and empty incomplete list', () {
      final snapshot = buildSnapshot(
        '/project',
        null,
        envHash: 'e',
        envFiles: const <String>[],
        results: const <MutantResult>[],
        mutants: const <Mutant>[],
        merged: MergedDryRun(
          spawns: <String, List<rc.SpawnedCommand>>{
            't1': <rc.SpawnedCommand>[
              rc.SpawnedCommand(
                argv: <String>['git', 'status'],
                cwd: '/project',
              ),
            ],
          },
          sourceCoverage: const <String, List<String>>{},
        ),
        testFiles: const <String, String>{},
        sources: const <String, SnapshotSourceInfo>{},
        typecheckTimedOut: const <String>{},
      );
      expect(
        snapshot.extra['spawns'],
        equals(<String, Object?>{
          't1': <Object?>[
            <String, Object?>{
              'argv': <String>['git', 'status'],
              'cwd': '/project',
            },
          ],
        }),
      );
      expect(snapshot.extra['sourceCoverageIncomplete'], equals(<String>[]));
      expect(snapshot.extra['sourceCoverage'], equals(<String, Object?>{}));
    });
  });

  group('legacyComparison', () {
    const testId = 'test/a_test.dart#old';
    const absent = 'test/b#broken_test.dart';
    const removed = 'test/c_test.dart#removed';
    final tests = <TestInfo>[
      const TestInfo(id: testId, fingerprint: 'old', durationMs: 1),
    ];
    final results = <MutantResult>[
      _result(
        'r1',
        status: MutantStatus.killed,
        killedBy: <String>[testId, absent],
      ),
      _result('r2', status: MutantStatus.killed, killedBy: <String>[absent]),
      _result(
        'r3',
        status: MutantStatus.survived,
        killedBy: <String>[testId, absent],
      ),
      _result('r4', status: MutantStatus.killed, killedBy: <String>[testId]),
      _result('r5', status: MutantStatus.killed, killedBy: <String>[removed]),
    ];
    Map<String, Object?> review() => <String, Object?>{
      'selection': <Object?>[
        <String, Object?>{
          'key': 'r1',
          'reason': 'changedTest',
          'tests': <String>[testId],
        },
      ],
      'tests': <String, Object?>{
        'added': <String>[],
        'changed': <String>[],
        'removed': <Object?>[removed, 42],
      },
      'regressions': <Object?>[
        <String, Object?>{
          'key': 'r1',
          'status': 'Survived',
          'previousKillers': <Object?>[testId, absent, 42],
          'scopeHash': 'h',
          'previousFiles': <String>['f'],
        },
        <String, Object?>{
          'key': 'r2',
          'previousKillers': <Object?>[absent],
          'scopeHash': 'h',
        },
        'not-a-map',
      ],
      'pendingRechecks': <Object?>[
        <String, Object?>{
          'key': 'p',
          'scopeHash': 'h',
          'previousKillers': <String>[testId],
        },
      ],
    };

    CliSnapshot legacy({String toolVersion = '0.0.19', String env = 'env'}) =>
        _snapshot(
          toolVersion: toolVersion,
          envHash: env,
          tests: tests,
          results: results,
          extra: <String, Object?>{
            'testFiles': <String, Object?>{'test/a_test.dart': 'hash'},
            'index': <String, Object?>{
              testId: <String, Object?>{
                'module': 'test/a_test.dart',
                'taskId': 'a',
              },
            },
            'deps': <String, Object?>{},
            'hits': <String, Object?>{},
            'staticByFile': <String, Object?>{},
            'testReview': review(),
          },
        );

    test('returns undefined for mismatched environment or other versions', () {
      expect(legacyComparison(legacy(), 'different'), isNull);
      expect(legacyComparison(legacy(toolVersion: '0.0.21'), 'env'), isNull);
      expect(legacyComparison(legacy(toolVersion: '0.0.18'), 'env'), isNull);
      expect(
        legacyComparison(
          _snapshot(
            toolVersion: '0.0.19',
            tests: tests,
            results: results,
            extra: <String, Object?>{
              'testFiles': <String, Object?>{'test/a_test.dart': 'hash'},
            },
          ),
          'env',
        ),
        isNull,
      );
      expect(
        legacyComparison(
          _snapshot(
            toolVersion: '0.0.19',
            tests: tests,
            results: results,
            extra: <String, Object?>{'index': <String, Object?>{}},
          ),
          'env',
        ),
        isNull,
      );
    });

    test('0.0.19 filters unnamed killers and saved regressions', () {
      final snapshot = legacy();
      final history = legacyComparison(snapshot, 'env')!;
      expect(history.tests, equals(tests));
      expect(history.results, hasLength(results.length));
      expect(history.results[0].killedBy, equals(<String>[testId]));
      expect(history.results[1].killedBy, isEmpty);
      expect(history.results[1].status, equals(MutantStatus.killed));
      expect(
        history.results[2],
        equals(
          _result(
            'r3',
            status: MutantStatus.survived,
            killedBy: <String>[testId, absent],
          ),
        ),
      );
      expect(history.results[3], equals(results[3]));
      expect(history.results[4].killedBy, equals(<String>[removed]));

      final testReview = history.testReview!;
      expect(testReview['selection'], equals(review()['selection']));
      expect(testReview['tests'], equals(review()['tests']));
      expect(
        testReview['pendingRechecks'],
        equals(review()['pendingRechecks']),
      );
      final regressions = testReview['regressions']! as List<Object?>;
      expect(regressions, hasLength(3));
      expect(
        (regressions[0]! as Map<String, Object?>)['previousKillers'],
        equals(<String>[testId]),
      );
      expect(
        (regressions[0]! as Map<String, Object?>)['previousFiles'],
        equals(<String>['f']),
      );
      expect(
        (regressions[1]! as Map<String, Object?>)['previousKillers'],
        equals(<String>[]),
      );
      expect(regressions[2], equals('not-a-map'));

      // The original snapshot's review is not mutated.
      final originalRegressions =
          (snapshot.testReview!['regressions']! as List<Object?>);
      expect(
        (originalRegressions[0]! as Map<String, Object?>)['previousKillers'],
        equals(<Object?>[testId, absent, 42]),
      );
    });

    test('0.0.19 treats a testFiles key collision as ambiguous', () {
      final snapshot = _snapshot(
        toolVersion: '0.0.19',
        envHash: 'env',
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{
            'test/a_test.dart': 'hash',
            testId: 'other',
          },
          'index': <String, Object?>{},
          'testReview': review(),
        },
      );
      final history = legacyComparison(snapshot, 'env')!;
      expect(history.results[0].killedBy, isEmpty);
      expect(history.results[4].killedBy, equals(<String>[removed]));
      final regressions = history.testReview!['regressions']! as List<Object?>;
      expect(
        (regressions[0]! as Map<String, Object?>)['previousKillers'],
        equals(<String>[]),
      );
    });

    test('0.0.19 handles missing review and missing review arrays', () {
      final noReview = _snapshot(
        toolVersion: '0.0.19',
        envHash: 'env',
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{'test/a_test.dart': 'hash'},
          'index': <String, Object?>{},
        },
      );
      final history = legacyComparison(noReview, 'env')!;
      expect(history.testReview, isNull);
      expect(history.results[0].killedBy, equals(<String>[testId]));
      expect(history.results[4].killedBy, isEmpty);

      final partialReview = _snapshot(
        toolVersion: '0.0.19',
        envHash: 'env',
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{},
          'index': <String, Object?>{},
          'testReview': <String, Object?>{'selection': <Object?>[]},
        },
      );
      final partial = legacyComparison(partialReview, 'env')!;
      expect(partial.results[0].killedBy, equals(<String>[testId]));
      expect(partial.results[4].killedBy, isEmpty);

      final badKillers = _snapshot(
        toolVersion: '0.0.19',
        envHash: 'env',
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{},
          'index': <String, Object?>{},
          'testReview': <String, Object?>{
            'regressions': <Object?>[
              <String, Object?>{'key': 'r', 'previousKillers': 'not-a-list'},
            ],
          },
        },
      );
      final bad = legacyComparison(badKillers, 'env')!;
      expect(
        ((bad.testReview!['regressions']! as List<Object?>).single!
            as Map<String, Object?>)['previousKillers'],
        equals(<String>[]),
      );
    });

    test('0.0.20 returns the snapshot unchanged', () {
      final snapshot = legacy(toolVersion: '0.0.20');
      final history = legacyComparison(snapshot, 'env')!;
      expect(history.tests, equals(snapshot.tests));
      expect(history.results, equals(snapshot.results));
      expect(history.testReview, equals(snapshot.testReview));

      final withoutReview = _snapshot(
        toolVersion: '0.0.20',
        envHash: 'env',
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'testFiles': <String, Object?>{},
          'index': <String, Object?>{},
        },
      );
      expect(legacyComparison(withoutReview, 'env')!.testReview, isNull);
    });

    test('null previous returns null', () {
      expect(legacyComparison(null, 'env'), isNull);
    });
  });
}
