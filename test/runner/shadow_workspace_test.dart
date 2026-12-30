import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/runner/runtime_package.dart';
import 'package:mutator_dart/src/runner/shadow_workspace.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

String _dartExe() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

Future<void> _copyDir(String src, String dst) async {
  await Directory(dst).create(recursive: true);
  await for (final entity in Directory(src).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final target = p.join(dst, base);
    if (entity is Directory) {
      await _copyDir(entity.path, target);
    } else if (entity is File) {
      await entity.copy(target);
    }
  }
}

Map<String, String> _snapshotTree(String root) {
  final out = <String, String>{};
  for (final entity in Directory(
    root,
  ).listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      final rel = p.relative(entity.path, from: root);
      if (rel.startsWith('.mutator') || rel.startsWith('.dart_tool')) {
        continue;
      }
      out[rel] = entity.readAsStringSync();
    }
  }
  return out;
}

Future<void> _pubGet(String dir) async {
  var result = await Process.run(_dartExe(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir);
  if (result.exitCode != 0) {
    result = await Process.run(_dartExe(), const <String>[
      'pub',
      'get',
    ], workingDirectory: dir);
  }
  expect(
    result.exitCode,
    0,
    reason: 'dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}',
  );
}

void main() {
  if (_mutationSwitching) {
    test(
      'skipped during self-hosted mutation run',
      () {},
      skip: 'heavy subprocess test',
    );
    return;
  }
  late String basicFixtureSrc;
  late String sharedBasicDir;

  setUpAll(() async {
    basicFixtureSrc = p.join(
      Directory.current.path,
      'test',
      'fixtures',
      'dart_projects',
      'basic_pkg',
    );
    final tmp = await Directory.systemTemp.createTemp('mutator_sw_fixture_');
    addTearDown(() async {
      if (tmp.existsSync()) {
        await tmp.delete(recursive: true);
      }
    });
    sharedBasicDir = p.join(tmp.path, 'basic_pkg');
    await _copyDir(basicFixtureSrc, sharedBasicDir);
    await _pubGet(sharedBasicDir);
  });

  test(
    'concurrent creators own separate lifetimes for the same requested ID',
    () async {
      Future<ShadowWorkspace?> create() async {
        try {
          return await ShadowWorkspace.create(
            root: sharedBasicDir,
            runId: 'collision',
            sourceFiles: [],
            testFiles: [],
          );
        } on FileSystemException {
          return null;
        }
      }

      final attempts = await Future.wait([create(), create()]);
      final owner = attempts.nonNulls.single;
      addTearDown(owner.dispose);
      expect(File(owner.packageConfigPath).existsSync(), isTrue);
      for (final id in ['..', '../escape', r'x\y', 'a/b']) {
        await expectLater(
          ShadowWorkspace.create(root: sharedBasicDir, runId: id),
          throwsArgumentError,
        );
      }
    },
  );

  test('detects standalone layout and creates isolated shadow workspace', () async {
    final before = _snapshotTree(sharedBasicDir);
    final ws = await ShadowWorkspace.create(
      root: sharedBasicDir,
      runId: 'test-standalone',
    );
    try {
      expect(ws.layout.isPubWorkspace, isFalse);
      expect(ws.layout.isFlutter, isFalse);
      expect(ws.layout.packageName, 'basic_pkg');
      expect(
        ws.shadowRoot,
        p.join(
          canonicalizeWorkspacePath(sharedBasicDir),
          '.mutator',
          'work',
          'test-standalone',
        ),
      );
      expect(File(p.join(ws.runtimeDir, 'pubspec.yaml')).existsSync(), isTrue);
      expect(
        File(p.join(ws.runtimeDir, 'lib', 'runtime.dart')).existsSync(),
        isTrue,
      );
      expect(File(ws.packageConfigPath).existsSync(), isTrue);
      final shadowYaml = File(p.join(ws.shadowPackageDir, 'pubspec.yaml'));
      final shadowLock = File(p.join(ws.shadowWorkspaceDir, 'pubspec.lock'));
      final rtYaml = File(p.join(ws.runtimeDir, 'pubspec.yaml'));
      expect(
        shadowLock.lastModifiedSync().isAfter(shadowYaml.lastModifiedSync()),
        isTrue,
      );
      expect(
        File(ws.packageConfigPath)
            .lastModifiedSync()
            .isAfter(shadowLock.lastModifiedSync()),
        isTrue,
      );
      expect(
        rtYaml.lastModifiedSync().isBefore(shadowLock.lastModifiedSync()),
        isTrue,
      );

      final cfg = jsonDecode(
        File(ws.packageConfigPath).readAsStringSync(),
      ) as Map<String, Object?>;
      final packages = (cfg['packages']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final selfPkg = packages.firstWhere((p0) => p0['name'] == 'basic_pkg');
      final rtPkg = packages.firstWhere(
        (p0) => p0['name'] == mutatorRuntimePackageName,
      );
      expect(selfPkg['rootUri'], '../');
      expect(
        rtPkg['rootUri'],
        Uri.directory(ws.runtimeDir).toString().replaceFirst(RegExp(r'/$'), ''),
      );

      // Instrumented file contains runtime bridge; original file is untouched.
      final shadowLib = File(
        p.join(ws.shadowPackageDir, 'lib', 'basic_pkg.dart'),
      ).readAsStringSync();
      expect(shadowLib, contains('package:_mutator_runtime/runtime.dart'));
      expect(ws.mutants, isNotEmpty);

      // Shadow test wrapper delegates to .orig.dart and hooks tearDownAll.
      expect(
        File(p.join(ws.shadowPackageDir, 'test', 'math_test.orig.dart'))
            .existsSync(),
        isTrue,
      );
      final wrapper = File(
        p.join(ws.shadowPackageDir, 'test', 'math_test.dart'),
      ).readAsStringSync();
      expect(wrapper, contains('printCoverageReport'));
      expect(wrapper, contains('math_test.orig.dart'));

      expect(_snapshotTree(sharedBasicDir), equals(before));
    } finally {
      await ws.dispose();
    }
    expect(Directory(ws.shadowRoot).existsSync(), isFalse);
    expect(_snapshotTree(sharedBasicDir), equals(before));
  });

  test('detects Flutter project from pubspec and package_config', () async {
    final tmp = await Directory.systemTemp.createTemp(
      'mutator_flutter_detect_',
    );
    addTearDown(() async {
      if (tmp.existsSync()) {
        await tmp.delete(recursive: true);
      }
    });
    await Directory(p.join(tmp.path, 'lib')).create(recursive: true);
    await Directory(p.join(tmp.path, '.dart_tool')).create(recursive: true);
    File(p.join(tmp.path, 'pubspec.yaml')).writeAsStringSync('''
name: my_flutter_app
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
''');
    File(p.join(tmp.path, 'lib', 'main.dart'))
        .writeAsStringSync('int bump(int x) => x + 1;\n');
    File(p.join(tmp.path, '.dart_tool', 'package_config.json'))
        .writeAsStringSync(
          jsonEncode(<String, Object?>{
            'configVersion': 2,
            'flutterRoot': '/opt/flutter',
            'packages': <Map<String, Object?>>[
              <String, Object?>{
                'name': 'my_flutter_app',
                'rootUri': '../',
                'packageUri': 'lib/',
                'languageVersion': '3.8',
              },
              <String, Object?>{
                'name': 'flutter',
                'rootUri': 'file:///opt/flutter/packages/flutter',
                'packageUri': 'lib/',
                'languageVersion': '3.8',
              },
            ],
          }),
        );

    final layout = WorkspaceLayout.detect(tmp.path);
    expect(layout.isFlutter, isTrue);
    expect(layout.flutterRoot, '/opt/flutter');
    expect(layout.isPubWorkspace, isFalse);
  });

  test(
    'supports Dart 3.5+ pub workspaces (resolution: workspace)',
    timeout: const Timeout(Duration(seconds: 60)),
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_pub_ws_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      final wsRoot = p.join(tmp.path, 'repo');
      final pkgA = p.join(wsRoot, 'packages', 'pkg_a');
      final pkgB = p.join(wsRoot, 'packages', 'pkg_b');
      await Directory(p.join(pkgA, 'lib')).create(recursive: true);
      await Directory(p.join(pkgA, 'test')).create(recursive: true);
      await Directory(p.join(pkgB, 'lib')).create(recursive: true);

      File(p.join(wsRoot, 'pubspec.yaml')).writeAsStringSync('''
name: _ws_root
environment:
  sdk: '>=3.8.0 <4.0.0'
workspace:
  - packages/pkg_a
  - packages/pkg_b
''');
      File(p.join(pkgB, 'pubspec.yaml')).writeAsStringSync('''
name: pkg_b
environment:
  sdk: '>=3.8.0 <4.0.0'
resolution: workspace
''');
      File(p.join(pkgB, 'lib', 'pkg_b.dart'))
          .writeAsStringSync('int helper(int x) => x * 2;\n');
      File(p.join(pkgA, 'pubspec.yaml')).writeAsStringSync('''
name: pkg_a
environment:
  sdk: '>=3.8.0 <4.0.0'
resolution: workspace
dependencies:
  pkg_b: any
dev_dependencies:
  test: ^1.25.0
''');
      File(p.join(pkgA, 'lib', 'pkg_a.dart')).writeAsStringSync('''
import 'package:pkg_b/pkg_b.dart';
int compute(int x) => helper(x) + 1;
''');
      File(p.join(pkgA, 'test', 'pkg_a_test.dart')).writeAsStringSync('''
import 'package:pkg_a/pkg_a.dart';
import 'package:test/test.dart';
void main() {
  test('compute doubles and adds one', () {
    expect(compute(3), 7);
  });
}
''');
      await _pubGet(wsRoot);

      final ws = await ShadowWorkspace.create(root: pkgA, runId: 'ws-run');
      try {
        expect(ws.layout.isPubWorkspace, isTrue);
        expect(ws.layout.workspaceRoot, canonicalizeWorkspacePath(wsRoot));
        expect(ws.layout.packageRoot, canonicalizeWorkspacePath(pkgA));
        expect(
          File(p.join(ws.shadowWorkspaceDir, 'pubspec.yaml')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(ws.shadowWorkspaceDir, 'packages', 'pkg_b'))
              .existsSync(),
          isTrue,
        );

        // Run `dart test -r json` directly inside the workspace shadow package!
        final run = await Process.run(
          _dartExe(),
          const <String>['test', '-r', 'json', 'test/pkg_a_test.dart'],
          workingDirectory: ws.shadowPackageDir,
          environment: <String, String>{
            ...Platform.environment,
            'MUTATOR_ACTIVE': '',
            'MUTATOR_COLLECT': 'true',
          },
        );
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
        expect(run.stdout, contains(mutatorCoverageMarker));
      } finally {
        await ws.dispose();
      }
    },
  );

  test(
    'supports library + part-of instrumentation in shadow workspace',
    timeout: const Timeout(Duration(seconds: 60)),
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_parts_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      await Directory(p.join(tmp.path, 'lib')).create(recursive: true);
      await Directory(p.join(tmp.path, 'test')).create(recursive: true);
      File(p.join(tmp.path, 'pubspec.yaml')).writeAsStringSync('''
name: part_pkg
environment:
  sdk: '>=3.8.0 <4.0.0'
dev_dependencies:
  test: ^1.25.0
''');
      File(p.join(tmp.path, 'lib', 'part_pkg.dart')).writeAsStringSync('''
library part_pkg;
part 'extra_part.dart';
int libFn(int x) => x + 1;
''');
      File(p.join(tmp.path, 'lib', 'extra_part.dart')).writeAsStringSync('''
part of 'part_pkg.dart';
int partFn(int x) => x * 3;
''');
      File(p.join(tmp.path, 'test', 'part_test.dart')).writeAsStringSync('''
import 'package:part_pkg/part_pkg.dart';
import 'package:test/test.dart';
void main() {
  test('calls both', () {
    expect(libFn(1) + partFn(2), 8);
  });
}
''');
      await _pubGet(tmp.path);

      final ws = await ShadowWorkspace.create(
        root: tmp.path,
        runId: 'part-run',
      );
      try {
        final run = await Process.run(_dartExe(), const <String>[
          'test',
          '-r',
          'json',
          'test/part_test.dart',
        ], workingDirectory: ws.shadowPackageDir);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
        expect(run.stdout, contains(mutatorCoverageMarker));
      } finally {
        await ws.dispose();
      }
    },
  );

  test(
    '_mutator_runtime tracks Invoker.current, Zone, weak, and hitLimit',
    timeout: const Timeout(Duration(seconds: 90)),
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_rt_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      writeRuntimePackage(tmp.path);
      final pkgDir = p.join(tmp.path, 'consumer');
      await Directory(p.join(pkgDir, 'test')).create(recursive: true);
      File(p.join(pkgDir, 'pubspec.yaml')).writeAsStringSync('''
name: consumer
environment:
  sdk: '>=3.8.0 <4.0.0'
dependencies:
  _mutator_runtime:
    path: ../_mutator_runtime
dev_dependencies:
  test: ^1.25.0
''');
      File(p.join(pkgDir, 'test', 'rt_test.dart')).writeAsStringSync('''
import 'package:_mutator_runtime/runtime.dart';
import 'package:test/test.dart';

void main() {
  setMutatorKeys(const <String>['k0', 'k1', 'k2']);

  setUpAll(() {
    mutatorCov(const <int>[0]);
  });

  test('alpha', () {
    mutatorCov(const <int>[1]);
    mutatorWeak(5, const <Object?>[1, 6, 2, 5]);
    runWithMutatorTest('custom_zone_id', () {
      mutatorCov(const <int>[2]);
    });
  });

  test('dup', () {
    mutatorCov(const <int>[0]);
  });

  test('dup', () {
    mutatorCov(const <int>[1]);
  });

  test('hit limit and active', () {
    configureMutatorState(active: 'k0', collect: false, hitLimit: 2);
    expect(mutatorActive, 'k0');
    expect(mutatorCollect, isFalse);
    expect(mutatorHit(), isTrue);
    expect(mutatorHit(), isTrue);
    expect(() => mutatorHit(), throwsStateError);
    configureMutatorState(clearActive: true, clearCollect: true, clearHitLimit: true);
  });

  tearDownAll(() {
    final exported = exportCoverage();
    final cov = exported['cov']! as Map<String, Object?>;
    final inf = exported['inf']! as Map<String, Object?>;
    final perTestCov = cov['perTest']! as Map<String, Object?>;
    final perTestInf = inf['perTest']! as Map<String, Object?>;
    expect(cov['static'], contains('k0'));
    expect(perTestCov['alpha'], contains('k1'));
    expect(perTestCov['custom_zone_id'], contains('k2'));
    expect(perTestCov['dup'], contains('k0'));
    expect(perTestCov['dup#2'], contains('k1'));
    expect(perTestInf['alpha'], equals(<String>['k1']));
    printCoverageReport();
  });
}
''');
      await _pubGet(pkgDir);
      final res = await Process.run(_dartExe(), const <String>[
        'test',
        '-r',
        'expanded',
        'test/rt_test.dart',
      ], workingDirectory: pkgDir);
      expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      expect(res.stdout, contains(mutatorCoverageMarker));
    },
  );

  test('rewritePackageConfigJson remaps target and resolves relative URIs', () {
    final raw = jsonEncode(<String, Object?>{
      'configVersion': 2,
      'packages': <Map<String, Object?>>[
        <String, Object?>{
          'name': 'my_pkg',
          'rootUri': '../',
          'packageUri': 'lib/',
          'languageVersion': '3.8',
        },
        <String, Object?>{
          'name': 'sibling_pkg',
          'rootUri': '../sibling',
          'packageUri': 'lib/',
          'languageVersion': '3.8',
        },
      ],
    });
    final rewritten = jsonDecode(
      rewritePackageConfigJson(
        rawConfigJson: raw,
        packageName: 'my_pkg',
        originalDartToolDir: '/repo/.dart_tool',
        shadowPackageDir: '/repo/.mutator/work/r1/ws',
        runtimeDir: '/repo/.mutator/work/r1/_mutator_runtime',
      ),
    ) as Map<String, Object?>;
    final pkgs = (rewritten['packages']! as List<Object?>)
        .cast<Map<String, Object?>>();
    expect(
      pkgs.firstWhere((e) => e['name'] == 'my_pkg')['rootUri'],
      'file:///repo/.mutator/work/r1/ws',
    );
    expect(
      pkgs.firstWhere((e) => e['name'] == 'sibling_pkg')['rootUri'],
      'file:///repo/sibling',
    );
    expect(
      pkgs.firstWhere((e) => e['name'] == '_mutator_runtime')['rootUri'],
      'file:///repo/.mutator/work/r1/_mutator_runtime',
    );
  });

  test(
    'throws RunnerSetupError when pubspec or package_config is missing',
    () async {
      final tmp = await Directory.systemTemp.createTemp('mutator_missing_');
      addTearDown(() async {
        if (tmp.existsSync()) {
          await tmp.delete(recursive: true);
        }
      });
      expect(
        () => WorkspaceLayout.detect(tmp.path),
        throwsA(isA<RunnerSetupError>()),
      );
      File(p.join(tmp.path, 'pubspec.yaml')).writeAsStringSync('name: x\n');
      expect(
        () => WorkspaceLayout.detect(tmp.path),
        throwsA(isA<RunnerSetupError>()),
      );
    },
  );
}
