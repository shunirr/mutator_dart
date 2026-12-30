import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/typecheck/checker.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const String _aSource = '''
import 'b.dart';

int lengthPlus(String s, int n) {
  return s.length + n;
}

String greet(String name) {
  return 'hello \$name';
}

int withDeadWarning(bool flag) {
  if (flag) {
    return 1;
  }
  return 2;
}
''';

const String _bSource = '''
import 'a.dart';

class Value {
  const Value(this.name);
  final String name;
}

class Box {
  Box(this.value, this.maybe);
  final Value value;
  final Value? maybe;
  int run() => value.name.length;
}

int useBox(Box box, Box? optBox, List<int> xs, int x) {
  final a = box?.value;
  final b = optBox?.value;
  final c = xs?[0];
  final d = x ?? 10;
  return (a?.name.length ?? 0) + (b?.name.length ?? 0) + (c ?? 0) + d + greet('x').length;
}
''';

const String _brokenSource = '''
int alreadyBroken(String s) {
  return s;
}

int healthy(int x) {
  return x + 1;
}
''';

const String _cycleSource = '''
import 'cycle_dep.dart';

int produce() => 1;

int consume() => forwardProduce() + 1;
''';

const String _cycleDepSource = '''
import 'cycle.dart';

int forwardProduce() => produce();
''';

TypecheckMutant _replace(
  String key,
  String original,
  String replacement, {
  required String file,
  required String source,
}) {
  final start = source.indexOf(original);
  expect(start, isNonNegative, reason: 'Pattern "$original" not in $file');
  return TypecheckMutant(
    key: key,
    file: file,
    range: Range(start: start, end: start + original.length),
    replacement: replacement,
  );
}

TypecheckMutant _unchain(
  String key,
  String needle, {
  required String file,
  required String source,
}) {
  final base = source.indexOf(needle);
  expect(base, isNonNegative, reason: 'Needle "$needle" not in $file');
  final rel = needle.indexOf('?.');
  final qIdx = rel >= 0 ? rel : needle.indexOf('?[');
  expect(qIdx, isNonNegative, reason: 'No null-aware op in "$needle"');
  final start = base + qIdx;
  if (needle.substring(qIdx, qIdx + 2) == '?[') {
    return TypecheckMutant(
      key: key,
      file: file,
      range: Range(start: start, end: start + 2),
      replacement: '[',
    );
  }
  return TypecheckMutant(
    key: key,
    file: file,
    range: Range(start: start, end: start + 2),
    replacement: '.',
  );
}

Directory _createStandalonePackage(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync(
    'name: tc_fixture\nenvironment:\n  sdk: ">=3.8.0 <4.0.0"\n',
  );
  Directory(p.join(dir.path, '.dart_tool')).createSync();
  File(p.join(dir.path, '.dart_tool', 'package_config.json')).writeAsStringSync(
    jsonEncode(<String, Object?>{
      'configVersion': 2,
      'packages': <Map<String, Object?>>[
        <String, Object?>{
          'name': 'tc_fixture',
          'rootUri': '../',
          'packageUri': 'lib/',
          'languageVersion': '3.8',
        },
      ],
    }),
  );
  final libDir = Directory(p.join(dir.path, 'lib'))..createSync();
  File(p.join(libDir.path, 'a.dart')).writeAsStringSync(_aSource);
  File(p.join(libDir.path, 'b.dart')).writeAsStringSync(_bSource);
  File(p.join(libDir.path, 'broken.dart')).writeAsStringSync(_brokenSource);
  File(p.join(libDir.path, 'cycle.dart')).writeAsStringSync(_cycleSource);
  File(p.join(libDir.path, 'cycle_dep.dart'))
      .writeAsStringSync(_cycleDepSource);
  return dir;
}

void main() {
  group('DartTypeChecker standalone package', () {
    late Directory pkgDir;
    late String root;
    late String aFile;
    late String bFile;
    late String brokenFile;
    late String cycleFile;
    late String cycleDepFile;
    late DartTypeChecker checker;

    setUpAll(() {
      pkgDir = _createStandalonePackage('mutator_tc_standalone_');
      root = canonicalizePath(pkgDir.path);
      aFile = p.join(root, 'lib', 'a.dart');
      bFile = p.join(root, 'lib', 'b.dart');
      brokenFile = p.join(root, 'lib', 'broken.dart');
      cycleFile = p.join(root, 'lib', 'cycle.dart');
      cycleDepFile = p.join(root, 'lib', 'cycle_dep.dart');
      checker = DartTypeChecker(root: root);
    });

    tearDownAll(() async {
      await checker.close();
      if (pkgDir.existsSync()) {
        pkgDir.deleteSync(recursive: true);
      }
    });

    test('reports Dart SDK version and records TypecheckInputs', () async {
      expect(checker.version, matches(RegExp(r'^\d+\.\d+\.\d+')));
      await checker.check(<TypecheckMutant>[
        _replace(
          'ok-arith',
          's.length + n',
          's.length - n',
          file: aFile,
          source: _aSource,
        ),
      ]);
      final inputs = checker.inputs;
      expect(inputs.files, contains(aFile));
      expect(inputs.files, contains(p.join(root, 'pubspec.yaml')));
      expect(
        inputs.files,
        contains(p.join(root, '.dart_tool', 'package_config.json')),
      );
      expect(inputs.directories, isNotEmpty);
      expect(inputs.directoryChecks, isNotEmpty);
    });

    test('distinguishes valid mutants from CompileError mutants', () async {
      final result = await checker.check(<TypecheckMutant>[
        _replace(
          'ok-arith',
          's.length + n',
          's.length - n',
          file: aFile,
          source: _aSource,
        ),
        _replace(
          'ok-string',
          "'hello \$name'",
          "''",
          file: aFile,
          source: _aSource,
        ),
        _replace(
          'bad-return',
          'return s.length + n;',
          "return '';",
          file: aFile,
          source: _aSource,
        ),
        _replace(
          'bad-bool',
          "'hello \$name'",
          'true',
          file: aFile,
          source: _aSource,
        ),
      ]);

      expect(result.keys.toSet(), equals(<String>{'bad-return', 'bad-bool'}));
      expect(result['bad-return'], contains('return_of_invalid_type'));
      expect(result['bad-bool'], contains('return_of_invalid_type'));
      expect(checker.activeOverlay, isNull);
      expect(checker.overlayProvider.hasOverlay(aFile), isFalse);
    });

    test('ignores warnings/infos such as dead_code on valid mutants', () async {
      final result = await checker.check(<TypecheckMutant>[
        _replace(
          'dead-code-ok',
          'if (flag)',
          'if (false)',
          file: aFile,
          source: _aSource,
        ),
      ]);
      expect(result, isEmpty);
    });

    test('syntax errors fail without hiding errors on other mutants', () async {
      final result = await checker.check(<TypecheckMutant>[
        _replace(
          'syntax',
          's.length + n',
          's.length +',
          file: aFile,
          source: _aSource,
        ),
        _replace(
          'bad-return',
          'return s.length + n;',
          "return '';",
          file: aFile,
          source: _aSource,
        ),
        _replace('b-bad', 'x ?? 10', "x + ''", file: bFile, source: _bSource),
        _replace(
          'ok-arith',
          's.length + n',
          's.length - n',
          file: aFile,
          source: _aSource,
        ),
      ]);

      expect(
        result.keys.toSet(),
        equals(<String>{'syntax', 'bad-return', 'b-bad'}),
      );
      expect(checker.activeOverlay, isNull);
    });

    test('does not blame pre-existing baseline errors on valid mutants, '
        'while catching an extra occurrence of the same error', () async {
      final result = await checker.check(<TypecheckMutant>[
        _replace(
          'healthy-ok',
          'x + 1',
          'x - 1',
          file: brokenFile,
          source: _brokenSource,
        ),
        _replace(
          'healthy-dup-err',
          'return x + 1;',
          "return '';",
          file: brokenFile,
          source: _brokenSource,
        ),
      ]);

      expect(result.keys.toList(), equals(<String>['healthy-dup-err']));
      expect(result['healthy-dup-err'], contains('return_of_invalid_type'));
    });

    test('concurrent checks and equivalence match serial operations', () async {
      final checker = DartTypeChecker(root: root);
      addTearDown(checker.close);
      final bad = [
        _replace(
          'bad',
          'int produce() => 1;',
          "int produce() => 'x';",
          file: cycleFile,
          source: _cycleSource,
        ),
      ];
      final good = [
        _replace(
          'good',
          'int produce() => 1;',
          'int produce() => 2;',
          file: cycleFile,
          source: _cycleSource,
        ),
      ];
      final serial = [
        await checker.check(bad),
        await checker.equivalent(good),
        await checker.check(good),
      ];
      expect(serial.first['bad'], contains('return_of_invalid_type'));
      final results = Future.wait([
        checker.check(bad),
        checker.equivalent(good),
        checker.check(good),
      ]);
      final closing = checker.close();
      final afterClose = expectLater(checker.check(good), throwsStateError);
      expect(await results, serial);
      await closing;
      await afterClose;
    });

    test('handles import cycles and multi-file checks without cross-mutant leakage', () async {
      final result = await checker.check(<TypecheckMutant>[
        _replace(
          'cycle-ok',
          'int produce() => 1;',
          'int produce() => 2;',
          file: cycleFile,
          source: _cycleSource,
        ),
        _replace(
          'cycle-bad-return',
          'int produce() => 1;',
          "int produce() => 'x';",
          file: cycleFile,
          source: _cycleSource,
        ),
        _replace(
          'dep-ok',
          'produce()',
          'produce() + 0',
          file: cycleDepFile,
          source: _cycleDepSource,
        ),
        _replace(
          'dep-bad',
          'produce()',
          "''",
          file: cycleDepFile,
          source: _cycleDepSource,
        ),
        _replace(
          'cycle-late-ok',
          'forwardProduce() + 1',
          'forwardProduce() - 1',
          file: cycleFile,
          source: _cycleSource,
        ),
      ]);

      expect(
        result.keys.toSet(),
        equals(<String>{'cycle-bad-return', 'dep-bad'}),
      );
      expect(checker.activeOverlay, isNull);
      expect(checker.overlayProvider.hasOverlay(cycleFile), isFalse);
      expect(checker.overlayProvider.hasOverlay(cycleDepFile), isFalse);
    });

    test(
      'canonicalizes path aliases before overlaying and restoring',
      () async {
        final aliasPath = p.join(root, 'lib', '.', 'a.dart');
        final badAlias = _replace(
          'alias-bad',
          "'hello \$name'",
          'true',
          file: aliasPath,
          source: _aSource,
        );
        final result = await checker.check(<TypecheckMutant>[badAlias]);
        expect(result.keys.toList(), equals(<String>['alias-bad']));
        expect(checker.activeOverlay, isNull);
        expect(checker.overlayProvider.hasOverlay(aFile), isFalse);

        final followUp = await checker.check(<TypecheckMutant>[
          _replace(
            'after-alias',
            's.length + n',
            's.length - n',
            file: aFile,
            source: _aSource,
          ),
        ]);
        expect(followUp, isEmpty);
      },
    );

    test('restores overlay on exception unwind and remains reusable', () async {
      final validBeforeThrow = _replace(
        'valid-first',
        's.length + n',
        's.length - n',
        file: aFile,
        source: _aSource,
      );
      final outOfRange = TypecheckMutant(
        key: 'oob',
        file: aFile,
        range: Range(start: 0, end: _aSource.length + 50),
        replacement: 'boom',
      );

      await expectLater(
        checker.check(<TypecheckMutant>[validBeforeThrow, outOfRange]),
        throwsRangeError,
      );

      // Overlay MUST be cleared even after an exception inside check().
      expect(checker.activeOverlay, isNull);
      expect(checker.overlayProvider.hasOverlay(aFile), isFalse);

      // Subsequent checks continue to work cleanly.
      final after = await checker.check(<TypecheckMutant>[
        _replace(
          'valid-after',
          's.length + n',
          's.length * n',
          file: aFile,
          source: _aSource,
        ),
      ]);
      expect(after, isEmpty);
    });

    test(
      'equivalent() proves nullability and check() still works after',
      () async {
        final equiv = await checker.equivalent(<TypecheckMutant>[
          _unchain('box-val', 'box?.value', file: bFile, source: _bSource),
          _unchain('opt-val', 'optBox?.value', file: bFile, source: _bSource),
          _unchain('xs-idx', 'xs?[0]', file: bFile, source: _bSource),
          _replace('x-coalesce', 'x ?? 10', 'x', file: bFile, source: _bSource),
        ]);

        expect(
          equiv,
          equals(<String, String>{
            'box-val': 'equivalent: box is never nullish',
            'xs-idx': 'equivalent: xs is never nullish',
            'x-coalesce': 'equivalent: x is never nullish',
          }),
        );

        final checkAfter = await checker.check(<TypecheckMutant>[
          _unchain('opt-val', 'optBox?.value', file: bFile, source: _bSource),
          _unchain('box-val', 'box?.value', file: bFile, source: _bSource),
        ]);
        expect(checkAfter.keys.toList(), equals(<String>['opt-val']));
      },
    );

    test('close() is idempotent and rejects subsequent queries', () async {
      final localDir = _createStandalonePackage('mutator_tc_close_');
      final localChecker = DartTypeChecker(root: localDir.path);
      try {
        await localChecker.close();
        await localChecker.close();
        expect(
          () => localChecker.check(const <TypecheckMutant>[]),
          throwsStateError,
        );
        await expectLater(
          localChecker.equivalent(const <TypecheckMutant>[]),
          throwsStateError,
        );
      } finally {
        if (localDir.existsSync()) {
          localDir.deleteSync(recursive: true);
        }
      }
    });
  });

  group('Dart 3.5+ pub workspace resolution', () {
    test(
      'discovers workspace root and type-checks workspace members',
      () async {
        final wsDir = Directory.systemTemp.createTempSync('mutator_tc_ws_');
        try {
          final wsRoot = canonicalizePath(wsDir.path);
          File(p.join(wsRoot, 'pubspec.yaml')).writeAsStringSync('''
name: ws_root
environment:
  sdk: ">=3.8.0 <4.0.0"
workspace:
  - pkgs/pkg_a
  - pkgs/pkg_b
''');
          final pkgA = p.join(wsRoot, 'pkgs', 'pkg_a');
          final pkgB = p.join(wsRoot, 'pkgs', 'pkg_b');
          Directory(p.join(pkgA, 'lib')).createSync(recursive: true);
          Directory(p.join(pkgB, 'lib')).createSync(recursive: true);

          File(p.join(pkgA, 'pubspec.yaml')).writeAsStringSync('''
name: pkg_a
resolution: workspace
environment:
  sdk: ">=3.8.0 <4.0.0"
dependencies:
  pkg_b: any
''');
          File(p.join(pkgB, 'pubspec.yaml')).writeAsStringSync('''
name: pkg_b
resolution: workspace
environment:
  sdk: ">=3.8.0 <4.0.0"
''');
          Directory(p.join(wsRoot, '.dart_tool')).createSync();
          File(p.join(wsRoot, '.dart_tool', 'package_config.json'))
              .writeAsStringSync(
                jsonEncode(<String, Object?>{
                  'configVersion': 2,
                  'packages': <Map<String, Object?>>[
                    <String, Object?>{
                      'name': 'pkg_a',
                      'rootUri': '../pkgs/pkg_a',
                      'packageUri': 'lib/',
                      'languageVersion': '3.8',
                    },
                    <String, Object?>{
                      'name': 'pkg_b',
                      'rootUri': '../pkgs/pkg_b',
                      'packageUri': 'lib/',
                      'languageVersion': '3.8',
                    },
                  ],
                }),
              );

          const bLib = '''
class Token {
  const Token(this.id);
  final int id;
}
''';
          const aLib = '''
import 'package:pkg_b/pkg_b.dart';

int readToken(Token tok) {
  return tok?.id ?? 0;
}
''';
          final aFile = p.join(pkgA, 'lib', 'pkg_a.dart');
          File(p.join(pkgB, 'lib', 'pkg_b.dart')).writeAsStringSync(bLib);
          File(aFile).writeAsStringSync(aLib);

          expect(discoverWorkspaceRoot(pkgA), equals(wsRoot));

          final checker = DartTypeChecker(root: pkgA);
          try {
            expect(checker.workspaceRoot, equals(wsRoot));
            expect(
              checker.inputs.files,
              contains(p.join(wsRoot, '.dart_tool', 'package_config.json')),
            );

            final checked = await checker.check(<TypecheckMutant>[
              _replace(
                'ok-ws',
                'tok?.id ?? 0',
                'tok.id + 1',
                file: aFile,
                source: aLib,
              ),
              _replace(
                'bad-ws',
                'return tok?.id ?? 0;',
                "return 'wrong';",
                file: aFile,
                source: aLib,
              ),
            ]);
            expect(checked.keys.toList(), equals(<String>['bad-ws']));

            final equiv = await checker.equivalent(<TypecheckMutant>[
              _unchain('equiv-ws', 'tok?.id', file: aFile, source: aLib),
            ]);
            expect(
              equiv,
              equals(<String, String>{
                'equiv-ws': 'equivalent: tok is never nullish',
              }),
            );
          } finally {
            await checker.close();
          }
        } finally {
          if (wsDir.existsSync()) {
            wsDir.deleteSync(recursive: true);
          }
        }
      },
    );

    test('standalone pubspec without resolution: workspace does not climb to parent package_config', () {
      final parent = Directory.systemTemp.createTempSync('mutator_tc_parent_');
      try {
        final parentRoot = canonicalizePath(parent.path);
        Directory(p.join(parentRoot, '.dart_tool')).createSync();
        File(p.join(parentRoot, '.dart_tool', 'package_config.json'))
            .writeAsStringSync('{"configVersion": 2, "packages": []}');

        final child = Directory(p.join(parentRoot, 'child_standalone'))
          ..createSync();
        File(p.join(child.path, 'pubspec.yaml')).writeAsStringSync(
          'name: child_standalone\nenvironment:\n  sdk: ">=3.8.0 <4.0.0"\n',
        );
        expect(discoverWorkspaceRoot(child.path), equals(child.path));
      } finally {
        if (parent.existsSync()) {
          parent.deleteSync(recursive: true);
        }
      }
    });
  });

  group('Flutter embedded Dart SDK discovery', () {
    test(
      'discovers SDK from explicit path, flutterRoot, sky_engine, and flutter',
      () {
        final tmp = Directory.systemTemp.createTempSync('mutator_tc_sdk_');
        try {
          final root = canonicalizePath(tmp.path);
          final flutterSdk = p.join(root, 'flutter_sdk');
          final dartSdk = p.join(flutterSdk, 'bin', 'cache', 'dart-sdk');
          Directory(p.join(dartSdk, 'lib', 'core')).createSync(recursive: true);
          File(p.join(dartSdk, 'lib', 'core', 'core.dart'))
              .writeAsStringSync('');
          final skyEngine = p.join(
            flutterSdk,
            'bin',
            'cache',
            'pkg',
            'sky_engine',
          );
          final flutterPkg = p.join(flutterSdk, 'packages', 'flutter');
          Directory(skyEngine).createSync(recursive: true);
          Directory(flutterPkg).createSync(recursive: true);

          final explicit = discoverSdkPath(root, explicitSdkPath: dartSdk);
          expect(explicit, equals(dartSdk));

          final app1 = Directory(p.join(root, 'app_flutter_root'))
            ..createSync();
          Directory(p.join(app1.path, '.dart_tool')).createSync();
          File(p.join(app1.path, '.dart_tool', 'package_config.json'))
              .writeAsStringSync(
                jsonEncode(<String, Object?>{
                  'configVersion': 2,
                  'flutterRoot': Uri.directory(flutterSdk).toString(),
                  'packages': const <Object?>[],
                }),
              );
          expect(discoverSdkPath(app1.path), equals(dartSdk));

          final app2 = Directory(p.join(root, 'app_sky_engine'))..createSync();
          Directory(p.join(app2.path, '.dart_tool')).createSync();
          File(p.join(app2.path, '.dart_tool', 'package_config.json'))
              .writeAsStringSync(
                jsonEncode(<String, Object?>{
                  'configVersion': 2,
                  'packages': <Map<String, Object?>>[
                    <String, Object?>{
                      'name': 'sky_engine',
                      'rootUri': Uri.directory(skyEngine).toString(),
                      'packageUri': 'lib/',
                    },
                  ],
                }),
              );
          expect(discoverSdkPath(app2.path), equals(dartSdk));

          final app3 = Directory(p.join(root, 'app_flutter_pkg'))..createSync();
          Directory(p.join(app3.path, '.dart_tool')).createSync();
          File(p.join(app3.path, '.dart_tool', 'package_config.json'))
              .writeAsStringSync(
                jsonEncode(<String, Object?>{
                  'configVersion': 2,
                  'packages': <Map<String, Object?>>[
                    <String, Object?>{
                      'name': 'flutter',
                      'rootUri': Uri.directory(flutterPkg).toString(),
                      'packageUri': 'lib/',
                    },
                  ],
                }),
              );
          expect(discoverSdkPath(app3.path), equals(dartSdk));

          final appBad = Directory(p.join(root, 'app_malformed'))..createSync();
          Directory(p.join(appBad.path, '.dart_tool')).createSync();
          File(p.join(appBad.path, '.dart_tool', 'package_config.json'))
              .writeAsStringSync('{not valid json');
          expect(discoverSdkPath(appBad.path), isNull);
        } finally {
          if (tmp.existsSync()) {
            tmp.deleteSync(recursive: true);
          }
        }
      },
    );

    final localFlutterDartSdk = _findFlutterEmbeddedDartSdk();
    if (localFlutterDartSdk != null) {
      test('resolves dart:ui when Flutter embedded Dart SDK exists', () async {
        final app = Directory.systemTemp.createTempSync('mutator_tc_ui_');
        try {
          final appRoot = canonicalizePath(app.path);
          File(p.join(appRoot, 'pubspec.yaml')).writeAsStringSync(
            'name: ui_fixture\nenvironment:\n  sdk: ">=3.6.0 <4.0.0"\n',
          );
          Directory(p.join(appRoot, '.dart_tool')).createSync();
          final flutterRoot = p.normalize(
            p.join(localFlutterDartSdk, '..', '..', '..'),
          );
          final skyEngineDir = p.join(
            flutterRoot,
            'bin',
            'cache',
            'pkg',
            'sky_engine',
          );
          File(p.join(appRoot, '.dart_tool', 'package_config.json'))
              .writeAsStringSync(
                jsonEncode(<String, Object?>{
                  'configVersion': 2,
                  'flutterRoot': Uri.directory(flutterRoot).toString(),
                  'packages': <Map<String, Object?>>[
                    <String, Object?>{
                      'name': 'ui_fixture',
                      'rootUri': '../',
                      'packageUri': 'lib/',
                      'languageVersion': '3.6',
                    },
                    if (Directory(skyEngineDir).existsSync())
                      <String, Object?>{
                        'name': 'sky_engine',
                        'rootUri': Uri.directory(skyEngineDir).toString(),
                        'packageUri': 'lib/',
                        'languageVersion': '3.6',
                      },
                  ],
                }),
              );
          const uiSrc = '''
import 'dart:ui';

int colorAlpha(Color c) {
  return (c?.a ?? 0).round();
}
''';
          final uiFile = p.join(appRoot, 'lib', 'ui_sample.dart');
          Directory(p.join(appRoot, 'lib')).createSync();
          File(uiFile).writeAsStringSync(uiSrc);

          final checker = DartTypeChecker(root: appRoot);
          try {
            expect(
              checker.resolvedSdkPath,
              equals(canonicalizePath(localFlutterDartSdk)),
            );
            final errors = await checker.check(<TypecheckMutant>[
              _replace(
                'ok-ui',
                'round()',
                'floor()',
                file: uiFile,
                source: uiSrc,
              ),
              _replace(
                'bad-ui',
                '(c?.a ?? 0).round()',
                "''",
                file: uiFile,
                source: uiSrc,
              ),
            ]);
            expect(errors.keys.toList(), equals(<String>['bad-ui']));

            final equiv = await checker.equivalent(<TypecheckMutant>[
              _unchain('equiv-ui', 'c?.a', file: uiFile, source: uiSrc),
            ]);
            expect(
              equiv,
              equals(<String, String>{
                'equiv-ui': 'equivalent: c is never nullish',
              }),
            );
          } finally {
            await checker.close();
          }
        } finally {
          if (app.existsSync()) {
            app.deleteSync(recursive: true);
          }
        }
      });
    }
  });

  group('kiri_check PBT', () {
    late Directory pkgDir;
    late String aFile;
    late String bFile;
    late DartTypeChecker checker;

    setUpAll(() {
      pkgDir = _createStandalonePackage('mutator_tc_pbt_');
      final root = canonicalizePath(pkgDir.path);
      aFile = p.join(root, 'lib', 'a.dart');
      bFile = p.join(root, 'lib', 'b.dart');
      checker = DartTypeChecker(root: root);
    });

    tearDownAll(() async {
      await checker.close();
      if (pkgDir.existsSync()) {
        pkgDir.deleteSync(recursive: true);
      }
    });

    property('overlay isolation invariant holds across randomized mutant sequences and errors', () {
      final actionArb = constantFrom(const <int>[0, 1, 2, 3, 4]);
      forAll(list(actionArb, maxLength: 6), (List<int> actions) async {
        final mutants = <TypecheckMutant>[];
        final expectedBad = <String>{};
        var willThrow = false;

        for (var i = 0; i < actions.length; i++) {
          final key = 'm$i';
          switch (actions[i]) {
            case 0:
              mutants.add(
                _replace(
                  key,
                  's.length + n',
                  's.length - n',
                  file: aFile,
                  source: _aSource,
                ),
              );
            case 1:
              mutants.add(
                _replace(
                  key,
                  'return s.length + n;',
                  "return '';",
                  file: aFile,
                  source: _aSource,
                ),
              );
              if (!willThrow) {
                expectedBad.add(key);
              }
            case 2:
              mutants.add(
                _replace(
                  key,
                  's.length + n',
                  's.length +',
                  file: aFile,
                  source: _aSource,
                ),
              );
              if (!willThrow) {
                expectedBad.add(key);
              }
            case 3:
              mutants.add(
                _replace(
                  key,
                  'x ?? 10',
                  "x + ''",
                  file: bFile,
                  source: _bSource,
                ),
              );
              if (!willThrow) {
                expectedBad.add(key);
              }
            case 4:
              mutants.add(
                TypecheckMutant(
                  key: key,
                  file: aFile,
                  range: Range(start: 0, end: _aSource.length + 10),
                  replacement: 'boom',
                ),
              );
              willThrow = true;
          }
        }

        if (willThrow) {
          await expectLater(checker.check(mutants), throwsRangeError);
        } else {
          final result = await checker.check(mutants);
          expect(result.keys.toSet(), equals(expectedBad));
        }

        expect(checker.activeOverlay, isNull);
        expect(checker.overlayProvider.hasOverlay(aFile), isFalse);
        expect(checker.overlayProvider.hasOverlay(bFile), isFalse);
      }, maxExamples: 20);
    });
  });
}

String? _findFlutterEmbeddedDartSdk() {
  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.isNotEmpty) {
    final sdk = p.join(envRoot, 'bin', 'cache', 'dart-sdk');
    if (Directory(sdk).existsSync()) {
      return sdk;
    }
  }
  try {
    final locator = Platform.isWindows ? 'where' : 'which';
    final result = Process.runSync(locator, const <String>['flutter']);
    if (result.exitCode == 0) {
      final first = (result.stdout as String).trim().split('\n').first.trim();
      if (first.isNotEmpty) {
        final binDir = p.dirname(File(first).resolveSymbolicLinksSync());
        final sdk = p.join(binDir, 'cache', 'dart-sdk');
        if (Directory(sdk).existsSync()) {
          return sdk;
        }
      }
    }
  } on Object {
    // Ignore when flutter is not installed on PATH.
  }
  return null;
}
