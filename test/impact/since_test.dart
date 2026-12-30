import 'dart:io';

import 'package:mutator_dart/src/core/diff.dart' show SelectMode;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/impact/since.dart';
import 'package:mutator_dart/src/impact/test_impact.dart' show PriorDetection;
import 'package:mutator_dart/src/report/text_report.dart' show SkippedTest;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

MutantResult _result(
  String key,
  MutantStatus status,
  List<String> killedBy, [
  KillAttribution? attribution,
]) => MutantResult(
  key: key,
  file: '/project/lib/a.dart',
  scopeId: 'f',
  scopeHash: 'h',
  status: status,
  killedBy: killedBy,
  attribution: attribution,
  coveredBy: const <String>[],
);

TestInfo _test(String id) => TestInfo(id: id, fingerprint: 'fp', durationMs: 1);

void main() {
  late List<Directory> tempDirs;

  setUp(() {
    tempDirs = <Directory>[];
  });

  tearDown(() {
    for (final dir in tempDirs) {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    }
  });

  Directory tempDir([String prefix = 'mutator-since-']) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    tempDirs.add(dir);
    return dir;
  }

  void write(String root, String rel, String content) {
    final file = File(p.join(root, rel));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  String git(String root, List<String> args) {
    final result = Process.runSync(
      'git',
      args,
      workingDirectory: root,
      environment: <String, String>{
        ...Platform.environment,
        'GIT_AUTHOR_NAME': 'Fixture',
        'GIT_AUTHOR_EMAIL': 'fixture@example.com',
        'GIT_COMMITTER_NAME': 'Fixture',
        'GIT_COMMITTER_EMAIL': 'fixture@example.com',
      },
    );
    if (result.exitCode != 0) {
      throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
    }
    return result.stdout as String;
  }

  String initRepo(Map<String, String> files) {
    final root = tempDir().path;
    git(root, <String>['init', '-q', '-b', 'main']);
    files.forEach((String rel, String content) => write(root, rel, content));
    git(root, <String>['add', '-A']);
    git(root, <String>['commit', '-q', '-m', 'base']);
    return root;
  }

  Mutant mutant(String key, String file, Range range, {Range? scopeRange}) =>
      Mutant(
        key: key,
        file: file,
        mutator: 'ArithmeticOperator',
        range: range,
        location: const Location(
          start: Position(line: 1, column: 0),
          end: Position(line: 1, column: 1),
        ),
        original: '+',
        replacement: '-',
        scope: Scope(
          id: 'f',
          hash: 'h',
          range: scopeRange ?? range,
          location: const Location(
            start: Position(line: 1, column: 0),
            end: Position(line: 1, column: 1),
          ),
        ),
      );

  group('changesSince and diffTouched', () {
    test('preserves untracked unicode and whitespace paths', () {
      final root = initRepo({'README': 'fixture'});
      const paths = ['test/日本語_test.dart', ' leading.dart', 'trailing.dart '];
      for (final path in paths) {
        write(root, path, 'void main() {}');
      }
      expect(changesSince(root, 'HEAD').lines.keys, unorderedEquals(paths));
    });

    test('collects edits, renames, deletions, and untracked files', () {
      final root = initRepo(<String, String>{
        'lib/a.dart': 'int a() => 1;\nint b() => 2;\n',
        'lib/old.dart': 'int old() => 0;\n',
        'lib/ren.dart': 'int ren() => 3;\n',
      });
      write(root, 'lib/a.dart', 'int a() => 1;\nint b() => 20;\n');
      File(p.join(root, 'lib/old.dart')).deleteSync();
      git(root, <String>['mv', 'lib/ren.dart', 'lib/moved.dart']);
      write(root, 'lib/untracked.dart', 'int u() => 4;\n');
      write(root, 'lib/staged.dart', 'int s() => 5;\n');
      git(root, <String>['add', 'lib/staged.dart']);

      final changes = changesSince(root, 'HEAD');
      expect(changes.lines['lib/a.dart'], equals(<int>[1, 2]));
      expect(changes.lines.containsKey('lib/moved.dart'), isTrue);
      expect(changes.lines['lib/moved.dart'], isEmpty);
      expect(changes.lines.containsKey('lib/old.dart'), isFalse);
      expect(changes.lines['lib/untracked.dart'], isNull);
      expect(changes.lines['lib/staged.dart'], equals(<int>[1]));
      expect(
        changes.removed,
        unorderedEquals(<String>['lib/old.dart', 'lib/ren.dart']),
      );
      expect(changes.toString(), contains('removed: 2'));
    });

    test('diffTouched respects node and scope granularity and whole files', () {
      final root = initRepo(<String, String>{
        'lib/a.dart': 'int f(int x) {\n  return x + 1;\n}\n\nint g(int x) {\n  return x * 2;\n}\n',
      });
      final relative = File(p.join(root, 'lib/a.dart'));
      final source = relative.readAsStringSync();
      final abs = p.normalize(relative.path);
      final inF = mutant('f-in', abs, const Range(start: 16, end: 21));
      final outside = mutant(
        'g-out',
        abs,
        Range(start: source.indexOf('x * 2'), end: source.indexOf('x * 2') + 5),
        scopeRange: Range(start: source.indexOf('int g'), end: source.length),
      );
      final fScope = mutant(
        'f-scope',
        abs,
        const Range(start: 16, end: 21),
        scopeRange: Range(start: 0, end: source.indexOf('int g')),
      );
      final touchedNode = diffTouched(
        root,
        <String, List<int>?>{
          'lib/a.dart': <int>[2],
        },
        <Mutant>[inF, outside],
        SelectMode.node,
      );
      expect(touchedNode, equals(<String>{'f-in'}));

      final touchedScope = diffTouched(
        root,
        <String, List<int>?>{
          'lib/a.dart': <int>[2],
        },
        <Mutant>[fScope, outside],
        SelectMode.scope,
      );
      expect(touchedScope, equals(<String>{'f-scope'}));

      final whole = diffTouched(
        root,
        <String, List<int>?>{'lib/a.dart': null},
        <Mutant>[inF, outside],
        SelectMode.scope,
      );
      expect(whole, equals(<String>{'f-in', 'g-out'}));
    });
  });

  group('sinceFocus', () {
    test('marks touched mutants diff and lost-detector kills recheck', () {
      final attribution = KillAttribution(
        tests: const <String>['test/a_test.dart#attr'],
        files: const <String>[],
        loadErrors: const <String>[],
      );
      final previous = <MutantResult>[
        _result('lost', MutantStatus.killed, <String>['gone#1']),
        _result('partial', MutantStatus.killed, <String>[
          'gone#1',
          'present#1',
        ]),
        _result('present', MutantStatus.killed, <String>['present#1']),
        _result('attribution', MutantStatus.killed, <String>[
          'gone#1',
        ], attribution),
        _result('unattributed', MutantStatus.killed, const <String>[]),
        _result('survived', MutantStatus.survived, const <String>[]),
        _result('touched-lost', MutantStatus.killed, <String>['gone#1']),
      ];
      final focus = sinceFocus(
        <String>{'touched', 'touched-lost'},
        previous,
        <TestInfo>[_test('present#1')],
        <PriorDetection>[
          PriorDetection(
            key: 'history-lost',
            previousKillers: const <String>['gone#1'],
            scopeHash: 'h',
          ),
          PriorDetection(
            key: 'history-present',
            previousKillers: const <String>['present#1'],
            scopeHash: 'h',
          ),
          PriorDetection(
            key: 'touched',
            previousKillers: const <String>['gone#1'],
            scopeHash: 'h',
          ),
        ],
      );
      expect(focus['touched'], equals('diff'));
      expect(focus['touched-lost'], equals('diff'));
      expect(focus['lost'], equals('recheck'));
      expect(focus['partial'], isNull);
      expect(focus['present'], isNull);
      expect(focus['attribution'], equals('recheck'));
      expect(focus['unattributed'], equals('recheck'));
      expect(focus['survived'], isNull);
      expect(focus['history-lost'], equals('recheck'));
      expect(focus['history-present'], isNull);
    });
  });

  group('uncollectedTests', () {
    test('finds changed test-looking files the runner did not collect', () {
      final changed = <String>[
        'test/a_test.dart',
        'test/b_test.dart',
        'test/helper.dart',
        'lib/a.dart',
        'test/fixtures/x_test.dart.snap',
        'package/test/c_test.dart',
        '__tests__/d.dart',
        'e.test.dart',
        'f.spec.dart',
        'nested_test.dart',
      ];
      expect(
        uncollectedTests(changed, <String>{'test/a_test.dart'}),
        equals(<String>[
          '__tests__/d.dart',
          'e.test.dart',
          'f.spec.dart',
          'nested_test.dart',
          'package/test/c_test.dart',
          'test/b_test.dart',
        ]),
      );
      expect(
        uncollectedTests(changed, <String>{
          'test/a_test.dart',
        }, (String file) => file == 'test/b_test.dart'),
        equals(<String>[
          '__tests__/d.dart',
          'e.test.dart',
          'f.spec.dart',
          'nested_test.dart',
          'package/test/c_test.dart',
        ]),
      );
    });
  });

  group('skippedTests', () {
    test('detects skipped prefixed and unprefixed widget tests', () {
      const source = """import 'package:flutter_test/flutter_test.dart' as ft;
void main() {
  ft.testWidgets('disabled', (_) {}, skip: true);
  testWidgets('also disabled', (_) {}, skip: true);
  ft.testWidgets('enabled', (_) {}, skip: false);
  other.test('unrelated', () {}, skip: true);
}""";
      expect(
        skippedTests('test/widget_test.dart', source, [
          3,
          4,
          5,
          6,
        ]).map((s) => s.line),
        [3, 4],
      );
    });

    test('detects skip: in Dart test(...) and group(...) calls', () {
      const source = '''
import 'package:test/test.dart';

void main() {
  test('a', () {});
  test('b', () {}, skip: true);
  test('c', () {}, skip: 'not ready');
  group('d', () {}, skip: true);
  test('e', () {}, skip: false);
  test('f', () {}, skip: null);
  test('g', () => foo(skip: true));
  // test('comment', () {}, skip: true);
  test('string', () {}, skip: 'late');
  group(
    'multi',
    () {},
    skip: 'multi reason',
  );
  group('x', () {}, reason: 'described');
}
''';
      final sourceLines = source.split('\n');
      int lineOf(String needle, [int from = 0]) {
        final index = sourceLines.indexWhere(
          (String line) => line.contains(needle),
          from,
        );
        return index + 1;
      }

      final all = <int>[for (var i = 0; i < sourceLines.length; i++) i + 1];
      final skipped = skippedTests('test/a_test.dart', source, all);
      expect(
        skipped.map((SkippedTest s) => s.line).toList(),
        equals(<int>[
          lineOf("test('b'"),
          lineOf("test('c'"),
          lineOf("group('d'"),
          lineOf("test('string'"),
          lineOf("skip: 'multi reason'"),
        ]),
      );
      expect(skipped.first.file, equals('test/a_test.dart'));
      expect(skipped.first.text, equals("test('b', () {}, skip: true);"));
      expect(
        skippedTests('test/a_test.dart', source, <int>[lineOf("test('a'")]),
        isEmpty,
      );
      expect(
        skippedTests('test/a_test.dart', source, <int>[
          lineOf("test('b'"),
          lineOf("test('e'"),
          lineOf("test('f'"),
        ]),
        hasLength(1),
      );
      // Parse errors and non-test files never produce entries.
      expect(skippedTests('lib/a.dart', source, all), isEmpty);
      expect(skippedTests('test/a_test.dart', 'void main( {', all), isEmpty);
      // A generic invocation path still parses and reports skip arguments.
      const generic = "void main() { test<dynamic>('g', () {}, skip: true); }";
      expect(skippedTests('test/g_test.dart', generic, <int>[1]), hasLength(1));
    });

    test(
      'skippedInDiff scans changed lines and whole untracked test files',
      () {
        final root = initRepo(<String, String>{
          'test/a_test.dart': "void main() {\n  test('a', () {});\n}\n",
        });
        write(
          root,
          'test/a_test.dart',
          "void main() {\n  test('a', () {});\n  test('b', () {}, skip: true);\n}\n",
        );
        write(
          root,
          'test/new_test.dart',
          "void main() { test('n', () {}, skip: true); }\n",
        );
        write(
          root,
          'lib/a.dart',
          "void main() { test('x', () {}, skip: true); }\n",
        );
        final changes = changesSince(root, 'HEAD');
        final warnings = skippedInDiff(root, changes.lines);
        expect(
          warnings.map((SkippedTest s) => '${s.file}:${s.line}').toList(),
          equals(<String>['test/a_test.dart:3', 'test/new_test.dart:1']),
        );
      },
    );

    test('diffTouched skips non-UTF-8 binary files without mutants', () {
      final root = tempDir();
      File(p.join(root.path, 'assets', 'icon.png'))
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(<int>[0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFE]);
      final touched = diffTouched(
        root.path,
        <String, List<int>?>{'assets/icon.png': null},
        const <Mutant>[],
        SelectMode.node,
      );
      expect(touched, isEmpty);
    });
  });
}
