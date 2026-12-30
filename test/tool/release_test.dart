import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/release.dart';
import '../support/cli_harness.dart';

void main() {
  test('a rejecting commit hook restores release files and index', () async {
    final dir = Directory.systemTemp.createTempSync('release_git_');
    addTearDown(() => dir.deleteSync(recursive: true));
    const files = [
      'pubspec.yaml',
      'lib/src/report/mte_report.dart',
      'CHANGELOG.md',
    ];
    for (final path in files) {
      File(p.join(dir.path, path))
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
    }
    await initGitRepo(dir.path);
    await runGit(dir.path, ['config', 'user.name', 'Test']);
    await runGit(dir.path, ['config', 'user.email', 'test@example.com']);
    final hook = File(p.join(dir.path, '.git/hooks/pre-commit'))
      ..writeAsStringSync('#!/bin/sh\necho rejected >&2\nexit 1\n');
    await Process.run('chmod', ['+x', hook.path]);
    for (final path in files) {
      File(p.join(dir.path, path)).writeAsStringSync('new');
    }
    await expectLater(
      commitReleaseFiles(dir.path, '1.0.0', files),
      throwsA(
        predicate((e) => e is ReleaseError && e.message.contains('rejected')),
      ),
    );
    expect((await runGit(dir.path, ['status', '--porcelain'])).stdout, isEmpty);
    expect((await runGit(dir.path, ['diff', '--cached'])).stdout, isEmpty);
  });

  test(
    'remote tag lookup fails closed when git cannot query the remote',
    () async {
      final dir = Directory.systemTemp.createTempSync('release_remote_');
      addTearDown(() => dir.deleteSync(recursive: true));
      await expectLater(
        checkRemoteTag(dir.path, '1.2.3'),
        throwsA(isA<ReleaseError>()),
      );
      await initGitRepo(dir.path);
      await checkRemoteTag(dir.path, '1.2.3');
      await runGit(dir.path, ['tag', '1.2.3']);
      await expectLater(
        checkRemoteTag(dir.path, '1.2.3'),
        throwsA(isA<ReleaseError>()),
      );
    },
  );

  test('registry lookup requires a verified response', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var code = 200;
    var body = '{"versions":[{"version":"1.0.0"}]}';
    server.listen((request) async {
      request.response
        ..statusCode = code
        ..write(body);
      await request.response.close();
    });
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}/');
    Future<bool> lookup(String version) =>
        isPublished('fixture', version, endpoint: endpoint);
    expect(await lookup('1.0.0'), isTrue);
    expect(await lookup('2.0.0'), isFalse);
    for (final invalid in ['{}', '{"versions":[{}]}', 'bad json']) {
      body = invalid;
      await expectLater(lookup('1.0.0'), throwsA(isA<ReleaseError>()));
    }
    code = 404;
    expect(await lookup('1.0.0'), isFalse);
    code = 503;
    await expectLater(lookup('1.0.0'), throwsA(isA<ReleaseError>()));
    await server.close(force: true);
    await expectLater(lookup('1.0.0'), throwsA(isA<ReleaseError>()));
  });
}
