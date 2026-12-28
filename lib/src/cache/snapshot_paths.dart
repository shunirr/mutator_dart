// Snapshot path resolution: scoped `.mutator/scopes/` snapshots, default
// `.mutator/snapshot.json`, and `--shared-cache` under the Git common dir.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/hash.dart';
import '../policy/config.dart'
    show ConfigError, Shard, defaultInclude, shardName;

/// Whether [include] / [exclude] select what the defaults select: the same
/// globs, in any order.
bool _isDefaultSelection(List<String>? include, List<String>? exclude) {
  if ((exclude ?? const <String>[]).isNotEmpty) {
    return false;
  }
  final sources = include ?? defaultInclude;
  final selected = (<String>{...sources}.toList()..sort());
  final defaults = (List<String>.of(defaultInclude)..sort());
  if (selected.length != defaults.length) {
    return false;
  }
  for (var i = 0; i < defaults.length; i++) {
    if (selected[i] != defaults[i]) {
      return false;
    }
  }
  return true;
}

String _selectionScope(List<String>? include, List<String>? exclude) {
  if (_isDefaultSelection(include, exclude)) {
    return 'snapshot';
  }
  final sortedInclude = (<String>{...?include}.toList()..sort());
  final sortedExclude = (<String>{...?exclude}.toList()..sort());
  return hash(jsonEncode(<Object?>[sortedInclude, sortedExclude]));
}

String _gitOutput(String root, List<String> args) {
  final result = Process.runSync('git', <String>[
    'rev-parse',
    ...args,
  ], workingDirectory: root);
  if (result.exitCode != 0) {
    throw StateError('git rev-parse failed');
  }
  return (result.stdout as String).trim();
}

String _resolveCommonDir(String root, String common) {
  if (p.isAbsolute(common)) {
    return p.normalize(common);
  }
  return p.normalize(p.join(root, common));
}

/// Snapshot file candidates for a run rooted at [root].
///
/// A custom [snapshotPath] wins. Otherwise scoped snapshots live under
/// `.mutator/scopes/`; the default selection also returns the default
/// `.mutator/snapshot.json` path. With [sharedCache], snapshots live under
/// `<git-common-dir>/mutator/<prefix-hash>/` and are keyed by [environment]
/// when supplied (otherwise matching cached files in that directory are
/// listed). Invalid scoped selections without a Git repository throw
/// [ConfigError].
// mutator-critical
List<String> snapshotFiles(
  String root, {
  List<String>? include,
  List<String>? exclude,
  Shard? shard,
  bool sharedCache = false,
  String? snapshotPath,
  String? environment,
}) {
  if (snapshotPath != null && snapshotPath.isNotEmpty) {
    return <String>[snapshotPath];
  }
  final selection = _selectionScope(include, exclude);
  final scope = shard != null ? '$selection-${shardName(shard)}' : selection;
  if (!sharedCache) {
    final scoped = p.join(root, '.mutator', 'scopes', '$scope.json');
    if (scope == 'snapshot') {
      return <String>[scoped, p.join(root, '.mutator', 'snapshot.json')];
    }
    return <String>[scoped];
  }

  final String directory;
  try {
    final commonRaw = _gitOutput(root, const <String>[
      '--path-format=absolute',
      '--git-common-dir',
    ]);
    final common = _resolveCommonDir(root, commonRaw);
    final prefix = _gitOutput(root, const <String>['--show-prefix']);
    directory = p.join(common, 'mutator', hash(prefix));
  } on Object {
    throw const ConfigError('--shared-cache requires a Git repository');
  }

  if (environment != null && environment.isNotEmpty) {
    return <String>[p.join(directory, '$scope-$environment.json')];
  }
  try {
    final names = <String>[];
    for (final entity in Directory(directory).listSync()) {
      final name = p.basename(entity.path);
      if (name.startsWith('$scope-') && name.endsWith('.json')) {
        names.add(name);
      }
    }
    names.sort();
    return <String>[for (final name in names) p.join(directory, name)];
  } on FileSystemException {
    return const <String>[];
  }
}
