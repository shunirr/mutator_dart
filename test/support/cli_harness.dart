import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/policy/config.dart' show Shard, TypecheckMode;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

bool get mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

String dartExe() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

String cliScript() => p.join(Directory.current.path, 'bin', 'mutator.dart');

Future<void> copyDir(String src, String dst) async {
  await Directory(dst).create(recursive: true);
  await for (final entity in Directory(src).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final target = p.join(dst, base);
    if (entity is Directory) {
      await copyDir(entity.path, target);
    } else if (entity is File) {
      await entity.copy(target);
    }
  }
}

Future<void> pubGet(String dir) async {
  var result = await Process.run(dartExe(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir);
  if (result.exitCode != 0) {
    result = await Process.run(dartExe(), const <String>[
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

Future<ProcessResult> runCli(
  List<String> args, {
  String? cwd,
  Map<String, String>? environment,
}) => Process.run(
  dartExe(),
  <String>[cliScript(), ...args],
  workingDirectory: cwd ?? Directory.current.path,
  environment: <String, String>{...Platform.environment, ...?environment},
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<ProcessResult> runGit(String dir, List<String> args) => Process.run(
  'git',
  <String>[
    '-c',
    'user.name=Test',
    '-c',
    'user.email=test@example.com',
    ...args,
  ],
  workingDirectory: dir,
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<void> initGitRepo(String dir) async {
  expect((await runGit(dir, const <String>['init'])).exitCode, 0);
  File(p.join(dir, '.gitignore')).writeAsStringSync('.dart_tool/\n.mutator/\n');
  expect((await runGit(dir, const <String>['add', '.'])).exitCode, 0);
  expect(
    (await runGit(dir, const <String>['commit', '-m', 'baseline'])).exitCode,
    0,
  );
}

Future<void> writeProject(String dir, {required bool full}) async {
  Directory(p.join(dir, 'lib')).createSync(recursive: true);
  Directory(p.join(dir, 'test')).createSync(recursive: true);
  File(p.join(dir, 'pubspec.yaml')).writeAsStringSync('''
name: calc_pkg
description: Hermetic mutation CLI fixture package.
version: 0.1.0
publish_to: none

environment:
  sdk: '>=3.8.0 <4.0.0'

dev_dependencies:
  test: ^1.25.0
''');
  if (full) {
    File(p.join(dir, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;

bool isAboveZero(int x) => x > 0;

String greeting() => 'hello';

int uncovered(int x) => x * 2;
''');
    File(p.join(dir, 'test', 'calc_test.dart')).writeAsStringSync('''
// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/calc.dart';

void main() {
  test('add adds', () {
    expect(add(1, 2), 3);
  });

  test('add also adds', () {
    expect(add(4, 5), 9);
  });

  test('isAboveZero checks sign', () {
    expect(isAboveZero(1), isTrue);
    expect(isAboveZero(-1), isFalse);
  });

  test('greeting says hello', () {
    expect(greeting(), 'hello');
  });
}
''');
  } else {
    File(p.join(dir, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;
''');
    File(p.join(dir, 'test', 'calc_test.dart')).writeAsStringSync('''
// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/calc.dart';

void main() {
  test('add adds', () {
    expect(add(1, 2), 3);
  });
}
''');
  }
}

RunOptions buildRunOptions(
  String root, {
  TypecheckMode typecheck = TypecheckMode.disabled,
  bool killMatrix = false,
  int? mutantsPerLine,
  double? timeBudget,
  String? since,
  Shard? shard,
  Set<String>? only,
}) => RunOptions(
  root: root,
  typecheck: typecheck,
  concurrency: 1,
  killMatrix: killMatrix,
  mutantsPerLine: mutantsPerLine,
  timeBudget: timeBudget,
  since: since,
  shard: shard,
  only: only,
);

/// Copies [template] into a fresh temp directory cleaned up with the test.
Future<String> copyTemplate(String template) async {
  final dir = await Directory.systemTemp.createTemp('mutator_run_test_');
  addTearDown(() async {
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });
  final target = p.join(dir.path, 'pkg');
  await copyDir(template, target);
  return target;
}
