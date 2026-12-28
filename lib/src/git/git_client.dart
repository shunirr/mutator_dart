// Git subprocess helpers and diff discovery for --since, test review and
// select-tests. Repository-targeting GIT_* hook variables are stripped so
// child commands always address the repository discovered from their cwd.

import 'dart:convert';
import 'dart:io';

/// Error raised when a Git subprocess exits unsuccessfully.
class GitException implements Exception {
  const GitException(this.message);

  final String message;

  @override
  String toString() => 'GitException: $message';
}

const Set<String> _repositoryVariables = <String>{
  'GIT_DIR',
  'GIT_COMMON_DIR',
  'GIT_WORK_TREE',
  'GIT_IMPLICIT_WORK_TREE',
  'GIT_PREFIX',
  'GIT_INDEX_FILE',
  'GIT_OBJECT_DIRECTORY',
  'GIT_ALTERNATE_OBJECT_DIRECTORIES',
  'GIT_SHALLOW_FILE',
  'GIT_GRAFT_FILE',
  'GIT_REPLACE_REF_BASE',
  'GIT_NO_REPLACE_OBJECTS',
  'GIT_NAMESPACE',
  'GIT_QUARANTINE_PATH',
  'GIT_CONFIG',
  'GIT_CONFIG_COUNT',
  'GIT_CONFIG_PARAMETERS',
};

/// Returns [env] without Git hook variables that redirect repository lookup.
Map<String, String> gitEnvironment(Map<String, String> env) => <String, String>{
  for (final entry in env.entries)
    if (!_repositoryVariables.contains(entry.key.toUpperCase()))
      entry.key: entry.value,
};

String _runGit(
  String root,
  List<String> args, {
  Map<String, String>? environment,
}) {
  final filtered = gitEnvironment(environment ?? Platform.environment);
  final result = Process.runSync(
    'git',
    args,
    workingDirectory: root,
    environment: filtered,
    includeParentEnvironment: false,
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    final stderrText = (result.stderr as String).trim();
    throw GitException(
      'git ${args.join(' ')} failed (exit ${result.exitCode}: $stderrText)',
    );
  }
  return result.stdout as String;
}

String _mergeBase(
  String root,
  String since, {
  Map<String, String>? environment,
}) {
  if (since.isEmpty || since.startsWith('-')) {
    throw ArgumentError.value(since, 'since', 'Expected a Git revision');
  }
  try {
    return _runGit(root, <String>[
      'merge-base',
      since,
      'HEAD',
    ], environment: environment).trim();
  } on GitException {
    return since;
  }
}

String _gitDiff(
  String root,
  String since, {
  Map<String, String>? environment,
}) => _runGit(root, <String>[
  'diff',
  '--relative',
  '--src-prefix=a/',
  '--dst-prefix=b/',
  '--no-ext-diff',
  '--no-color',
  '-M',
  '--unified=0',
  _mergeBase(root, since, environment: environment),
  '--',
  '.',
], environment: environment);

List<String> _changedFiles(
  String root,
  String since, {
  bool untracked = false,
  Map<String, String>? environment,
}) {
  final base = _mergeBase(root, since, environment: environment);
  final tracked = _runGit(root, <String>[
    'diff',
    '--name-only',
    '--relative',
    '-M',
    base,
    '--',
    '.',
  ], environment: environment).split('\n');
  final others = untracked
      ? _runGit(root, <String>[
          'ls-files',
          '--others',
          '--exclude-standard',
          '--',
          '.',
        ], environment: environment).split('\n')
      : const <String>[];
  final seen = <String>{};
  for (final file in <String>[...tracked, ...others]) {
    final trimmed = file.trim();
    if (trimmed.isNotEmpty) {
      seen.add(trimmed);
    }
  }
  return seen.toList();
}

/// Runs `git [args]` inside [root].
String runGit(
  String root,
  List<String> args, {
  Map<String, String>? environment,
}) => _runGit(root, args, environment: environment);

/// Merge base of [since] and `HEAD`, falling back to [since] when Git cannot
/// compute one (for example a shallow clone without a shared ancestor).
String mergeBase(
  String root,
  String since, {
  Map<String, String>? environment,
}) => _mergeBase(root, since, environment: environment);

/// Unified diff of the working tree against the merge base of [since] and HEAD.
String gitDiff(String root, String since, {Map<String, String>? environment}) =>
    _gitDiff(root, since, environment: environment);

/// Paths relative to [root] that differ from [since].
List<String> changedFiles(
  String root,
  String since, {
  bool untracked = false,
  Map<String, String>? environment,
}) =>
    _changedFiles(root, since, untracked: untracked, environment: environment);

/// Repository-bound convenience wrapper around the Git helpers.
final class GitClient {
  GitClient(this.root, {this.environment});

  final String root;

  /// Optional environment override; defaults to [Platform.environment].
  final Map<String, String>? environment;

  String run(List<String> args) => runGit(root, args, environment: environment);

  String mergeBase(String since) =>
      _mergeBase(root, since, environment: environment);

  String diff(String since) => _gitDiff(root, since, environment: environment);

  List<String> changedFiles(String since, {bool untracked = false}) =>
      _changedFiles(
        root,
        since,
        untracked: untracked,
        environment: environment,
      );
}
