import 'dart:io';

import 'package:test/test.dart';

import '../../tool/verify.dart' as verify;

void main() {
  test('minimal, pre-push and full route tests and mutation scope', () {
    List<String> plan(String stage) => verify
        .verificationCommands(stage, 'BASE')
        .map((c) => c.join(' '))
        .toList();
    expect(plan('ci-minimal').single, startsWith('dart test test/core'));
    expect(
      plan('pre-push'),
      contains(startsWith('dart run tool/run_tests.dart')),
    );
    expect(plan('full'), contains('dart test'));
    for (final stage in ['pre-push', 'full']) {
      expect(plan(stage), contains('bash tool/run_quint.sh'));
      expect(plan(stage).last, contains('--since BASE --fail-on-survived'));
    }
  });

  if (Platform.isWindows ||
      Platform.environment.containsKey('MUTATOR_ACTIVE') ||
      Platform.environment['MUTATOR_SELF_HOST'] == '1' ||
      Platform.script.path.contains('.mutator_harness')) {
    return;
  }

  late Directory root;
  ProcessResult run(
    String exe,
    List<String> args, {
    int code = 0,
    Map<String, String> env = const {},
  }) {
    final result = Process.runSync(
      exe,
      args,
      workingDirectory: root.path,
      environment: env,
    );
    expect(result.exitCode, code, reason: '${result.stdout}\n${result.stderr}');
    return result;
  }

  String git(List<String> args) => (run('git', args).stdout as String).trim();
  String commit(String path) {
    File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync('void main() {}\n');
    git(['add', path]);
    git(['commit', '-qm', 'change']);
    return git(['rev-parse', 'HEAD']);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('verify_hooks_');
    addTearDown(() => root.deleteSync(recursive: true));
    for (final path in [
      'tool/behavioral_diff.sh',
      '.githooks/pre-push',
      '.githooks/pre-commit',
    ]) {
      File('${root.path}/$path').parent.createSync(recursive: true);
      File(path).copySync('${root.path}/$path');
    }
    git(['init', '-q']);
    git(['config', 'user.name', 'Tester']);
    git(['config', 'user.email', 'test@example.invalid']);
    git(['config', 'commit.gpgsign', 'false']);
    git(['config', 'core.hooksPath', '/dev/null']);
    git(['add', '.']);
    git(['update-ref', 'refs/remotes/origin/main', commit('README.md')]);
  });
  test('daily baseline handles first run, empty, docs, source and renames', () {
    String changed(String base) =>
        (run('bash', ['tool/behavioral_diff.sh', base]).stdout as String)
            .trim();
    expect(changed(''), 'true');
    expect(changed('HEAD'), 'false');
    final docs = commit('doc/how to.md');
    expect(changed('origin/main'), 'false');
    final code = commit('lib/a.dart');
    expect(changed(docs), 'true');
    git(['mv', 'lib/a.dart', 'notes.md']);
    git(['commit', '-qm', 'rename']);
    expect(changed(code), 'true');
    commit('skills/mutator/SKILL.md');
    expect(changed('HEAD^'), 'true');
  });
  test('pre-push skips new docs branches and deletes, propagates failure for code', () {
    final zero = '0' * 40;
    File('${root.path}/dart').writeAsStringSync(
      '#!/bin/sh\necho "\$@"'
      '\nexit 17\n',
    );
    run('chmod', ['+x', 'dart']);
    git(['add', 'dart']);
    final base = commit('base.md');
    git(['update-ref', 'refs/remotes/origin/main', base]);
    final docs = commit('doc/file.md');
    String push(String tip, String old, {int code = 0, bool skip = false}) =>
        run(
              'bash',
              [
                '-c',
                'bash .githooks/pre-push <<< "refs/heads/x $tip refs/heads/x $old"',
              ],
              code: code,
              env: {
                'PATH': '${root.path}:${Platform.environment['PATH']}',
                'SKIP_LOCAL_HOOKS': skip ? '1' : '0',
              },
            ).stdout
            as String;
    push(docs, zero);
    final tip = commit('tool/x.dart');
    push(zero, tip);
    push(tip, docs, skip: true);
    expect(
      push(tip, docs, code: 17),
      contains('run tool/verify.dart --stage pre-push'),
    );
    push(tip, zero, code: 17);
  });
  test('pre-commit stage checks the staged blob, ignoring later edits', () {
    final file = File('${root.path}/space file.dart')
      ..writeAsStringSync('void main(){}\n');
    git(['add', 'space file.dart']);
    file.writeAsStringSync('void main() {}\n');
    void check(int code) => run(
      Platform.resolvedExecutable,
      [File('tool/verify.dart').absolute.path, '--stage', 'pre-commit'],
      code: code,
      env: {'SKIP_LOCAL_HOOKS': '0'},
    );
    check(1);
    git(['add', 'space file.dart']);
    check(0);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
