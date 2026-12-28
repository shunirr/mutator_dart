// Decides how much of the coverage (dry) run can be skipped by reusing the
// previous snapshot, and merges a partial dry run with preserved entries.

import 'dart:io';
import 'dart:math' show max;

import 'package:path/path.dart' as p;

import '../ast/scope_tracker.dart';
import '../core/hash.dart';
import '../core/paths.dart';
import '../core/plan.dart';
import '../core/runner_contract.dart';
import '../core/types.dart';
import 'consumers.dart';
import 'reuse.dart' show MergedDryRun;
import 'snapshot_store.dart';

export 'consumers.dart' show SourceInfo;
export 'reuse.dart' show MergedDryRun;

/// A scope as recorded in the snapshot; top-level statements keep what they
/// declare.
final class ScopeEntry {
  ScopeEntry({
    required this.hash,
    List<String>? declares,
    this.pure,
    this.initializationHash,
  }) : declares = declares == null ? null : List<String>.unmodifiable(declares);

  factory ScopeEntry.fromMap(Map<String, Object?> map) => ScopeEntry(
    hash: map['hash'] is String ? map['hash']! as String : '',
    declares: _stringIterableOrNull(map['declares']),
    pure: map['pure'] as bool?,
    initializationHash: map['initializationHash'] as String?,
  );

  final String hash;
  final List<String>? declares;
  final bool? pure;
  final String? initializationHash;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScopeEntry &&
          other.hash == hash &&
          _listEqualsOrNull(other.declares, declares) &&
          other.pure == pure &&
          other.initializationHash == initializationHash;

  @override
  int get hashCode => Object.hash(
    hash,
    declares == null ? null : Object.hashAll(declares!),
    pure,
    initializationHash,
  );

  @override
  String toString() => 'ScopeEntry(hash: $hash, declares: $declares)';
}

/// Builds the snapshot scope table: relative file -> scope id -> entry.
Map<String, Map<String, Object?>> scopeTable(
  String root,
  Map<String, SourceInfo> sources,
) => <String, Map<String, Object?>>{
  for (final entry in sources.entries)
    relativePath(root, entry.key): <String, Object?>{
      for (final scope in entry.value.scopes)
        scope.id: scope.declares != null
            ? <String, Object?>{
                'hash': scope.hash,
                'declares': scope.declares,
                'pure': scope.pure ?? false,
                if (scope.initializationHash != null &&
                    scope.initializationHash!.isNotEmpty)
                  'initializationHash': scope.initializationHash,
              }
            : <String, Object?>{'hash': scope.hash},
    },
};

bool _sameOrder(List<String> before, List<String> after) {
  if (before.length != after.length) return false;
  for (var i = 0; i < before.length; i++) {
    if (before[i] != after[i]) return false;
  }
  return true;
}

List<String> _initializationOrder(Iterable<ScopeEntry> scopes) {
  final order = <String>[];
  for (final scope in scopes) {
    final initializationHash = scope.initializationHash;
    if (initializationHash == null) continue;
    order.add(initializationHash);
    // A binding still identifies its position when its initializer is edited
    // or its declaration is split.
    for (final name in scope.declares ?? const <String>[]) {
      order.add('binding:$name');
    }
  }
  return order;
}

/// Compares the relative order of statements and bindings present in both
/// versions.
bool statementsReordered(
  Iterable<ScopeEntry> before,
  Iterable<ScopeEntry> after,
) {
  final oldOrder = _initializationOrder(before);
  final newOrder = _initializationOrder(after);
  if (_sameOrder(oldOrder, newOrder)) return false;
  final oldItems = oldOrder.toSet();
  final newItems = newOrder.toSet();
  return !_sameOrder(
    <String>[
      for (final item in oldOrder)
        if (newItems.contains(item)) item,
    ],
    <String>[
      for (final item in newOrder)
        if (oldItems.contains(item)) item,
    ],
  );
}

/// What a test file read at run time: files and directories (relative), and
/// environment variables it read; `*` lists the whole environment.
final class TestInputs {
  const TestInputs({this.reads, this.env, this.environment});

  final Map<String, List<String>>? reads;
  final Map<String, List<String>>? env;

  /// Values of the variables; defaults to this process's environment, which
  /// test workers inherit.
  final Map<String, String?>? environment;
}

/// Content hash of each test file together with the local files it imports,
/// and the files and environment variables it read while it ran.
///
/// Mutated sources are left out: the dry-run planner follows their edits per
/// scope.
Map<String, String> testFileHashes(
  String root,
  Iterable<String> testFiles,
  Map<String, List<String>> deps,
  Set<String> mutated, [
  TestInputs inputs = const TestInputs(),
]) {
  final environment = inputs.environment ?? Platform.environment;
  final realRootPath = _resolvedTarget(root) ?? p.normalize(p.absolute(root));

  String read(String rel) {
    final file = File(p.normalize(p.join(root, rel)));
    if (!file.existsSync()) return '';
    return file.readAsStringSync();
  }

  String content(String rel) => mutated.contains(rel) ? '' : read(rel);

  final out = <String, String>{};
  for (final rel in testFiles) {
    final parts = <String>[read(rel)];
    for (final dep in deps[rel] ?? const <String>[]) {
      parts
        ..add(dep)
        ..add(content(dep));
    }
    final reads = inputs.reads?[rel] ?? const <String>[];
    if (reads.isNotEmpty) {
      parts.add('\u0000reads');
      for (final file in reads) {
        parts
          ..add(file)
          ..add(_inputContent(root, file, realRootPath));
      }
    }
    final names = inputs.env?[rel] ?? const <String>[];
    if (names.isNotEmpty) {
      parts.add('\u0000env');
      for (final name in names) {
        parts.add(name);
        if (name == '*') {
          parts.add(_wholeEnvironment(environment));
        } else {
          final commandFile = _commandFiles.contains(name);
          final value = commandFile && environment[name] != null
              ? ''
              : environment[name];
          parts.add(_envValue(value));
        }
      }
    }
    out[rel] = hash(parts.join('\u0000'));
  }
  return out;
}

/// What a test sees of a path it read: a file's bytes, a directory's typed
/// entries (every descendant for a recursive read), or that it is missing.
/// Each kind is tagged, so one never equals another.
String _inputContent(String root, String rel, String realRootPath) {
  final recursive = rel.endsWith(recursiveReadSuffix);
  final rawPath = recursive
      ? rel.substring(0, rel.length - recursiveReadSuffix.length)
      : rel;
  final path = p.normalize(p.join(root, rawPath));
  try {
    final stat = FileStat.statSync(path);
    if (stat.type == FileSystemEntityType.notFound) {
      return '\u0000missing';
    }
    if (stat.type == FileSystemEntityType.directory) {
      final entries = _listing(path, recursive, realRootPath)..sort();
      return '\u0000dir\u0000${entries.join('\u0000')}';
    }
    return '\u0000file\u0000${sha256BytesHex(File(path).readAsBytesSync())}';
  } on Object {
    return '\u0000missing';
  }
}

/// Left out of listings, as reads under them are (tools write there while
/// tests run).
const Set<String> _unlisted = <String>{'node_modules', '.mutator'};

/// `<type>:<name>` of each entry, names joined with `/`.
///
/// A recursive listing descends into directory symlinks too, listing each
/// alias's descendants under its own name. A symlink's entry names its target,
/// and a directory already on the current path is not entered again (symlink
/// cycles).
List<String> _listing(
  String dir,
  bool recursive,
  String realRootPath, [
  String prefix = '',
  Set<String> ancestors = const <String>{},
]) {
  final path = recursive
      ? <String>{...ancestors, _resolvedDirectory(dir)}
      : ancestors;
  final entries = <String>[];
  for (final entity in Directory(dir).listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    if (_unlisted.contains(name)) continue;
    final displayName = '$prefix$name';
    final full = p.join(dir, name);
    if (entity is Link) {
      final target = _resolvedTarget(full);
      final shown = target == null
          ? '\u0000dangling'
          : (target == realRootPath || p.isWithin(realRootPath, target))
          ? relativePath(realRootPath, target)
          : target;
      entries.add('l:$displayName\u0000$shown');
      if (recursive &&
          target != null &&
          !path.contains(target) &&
          _isDirectory(full)) {
        entries.addAll(
          _listing(full, true, realRootPath, '$displayName/', path),
        );
      }
      continue;
    }
    final type = entity is Directory
        ? 'd'
        : entity is File
        ? 'f'
        : 'o';
    entries.add('$type:$displayName');
    if (recursive && entity is Directory) {
      entries.addAll(_listing(full, true, realRootPath, '$displayName/', path));
    }
  }
  return entries;
}

String _resolvedDirectory(String path) =>
    _resolvedTarget(path) ?? p.normalize(p.absolute(path));

String? _resolvedTarget(String path) {
  try {
    return File(path).resolveSymbolicLinksSync();
  } on Object {
    return null;
  }
}

bool _isDirectory(String path) =>
    FileStat.statSync(path).type == FileSystemEntityType.directory;

String _envValue(String? value) => value ?? '\u0000unset';

/// Variables left out of the key of a test that listed every variable: each
/// differs between shells, terminals, or invocations of the same project.
const Set<String> _volatileEnv = <String>{
  // Shell state.
  '_',
  'PWD',
  'OLDPWD',
  'SHLVL',
  'COLUMNS',
  'LINES',
  // Terminal and login session.
  'WINDOWID',
  'TERM_SESSION_ID',
  'TERM_PROGRAM',
  'TERM_PROGRAM_VERSION',
  'SECURITYSESSIONID',
  'LaunchInstanceID',
  'XPC_SERVICE_NAME',
  'XPC_FLAGS',
  '__CF_USER_TEXT_ENCODING',
  'Apple_PubSub_Socket_Render',
  'SSH_AUTH_SOCK',
  'SSH_AGENT_PID',
  'SSH_CLIENT',
  'SSH_CONNECTION',
  'SSH_TTY',
  'TMUX',
  'TMUX_PANE',
  // Set by npm / pnpm for the script being run (`npm_config_*` stays in).
  'npm_command',
  'npm_lifecycle_event',
  'npm_lifecycle_script',
  'npm_execpath',
  'npm_node_execpath',
  'npm_config_user_agent',
  'PNPM_SCRIPT_SRC_DIR',
  // Set by Vitest per worker.
  'VITEST_POOL_ID',
  'VITEST_WORKER_ID',
  'VITEST_VM_POOL',
  // Set by systemd each time it starts a service.
  'INVOCATION_ID',
  'JOURNAL_STREAM',
  'SYSTEMD_EXEC_PID',
  // Set by the CI runner host VM.
  'HCA_CLOUD_PROVIDER',
  'SGX_AESM_ADDR',
};

/// GitHub Actions: files that a step writes to, at another path in each step.
/// The path tells a test nothing, so only whether it is set counts.
const Set<String> _commandFiles = <String>{
  'GITHUB_ARTIFACTS',
  'GITHUB_ENV',
  'GITHUB_OUTPUT',
  'GITHUB_PATH',
  'GITHUB_STATE',
  'GITHUB_STEP_SUMMARY',
};

/// GitHub Actions: what names the run, job, step or runner, and per-job files,
/// tokens and URLs. Only whether they are set counts.
const Set<String> _jobEnv = <String>{
  'GITHUB_RUN_ID',
  'GITHUB_RUN_NUMBER',
  'GITHUB_RUN_ATTEMPT',
  'GITHUB_JOB',
  'GITHUB_ACTION',
  'GITHUB_SHA',
  'GITHUB_WORKFLOW_SHA',
  'GITHUB_TOKEN',
  'GITHUB_ARTIFACTS',
  'GITHUB_ENV',
  'GITHUB_OUTPUT',
  'GITHUB_PATH',
  'GITHUB_STATE',
  'GITHUB_STEP_SUMMARY',
  'GITHUB_ARTIFACTS_LIST',
  'RUNNER_NAME',
  'RUNNER_TRACKING_ID',
  'ACTIONS_RUNTIME_TOKEN',
  'ACTIONS_RUNTIME_URL',
  'ACTIONS_RESULTS_URL',
  'ACTIONS_CACHE_URL',
  'ACTIONS_ID_TOKEN_REQUEST_TOKEN',
  'ACTIONS_ID_TOKEN_REQUEST_URL',
  'ACTIONS_ORCHESTRATION_ID',
};

/// Whole namespaces: a terminal emulator owns its prefix and sets per-window
/// or per-pane names under it; `npm_package_*` mirrors package metadata.
final RegExp _volatileEnvPrefix = RegExp(
  r'^(?:ITERM_|VSCODE_|KITTY_|WEZTERM_|GHOSTTY_|npm_package_)',
);

String _wholeEnvironment(Map<String, String?> environment) {
  final names =
      environment.keys
          .where(
            (String name) =>
                !_volatileEnv.contains(name) &&
                !_volatileEnvPrefix.hasMatch(name),
          )
          .toList()
        ..sort();
  return names
      .map(
        (String name) => _jobEnv.contains(name)
            ? name
            : '$name=${environment[name] ?? 'undefined'}',
      )
      .join('\u0000');
}

/// Result of comparing the previous snapshot's scopes with current sources.
final class DryRunPlan {
  const DryRunPlan.all()
    : all = true,
      files = const <String>[],
      stale = const <String>[],
      impacted = const <String>[],
      affectedTests = null;

  DryRunPlan.partial({
    required List<String> files,
    required List<String> stale,
    required List<String> impacted,
    this.affectedTests,
  }) : all = false,
       files = List<String>.unmodifiable(files),
       stale = List<String>.unmodifiable(stale),
       impacted = List<String>.unmodifiable(impacted);

  final bool all;

  /// Test files (relative) to re-collect.
  final List<String> files;

  /// Test files (relative) whose tests may behave differently.
  final List<String> stale;

  /// Scopes (`${absolute file}#${scopeId}`) whose code is unchanged but may
  /// behave differently.
  final List<String> impacted;

  /// Source coverage sees changed functions that mutant results cannot see.
  final List<String>? affectedTests;

  Map<String, Object?> toJson() => all
      ? <String, Object?>{'all': true}
      : <String, Object?>{
          'all': false,
          'files': files,
          'stale': stale,
          'impacted': impacted,
          if (affectedTests != null) 'affectedTests': affectedTests,
        };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DryRunPlan &&
          other.all == all &&
          _listEquals(other.files, files) &&
          _listEquals(other.stale, stale) &&
          _listEquals(other.impacted, impacted) &&
          _listEqualsOrNull(other.affectedTests, affectedTests);

  @override
  int get hashCode => Object.hash(
    all,
    Object.hashAll(files),
    Object.hashAll(stale),
    Object.hashAll(impacted),
    affectedTests == null ? null : Object.hashAll(affectedTests!),
  );

  @override
  String toString() => all
      ? 'DryRunPlan.all()'
      : 'DryRunPlan(files: $files, stale: $stale, impacted: $impacted, '
            'affectedTests: $affectedTests)';
}

/// Which test files to re-collect, comparing the previous snapshot's scopes
/// with the current sources.
DryRunPlan planDryRun({
  required String root,
  required CliSnapshot? previous,
  required bool valid,
  required Map<String, String> testFiles,
  required Map<String, SourceInfo> sources,
  required String? Function(String from, String specifier) resolve,
  bool Function(String key)? owns,
}) {
  if (previous == null || !valid) return const DryRunPlan.all();
  final previousScopes = _parseScopes(previous);
  if (previousScopes == null) return const DryRunPlan.all();
  final ownsKey = owns ?? (String _) => true;

  final files = <String>{};
  final stale = <String>{};
  final impacted = <String>{};
  final affectedTests = <String>{};

  final previousTestFiles = _stringMap(previous.extra['testFiles']);
  for (final entry in testFiles.entries) {
    if (previousTestFiles[entry.key] != entry.value) files.add(entry.key);
  }

  final resultsByScope = <String, List<MutantResult>>{};
  for (final r in previous.results) {
    if (r.status == MutantStatus.ignored) continue;
    final k = '${relativePath(root, r.file)}#${r.scopeId}';
    (resultsByScope[k] ??= <MutantResult>[]).add(r);
  }
  final staticFilesByKey = <String, List<String>>{};
  final previousStaticByFile =
      _listMap(previous.extra['staticByFile']) ??
      const <String, List<String>>{};
  for (final entry in previousStaticByFile.entries) {
    for (final key in entry.value) {
      (staticFilesByKey[key] ??= <String>[]).add(entry.key);
    }
  }
  final previousIndex = _parseIndex(previous, root);
  final previousDeps =
      _listMap(previous.extra['deps']) ?? const <String, List<String>>{};
  final previousSourceCoverage = _listMap(previous.extra['sourceCoverage']);
  final sourceCoveragePresent = previousSourceCoverage != null;
  final previousSourceCoverageIncomplete =
      _stringIterableOrNull(previous.extra['sourceCoverageIncomplete']) ??
      const <String>[];
  final previousModuleLoads =
      _listMap(previous.extra['moduleLoads']) ?? const <String, List<String>>{};

  /// Re-collect the test files that ran a scope; false when there is no
  /// coverage for it.
  bool recollect(String file, String scopeId) {
    final results = resultsByScope['$file#$scopeId'];
    final observed = previousSourceCoverage?['$file#$scopeId'];
    final ownResults = results != null && results.any((r) => ownsKey(r.key));
    final hasObserved = observed != null && observed.isNotEmpty;
    if (!ownResults && !hasObserved) return false;
    for (final id in observed ?? const <String>[]) {
      final location = previousIndex[id];
      if (location != null) {
        files.add(location.module);
        affectedTests.add(id);
      }
    }
    for (final id in previousSourceCoverageIncomplete) {
      final location = previousIndex[id];
      if (location != null &&
          (previousDeps[location.module]?.contains(file) ?? false)) {
        files.add(location.module);
        affectedTests.add(id);
      }
    }
    for (final r in results ?? const <MutantResult>[]) {
      for (final t in r.coveredBy) {
        final location = previousIndex[t];
        if (location != null) files.add(location.module);
      }
      for (final f in staticFilesByKey[r.key] ?? const <String>[]) {
        files.add(f);
      }
    }
    return true;
  }

  /// Every test file importing [file] (directly or not) re-collects, and its
  /// results are stale.
  void invalidate(String file) {
    final loaders = loadersOf(file, previousDeps, testFiles);
    final candidates = sourceCoveragePresent && loaders.isEmpty
        ? testFiles.keys
        : loaders;
    for (final t in candidates) {
      files.add(t);
      stale.add(t);
    }
  }

  final current = <String, Map<String, Scope>>{
    for (final entry in sources.entries)
      relativePath(root, entry.key): <String, Scope>{
        for (final scope in entry.value.scopes) scope.id: scope,
      },
  };
  final sourceByRel = <String, SourceInfo>{
    for (final entry in sources.entries)
      relativePath(root, entry.key): entry.value,
  };
  final seeds = <(String, String)>[];
  void topLevel(String file, ScopeEntry entry) {
    if (!(entry.pure ?? false)) {
      invalidate(file);
    } else {
      for (final name in entry.declares ?? const <String>[]) {
        seeds.add((file, name));
      }
    }
  }

  final scopeFiles = <String>{...previousScopes.keys, ...current.keys};
  for (final file in scopeFiles) {
    if (sourceCoveragePresent &&
        !previousScopes.containsKey(file) &&
        current.containsKey(file)) {
      // A new module can join an end-to-end route through glob imports or a
      // registry; historical coverage cannot prove which test will load it.
      invalidate(file);
      continue;
    }
    final before = previousScopes[file] ?? const <String, ScopeEntry>{};
    final after = current[file] ?? const <String, Scope>{};
    final oldLoads = previousModuleLoads[file] ?? const <String>[];
    final newLoads = sourceByRel[file]?.loads ?? const <String>[];
    if (!_sameOrder(oldLoads, newLoads) ||
        statementsReordered(before.values, after.values.map(_scopeEntry))) {
      invalidate(file);
    }
    final ids = <String>{...before.keys, ...after.keys};
    for (final id in ids) {
      final b = before[id];
      final a = after[id];
      if (b?.hash == a?.hash) {
        // The scope hash omits callback bodies, but a module-level call can
        // observe them at load time.
        if (a?.pure == false &&
            b?.initializationHash != a?.initializationHash) {
          invalidate(file);
        }
        continue;
      }
      if (isTopLevelScope(id)) {
        if (b != null) topLevel(file, b);
        if (a != null) {
          topLevel(
            file,
            ScopeEntry(
              hash: a.hash,
              declares: a.declares ?? const <String>[],
              pure: a.pure ?? false,
            ),
          );
        }
      } else if (b != null) {
        // Edited, removed, or renamed by an edit (same-named callbacks are
        // told apart by content).
        if (!recollect(file, id)) invalidate(file);
      } else if (a != null && sourceCoveragePresent) {
        invalidate(file);
      }
    }
  }
  if (seeds.isEmpty) {
    return _partialPlan(files, stale, impacted, affectedTests, testFiles);
  }

  final others = <String>{
    ...testFiles.keys,
    for (final list in previousDeps.values) ...list,
  };
  final invalidated = followNames(
    scopes: current,
    importers: importGraph(
      root: root,
      sources: sources,
      others: others,
      resolve: resolve,
    ),
    seeds: seeds,
    reach: (file, id) {
      if (!recollect(file, id)) return false;
      impacted.add('${p.join(root, file)}#$id');
      return true;
    },
    // New functions are reached through edited callers.
    skip: (file, id) => previousScopes[file]?[id] == null,
  );
  for (final file in invalidated) {
    invalidate(file);
  }
  return _partialPlan(files, stale, impacted, affectedTests, testFiles);
}

DryRunPlan _partialPlan(
  Set<String> files,
  Set<String> stale,
  Set<String> impacted,
  Set<String> affectedTests,
  Map<String, String> testFiles,
) {
  List<String> sorted(Set<String> values) => <String>[
    for (final value in values)
      if (testFiles.containsKey(value)) value,
  ]..sort();
  return DryRunPlan.partial(
    files: sorted(files),
    stale: sorted(stale),
    impacted: impacted.toList()..sort(),
    affectedTests: affectedTests.isEmpty
        ? null
        : (affectedTests.toList()..sort()),
  );
}

ScopeEntry _scopeEntry(Scope scope) => ScopeEntry(
  hash: scope.hash,
  declares: scope.declares,
  pure: scope.pure,
  initializationHash: scope.initializationHash,
);

/// Combine a partial dry run with the previous snapshot's data for the test
/// files that were skipped.
MergedDryRun mergeDryRun({
  required String root,
  required CliSnapshot? previous,
  required DryRunResult dry,
  required Set<String> dryFiles,
  required Map<String, String> testFiles,
  required List<Mutant> mutants,
}) {
  bool keptModule(String? module) =>
      module != null &&
      !dryFiles.contains(module) &&
      testFiles.containsKey(module);

  final previousIndex = previous == null
      ? const <String, _SnapshotLocation>{}
      : _parseIndex(previous, root);
  final previousStaticByFile = previous == null
      ? const <String, List<String>>{}
      : (_listMap(previous.extra['staticByFile']) ??
            const <String, List<String>>{});
  final previousDeps = previous == null
      ? const <String, List<String>>{}
      : (_listMap(previous.extra['deps']) ?? const <String, List<String>>{});
  final previousReads = previous == null
      ? null
      : _listMap(previous.extra['reads']);
  final previousEnv = previous == null ? null : _listMap(previous.extra['env']);
  final previousSpawns = previous == null
      ? const <String, List<SpawnedCommand>>{}
      : _spawnMap(previous.extra['spawns']);
  final previousHits = previous == null
      ? const <String, int>{}
      : _intMap(previous.extra['hits']);
  final previousSourceCoverage = previous == null
      ? null
      : _listMap(previous.extra['sourceCoverage']);
  final previousSourceCoverageIncomplete = previous == null
      ? const <String>[]
      : (_stringIterableOrNull(previous.extra['sourceCoverageIncomplete']) ??
            const <String>[]);

  final tests = <TestInfo>[...dry.tests];
  final index = <String, TestLocation>{...dry.index};
  final dropped = <String>[];
  for (final test in previous?.tests ?? const <TestInfo>[]) {
    final location = previousIndex[test.id];
    if (location != null && keptModule(location.module)) {
      tests.add(test);
      index[test.id] = TestLocation(
        moduleId: p.join(root, location.module),
        taskId: location.taskId,
        projectName: location.projectName,
      );
    } else {
      dropped.add(test.id);
    }
  }

  final Map<String, List<String>> coverage;
  if (previous != null) {
    final merged = mergeCoverage(previous.core, dry.coverage, dropped, mutants);
    coverage = <String, List<String>>{
      for (final entry in merged.entries)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };
  } else {
    coverage = <String, List<String>>{
      for (final entry in dry.coverage.entries)
        if (entry.value.isNotEmpty) entry.key: List<String>.of(entry.value),
    };
  }

  final alive = <String>{for (final mutant in mutants) mutant.key};
  final staticByFile = <String, Set<String>>{
    for (final entry in dry.staticByFile.entries)
      entry.key: Set<String>.of(entry.value),
  };
  for (final entry in previousStaticByFile.entries) {
    final kept = keptModule(entry.key);
    if (!kept) continue;
    staticByFile[entry.key] = <String>{
      for (final key in entry.value)
        if (alive.contains(key)) key,
    };
  }
  final staticKeys = <String>{for (final keys in staticByFile.values) ...keys};

  final deps = <String, List<String>>{
    for (final entry in dry.deps.entries)
      entry.key: List<String>.of(entry.value),
  };
  for (final entry in previousDeps.entries) {
    if (keptModule(entry.key)) deps[entry.key] = List<String>.of(entry.value);
  }

  // Re-collected test files keep only what they read this time.
  Map<String, List<String>> keptFiles(
    Map<String, List<String>>? current,
    Map<String, List<String>>? before,
  ) {
    final merged = <String, List<String>>{
      for (final entry in (current ?? const <String, List<String>>{}).entries)
        if (dryFiles.contains(entry.key))
          entry.key: List<String>.of(entry.value),
    };
    for (final entry in (before ?? const <String, List<String>>{}).entries) {
      if (keptModule(entry.key)) {
        merged[entry.key] = List<String>.of(entry.value);
      }
    }
    return merged;
  }

  final reads = keptFiles(dry.reads, previousReads);
  final env = keptFiles(dry.env, previousEnv);

  final hits = <String, int>{
    for (final entry in previousHits.entries)
      if (alive.contains(entry.key)) entry.key: entry.value,
  };
  // A partial run only sees some test files: never lower a hit count (and
  // thus a hit limit).
  for (final entry in dry.hits.entries) {
    hits[entry.key] = max(entry.value, hits[entry.key] ?? 0);
  }

  final spawns = <String, List<SpawnedCommand>>{
    for (final entry
        in (dry.spawns ?? const <String, List<SpawnedCommand>>{}).entries)
      entry.key: List<SpawnedCommand>.of(entry.value),
  };
  for (final entry in previousSpawns.entries) {
    if (keptModule(previousIndex[entry.key]?.module)) {
      spawns[entry.key] = List<SpawnedCommand>.of(entry.value);
    }
  }

  final hasSourceCoverage =
      previousSourceCoverage != null || dry.sourceCoverage != null;
  Map<String, List<String>>? sourceCoverage;
  Set<String>? sourceCoverageIncomplete;
  if (hasSourceCoverage) {
    final coverageMap = <String, List<String>>{};
    final incompleteSet = <String>{...?dry.sourceCoverageIncomplete};
    for (final entry
        in (previousSourceCoverage ?? const <String, List<String>>{}).entries) {
      final kept = <String>[
        for (final id in entry.value)
          if (keptModule(previousIndex[id]?.module)) id,
      ];
      if (kept.isNotEmpty) coverageMap[entry.key] = kept;
    }
    for (final entry
        in (dry.sourceCoverage ?? const <String, List<String>>{}).entries) {
      final existing = coverageMap[entry.key] ?? const <String>[];
      final combined = <String>[...existing];
      final seen = combined.toSet();
      for (final id in entry.value) {
        if (seen.add(id)) combined.add(id);
      }
      coverageMap[entry.key] = combined;
    }
    for (final id in previousSourceCoverageIncomplete) {
      if (keptModule(previousIndex[id]?.module)) {
        incompleteSet.add(id);
      }
    }
    if (dry.sourceCoverage == null) {
      for (final test in dry.tests) {
        incompleteSet.add(test.id);
      }
    }
    sourceCoverage = coverageMap;
    sourceCoverageIncomplete = incompleteSet;
  }

  return MergedDryRun(
    tests: tests,
    coverage: coverage,
    staticKeys: staticKeys,
    hits: hits,
    index: index,
    staticByFile: staticByFile,
    deps: deps,
    spawns: spawns,
    reads: reads,
    env: env,
    sourceCoverage: sourceCoverage,
    sourceCoverageIncomplete: sourceCoverageIncomplete,
  );
}

// ---- internal snapshot parsing ---------------------------------------------

final class _SnapshotLocation {
  const _SnapshotLocation({
    required this.module,
    required this.taskId,
    this.projectName,
  });

  final String module;
  final String taskId;
  final String? projectName;
}

Map<String, Map<String, ScopeEntry>>? _parseScopes(CliSnapshot snapshot) {
  final raw = _asMap(snapshot.extra['scopes']);
  if (raw == null) return null;
  final out = <String, Map<String, ScopeEntry>>{};
  for (final entry in raw.entries) {
    final fileScopes = _asMap(entry.value) ?? const <String, Object?>{};
    out[entry.key] = <String, ScopeEntry>{
      for (final scope in fileScopes.entries)
        scope.key: ScopeEntry.fromMap(
          _asMap(scope.value) ?? const <String, Object?>{},
        ),
    };
  }
  return out;
}

Map<String, _SnapshotLocation> _parseIndex(CliSnapshot snapshot, String root) {
  final raw = _asMap(snapshot.extra['index']);
  if (raw == null) return const <String, _SnapshotLocation>{};
  final out = <String, _SnapshotLocation>{};
  for (final entry in raw.entries) {
    final value = entry.value;
    if (value is TestLocation) {
      out[entry.key] = _SnapshotLocation(
        module: relativePath(root, value.moduleId),
        taskId: value.taskId,
        projectName: value.projectName,
      );
      continue;
    }
    final map = _asMap(value);
    if (map == null) continue;
    final module = map['module'];
    if (module is! String) continue;
    out[entry.key] = _SnapshotLocation(
      module: module,
      taskId: map['taskId'] is String ? map['taskId']! as String : '',
      projectName: map['projectName'] as String?,
    );
  }
  return out;
}

Map<String, List<SpawnedCommand>> _spawnMap(Object? value) {
  final map = _asMap(value);
  if (map == null) return const <String, List<SpawnedCommand>>{};
  final out = <String, List<SpawnedCommand>>{};
  for (final entry in map.entries) {
    final list = entry.value;
    if (list is! List) continue;
    final commands = <SpawnedCommand>[];
    for (final item in list) {
      if (item is SpawnedCommand) {
        commands.add(item);
      } else {
        final json = _asMap(item);
        if (json != null) commands.add(SpawnedCommand.fromJson(json));
      }
    }
    out[entry.key] = commands;
  }
  return out;
}

Map<String, int> _intMap(Object? value) {
  final map = _asMap(value);
  if (map == null) return const <String, int>{};
  final out = <String, int>{};
  for (final entry in map.entries) {
    final item = entry.value;
    if (item is num) out[entry.key] = item.toInt();
  }
  return out;
}

Map<String, String> _stringMap(Object? value) {
  final map = _asMap(value);
  if (map == null) return const <String, String>{};
  final out = <String, String>{};
  for (final entry in map.entries) {
    final item = entry.value;
    if (item is String) out[entry.key] = item;
  }
  return out;
}

Map<String, List<String>>? _listMap(Object? value) {
  final map = _asMap(value);
  if (map == null) return null;
  final out = <String, List<String>>{};
  for (final entry in map.entries) {
    final list = _stringIterableOrNull(entry.value);
    if (list != null) out[entry.key] = list;
  }
  return out;
}

List<String>? _stringIterableOrNull(Object? value) {
  if (value is List) {
    return <String>[
      for (final item in value)
        if (item is String) item,
    ];
  }
  if (value is Set) {
    return <String>[
      for (final item in value)
        if (item is String) item,
    ];
  }
  return null;
}

Map<String, Object?>? _asMap(Object? value) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) return null;
      out[entry.key as String] = entry.value;
    }
    return out;
  }
  return null;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _listEqualsOrNull<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) return a == b;
  return _listEquals(a, b);
}
