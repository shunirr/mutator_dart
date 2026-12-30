// Release automation for mutator_dart.
//
// Usage: dart run tool/release.dart <version> [options]
//
// The script:
//   1. Preflights git state, tag availability, pub.dev, CHANGELOG, and version.
//   2. Updates pubspec.yaml and lib/src/report/mte_report.dart.
//   3. Runs format/analyze/doc/tests.
//   4. Commits the version bump (and runs `dart pub publish --dry-run`).
//   5. Publishes to pub.dev with `dart pub publish --force`.
//   6. Creates an annotated `<version>` tag and pushes commit + tag atomically.

import 'dart:convert';
import 'dart:io';

final RegExp _semverPattern = RegExp(
  r'^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)'
  r'(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$',
);

/// Error type for release failures with a user-facing message.
final class ReleaseError implements Exception {
  ReleaseError(this.message);
  final String message;

  @override
  String toString() => message;
}

Future<void> main(List<String> arguments) async {
  String? version;
  var dryRun = false;
  var yes = false;
  var skipTests = false;
  var skipPublish = false;
  var noPush = false;
  var remote = 'origin';
  var branch = 'main';

  for (var i = 0; i < arguments.length; i++) {
    final arg = arguments[i];
    switch (arg) {
      case '-h':
      case '--help':
        _usage();
        return;
      case '--dry-run':
        dryRun = true;
        break;
      case '-y':
      case '--yes':
        yes = true;
        break;
      case '--skip-tests':
        skipTests = true;
        break;
      case '--skip-publish':
        skipPublish = true;
        break;
      case '--no-push':
        noPush = true;
        break;
      case '--remote':
        if (++i >= arguments.length) {
          throw ReleaseError('Missing value for --remote');
        }
        remote = arguments[i];
        break;
      case '--branch':
        if (++i >= arguments.length) {
          throw ReleaseError('Missing value for --branch');
        }
        branch = arguments[i];
        break;
      default:
        if (arg.startsWith('-')) {
          throw ReleaseError('Unknown option: $arg');
        }
        if (version != null) {
          throw ReleaseError('Unexpected argument: $arg');
        }
        version = arg;
    }
  }
  if (version == null) {
    _usage();
    exitCode = 64;
    return;
  }

  try {
    await _release(
      version,
      dryRun: dryRun,
      yes: yes,
      skipTests: skipTests,
      skipPublish: skipPublish,
      noPush: noPush,
      remote: remote,
      branch: branch,
    );
  } on ReleaseError catch (error) {
    stderr.writeln('release: $error');
    exitCode = 1;
  }
}

void _usage() {
  stdout.writeln('Usage: dart run tool/release.dart <version> [options]');
  stdout.writeln('''
Options:
  --dry-run        Run preflight checks and print the plan without changes.
  -y, --yes        Skip the confirmation prompt.
  --skip-tests     Skip the test suite (format, analyze, and docs still run).
  --skip-publish   Commit/tag/push without publishing to pub.dev.
  --no-push        Do not push the release commit or tag.
  --remote <name>  Git remote to push to (default: origin).
  --branch <name>  Release branch (default: main); must be checked out and
                   synchronized with origin/<name> before running.
  -h, --help       Show this help.''');
}

Future<void> _release(
  String version, {
  required bool dryRun,
  required bool yes,
  required bool skipTests,
  required bool skipPublish,
  required bool noPush,
  required String remote,
  required String branch,
}) async {
  _step('Preflight');
  if (!_semverPattern.hasMatch(version)) {
    throw ReleaseError('invalid version "$version" (expected SemVer X.Y.Z)');
  }

  final pubspecPath = 'pubspec.yaml';
  final mtePath = 'lib/src/report/mte_report.dart';
  final pubspec = _readFile(pubspecPath);
  final mte = _readFile(mtePath);
  final nameMatch = RegExp(
    r'^name:\s*(\S+)\s*$',
    multiLine: true,
  ).firstMatch(pubspec);
  final versionMatch = RegExp(
    r'^version:\s*(\S+)\s*$',
    multiLine: true,
  ).firstMatch(pubspec);
  if (nameMatch == null || versionMatch == null) {
    throw ReleaseError('could not read package name/version from $pubspecPath');
  }
  final package = nameMatch.group(1)!;
  final current = versionMatch.group(1)!;
  if (version == current) {
    throw ReleaseError('version $version is already the current version');
  }
  if (_compareVersions(version, current) <= 0) {
    throw ReleaseError(
      'version $version must be greater than current version $current',
    );
  }
  if (!RegExp(r"const String mutatorVersion = '[^']*';").hasMatch(mte)) {
    throw ReleaseError('could not find mutatorVersion in $mtePath');
  }
  final changelogPath = 'CHANGELOG.md';
  final changelog = _readFile(changelogPath);
  final hasChangelogEntry = RegExp(
    '^##\\s+\\[?${RegExp.escape(version)}\\]?(?:\\s|\$)',
    multiLine: true,
  ).hasMatch(changelog);

  final status = await _git(['status', '--porcelain']);
  _check(
    (status.stdout as String).trim().isEmpty,
    'working tree is not clean:\n${status.stdout}',
  );
  final currentBranch = await _gitOut(['rev-parse', '--abbrev-ref', 'HEAD']);
  _check(
    currentBranch == branch,
    'release must run on branch "$branch" (currently "$currentBranch")',
  );

  final fetch = await _git(['fetch', '--tags', remote]);
  if (fetch.exitCode != 0) {
    throw ReleaseError('git fetch $remote failed:\n${_combined(fetch)}');
  }
  final head = await _gitOut(['rev-parse', 'HEAD']);
  final remoteHead = await _gitOut([
    'rev-parse',
    'refs/remotes/$remote/$branch',
  ]);
  _check(
    head == remoteHead,
    'local $branch ($head) is not synchronized with $remote/$branch '
    '($remoteHead); pull or push first',
  );

  final localTag = await _git([
    'rev-parse',
    '--quiet',
    '--verify',
    'refs/tags/$version',
  ]);
  _check(localTag.exitCode != 0, 'tag $version already exists locally');
  await checkRemoteTag(remote, version);
  if (await isPublished(package, version)) {
    throw ReleaseError('$package $version is already published on pub.dev');
  }

  String? changelogSection;
  if (!hasChangelogEntry) {
    final lastTagResult = await _git(const <String>[
      'describe',
      '--tags',
      '--abbrev=0',
      '--match',
      '[0-9]*.[0-9]*.[0-9]*',
      'HEAD',
    ]);
    final lastTag = lastTagResult.exitCode == 0
        ? (lastTagResult.stdout as String).trim()
        : null;
    final range = lastTag == null ? 'HEAD' : '$lastTag..HEAD';
    final log = await _git(<String>[
      'log',
      '--no-merges',
      '--pretty=format:%s',
      range,
    ]);
    if (log.exitCode != 0) {
      throw ReleaseError('git log $range failed:\n${_combined(log)}');
    }
    final subjects = (log.stdout as String)
        .split('\n')
        .map((String line) => line.trim())
        .where(
          (String line) =>
              line.isNotEmpty && !line.startsWith('chore(release):'),
        )
        .toList();
    final bullets = subjects.isEmpty
        ? <String>['- No notable changes.']
        : <String>[for (final subject in subjects) '- $subject'];
    changelogSection = '## $version\n\n${bullets.join('\n')}\n';
  }

  final plan = <String>[
    'update $pubspecPath and $mtePath to $version',
    if (hasChangelogEntry)
      'keep existing $changelogPath entry for $version'
    else
      'prepend $changelogPath section for $version from commits since the last tag',
    if (!skipTests) 'run dart format, dart analyze, dart doc, and tests',
    if (skipTests) 'run dart format, dart analyze, and dart doc',
    'commit chore(release): $version',
    if (!skipPublish) 'publish $package $version to pub.dev',
    'tag $version and push ${noPush ? '(skipped: --no-push)' : 'to $remote/$branch'}',
  ];
  if (dryRun) {
    stdout.writeln('Dry run: preflight passed; would:');
    for (final item in plan) {
      stdout.writeln('  - $item');
    }
    return;
  }
  if (!yes) {
    stdout.writeln('Release $package $version from $current:');
    for (final item in plan) {
      stdout.writeln('  - $item');
    }
    stdout.write('Proceed? [y/N] ');
    final answer = stdin.readLineSync()?.trim().toLowerCase() ?? '';
    if (answer != 'y' && answer != 'yes') {
      stdout.writeln('Aborted.');
      return;
    }
  }

  String? originalPubspec;
  String? originalMte;
  String? originalChangelog;
  var committed = false;
  var published = false;
  try {
    originalPubspec = pubspec;
    originalMte = mte;
    originalChangelog = changelog;
    final updatedPubspec = pubspec.replaceFirstMapped(
      RegExp(r'^version:\s*\S+\s*$', multiLine: true),
      (_) => 'version: $version',
    );
    final updatedMte = mte.replaceFirstMapped(
      RegExp(r"const String mutatorVersion = '[^']*';"),
      (_) => "const String mutatorVersion = '$version';",
    );
    File(pubspecPath).writeAsStringSync(updatedPubspec);
    File(mtePath).writeAsStringSync(updatedMte);
    if (changelogSection != null) {
      final trimmed = changelog.trimLeft();
      File(changelogPath).writeAsStringSync(
        trimmed.isEmpty ? changelogSection : '$changelogSection\n$trimmed',
      );
    }

    _step('Validate');
    await _runDart(const <String>[
      'format',
      '--output=none',
      '--set-exit-if-changed',
      'lib',
      'bin',
      'test',
      'tool',
    ]);
    await _runDart(const <String>['analyze', '--fatal-infos']);
    await _runDart(const <String>['doc', '--dry-run']);
    if (!skipTests) {
      await _runDart(const <String>['run', 'tool/run_tests.dart']);
    }

    _step('Commit');
    await commitReleaseFiles(Directory.current.path, version, [
      pubspecPath,
      mtePath,
      changelogPath,
    ]);
    committed = true;

    if (!skipPublish) {
      _step('Publish');
      final dry = await _runDart(const <String>[
        'pub',
        'publish',
        '--dry-run',
      ], capture: true);
      _check(
        _combined(dry).contains('Package has 0 warnings.'),
        'dart pub publish --dry-run did not report 0 warnings:\n${_combined(dry)}',
      );
      final publish = await _runDart(const <String>[
        'pub',
        'publish',
        '--force',
      ], capture: true);
      if (publish.exitCode != 0) {
        throw ReleaseError('dart pub publish failed:\n${_combined(publish)}');
      }
      published = true;
      stdout.writeln(_combined(publish).trim());
    }

    _step('Tag and push');
    final tag = await _git(['tag', '-a', version, '-m', 'Release $version']);
    if (tag.exitCode != 0) {
      throw ReleaseError('git tag failed:\n${_combined(tag)}');
    }
    if (noPush) {
      stdout.writeln(
        'Skipped push (--no-push); tag $version created locally. '
        'If releasing through a PR, delete and recreate this tag on the '
        'merged commit before publishing.',
      );
    } else {
      final push = await _git([
        'push',
        '--atomic',
        remote,
        'HEAD:refs/heads/$branch',
        'refs/tags/$version',
      ]);
      if (push.exitCode != 0) {
        throw ReleaseError(
          'git push failed (commit and tag kept locally):\n${_combined(push)}',
        );
      }
    }
    _step('Done: released $package $version');
    stdout.writeln(
      published
          ? 'Published: https://pub.dev/packages/$package/versions/$version'
          : 'Published: skipped (--skip-publish)',
    );
  } catch (error) {
    if (!committed &&
        originalPubspec != null &&
        originalMte != null &&
        originalChangelog != null) {
      File(pubspecPath).writeAsStringSync(originalPubspec);
      File(mtePath).writeAsStringSync(originalMte);
      File(changelogPath).writeAsStringSync(originalChangelog);
      stderr.writeln(
        'release: restored $pubspecPath, $mtePath, and $changelogPath',
      );
    } else if (committed && !published) {
      stderr.writeln(
        'release: version commit kept locally; inspect it or reset with '
        '`git reset --hard HEAD~1`.',
      );
    }
    rethrow;
  }
}

void _step(String message) => stdout.writeln('[release] $message');

void _check(bool condition, String message) {
  if (!condition) {
    throw ReleaseError(message);
  }
}

String _readFile(String path) => File(path).readAsStringSync();

String _combined(ProcessResult result) => '${result.stdout}${result.stderr}';

Future<ProcessResult> _git(List<String> args) =>
    Process.run('git', args, stdoutEncoding: utf8, stderrEncoding: utf8);

Future<String> _gitOut(List<String> args) async {
  final result = await _git(args);
  if (result.exitCode != 0) {
    throw ReleaseError('git ${args.join(' ')} failed:\n${_combined(result)}');
  }
  return (result.stdout as String).trim();
}

Future<void> checkRemoteTag(String remote, String version) async {
  final remoteTag = await _gitOut([
    'ls-remote',
    '--tags',
    remote,
    'refs/tags/$version',
  ]);
  _check(remoteTag.isEmpty, 'tag $version already exists on $remote');
}

Future<void> commitReleaseFiles(
  String root,
  String version,
  List<String> files,
) async {
  try {
    await _gitOut(['-C', root, 'add', '--', ...files]);
    await _gitOut(['-C', root, 'commit', '-m', 'chore(release): $version']);
  } on ReleaseError {
    await _gitOut([
      '-C',
      root,
      'restore',
      '--source=HEAD',
      '--staged',
      '--worktree',
      '--',
      ...files,
    ]);
    rethrow;
  }
}

Future<ProcessResult> _runDart(
  List<String> args, {
  bool capture = false,
}) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    args,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw ReleaseError(
      'dart ${args.join(' ')} failed:\n${_combined(result).trim()}',
    );
  }
  if (!capture) {
    final output = _combined(result).trim();
    if (output.isNotEmpty) {
      stdout.writeln(output);
    }
  }
  return result;
}

Future<bool> isPublished(
  String package,
  String version, {
  Uri? endpoint,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(
      endpoint ?? Uri.parse('https://pub.dev/api/packages/$package'),
    );
    final response = await request.close().timeout(const Duration(seconds: 15));

    if (response.statusCode == 404) {
      return false;
    }
    if (response.statusCode != 200) {
      throw ReleaseError('pub.dev returned HTTP ${response.statusCode}');
    }
    final body = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 15));
    final decoded = jsonDecode(body);
    if (decoded case {'versions': final List<Object?> versions}) {
      if (versions.every(
        (entry) => entry is Map && entry['version'] is String,
      )) {
        return versions.any((entry) => (entry as Map)['version'] == version);
      }
    }
    throw ReleaseError('Unexpected pub.dev versions response');
  } on ReleaseError {
    rethrow;
  } on Exception catch (error) {
    throw ReleaseError('Could not verify published versions: $error');
  } finally {
    client.close(force: true);
  }
}

int _compareVersions(String a, String b) {
  final aParts = _versionParts(a);
  final bParts = _versionParts(b);
  for (var i = 0; i < 3; i++) {
    final cmp = aParts.core[i].compareTo(bParts.core[i]);
    if (cmp != 0) {
      return cmp;
    }
  }
  final aPre = aParts.pre;
  final bPre = bParts.pre;
  if (aPre == null && bPre == null) {
    return 0;
  }
  if (aPre == null) {
    return 1;
  }
  if (bPre == null) {
    return -1;
  }
  final length = aPre.length < bPre.length ? aPre.length : bPre.length;
  for (var i = 0; i < length; i++) {
    final aNum = int.tryParse(aPre[i]);
    final bNum = int.tryParse(bPre[i]);
    final int cmp;
    if (aNum != null && bNum != null) {
      cmp = aNum.compareTo(bNum);
    } else if (aNum != null) {
      cmp = -1;
    } else if (bNum != null) {
      cmp = 1;
    } else {
      cmp = aPre[i].compareTo(bPre[i]);
    }
    if (cmp != 0) {
      return cmp;
    }
  }
  return aPre.length.compareTo(bPre.length);
}

({List<int> core, List<String>? pre}) _versionParts(String value) {
  final withoutBuild = value.split('+').first;
  final bits = withoutBuild.split('-');
  final core = bits.first.split('.').map(int.parse).toList();
  final pre = bits.length > 1 ? bits.sublist(1).join('-').split('.') : null;
  return (core: core, pre: pre);
}
