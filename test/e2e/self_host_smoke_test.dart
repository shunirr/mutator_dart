// End-to-end smoke test for the real `bin/mutator.dart` CLI.
//
// Exercises mutant listing, skipped-candidate reporting, a bounded `--only`
// run, a warm snapshot, and `select-tests` against a hermetic Dart package.
// The test is skipped while mutation switching is active so self-hosting does
// not spawn nested mutation runs recursively.

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/instrument/instrument.dart';
import 'package:mutator_dart/src/policy/config.dart' show TypecheckMode;
import 'package:mutator_dart/src/runner/shadow_workspace.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

bool _insideMutationRun() =>
    Platform.environment.containsKey('MUTATOR_ACTIVE') ||
    Platform.environment['MUTATOR_SELF_HOST'] == '1' ||
    Platform.script.path.contains('.mutator_harness');

String _dartExecutable() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

Future<ProcessResult> _cli(
  String root,
  List<String> args, {
  String? command,
  Map<String, String>? environment,
}) => Process.run(
  _dartExecutable(),
  <String>[
    p.join(Directory.current.path, 'bin', 'mutator.dart'),
    ?command,
    '--root',
    root,
    ...args,
  ],
  workingDirectory: root,
  environment: <String, String>{...Platform.environment, ...?environment},
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<void> _pubGet(String root) async {
  var result = await Process.run(_dartExecutable(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: root);
  if (result.exitCode != 0) {
    result = await Process.run(_dartExecutable(), const <String>[
      'pub',
      'get',
    ], workingDirectory: root);
  }
  expect(
    result.exitCode,
    0,
    reason: 'dart pub get failed in $root:\n${result.stdout}\n${result.stderr}',
  );
}

Future<ProcessResult> _git(String root, List<String> args) => Process.run(
  'git',
  <String>[
    '-c',
    'user.name=Test',
    '-c',
    'user.email=test@example.com',
    ...args,
  ],
  workingDirectory: root,
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<void> _writeFixture(String root) async {
  Directory(p.join(root, 'lib')).createSync(recursive: true);
  Directory(p.join(root, 'test')).createSync(recursive: true);
  File(p.join(root, 'pubspec.yaml')).writeAsStringSync('''
name: smoke_pkg
description: Hermetic self-host CLI smoke fixture.
version: 0.1.0
publish_to: none

environment:
  sdk: '>=3.8.0 <4.0.0'

dev_dependencies:
  test: ^1.25.0
''');
  File(p.join(root, 'lib', 'smoke.dart')).writeAsStringSync('''
int add(int a, int b) {
  final result = a + b;
  return result;
}

int choose(bool flag) => flag ? 1 : 2;
''');
  File(p.join(root, 'test', 'smoke_test.dart')).writeAsStringSync('''
import 'package:smoke_pkg/smoke.dart';
import 'package:test/test.dart';

void main() {
  test('adds two numbers', () {
    expect(add(1, 2), 3);
    expect(add(4, 5), 9);
  });

  test('chooses by flag', () {
    expect(choose(true), 1);
    expect(choose(false), 2);
  });
}
''');
}

void main() {
  if (_insideMutationRun()) {
    test(
      'self-host CLI smoke is skipped inside a mutation run',
      () {},
      skip: 'heavy subprocess smoke tests do not run under mutation switching',
    );
    return;
  }

  late Directory workspace;
  late String root;

  setUpAll(() async {
    workspace = await Directory.systemTemp.createTemp('mutator_smoke_');
    root = p.join(workspace.path, 'pkg');
    await _writeFixture(root);
    await _pubGet(root);
    expect((await _git(root, const <String>['init'])).exitCode, 0);
    File(p.join(root, '.gitignore'))
        .writeAsStringSync('.dart_tool/\n.mutator/\n');
    expect((await _git(root, const <String>['add', '.'])).exitCode, 0);
    expect(
      (await _git(root, const <String>['commit', '-m', 'baseline'])).exitCode,
      0,
    );
  });

  tearDownAll(() async {
    if (workspace.existsSync()) {
      await workspace.delete(recursive: true);
    }
  });

  test('excluded mutators are not emitted and stripped promotion guards keep types', () {
    const source = '''
int f(String? x) {
  if (x == null) return 0;
  return x.length;
}

int plus(int a, int b) => a + b;
''';
    final excluded = instrument(
      'lib/example.dart',
      source,
      InstrumentOptions(excludedMutators: const <String>['EqualityOperator']),
    );
    expect(
      excluded.mutants.where((Mutant m) => m.mutator == 'EqualityOperator'),
      isEmpty,
    );
    final full = instrument(
      'lib/example.dart',
      source,
      InstrumentOptions(
        excludedMutators: const <String>[
          'ArrowFunction',
          'ArrayDeclaration',
          'BlockStatement',
          'CallExpression',
          'ConditionalExpression',
          'FnValue',
          'LogicalOperator',
          'MethodExpression',
          'MissingAwait',
          'ObjectLiteral',
          'OptionalChaining',
          'Regex',
          'StringLiteral',
          'UnaryOperator',
          'UpdateOperator',
          'AssignmentOperator',
          'BooleanLiteral',
        ],
      ),
    );
    final equality = full.mutants.firstWhere(
      (Mutant m) => m.mutator == 'EqualityOperator' && m.original == '==',
    );
    final stripped = stripMutantsFromInstrumentedSource(
      'lib/example.dart',
      full.code,
      <String>{equality.key},
    );
    final bridged = bridgeInstrumentedSource('lib/example.dart', stripped);
    expect(bridged, contains('if (x == null) return 0;'));
    expect(
      parseString(
        content: bridged,
        path: 'lib/example.dart',
        throwIfDiagnostics: false,
      ).errors,
      isEmpty,
    );

    const commented = '''
// Mention package:_mutator_runtime/runtime.dart in a comment.
int plus(int a, int b) => a + b;
''';
    final withComment = bridgeInstrumentedSource(
      'lib/commented.dart',
      instrument('lib/commented.dart', commented).code,
    );
    expect(
      withComment,
      contains(
        "import 'package:_mutator_runtime/runtime.dart' as __mutator_rt;",
      ),
    );
  });

  test(
    'listMutants, skipped, select-tests, and bounded --only run end-to-end',
    () async {
      final mutants = await listMutants(
        RunOptions(root: root, typecheck: TypecheckMode.disabled),
      );
      expect(mutants, isNotEmpty);
      expect(mutants.map((Mutant m) => m.key).toSet().length, mutants.length);
      final filtered = await listMutants(
        RunOptions(
          root: root,
          typecheck: TypecheckMode.disabled,
          excludedMutators: const <String>[
            'ArithmeticOperator',
            'EqualityOperator',
            'ConditionalExpression',
          ],
        ),
      );
      expect(filtered, isNotEmpty);
      expect(
        filtered.any(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' ||
              m.mutator == 'EqualityOperator' ||
              m.mutator == 'ConditionalExpression',
        ),
        isFalse,
      );
      expect(filtered.length, lessThan(mutants.length));
      final killed = mutants.firstWhere(
        (Mutant m) =>
            m.mutator == 'ArithmeticOperator' &&
            m.original == '+' &&
            m.replacement == '-',
      );

      final skipped = await _cli(root, const <String>[
        '--format',
        'json',
        '--no-typecheck',
      ], command: 'skipped');
      expect(
        skipped.exitCode,
        0,
        reason: '${skipped.stdout}\n${skipped.stderr}',
      );
      final skippedJson =
          jsonDecode(skipped.stdout as String) as Map<String, Object?>;
      expect(skippedJson['skipped'], isA<List<Object?>>());

      final bounded = await _cli(root, <String>[
        '--only',
        killed.key,
        '--no-typecheck',
        '--reporter',
        'text',
        '--concurrency',
        '1',
      ]);
      expect(
        bounded.exitCode,
        0,
        reason: '${bounded.stdout}\n${bounded.stderr}',
      );
      expect(bounded.stdout as String, contains('Killed'));
      expect(bounded.stdout as String, contains('score (selected): 100.0%'));

      final warm = await _cli(root, const <String>[
        '--no-typecheck',
        '--reporter',
        'text',
        '--concurrency',
        '1',
      ]);
      expect(warm.exitCode, 0, reason: '${warm.stdout}\n${warm.stderr}');
      expect(
        File(p.join(root, '.mutator', 'snapshot.json')).existsSync(),
        isTrue,
      );

      File(p.join(root, 'lib', 'smoke.dart')).writeAsStringSync('''
int add(int a, int b) {
  final result = a - b;
  return result;
}

int choose(bool flag) => flag ? 1 : 2;
''');

      final selection = await _cli(root, const <String>[
        '--since',
        'HEAD',
        '--format',
        'json',
        '--no-typecheck',
      ], command: 'select-tests');
      expect(
        selection.exitCode,
        0,
        reason: '${selection.stdout}\n${selection.stderr}',
      );
      final json =
          jsonDecode(selection.stdout as String) as Map<String, Object?>;
      expect(json['schemaVersion'], 1);
      expect(json['basis'], 'snapshot');
      expect(json['files'] as List<Object?>, contains('test/smoke_test.dart'));
      expect(selection.stderr as String, contains('select-tests:'));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
