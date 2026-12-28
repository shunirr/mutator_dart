import 'dart:io';

import 'package:mutator_dart/src/core/diff.dart';
import 'package:mutator_dart/src/git/git_client.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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

  Directory tempDir([String prefix = 'mutator-git-']) {
    final dir = Directory.systemTemp.createTempSync(prefix);
    tempDirs.add(dir);
    return dir;
  }

  void write(String root, String rel, String content) {
    final file = File(p.join(root, rel));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  Map<String, String> gitTestEnv() => <String, String>{
    ...Platform.environment,
    'GIT_AUTHOR_NAME': 'Fixture',
    'GIT_AUTHOR_EMAIL': 'fixture@example.com',
    'GIT_COMMITTER_NAME': 'Fixture',
    'GIT_COMMITTER_EMAIL': 'fixture@example.com',
  };

  String git(String root, List<String> args) {
    final result = Process.runSync(
      'git',
      args,
      workingDirectory: root,
      environment: gitTestEnv(),
    );
    if (result.exitCode != 0) {
      throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
    }
    return result.stdout as String;
  }

  String initRepo([Map<String, String> files = const <String, String>{}]) {
    final dir = tempDir();
    final root = dir.path;
    git(root, <String>['init', '-q', '-b', 'main']);
    files.forEach((String rel, String content) => write(root, rel, content));
    if (files.isNotEmpty) {
      git(root, <String>['add', '-A']);
    }
    git(root, <String>['commit', '-q', '--allow-empty', '-m', 'base']);
    return root;
  }

  group('gitEnvironment', () {
    test('strips repository-targeting hook variables, case-insensitively', () {
      final env = <String, String>{
        'GIT_DIR': 'hook/git',
        'git_work_tree': 'hook/tree',
        'GIT_COMMON_DIR': 'hook/common',
        'GIT_IMPLICIT_WORK_TREE': '0',
        'GIT_PREFIX': 'hook/',
        'GIT_INDEX_FILE': 'hook/index',
        'GIT_OBJECT_DIRECTORY': 'hook/objects',
        'GIT_ALTERNATE_OBJECT_DIRECTORIES': 'hook/alternate',
        'GIT_SHALLOW_FILE': 'hook/shallow',
        'GIT_GRAFT_FILE': 'hook/graft',
        'GIT_REPLACE_REF_BASE': 'refs/replace/',
        'GIT_NO_REPLACE_OBJECTS': '1',
        'GIT_NAMESPACE': 'ns',
        'GIT_QUARANTINE_PATH': 'hook/quarantine',
        'GIT_CONFIG': 'hook/config',
        'GIT_CONFIG_COUNT': '1',
        'GIT_CONFIG_PARAMETERS': "'core.x=y'",
        'PATH': 'bin',
        'GIT_AUTHOR_NAME': 'fixture',
        'GIT_CONFIG_NOSYSTEM': '1',
      };
      expect(
        gitEnvironment(env),
        equals(<String, String>{
          'PATH': 'bin',
          'GIT_AUTHOR_NAME': 'fixture',
          'GIT_CONFIG_NOSYSTEM': '1',
        }),
      );
      expect(env['GIT_DIR'], equals('hook/git'));
    });
  });

  group('runGit and mergeBase', () {
    test('runs commands in the requested repository', () {
      final root = initRepo(<String, String>{'a.txt': 'one\n'});
      expect(
        runGit(root, <String>['rev-parse', '--is-inside-work-tree']).trim(),
        equals('true'),
      );
      final client = GitClient(root);
      expect(
        client.run(<String>['rev-parse', '--abbrev-ref', 'HEAD']).trim(),
        equals('main'),
      );
    });

    test(
      'throws GitException with stderr and with an empty-stderr failure',
      () {
        final root = initRepo();
        expect(
          () => runGit(root, <String>['rev-parse', '--verify', 'missing-ref']),
          throwsA(
            isA<GitException>().having(
              (GitException e) => e.toString(),
              'message',
              allOf(contains('rev-parse'), contains('exit')),
            ),
          ),
        );
      },
    );

    test('uses the merge base of since and HEAD, not the since tip', () {
      final root = initRepo(<String, String>{'base.txt': 'base\n'});
      git(root, <String>['checkout', '-q', '-b', 'feature']);
      write(root, 'feature.txt', 'feature\n');
      git(root, <String>['add', '-A']);
      git(root, <String>['commit', '-q', '-m', 'feature']);
      final featureTip = git(root, <String>['rev-parse', 'HEAD']).trim();
      git(root, <String>['checkout', '-q', 'main']);
      write(root, 'main.txt', 'main\n');
      git(root, <String>['add', '-A']);
      git(root, <String>['commit', '-q', '-m', 'main']);
      final expectedBase = git(root, <String>[
        'merge-base',
        'feature',
        'HEAD',
      ]).trim();
      expect(mergeBase(root, 'feature'), equals(expectedBase));
      expect(mergeBase(root, 'feature'), isNot(equals(featureTip)));
      expect(GitClient(root).mergeBase('feature'), equals(expectedBase));

      final files = changedFiles(root, 'feature');
      expect(files, contains('main.txt'));
      expect(files, isNot(contains('feature.txt')));
      final clientFiles = GitClient(root).changedFiles('feature');
      expect(clientFiles, equals(files));
    });

    test(
      'falls back to since when no merge base exists and rejects bad revisions',
      () {
        final root = initRepo();
        expect(mergeBase(root, 'bogus-revision'), equals('bogus-revision'));
        expect(() => mergeBase(root, ''), throwsArgumentError);
        expect(() => mergeBase(root, '-x'), throwsArgumentError);
        expect(() => gitDiff(root, ''), throwsArgumentError);
        expect(() => changedFiles(root, '-x'), throwsArgumentError);
      },
    );
  });

  group('changedFiles and gitDiff', () {
    test('reports edits, renames, deletions, and untracked files', () {
      final root = initRepo(<String, String>{
        'lib/a.dart': 'int a() => 1;\n',
        'lib/b.dart': 'int b() => 2;\n',
        'lib/c.dart': 'int c() => 3;\n',
      });
      write(root, 'lib/a.dart', 'int a() => 10;\n');
      git(root, <String>['mv', 'lib/b.dart', 'lib/renamed.dart']);
      File(p.join(root, 'lib/c.dart')).deleteSync();
      write(root, 'test/new_test.dart', 'void main() {}\n');

      final withoutUntracked = changedFiles(root, 'HEAD');
      expect(
        withoutUntracked.toSet(),
        containsAll(<String>['lib/a.dart', 'lib/renamed.dart', 'lib/c.dart']),
      );
      expect(withoutUntracked, isNot(contains('test/new_test.dart')));

      final withUntracked = changedFiles(root, 'HEAD', untracked: true);
      expect(withUntracked, contains('test/new_test.dart'));
      expect(
        GitClient(root).changedFiles('HEAD', untracked: true),
        equals(withUntracked),
      );

      final parsed = parseUnifiedDiff(gitDiff(root, 'HEAD'));
      final byNew = <String?, FileDiff>{
        for (final diff in parsed) diff.newPath: diff,
      };
      expect(byNew['lib/a.dart']!.oldPath, equals('lib/a.dart'));
      expect(byNew['lib/renamed.dart']!.oldPath, equals('lib/b.dart'));
      final deleted = parsed.singleWhere(
        (FileDiff diff) => diff.oldPath == 'lib/c.dart',
      );
      expect(deleted.newPath, isNull);
      expect(changedLines(byNew['lib/a.dart']!), equals(<int>[1]));
      expect(GitClient(root).diff('HEAD'), equals(gitDiff(root, 'HEAD')));
    });

    test('reports created files and handles a new staged file', () {
      final root = initRepo(<String, String>{'lib/a.dart': 'int a() => 1;\n'});
      write(root, 'lib/new.dart', 'int n() => 0;\n');
      git(root, <String>['add', 'lib/new.dart']);
      final files = changedFiles(root, 'HEAD');
      expect(files, equals(<String>['lib/new.dart']));
      final parsed = parseUnifiedDiff(gitDiff(root, 'HEAD'));
      expect(parsed.single.oldPath, isNull);
      expect(parsed.single.newPath, equals('lib/new.dart'));
    });

    test('ignores GIT_* hook paths supplied in the child environment', () {
      final root = initRepo();
      write(root, 'local.txt', 'untracked\n');
      expect(changedFiles(root, 'HEAD'), isEmpty);
      expect(GitClient(root).changedFiles('HEAD'), isEmpty);
      final polluted = <String, String>{
        ...Platform.environment,
        'GIT_DIR': p.join(root, 'absent-git-dir'),
        'GIT_INDEX_FILE': p.join(root, 'absent-index'),
        'GIT_WORK_TREE': p.join(root, 'absent-work-tree'),
      };
      expect(
        changedFiles(root, 'HEAD', untracked: true, environment: polluted),
        equals(<String>['local.txt']),
      );
      final client = GitClient(root, environment: polluted);
      expect(
        client.run(<String>['rev-parse', '--is-inside-work-tree']).trim(),
        equals('true'),
      );
      expect(
        client.changedFiles('HEAD', untracked: true),
        equals(<String>['local.txt']),
      );
      expect(
        runGit(root, <String>[
          'rev-parse',
          '--is-inside-work-tree',
        ], environment: polluted).trim(),
        equals('true'),
      );
    });
  });
}
