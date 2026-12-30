// Cold-versus-incremental differential end-to-end test.
//
// Replays realistic edits on a hermetic Dart package through the real
// `runMutation` pipeline and asserts that incremental cached runs produce the
// exact same per-mutant verdicts as fresh cold runs with an empty cache.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/policy/config.dart' show TypecheckMode;
import 'package:mutator_dart/src/policy/gate.dart' show Report;
import 'package:mutator_dart/src/runner/process_guard.dart'
    show descendants, killAll;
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

Future<void> _copyDirectory(String source, String target) async {
  await Directory(target).create(recursive: true);
  await for (final entity in Directory(source).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final destination = p.join(target, base);
    if (entity is Directory) {
      await _copyDirectory(entity.path, destination);
    } else if (entity is File) {
      await entity.copy(destination);
    }
  }
}

Future<void> _deleteIfExists(String path) async {
  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.notFound) {
    return;
  }
  if (type == FileSystemEntityType.directory) {
    await Directory(path).delete(recursive: true);
  } else {
    await File(path).delete();
  }
}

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

Future<void> _writeFixture(String root) async {
  Directory(p.join(root, 'lib')).createSync(recursive: true);
  Directory(p.join(root, 'test')).createSync(recursive: true);
  File(p.join(root, 'pubspec.yaml')).writeAsStringSync('''
name: e2e_pkg
description: Hermetic cold-vs-incremental E2E fixture.
version: 0.1.0
publish_to: none

environment:
  sdk: '>=3.8.0 <4.0.0'

dev_dependencies:
  test: ^1.25.0
''');
  File(p.join(root, 'lib', 'calc.dart')).writeAsStringSync('''
const int scale = 3;

int add(int a, int b) => a + b;

int subtract(int a, int b) => a - b;

int helper(int x) => x + 1;

int scaleValue(int x) => x * scale;

int branch(int x) {
  final value = helper(x);
  return value > 3 ? value : 0;
}

int unusedFunction(int x) => x * 5;
''');
  File(p.join(root, 'lib', 'helpers.dart')).writeAsStringSync('''
int triple(int x) => x * 3;
''');
  File(p.join(root, 'test', 'calc_test.dart')).writeAsStringSync('''
import 'package:e2e_pkg/calc.dart';
import 'package:e2e_pkg/helpers.dart';
import 'package:test/test.dart';

void main() {
  test('adds', () {
    expect(add(1, 2), 3);
    expect(add(4, 5), 9);
  });

  test('helper increments', () {
    expect(helper(2), 3);
  });

  test('scales by constant', () {
    expect(scaleValue(4), 12);
  });

  test('branch picks value', () {
    expect(branch(1), 0);
    expect(branch(4), 5);
  });

  test('triple multiplies', () {
    expect(triple(2), 6);
  });
}
''');
  File(p.join(root, 'test', 'subtract_test.dart')).writeAsStringSync('''
import 'package:e2e_pkg/calc.dart';
import 'package:test/test.dart';

void main() {
  test('subtract killer', () {
    expect(subtract(9, 4), 5);
  });
}
''');
}

Future<void> _writeFile(String root, String relative, String contents) =>
    File(p.join(root, relative)).writeAsString(contents);

Future<void> _replaceInFile(
  String root,
  String relative,
  String from,
  String to,
) async {
  final file = File(p.join(root, relative));
  final source = await file.readAsString();
  expect(source, contains(from), reason: 'expected $relative to contain edit');
  await file.writeAsString(source.replaceFirst(from, to));
}

const List<String> _excludedMutators = <String>[
  'ArrowFunction',
  'BlockStatement',
  'FnValue',
  'MethodExpression',
  'StringLiteral',
  'ArrayDeclaration',
  'ObjectLiteral',
  'Regex',
  'OptionalChaining',
  'MissingAwait',
  'UpdateOperator',
  'AssignmentOperator',
  'UnaryOperator',
  'CallExpression',
  'ConditionalExpression',
  'EqualityOperator',
  'LogicalOperator',
  'BooleanLiteral',
];

Map<String, String> _verdicts(Report report) => <String, String>{
  for (final entry in report.entries) entry.mutant.key: entry.status.wireName,
};

Future<Map<String, String>> _runIncremental(String root) async {
  final report = await runMutation(
    RunOptions(
      root: root,
      typecheck: TypecheckMode.disabled,
      concurrency: 1,
      excludedMutators: _excludedMutators,
    ),
  );
  expect(report.entries, isNotEmpty);
  return _verdicts(report);
}

const String _mutatorDir = '.mutator';

Future<Map<String, String>> _runColdAndRestore(
  String root,
  String backupRoot,
) async {
  final mutatorDir = p.join(root, _mutatorDir);
  final backup = p.join(backupRoot, 'mutator-backup');
  await _deleteIfExists(backup);
  if (Directory(mutatorDir).existsSync()) {
    await _copyDirectory(mutatorDir, backup);
  }
  await _deleteIfExists(mutatorDir);
  final cold = await _runIncremental(root);
  await _deleteIfExists(mutatorDir);
  if (Directory(backup).existsSync()) {
    await _copyDirectory(backup, mutatorDir);
  }
  return cold;
}

Future<void> _assertParity(
  String root,
  String backupRoot,
  String scenario,
) async {
  final incremental = await _runIncremental(root);
  final cold = await _runColdAndRestore(root, backupRoot);
  expect(
    incremental,
    equals(cold),
    reason: 'verdict mismatch for scenario "$scenario"',
  );
}

Future<({Map<String, String> verdicts, bool resumed})> _interruptAndResume(
  String root,
) async {
  final script = p.join(Directory.current.path, 'bin', 'mutator.dart');
  final arguments = <String>[
    script,
    '--root',
    root,
    '--no-typecheck',
    '--concurrency',
    '1',
    '--reporter',
    'text',
  ];
  for (final mutator in _excludedMutators) {
    arguments.addAll(<String>['--exclude-mutator', mutator]);
  }
  final process = await Process.start(
    _dartExecutable(),
    arguments,
    workingDirectory: root,
  );
  var reaped = false;
  Future<void> reap() async {
    if (reaped) return;
    final children = descendants(process.pid);
    process.kill(ProcessSignal.sigkill);
    killAll(children);
    await process.exitCode.timeout(const Duration(seconds: 10));
    reaped = true;
  }

  addTearDown(reap);
  final firstVerdict = Completer<void>();
  final stderrLines = <String>[];
  final stderrDone = process.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((String line) {
        stderrLines.add(line);
        if (!firstVerdict.isCompleted &&
            RegExp(r'^\[\d+/\d+\] ').hasMatch(line)) {
          firstVerdict.complete();
        }
      })
      .asFuture<void>();
  final stdoutDone = process.stdout.drain<void>();
  unawaited(
    process.exitCode.then((int code) {
      if (!firstVerdict.isCompleted) {
        firstVerdict.completeError(
          StateError(
            'CLI exited ($code) before reporting a mutant verdict:\n'
            '${stderrLines.join('\n')}',
          ),
        );
      }
    }),
  );
  await firstVerdict.future.timeout(const Duration(seconds: 120));
  await reap();
  await Future.wait<Object?>(<Future<Object?>>[
    stdoutDone,
    stderrDone.catchError((Object _) => null),
  ]);

  final checkpoint = File(
    p.join(root, '.mutator', 'scopes', 'snapshot.json.resume.sqlite'),
  );
  expect(
    checkpoint.existsSync(),
    isTrue,
    reason: 'interrupted CLI run should leave .resume.sqlite',
  );
  expect(checkpoint.lengthSync(), greaterThan(0));

  final logs = <String>[];
  final resumed = await runMutation(
    RunOptions(
      root: root,
      typecheck: TypecheckMode.disabled,
      concurrency: 1,
      excludedMutators: _excludedMutators,
      log: logs.add,
    ),
  );
  expect(
    logs.any((String line) => line.startsWith('resumed ')),
    isTrue,
    reason:
        'second run should restore verdicts from .resume.sqlite:\n'
        '${logs.join('\n')}',
  );
  return (verdicts: _verdicts(resumed), resumed: true);
}

void main() {
  if (_insideMutationRun()) {
    test(
      'cold vs incremental parity is skipped inside a mutation run',
      () {},
      skip: 'heavy subprocess E2E tests do not run under mutation switching',
    );
    return;
  }

  late Directory workspace;
  late String root;
  late String backupRoot;

  setUpAll(() async {
    workspace = await Directory.systemTemp.createTemp('mutator_e2e_');
    root = p.join(workspace.path, 'pkg');
    backupRoot = p.join(workspace.path, 'backup');
    await Directory(backupRoot).create(recursive: true);
    await _writeFixture(root);
    await _pubGet(root);
    await _runIncremental(root);
  });

  tearDownAll(() async {
    if (workspace.existsSync()) {
      await workspace.delete(recursive: true);
    }
  });

  test(
    'replayed edits match fresh cold runs with 100% verdict identity',
    () async {
      // 1. Edit a function body.
      await _replaceInFile(
        root,
        'lib/calc.dart',
        'int add(int a, int b) => a + b;',
        'int add(int a, int b) {\n  final sum = a + b;\n  return sum;\n}',
      );
      await _assertParity(root, backupRoot, 'edit function body');

      // 2. Edit a helper function body.
      await _replaceInFile(
        root,
        'lib/calc.dart',
        'int helper(int x) => x + 1;',
        'int helper(int x) => 1 + x;',
      );
      await _assertParity(root, backupRoot, 'edit helper');

      // 3. Edit a pure top-level constant initializer without changing value.
      await _replaceInFile(
        root,
        'lib/calc.dart',
        'const int scale = 3;',
        'const int scale = 1 + 2;',
      );
      await _assertParity(root, backupRoot, 'edit pure top-level constant');

      // 4. Edit an existing test.
      await _replaceInFile(
        root,
        'test/calc_test.dart',
        'expect(add(1, 2), 3);',
        'expect(add(1, 2), 1 + 2);',
      );
      await _assertParity(root, backupRoot, 'edit test');

      // 5. Delete a test file that killed a mutant.
      await File(p.join(root, 'test', 'subtract_test.dart')).delete();
      await _assertParity(root, backupRoot, 'delete killing test');

      // 6. Add a new test covering previously uncovered code.
      await _writeFile(root, 'test/unused_test.dart', '''
import 'package:e2e_pkg/calc.dart';
import 'package:test/test.dart';

void main() {
  test('unused function multiplies', () {
    expect(unusedFunction(3), 15);
  });
}
''');
      await _assertParity(root, backupRoot, 'add new test');

      // 7. Rename a source file and update its importer.
      await File(p.join(root, 'lib', 'helpers.dart'))
          .rename(p.join(root, 'lib', 'renamed_helpers.dart'));
      await _replaceInFile(
        root,
        'test/calc_test.dart',
        "import 'package:e2e_pkg/helpers.dart';",
        "import 'package:e2e_pkg/renamed_helpers.dart';",
      );
      await _assertParity(root, backupRoot, 'rename file');

      // 8. Reorder top-level declarations.
      await _replaceInFile(
        root,
        'lib/calc.dart',
        'int subtract(int a, int b) => a - b;\n\nint helper(int x) => 1 + x;',
        'int helper(int x) => 1 + x;\n\nint subtract(int a, int b) => a - b;',
      );
      await _assertParity(root, backupRoot, 'reorder top-level statements');

      // 9. Edit pubspec.yaml (changes environment hash and invalidates cache).
      await _replaceInFile(
        root,
        'pubspec.yaml',
        'version: 0.1.0',
        'version: 0.2.0',
      );
      await _assertParity(root, backupRoot, 'edit pubspec.yaml');

      // 10. Interrupt a run mid-execution and resume from .resume.sqlite.
      await _replaceInFile(
        root,
        'lib/calc.dart',
        'int unusedFunction(int x) => x * 5;',
        '''
int unusedFunction(int x) => x * 5;

int combined(int a, int b) {
  final sum = a + b;
  final difference = a - b;
  return sum > difference ? sum - difference : difference - sum;
}
''',
      );
      await _replaceInFile(
        root,
        'test/unused_test.dart',
        "  test('unused function multiplies', () {\n    expect(unusedFunction(3), 15);\n  });",
        "  test('unused function multiplies', () {\n    expect(unusedFunction(3), 15);\n  });\n\n  test('combined handles both orders', () {\n    expect(combined(7, 3), 6);\n    expect(combined(3, 7), 14);\n  });",
      );
      final resumed = await _interruptAndResume(root);
      final mutatorDir = p.join(root, _mutatorDir);
      await _deleteIfExists(mutatorDir);
      final cold = await _runIncremental(root);
      expect(
        resumed.verdicts,
        equals(cold),
        reason: 'verdict mismatch for scenario "interrupt and resume"',
      );
    },
    timeout: const Timeout(Duration(minutes: 12)),
  );
}
