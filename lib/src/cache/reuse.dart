// Snapshot reuse: environment file discovery and hashing, mutation settings,
// snapshot merging/building, and legacy snapshot comparison.

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../core/hash.dart';
import '../core/paths.dart';
import '../core/runner_contract.dart';
import '../core/types.dart';
import '../policy/config.dart' show AridSetting, RunnerKind, TypecheckMode;
import 'snapshot_store.dart';

/// Snapshot format/cache version; bump when mutators or the snapshot format
/// change in a way that invalidates cached verdicts.
const String snapshotVersion = '0.0.21';

/// Alias matching upstream `SNAPSHOT_VERSION`.
// ignore: constant_identifier_names
const String SNAPSHOT_VERSION = snapshotVersion;

/// Environment files of this package and its enclosing pub workspace.
const List<String> envFiles = <String>[
  'pubspec.yaml',
  'pubspec.lock',
  'analysis_options.yaml',
  'dart_test.yaml',
];

/// Alias matching upstream `ENV_FILES`.
// ignore: constant_identifier_names
const List<String> ENV_FILES = envFiles;

const String _defaultCompilerConfig = 'analysis_options.yaml';

bool _hasGitBoundary(String directory) =>
    FileSystemEntity.typeSync(p.join(directory, '.git')) !=
    FileSystemEntityType.notFound;

bool _isDartWorkspaceRoot(String directory) {
  final manifest = File(p.join(directory, 'pubspec.yaml'));
  if (!manifest.existsSync()) {
    return false;
  }
  try {
    final parsed = loadYaml(manifest.readAsStringSync());
    return parsed is YamlMap && parsed.containsKey('workspace');
  } on YamlException {
    return false;
  } on FileSystemException {
    return false;
  }
}

/// Environment files of this package and its enclosing pub workspaces,
/// relative to [root] (POSIX separators), sorted.
List<String> environmentFiles(
  String root, [
  List<String> extra = const <String>[],
]) {
  final files = <String>{...envFiles, ...extra};
  final rootAbs = p.normalize(p.absolute(root));
  var directory = rootAbs;
  while (!_hasGitBoundary(directory)) {
    final parent = p.dirname(directory);
    if (parent == directory) {
      break;
    }
    directory = parent;
    if (_isDartWorkspaceRoot(directory)) {
      for (final file in envFiles) {
        files.add(relativePath(rootAbs, p.join(directory, file)));
      }
    }
  }
  return files.toList()..sort();
}

String _readIfExists(String file) {
  final entity = File(file);
  if (!entity.existsSync()) {
    return '';
  }
  return entity.readAsStringSync();
}

/// Platform version, mutation settings, and the content of the environment
/// files (relative to [root]).
String environmentHash(
  String root,
  String settings,
  List<String> environmentFileList,
) {
  final rootAbs = p.normalize(p.absolute(root));
  final parts = <String>[Platform.version, settings];
  for (final file in environmentFiles(rootAbs, environmentFileList)) {
    parts.add(file);
    parts.add(_readIfExists(p.join(rootAbs, file)));
  }
  return hash(parts.join('\u0000'));
}

/// Runner and plugin setup influencing mutation settings.
@immutable
final class MutationSetup {
  const MutationSetup({this.runner, this.arid, this.pluginsFingerprint});

  /// [RunnerKind] or runner wire string.
  final Object? runner;

  /// [AridSetting], `AridOptions`, or a JSON-like value.
  final Object? arid;

  /// JSON-serializable plugin fingerprint.
  final Object? pluginsFingerprint;
}

/// Options that can change mutation placement, coverage, or verdicts.
@immutable
final class MutationSettingsOptions {
  const MutationSettingsOptions({
    required this.root,
    this.callGraph = false,
    this.typecheck,
    this.typecheckTsconfig,
    this.excludedMutators,
    this.enabledMutators,
    this.skipSubsumed = false,
    this.skipHangs = false,
    this.minimalRelational = false,
    this.playwrightSourceCoverage,
  });

  final String root;
  final bool callGraph;
  final TypecheckMode? typecheck;
  final String? typecheckTsconfig;
  final List<String>? excludedMutators;
  final List<String>? enabledMutators;
  final bool skipSubsumed;
  final bool skipHangs;
  final bool minimalRelational;
  final bool? playwrightSourceCoverage;
}

String _runnerName(Object? runner) {
  if (runner is RunnerKind) {
    return runner.wireName;
  }
  if (runner is String) {
    return runner;
  }
  return 'auto';
}

Object? _jsonSetting(Object? value) {
  if (value is AridSetting) {
    return value.toJson();
  }
  if (value is AridOptions) {
    return value.toJson();
  }
  return value;
}

int _tokenCounter = 0;

String _uniqueToken() {
  _tokenCounter++;
  return 'unreadable-${DateTime.now().microsecondsSinceEpoch}-$_tokenCounter';
}

String? _resolveConfigPath(String root, String configPath) {
  final rootAbs = p.normalize(p.absolute(root));
  final pathAbs = p.isAbsolute(configPath)
      ? p.normalize(configPath)
      : p.normalize(p.join(rootAbs, configPath));
  return relativePath(rootAbs, pathAbs);
}

String? _namedConfig(MutationSettingsOptions options) {
  if (options.typecheck == TypecheckMode.disabled ||
      options.typecheckTsconfig == null) {
    return null;
  }
  return _resolveConfigPath(options.root, options.typecheckTsconfig!);
}

/// Content key of the compiler configuration file [configPath] under [root],
/// or `null` when the file does not exist.
String? compilerConfigKey(
  String root, [
  String configPath = _defaultCompilerConfig,
]) {
  final rootAbs = p.normalize(p.absolute(root));
  final path = p.isAbsolute(configPath)
      ? p.normalize(configPath)
      : p.normalize(p.join(rootAbs, configPath));
  if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
    return null;
  }
  try {
    return hash(File(path).readAsStringSync());
  } on FileSystemException {
    // Without a readable configuration, give this run its own key so a prior
    // verdict cannot be validated against an unknown configuration.
    return _uniqueToken();
  }
}

/// Serialized mutation settings that can change mutation placement, coverage,
/// or verdicts. Equivalent settings produce identical strings.
String mutationSettings(MutationSettingsOptions options, MutationSetup setup) {
  final runner = _runnerName(setup.runner);
  final typecheck = options.typecheck ?? TypecheckMode.auto;
  final typecheckEnabled = typecheck != TypecheckMode.disabled;
  final namedConfig = _namedConfig(options);
  final compilerConfig = typecheckEnabled
      ? compilerConfigKey(options.root)
      : null;
  final namedConfigKey = namedConfig != null
      ? compilerConfigKey(options.root, namedConfig)
      : null;
  final settings = <String, Object?>{
    'runner': runner,
    'arid': _jsonSetting(setup.arid),
    'callGraph': options.callGraph,
    'typecheck': typecheck.toJson(),
    'compilerConfig': ?compilerConfig,
    if (namedConfig != null &&
        namedConfig != _defaultCompilerConfig) ...<String, Object?>{
      'typecheckTsconfig': namedConfig,
      'typecheckConfig': ?namedConfigKey,
    },
    'plugins': setup.pluginsFingerprint,
    'excluded': options.excludedMutators ?? const <String>[],
    'enabled': <String>[...?options.enabledMutators]..sort(),
    'skipSubsumed': options.skipSubsumed,
    'skipHangs': options.skipHangs,
    'minimalRelational': options.minimalRelational,
    if (runner == 'playwright')
      'sourceCoverage': options.playwrightSourceCoverage ?? false,
  };
  return jsonEncode(settings);
}

/// Result of comparing a legacy snapshot against the current environment.
@immutable
final class LegacyComparison {
  LegacyComparison({
    required List<TestInfo> tests,
    required List<MutantResult> results,
    this.testReview,
  }) : tests = List<TestInfo>.unmodifiable(tests),
       results = List<MutantResult>.unmodifiable(results);

  final List<TestInfo> tests;
  final List<MutantResult> results;
  final Map<String, Object?>? testReview;
}

/// Compares a legacy snapshot (`0.0.19` / `0.0.20`) against the current
/// environment. Older snapshots can identify removed detectors even though
/// their verdicts must be measured again.
LegacyComparison? legacyComparison(CliSnapshot? previous, String envHash) {
  if (previous == null ||
      previous.envHash != envHash ||
      previous.index == null ||
      previous.testFiles == null) {
    return null;
  }
  final review = previous.testReview;
  if (previous.toolVersion == '0.0.20') {
    return LegacyComparison(
      tests: previous.tests,
      results: previous.results,
      testReview: review,
    );
  }
  if (previous.toolVersion != '0.0.19') {
    return null;
  }
  final testFiles = previous.testFiles!;
  final recorded = <String>{for (final test in previous.tests) test.id};
  final reviewTests = review?['tests'];
  if (reviewTests is Map) {
    final removed = reviewTests['removed'];
    if (removed is List) {
      for (final id in removed) {
        if (id is String) {
          recorded.add(id);
        }
      }
    }
  }
  bool named(String id) => recorded.contains(id) && !testFiles.containsKey(id);

  final results = <MutantResult>[
    for (final result in previous.results)
      if (result.status != MutantStatus.killed || result.killedBy.every(named))
        result
      else
        _copyResult(
          result,
          killedBy: <String>[
            for (final id in result.killedBy)
              if (named(id)) id,
          ],
        ),
  ];

  Map<String, Object?>? testReview;
  final rawRegressions = review?['regressions'];
  if (review != null && rawRegressions is List) {
    final regressions = <Object?>[];
    for (final entry in rawRegressions) {
      final map = _mapOrNull(entry);
      if (map == null) {
        regressions.add(entry);
        continue;
      }
      final rawKillers = map['previousKillers'];
      final killers = <String>[
        if (rawKillers is List)
          for (final id in rawKillers)
            if (id is String && named(id)) id,
      ];
      regressions.add(<String, Object?>{...map, 'previousKillers': killers});
    }
    testReview = <String, Object?>{...review, 'regressions': regressions};
  }
  return LegacyComparison(
    tests: previous.tests,
    results: results,
    testReview: testReview,
  );
}

MutantResult _copyResult(
  MutantResult result, {
  required List<String> killedBy,
}) => MutantResult(
  key: result.key,
  file: result.file,
  scopeId: result.scopeId,
  scopeHash: result.scopeHash,
  status: result.status,
  killedBy: killedBy,
  attribution: result.attribution,
  coveredBy: result.coveredBy,
  durationMs: result.durationMs,
  reason: result.reason,
  matrix: result.matrix,
);

/// Minimal source metadata needed to build a snapshot's scope table.
@immutable
final class SnapshotSourceInfo {
  SnapshotSourceInfo({
    List<Scope> scopes = const <Scope>[],
    List<String>? loads,
  }) : scopes = List<Scope>.unmodifiable(scopes),
       loads = loads == null ? null : List<String>.unmodifiable(loads);

  final List<Scope> scopes;
  final List<String>? loads;
}

/// Merged dry-run data consumed by [buildSnapshot].
@immutable
final class MergedDryRun {
  MergedDryRun({
    List<TestInfo> tests = const <TestInfo>[],
    Map<String, List<String>> coverage = const <String, List<String>>{},
    Set<String> staticKeys = const <String>{},
    Map<String, int> hits = const <String, int>{},
    Map<String, TestLocation> index = const <String, TestLocation>{},
    Map<String, Set<String>> staticByFile = const <String, Set<String>>{},
    Map<String, List<String>> deps = const <String, List<String>>{},
    Map<String, List<SpawnedCommand>> spawns =
        const <String, List<SpawnedCommand>>{},
    Map<String, List<String>> reads = const <String, List<String>>{},
    Map<String, List<String>> env = const <String, List<String>>{},
    this.sourceCoverage,
    this.sourceCoverageIncomplete,
  }) : tests = List<TestInfo>.unmodifiable(tests),
       coverage = Map<String, List<String>>.unmodifiable(<String, List<String>>{
         for (final entry in coverage.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       staticKeys = Set<String>.unmodifiable(staticKeys),
       hits = Map<String, int>.unmodifiable(hits),
       index = Map<String, TestLocation>.unmodifiable(index),
       staticByFile = Map<String, Set<String>>.unmodifiable(
         <String, Set<String>>{
           for (final entry in staticByFile.entries)
             entry.key: Set<String>.unmodifiable(entry.value),
         },
       ),
       deps = Map<String, List<String>>.unmodifiable(<String, List<String>>{
         for (final entry in deps.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       spawns = Map<String, List<SpawnedCommand>>.unmodifiable(
         <String, List<SpawnedCommand>>{
           for (final entry in spawns.entries)
             entry.key: List<SpawnedCommand>.unmodifiable(entry.value),
         },
       ),
       reads = Map<String, List<String>>.unmodifiable(<String, List<String>>{
         for (final entry in reads.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       env = Map<String, List<String>>.unmodifiable(<String, List<String>>{
         for (final entry in env.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       });

  final List<TestInfo> tests;
  final Map<String, List<String>> coverage;
  final Set<String> staticKeys;
  final Map<String, int> hits;
  final Map<String, TestLocation> index;
  final Map<String, Set<String>> staticByFile;
  final Map<String, List<String>> deps;
  final Map<String, List<SpawnedCommand>> spawns;
  final Map<String, List<String>> reads;
  final Map<String, List<String>> env;
  final Map<String, List<String>>? sourceCoverage;
  final Set<String>? sourceCoverageIncomplete;
}

Map<String, Object?>? _mapOrNull(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        return null;
      }
      out[entry.key as String] = entry.value;
    }
    return out;
  }
  return null;
}

/// Builds the snapshot scope table: relative file -> scope id -> scope entry.
Map<String, Map<String, Object?>> scopeTable(
  String root,
  Map<String, SnapshotSourceInfo> sources,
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

/// Keeps cached results of mutants that still exist but were not part of
/// [current]. [previous] must already be reusable (same tool version and
/// environment as [current]).
CliSnapshot mergeSnapshot(
  CliSnapshot? previous,
  CliSnapshot current,
  List<Mutant> mutants,
) {
  if (previous == null) {
    return current;
  }
  final written = <String>{for (final result in current.results) result.key};
  final alive = <String, String>{
    for (final mutant in mutants) mutant.key: mutant.scope.hash,
  };
  final kept = <MutantResult>[
    for (final result in previous.results)
      if (!written.contains(result.key) &&
          alive[result.key] == result.scopeHash)
        result,
  ];
  return CliSnapshot(
    toolVersion: current.toolVersion,
    envHash: current.envHash,
    results: <MutantResult>[...current.results, ...kept],
    tests: current.tests,
    extra: current.extra,
  );
}

/// Builds the next snapshot from this run's results over reusable ones plus
/// the merged dry-run data.
CliSnapshot buildSnapshot(
  String root,
  CliSnapshot? reusable, {
  required String envHash,
  required List<String> envFiles,
  required List<MutantResult> results,
  required List<Mutant> mutants,
  required MergedDryRun merged,
  required Map<String, String> testFiles,
  required Map<String, SnapshotSourceInfo> sources,
  required Set<String> typecheckTimedOut,
}) {
  final core = mergeSnapshot(
    reusable,
    CliSnapshot(
      toolVersion: SNAPSHOT_VERSION,
      envHash: envHash,
      results: results,
      tests: merged.tests,
    ),
    mutants,
  );
  final scopes = scopeTable(root, sources);
  final aliveScopes = merged.sourceCoverage == null
      ? null
      : <String>{
          for (final entry in scopes.entries)
            for (final id in entry.value.keys) '${entry.key}#$id',
        };

  final extra = <String, Object?>{
    'envFiles': List<String>.of(envFiles),
    'testFiles': <String, Object?>{
      for (final entry in testFiles.entries) entry.key: entry.value,
    },
    'deps': <String, Object?>{
      for (final entry in merged.deps.entries)
        entry.key: List<String>.of(entry.value),
    },
    'index': <String, Object?>{
      for (final entry in merged.index.entries)
        entry.key: <String, Object?>{
          'module': relativePath(root, entry.value.moduleId),
          'taskId': entry.value.taskId,
          if (entry.value.projectName != null)
            'projectName': entry.value.projectName,
        },
    },
    'staticByFile': <String, Object?>{
      for (final entry in merged.staticByFile.entries)
        entry.key: entry.value.toList(),
    },
    'hits': <String, Object?>{
      for (final entry in merged.hits.entries) entry.key: entry.value,
    },
    'spawns': <String, Object?>{
      for (final entry in merged.spawns.entries)
        entry.key: <Object?>[
          for (final command in entry.value) command.toJson(),
        ],
    },
    if (merged.reads.isNotEmpty)
      'reads': <String, Object?>{
        for (final entry in merged.reads.entries)
          entry.key: List<String>.of(entry.value),
      },
    if (merged.env.isNotEmpty)
      'env': <String, Object?>{
        for (final entry in merged.env.entries)
          entry.key: List<String>.of(entry.value),
      },
    'scopes': scopes,
    'moduleLoads': <String, Object?>{
      for (final entry in sources.entries)
        if (entry.value.loads != null && entry.value.loads!.isNotEmpty)
          relativePath(root, entry.key): List<String>.of(entry.value.loads!),
    },
    if (merged.sourceCoverage != null) ...<String, Object?>{
      'sourceCoverage': <String, Object?>{
        for (final entry in merged.sourceCoverage!.entries)
          if (aliveScopes!.contains(entry.key))
            entry.key: List<String>.of(entry.value),
      },
      'sourceCoverageIncomplete': <String>[...?merged.sourceCoverageIncomplete],
    },
  };

  return CliSnapshot(
    toolVersion: core.toolVersion,
    envHash: core.envHash,
    results: <MutantResult>[
      for (final result in core.results)
        if (!typecheckTimedOut.contains(result.key)) result,
    ],
    tests: core.tests,
    extra: extra,
  );
}
