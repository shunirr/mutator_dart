// End-to-end mutation testing orchestrator: setup, cache/snapshot planning,
// dry run, static type checking, sharded execution, checkpointing, reporting.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../ast/callgraph.dart'
    show CallGraphSource, buildCallGraph, relatedScopes;
import '../cache/coverage_cache.dart';
import '../cache/reuse.dart';
import '../cache/snapshot_paths.dart' show snapshotFiles;
import '../cache/snapshot_store.dart';
import '../cache/typecheck_cache.dart';
import '../core/arid.dart' show defaultAridCallees;
import '../core/ci_shard.dart' as ci_shard;
import '../core/diff.dart' show SelectMode;
import '../core/hash.dart';
import '../core/paths.dart';
import '../core/plan.dart' show plan, toResult;
import '../core/runner_contract.dart';
import '../core/sample.dart' show estimatedCost, orderByCost, selectPerLine;
import '../core/types.dart';
import '../exec/checkpoint.dart'
    show CheckpointStore, checkpointInputs, openCheckpoint;
import '../exec/estimate.dart'
    show RunEstimate, estimateWork, formatDuration, remainingMs;
import '../exec/shard_scheduler.dart' show ShardedJob, runSharded, splitByFile;
import '../exec/tally.dart' hide NotRunCounts;
import '../exec/timeout_retry.dart'
    show RetryCounts, TimeoutRetries, runWithTimeoutRetry;
import '../git/git_client.dart' show changedFiles;
import '../impact/select_tests.dart' show SelectionReport, selectTestsSince;
import '../impact/since.dart'
    show changesSince, diffTouched, sinceFocus, skippedInDiff, uncollectedTests;
import '../impact/test_impact.dart';
import '../instrument/instrument.dart';
import '../mutators/registry.dart' show builtinMutators, optInMutators;
import '../policy/accepted.dart'
    show AcceptanceResult, applyAcceptance, staleJudge;
import '../policy/config.dart';
import '../policy/critical.dart' show criticalMutants;
import '../policy/gate.dart' hide RetryCounts;
import '../policy/gate.dart' as gate show RetryCounts;
import '../policy/kill_matrix.dart'
    show KillMatrixAnalysis, MatrixRow, analyzeKillMatrix;
import '../policy/options.dart' show ResolvedOptions;
import '../policy/status.dart' as status_policy;
import '../report/baseline_report.dart'
    show formatBaselineFailure, portablePaths;
import '../report/text_report.dart' show oneLine;
import '../runner/dart_test_session.dart';
import '../runner/external_adapter.dart';
import '../runner/kernel_session.dart';
import '../runner/shadow_workspace.dart'
    show WorkspaceLayout, canonicalizeWorkspacePath;
import '../typecheck/checker.dart' show DartTypeChecker, TypecheckInputs;
import '../typecheck/diagnostic_diff.dart' show TypecheckMutant;
import 'progress.dart';

/// Raised when the baseline test run fails without any active mutant (exit 4).
class BaselineError implements Exception {
  const BaselineError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Options for a full mutation run or an instrumentation-only listing.
final class RunOptions {
  RunOptions({
    required this.root,
    this.include,
    this.exclude,
    this.since,
    this.includeTestChanges = false,
    this.scope = SelectMode.node,
    this.snapshotPath,
    this.sharedCache = false,
    this.runner = RunnerKind.auto,
    this.configFile,
    this.jestConfigFile,
    this.bunConfigFile,
    this.playwrightConfigFile,
    this.playwrightSourceCoverage,
    this.concurrency,
    this.maxWorkers,
    this.maxHeapMb,
    this.shard,
    this.fullDryRun = false,
    this.callGraph = false,
    this.arid,
    List<MutatorPlugin>? plugins,
    this.weakMutation,
    this.skipSubsumed = false,
    this.skipHangs = false,
    this.minimalRelational = false,
    List<String>? excludedMutators,
    List<String>? enabledMutators,
    this.mutantsPerLine,
    this.timeBudget,
    this.typecheck,
    this.typecheckTsconfig,
    this.killMatrix = false,
    this.accepted,
    this.acceptedFiles,
    Set<String>? only,
    List<String>? critical,
    this.timeoutFactor,
    this.timeoutMs,
    this.externalCommand,
    this.onProgress,
    this.log,
  }) : plugins = plugins == null
           ? null
           : List<MutatorPlugin>.unmodifiable(plugins),
       excludedMutators = excludedMutators == null
           ? null
           : List<String>.unmodifiable(excludedMutators),
       enabledMutators = enabledMutators == null
           ? null
           : List<String>.unmodifiable(enabledMutators),
       only = only == null ? null : Set<String>.unmodifiable(only),
       critical = critical == null
           ? const <String>[]
           : List<String>.unmodifiable(critical);

  final String root;
  final List<String>? include;
  final List<String>? exclude;
  final String? since;
  final bool includeTestChanges;
  final SelectMode scope;
  final String? snapshotPath;
  final bool sharedCache;
  final RunnerKind runner;
  final String? configFile;
  final String? jestConfigFile;
  final String? bunConfigFile;
  final String? playwrightConfigFile;
  final bool? playwrightSourceCoverage;
  final int? concurrency;
  final int? maxWorkers;
  final int? maxHeapMb;
  final Shard? shard;
  final bool fullDryRun;
  final bool callGraph;
  final AridOptions? arid;
  final List<MutatorPlugin>? plugins;
  final bool? weakMutation;
  final bool skipSubsumed;
  final bool skipHangs;
  final bool minimalRelational;
  final List<String>? excludedMutators;
  final List<String>? enabledMutators;
  final int? mutantsPerLine;
  final double? timeBudget;
  final TypecheckMode? typecheck;
  final String? typecheckTsconfig;
  final bool killMatrix;
  final Map<String, String>? accepted;
  final Map<String, String>? acceptedFiles;
  final Set<String>? only;
  final List<String> critical;
  final double? timeoutFactor;
  final double? timeoutMs;
  final List<String>? externalCommand;
  final void Function(MutationProgress? progress)? onProgress;
  final void Function(String message)? log;
}

/// Skipped candidates (relative files, 1-based columns) and all mutants.
final class SkippedList {
  SkippedList({
    required List<SkippedCandidate> skipped,
    required List<Mutant> mutants,
  }) : skipped = List<SkippedCandidate>.unmodifiable(skipped),
       mutants = List<Mutant>.unmodifiable(mutants);

  final List<SkippedCandidate> skipped;
  final List<Mutant> mutants;
}

final class _Setup {
  _Setup({
    required this.root,
    required this.files,
    required this.instrumentOptions,
    required this.runner,
    required this.arid,
    required this.plugins,
    required this.pluginsFingerprint,
  });

  final String root;
  final List<String> files;
  final InstrumentOptions instrumentOptions;
  final RunnerKind runner;
  final AridOptions? arid;
  final List<MutatorPlugin> plugins;
  final Object? pluginsFingerprint;
}

final class _CollectedSources {
  _CollectedSources({
    required this.mutants,
    required this.sources,
    required this.graphSources,
    required this.sourceHashes,
    required this.skipped,
  });

  final List<Mutant> mutants;
  final Map<String, SourceInfo> sources;
  final List<CallGraphSource> graphSources;
  final Map<String, String> sourceHashes;
  final List<SkippedCandidate> skipped;
}

Future<_Setup> _resolveSetup(
  String root,
  RunOptions options,
  void Function(String message) log,
) async {
  if (options.maxWorkers != null && options.maxWorkers! < 1) {
    throw const ConfigError('maxWorkers must be a positive integer');
  }
  final plugins = options.plugins ?? const <MutatorPlugin>[];
  final pluginArid = <String>[
    for (final plugin in plugins) ...?plugin.aridCallees,
  ];
  var arid = options.arid;
  if (pluginArid.isNotEmpty && (arid == null || arid.enabled)) {
    arid = AridOptions.enabled(
      callees: <String>[
        ...(arid?.callees ?? defaultAridCallees),
        ...pluginArid,
      ],
    );
  }
  final customMutators = <MutatorDefinition>[
    for (final plugin in plugins) ...?plugin.mutators,
  ];
  final ignorers = <MutantIgnorer>[
    for (final plugin in plugins) ...?plugin.ignorers,
  ];
  final expandedEnabledMutators = (options.enabledMutators?.isNotEmpty ?? false)
      ? <String>{
          for (final name in builtinMutators.keys)
            if (!optInMutators.contains(name)) name,
          for (final definition in customMutators) definition.name,
          ...options.enabledMutators!,
        }.toList()
      : null;
  final instrumentOptions = InstrumentOptions(
    weak: options.weakMutation == false ? false : null,
    subsumeCoarse: options.skipSubsumed ? true : null,
    skipHangs: options.skipHangs ? true : null,
    minimalRelational: options.minimalRelational ? true : null,
    enabledMutators: expandedEnabledMutators,
    arid: arid,
    mutators: customMutators.isEmpty ? null : customMutators,
    ignorers: ignorers.isEmpty ? null : ignorers,
    excludedMutators: (options.excludedMutators?.isNotEmpty ?? false)
        ? options.excludedMutators
        : null,
  );

  final RunnerKind runner;
  if (options.runner == RunnerKind.auto) {
    final layout = WorkspaceLayout.detect(root);
    runner = layout.isFlutter ? RunnerKind.flutterTest : RunnerKind.dartTest;
  } else {
    runner = options.runner;
  }
  if (runner == RunnerKind.vitest ||
      runner == RunnerKind.jest ||
      runner == RunnerKind.bun ||
      runner == RunnerKind.playwright) {
    throw RunnerSetupError(
      'runner ${runner.wireName} is not supported by mutator_dart; use '
      'dart-test, flutter-test, dart-kernel or external',
    );
  }

  final include = options.include ?? defaultInclude;
  final exclude = <String>[...defaultExclude, ...?options.exclude];
  final includeGlobs = <Glob>[
    for (final pattern in include) Glob(pattern, context: p.posix),
  ];
  final excludeGlobs = <Glob>[
    for (final pattern in exclude) Glob(pattern, context: p.posix),
  ];
  final files = <String>[];
  if (Directory(root).existsSync()) {
    for (final entity in Directory(
      root,
    ).listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final rel = relativePath(root, entity.path);
      if (includeGlobs.any((Glob glob) => glob.matches(rel)) &&
          !excludeGlobs.any((Glob glob) => glob.matches(rel))) {
        files.add(p.normalize(entity.path));
      }
    }
  }
  files.sort();
  final workerLimit = options.maxWorkers == null
      ? ''
      : ' (total test worker limit: ${options.maxWorkers})';
  log('runner: ${runner.wireName}$workerLimit');
  Object? pluginsFingerprint;
  if (plugins.isNotEmpty) {
    pluginsFingerprint = <Object?>[
      for (final plugin in plugins)
        <String, Object?>{
          'name': plugin.name,
          'mutators': <String>[
            for (final mutator
                in plugin.mutators ?? const <MutatorDefinition>[])
              mutator.name,
          ],
          'ignorers': <String>[
            for (final ignorer in plugin.ignorers ?? const <MutantIgnorer>[])
              ignorer.name,
          ],
          'aridCallees': plugin.aridCallees ?? const <String>[],
        },
    ];
  }
  return _Setup(
    root: root,
    files: files,
    instrumentOptions: instrumentOptions,
    runner: runner,
    arid: arid,
    plugins: plugins,
    pluginsFingerprint: pluginsFingerprint,
  );
}

InstrumentOptions _withIdentity(InstrumentOptions base, String identity) =>
    InstrumentOptions(
      ranges: base.ranges,
      excludedMutators: base.excludedMutators,
      mutators: base.mutators,
      weak: base.weak,
      subsumeCoarse: base.subsumeCoarse,
      minimalRelational: base.minimalRelational,
      skipHangs: base.skipHangs,
      enabledMutators: base.enabledMutators,
      ignorers: base.ignorers,
      arid: base.arid,
      identity: identity,
    );

_CollectedSources _collectSources(
  String root,
  List<String> files,
  InstrumentOptions instrumentOptions,
) {
  final sources = <String, SourceInfo>{};
  final graphSources = <CallGraphSource>[];
  final sourceHashes = <String, String>{};
  final skipped = <SkippedCandidate>[];
  final mutants = <Mutant>[];
  for (final file in files) {
    final content = File(file).readAsStringSync();
    final identity = relativePath(root, file);
    sourceHashes[identity] = hash(content);
    final result = instrument(
      file,
      content,
      _withIdentity(instrumentOptions, identity),
    );
    sources[file] = SourceInfo(
      scopes: result.scopes,
      imports: result.imports,
      reexports: result.reexports,
      loads: result.loads,
    );
    graphSources.add(
      CallGraphSource(
        file: file,
        scopes: result.scopes,
        calls: result.calls,
        imports: result.imports,
      ),
    );
    skipped.addAll(result.skipped);
    mutants.addAll(result.mutants);
  }
  return _CollectedSources(
    mutants: mutants,
    sources: sources,
    graphSources: graphSources,
    sourceHashes: sourceHashes,
    skipped: skipped,
  );
}

Mutant _copyMutantFile(Mutant mutant, String file) => Mutant(
  key: mutant.key,
  file: file,
  mutator: mutant.mutator,
  range: mutant.range,
  location: mutant.location,
  original: mutant.original,
  replacement: mutant.replacement,
  scope: mutant.scope,
  ignored: mutant.ignored,
  weak: mutant.weak,
  critical: mutant.critical,
);

DryRunResult _transposeExternalCoverage(DryRunResult dry) {
  final transposed = <String, List<String>>{};
  for (final entry in dry.coverage.entries) {
    final testId = entry.key;
    for (final mutantKey in entry.value) {
      (transposed[mutantKey] ??= <String>[]).add(testId);
    }
  }
  return DryRunResult(
    tests: dry.tests,
    coverage: transposed,
    staticKeys: dry.staticKeys,
    failed: dry.failed,
    failures: dry.failures,
    hits: dry.hits,
    index: dry.index,
    staticByFile: dry.staticByFile,
    deps: dry.deps,
    infected: dry.infected,
    spawns: dry.spawns,
    reads: dry.reads,
    env: dry.env,
    sourceCoverage: dry.sourceCoverage,
    sourceCoverageIncomplete: dry.sourceCoverageIncomplete,
  );
}

Map<String, SourceInfo> _externalSources(String root, List<Mutant> mutants) {
  final byFile = <String, List<Scope>>{};
  for (final mutant in mutants) {
    final scopes = byFile.putIfAbsent(mutant.file, () => <Scope>[]);
    if (!scopes.any((Scope scope) => scope.id == mutant.scope.id)) {
      scopes.add(mutant.scope);
    }
  }
  return <String, SourceInfo>{
    for (final entry in byFile.entries)
      entry.key: SourceInfo(scopes: entry.value),
  };
}

Future<Session> _createSession(
  _Setup setup,
  String root,
  RunOptions options,
) async {
  final concurrency = math.max(1, options.concurrency ?? 1);
  final total = options.maxWorkers;
  final budget = total == null ? null : math.max(1, total ~/ concurrency);
  switch (setup.runner) {
    case RunnerKind.dartTest:
    case RunnerKind.flutterTest:
    case RunnerKind.auto:
      return DartTestSession.create(
        root: root,
        sourceFiles: setup.files,
        instrumentOptions: setup.instrumentOptions,
        isFlutter: setup.runner == RunnerKind.flutterTest,
        maxWorkers: budget,
        maxHeapMb: options.maxHeapMb,
        earlyExit: !options.killMatrix,
        killMatrix: options.killMatrix,
        recordActiveProcesses: true,
      );
    case RunnerKind.dartKernel:
      return KernelIsolateSession(
        rootDir: root,
        files: <String>[
          for (final file in setup.files) relativePath(root, file),
        ],
        instrumentOptions: setup.instrumentOptions,
        timeoutMs: options.timeoutMs ?? 30000,
      );
    case RunnerKind.external:
      final command = options.externalCommand ?? _envExternalCommand();
      if (command == null || command.isEmpty) {
        throw const RunnerSetupError(
          'external runner requires MUTATOR_EXTERNAL_COMMAND (or externalCommand)',
        );
      }
      return ExternalAdapterSession.connect(
        rootDir: root,
        command: command,
        jobs: math.min(concurrency, budget ?? concurrency),
      );
    case RunnerKind.vitest:
    case RunnerKind.jest:
    case RunnerKind.bun:
    case RunnerKind.playwright:
      throw RunnerSetupError(
        'runner ${setup.runner.wireName} is not supported by mutator_dart',
      );
  }
}

List<String>? _envExternalCommand() {
  final raw = Platform.environment['MUTATOR_EXTERNAL_COMMAND'];
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  final trimmed = raw.trim();
  if (trimmed.startsWith('[')) {
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is List<Object?>) {
        return <String>[
          for (final value in decoded)
            if (value is String) value,
        ];
      }
    } on FormatException {
      // Fall back to whitespace splitting below.
    }
  }
  return trimmed.split(RegExp(r'\s+'));
}

String? _readPackageName(String root) {
  final file = File(p.join(root, 'pubspec.yaml'));
  if (!file.existsSync()) {
    return null;
  }
  try {
    final doc = loadYaml(file.readAsStringSync());
    if (doc is YamlMap) {
      final name = doc['name'];
      if (name is String && name.isNotEmpty) {
        return name;
      }
    }
  } on Object {
    return null;
  }
  return null;
}

String? Function(String from, String specifier) _importResolver(
  List<String> files, {
  String? root,
  String? packageName,
  bool onDisk = false,
}) {
  final known = <String, String>{
    for (final file in files) p.normalize(file): file,
  };
  final packagePrefix =
      root != null && packageName != null && packageName.isNotEmpty
      ? 'package:$packageName/'
      : null;
  return (String from, String specifier) {
    final String base;
    if (packagePrefix != null && specifier.startsWith(packagePrefix)) {
      final rest = specifier.substring(packagePrefix.length);
      base = p.normalize(p.join(root!, 'lib', rest));
    } else if (specifier.contains(':')) {
      return null;
    } else {
      base = p.normalize(p.join(p.dirname(from), specifier));
    }
    final candidates = <String>[
      base,
      if (!base.endsWith('.dart')) '$base.dart',
    ];
    for (final candidate in candidates) {
      final hit = known[p.normalize(candidate)];
      if (hit != null) {
        return hit;
      }
      if (onDisk && File(candidate).existsSync()) {
        return candidate;
      }
    }
    return null;
  };
}

Map<String, List<String>> _parseStringListMap(Object? value) {
  final out = <String, List<String>>{};
  if (value is! Map) {
    return out;
  }
  for (final entry in value.entries) {
    if (entry.key is! String) {
      continue;
    }
    final raw = entry.value;
    if (raw is! List) {
      continue;
    }
    out[entry.key as String] = <String>[
      for (final item in raw)
        if (item is String) item,
    ];
  }
  return out;
}

Map<String, Object?>? _asStringMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is String) {
        out[entry.key as String] = entry.value;
      }
    }
    return out;
  }
  return null;
}

List<String> _stringList(Object? value) => <String>[
  if (value is List)
    for (final item in value)
      if (item is String) item,
];

TypecheckCache? _parseTypecheckCache(Object? value) {
  final map = _asStringMap(value);
  if (map == null) {
    return null;
  }
  try {
    return TypecheckCache.fromJson(map);
  } on Object {
    return null;
  }
}

List<PriorDetection> _parsePriorDetections(Object? value) {
  if (value is! List) {
    return const <PriorDetection>[];
  }
  final out = <PriorDetection>[];
  for (final item in value) {
    final map = _asStringMap(item);
    if (map == null) {
      continue;
    }
    final key = map['key'];
    final scopeHash = map['scopeHash'];
    if (key is! String || scopeHash is! String) {
      continue;
    }
    final statusRaw = map['status'];
    MutantStatus? status;
    try {
      status = statusRaw is String ? MutantStatus.fromJson(statusRaw) : null;
    } on ArgumentError {
      status = null;
    }
    out.add(
      PriorDetection(
        key: key,
        previousKillers: _stringList(map['previousKillers']),
        previousFiles: map['previousFiles'] == null
            ? null
            : _stringList(map['previousFiles']),
        scopeHash: scopeHash,
        status: status,
      ),
    );
  }
  return out;
}

List<SelectionReason> _parseSelectionReasons(Object? value) {
  if (value is! List) {
    return const <SelectionReason>[];
  }
  final out = <SelectionReason>[];
  for (final item in value) {
    final map = _asStringMap(item);
    if (map == null) {
      continue;
    }
    final key = map['key'];
    if (key is! String) {
      continue;
    }
    out.add(
      SelectionReason(
        key: key,
        reason: map['reason'] is String
            ? map['reason']! as String
            : 'changedTest',
        tests: List<String>.unmodifiable(_stringList(map['tests'])),
      ),
    );
  }
  return out;
}

TestChanges? _parseTestChanges(Object? value) {
  final map = _asStringMap(value);
  if (map == null) {
    return null;
  }
  return TestChanges(
    added: _stringList(map['added']),
    changed: _stringList(map['changed']),
    removed: _stringList(map['removed']),
  );
}

Map<String, Object?>? _encodeTestReview({
  required List<SelectionReason> selection,
  required TestChanges? tests,
  required DetectionHistory history,
}) => <String, Object?>{
  'selection': <Map<String, Object?>>[
    for (final reason in selection) reason.toJson(),
  ],
  'tests':
      (tests ??
              const TestChanges(
                added: <String>[],
                changed: <String>[],
                removed: <String>[],
              ))
          .toJson(),
  'regressions': <Map<String, Object?>>[
    for (final regression in history.regressions) regression.toJson(),
  ],
  'pendingRechecks': <Map<String, Object?>>[
    for (final pending in history.pendingRechecks) pending.toJson(),
  ],
};

Map<String, List<String>> _staticTestsOf(MergedDryRun merged) {
  final testsByFile = <String, List<String>>{};
  for (final test in merged.tests) {
    final file = testFileOf(test.id);
    (testsByFile[file] ??= <String>[]).add(test.id);
  }
  final out = <String, List<String>>{};
  for (final entry in merged.staticByFile.entries) {
    for (final key in entry.value) {
      final tests = testsByFile[entry.key] ?? const <String>[];
      final existing = out[key] ??= <String>[];
      for (final id in tests) {
        if (!existing.contains(id)) {
          existing.add(id);
        }
      }
    }
  }
  return out;
}

Set<String> _testsOf(List<TestInfo> tests, Set<String> files) => <String>{
  for (final test in tests)
    if (files.contains(testFileOf(test.id))) test.id,
};

Map<String, String> _selectOnly(
  Set<String> only,
  Map<String, String>? since,
  List<Mutant> mutants,
) {
  final known = <String>{for (final mutant in mutants) mutant.key};
  final out = <String, String>{};
  for (final key in only) {
    if (!known.contains(key)) {
      continue;
    }
    if (since == null) {
      out[key] = 'diff';
    } else if (since.containsKey(key)) {
      out[key] = since[key]!;
    }
  }
  return out;
}

List<Mutant> _dedupeMutants(Iterable<Mutant> mutants) {
  final seen = <String>{};
  return <Mutant>[
    for (final mutant in mutants)
      if (seen.add(mutant.key)) mutant,
  ];
}

MergedDryRun _withTests(MergedDryRun merged, List<TestInfo> tests) =>
    MergedDryRun(
      tests: tests,
      coverage: merged.coverage,
      staticKeys: merged.staticKeys,
      hits: merged.hits,
      index: merged.index,
      staticByFile: merged.staticByFile,
      deps: merged.deps,
      spawns: merged.spawns,
      reads: merged.reads,
      env: merged.env,
      sourceCoverage: merged.sourceCoverage,
      sourceCoverageIncomplete: merged.sourceCoverageIncomplete,
    );

List<TestInfo> _applyFingerprints(
  List<TestInfo> tests,
  Map<String, String> testFiles,
  Set<String> dryFiles,
) => <TestInfo>[
  for (final test in tests)
    () {
      final file = testFileOf(test.id);
      final fileHash = testFiles[file];
      if (fileHash == null || !dryFiles.contains(file)) {
        return test;
      }
      return TestInfo(
        id: test.id,
        fingerprint: hash('$fileHash\u0000${test.id}'),
        durationMs: test.durationMs,
      );
    }(),
];

List<List<Object?>> _sortedEntries(Map<String, String> values) {
  final keys = values.keys.toList()..sort();
  return <List<Object?>>[
    for (final key in keys) <Object?>[key, values[key]],
  ];
}

ReportSource _reportSource(String source) {
  switch (source) {
    case 'run':
      return ReportSource.run;
    case 'reuse':
      return ReportSource.reuse;
    case 'static':
      return ReportSource.staticSource;
    case 'skipped':
      return ReportSource.skipped;
    default:
      return ReportSource.run;
  }
}

final class _TypecheckVerdict {
  const _TypecheckVerdict(this.status, this.reason);

  final MutantStatus status;
  final String? reason;
}

final class _TypecheckEngine {
  _TypecheckEngine(this.root) : _checker = DartTypeChecker(root: root);

  final String root;
  final DartTypeChecker _checker;
  final Map<String, String> errors = <String, String>{};
  final Map<String, String> equivalent = <String, String>{};
  final Set<String> unchecked = <String>{};
  final Set<String> checkedKeys = <String>{};
  final Map<String, Mutant> _checkedMutants = <String, Mutant>{};
  TypecheckInputs? _inputs;
  bool _closed = false;

  List<Mutant> get checkedMutants => _checkedMutants.values.toList();

  Future<void> check(
    List<Mutant> mutants, {
    bool Function()? expired,
    void Function(List<Mutant> batch)? onBatch,
    int batchSize = 25,
  }) async {
    for (var start = 0; start < mutants.length; start += batchSize) {
      final end = math.min(start + batchSize, mutants.length);
      final batch = mutants.sublist(start, end);
      if (expired != null && expired()) {
        for (final mutant in batch) {
          unchecked.add(mutant.key);
        }
        continue;
      }
      final requests = <TypecheckMutant>[
        for (final mutant in batch) TypecheckMutant.fromMutant(mutant),
      ];
      final eq = await _checker.equivalent(requests);
      final err = await _checker.check(requests);
      _inputs = _checker.inputs;
      equivalent.addAll(eq);
      errors.addAll(err);
      for (final mutant in batch) {
        checkedKeys.add(mutant.key);
        _checkedMutants[mutant.key] = mutant;
      }
      onBatch?.call(batch);
    }
  }

  TypecheckCache? buildCache(String root, TypecheckCache? previous) {
    if (_checkedMutants.isEmpty) {
      return previous;
    }
    final inputs = _inputs == null
        ? const <TypecheckInputs>[]
        : <TypecheckInputs>[_inputs!];
    return storeTypechecks(
      root,
      inputs,
      checkedMutants,
      errors,
      equivalent,
      previous,
    );
  }

  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _checker.close();
  }
}

final class _TypecheckState {
  _TypecheckState(this.root, this.previousCache);

  final String root;
  final TypecheckCache? previousCache;
  final Map<String, String> errors = <String, String>{};
  final Map<String, String> equivalent = <String, String>{};
  final Set<String> unchecked = <String>{};
  final Set<String> _checked = <String>{};
  final Map<String, Completer<_TypecheckVerdict?>> _waiters =
      <String, Completer<_TypecheckVerdict?>>{};
  _TypecheckEngine? _engine;

  _TypecheckEngine get _ensureEngine => _engine ??= _TypecheckEngine(root);

  bool isChecked(String key) => _checked.contains(key);

  _TypecheckVerdict? verdictOf(String key) {
    final error = errors[key];
    if (error != null) {
      return _TypecheckVerdict(
        MutantStatus.compileError,
        'type error: ${error.split('\n').first.trim()}',
      );
    }
    final eq = equivalent[key];
    if (eq != null) {
      return _TypecheckVerdict(MutantStatus.ignored, eq);
    }
    return null;
  }

  TypecheckVerdicts get verdicts => TypecheckVerdicts(
    errors: errors,
    equivalent: equivalent,
    unchecked: unchecked,
  );

  void _complete(String key, _TypecheckVerdict? verdict) {
    final waiter = _waiters[key];
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(verdict);
    }
  }

  void applyCache(List<Mutant> mutants) {
    if (mutants.isEmpty || previousCache == null) {
      return;
    }
    final cached = cachedTypechecks(root, previousCache, mutants);
    for (final entry in cached.hits.entries) {
      final key = entry.key;
      final result = entry.value;
      if (result.error != null) {
        errors[key] = result.error!;
      }
      if (result.equivalent != null) {
        equivalent[key] = result.equivalent!;
      }
      _checked.add(key);
      _complete(key, verdictOf(key));
    }
  }

  void _mergeEngine(_TypecheckEngine engine) {
    errors.addAll(engine.errors);
    equivalent.addAll(engine.equivalent);
    unchecked.addAll(engine.unchecked);
    _checked.addAll(engine.checkedKeys);
  }

  Future<void> checkMutants(
    List<Mutant> mutants, {
    bool Function()? expired,
  }) async {
    if (mutants.isEmpty) {
      return;
    }
    applyCache(mutants);
    final missing = <Mutant>[
      for (final mutant in mutants)
        if (!_checked.contains(mutant.key)) mutant,
    ];
    if (missing.isEmpty) {
      return;
    }
    final engine = _ensureEngine;
    await engine.check(missing, expired: expired);
    _mergeEngine(engine);
  }

  Future<void> startStreamed(List<Mutant> mutants) async {
    if (mutants.isEmpty) {
      return;
    }
    applyCache(mutants);
    final toCheck = <Mutant>[
      for (final mutant in mutants)
        if (!_checked.contains(mutant.key)) mutant,
    ];
    for (final mutant in toCheck) {
      _waiters.putIfAbsent(mutant.key, Completer<_TypecheckVerdict?>.new);
    }
    try {
      if (toCheck.isNotEmpty) {
        final engine = _ensureEngine;
        await engine.check(
          toCheck,
          onBatch: (List<Mutant> batch) {
            _mergeEngine(engine);
            for (final mutant in batch) {
              _complete(mutant.key, verdictOf(mutant.key));
            }
          },
        );
      }
    } finally {
      for (final mutant in mutants) {
        _complete(mutant.key, verdictOf(mutant.key));
      }
    }
  }

  Future<_TypecheckVerdict?> waitForVerdict(String key) {
    if (_checked.contains(key)) {
      return Future<_TypecheckVerdict?>.value(verdictOf(key));
    }
    return _waiters.putIfAbsent(key, Completer<_TypecheckVerdict?>.new).future;
  }

  TypecheckCache? finalCache() =>
      _engine?.buildCache(root, previousCache) ?? previousCache;

  Future<void> close() async {
    final engine = _engine;
    if (engine != null) {
      await engine.close();
    }
  }
}

void _settleJobByTypecheck(Tally tally, Job job, _TypecheckVerdict verdict) {
  final previous = tally.report[job.index]!;
  final settled = TallyEntry(
    mutant: job.entry.mutant,
    status: verdict.status,
    source: 'static',
    killedBy: const <String>[],
    coveredBy: previous.coveredBy,
    reason: verdict.reason,
  );
  tally.settle(job.index, settled);
}

final class _ShardedEntry implements ShardedJob {
  _ShardedEntry(this.job, this.shards);

  final Job job;
  @override
  final List<List<String>> shards;
}

Future<void> _guardBackground(Future<void> future) {
  Object? caught;
  StackTrace? caughtTrace;
  final done = future.catchError((Object error, StackTrace stackTrace) {
    caught = error;
    caughtTrace = stackTrace;
  });
  return done.then((_) {
    if (caught != null) {
      Error.throwWithStackTrace(caught!, caughtTrace!);
    }
  });
}

final class _ExecuteResult {
  _ExecuteResult({
    required this.executed,
    required this.workers,
    required this.timeoutRetries,
    required this.runtimeErrorRetries,
    required this.estimate,
  });

  final int executed;
  final int workers;
  final TimeoutRetries timeoutRetries;
  final TimeoutRetries runtimeErrorRetries;
  final RunEstimate estimate;
}

double _stallBudget(List<String> tests, Map<String, double> durations) {
  var slowest = 0.0;
  for (final test in tests) {
    final duration = durations[test] ?? 0;
    if (duration > slowest) {
      slowest = duration;
    }
  }
  return (slowest * 3).roundToDouble() + 10000;
}

String _portableReason(String reason, String root) {
  const prefix = 'error: ';
  if (!reason.startsWith(prefix)) {
    return reason;
  }
  return '$prefix${portablePaths(reason.substring(prefix.length), root)}';
}

Future<_ExecuteResult> _executeJobs({
  required List<Job> jobs,
  required Tally tally,
  required Session session,
  required List<Session> sessions,
  required Future<Session> Function() createSession,
  required String root,
  required void Function(String message) log,
  required MergedDryRun merged,
  required Stopwatch stopwatch,
  required RunOptions options,
  required CheckpointStore? checkpoint,
  required _TypecheckState? typecheckState,
  required bool Function()? expired,
  required Map<String, double> previousDurations,
  required double fileOverheadMs,
  required int resumed,
  void Function(MutationProgress? progress)? onProgress,
}) async {
  final testDurations = <String, double>{
    for (final test in merged.tests) test.id: test.durationMs,
  };
  var workJobs = List<Job>.of(jobs);
  if (options.timeBudget != null) {
    workJobs = orderByCost(
      workJobs,
      (Job job) => estimatedCost(job.entry.tests, testDurations),
      (Job job) => job.entry.mutant.key,
    );
  }
  final sharded = <_ShardedEntry>[
    for (final job in workJobs)
      _ShardedEntry(job, splitByFile(job.entry.tests, testDurations, 10000)),
  ];
  final shardCount = sharded.fold<int>(
    0,
    (int sum, _ShardedEntry item) => sum + item.shards.length,
  );
  final requested = options.concurrency ?? 1;
  final budget = options.maxWorkers ?? shardCount;
  final concurrency = math.max(
    1,
    math.min(requested, math.min(budget, math.max(1, shardCount))),
  );
  final estimate = estimateWork(
    <({String key, List<String> tests})>[
      for (final job in workJobs)
        (key: job.entry.mutant.key, tests: job.entry.tests),
    ],
    durations: testDurations,
    workers: concurrency,
    fileOverheadMs: fileOverheadMs,
    previous: previousDurations,
  );
  if (workJobs.isNotEmpty) {
    log(
      'estimated mutant execution: ~${formatDuration(estimate.estimate.durationMs)} '
      '($concurrency sessions; ${estimate.estimate.historySamples}/${workJobs.length} '
      'historical timings, remaining costs from dry run)',
    );
  }
  final exceeded = expired ?? () => false;
  final parallel = concurrency > 1 && !exceeded();
  final workers = <Session>[session];
  final closedExtra = <Session>[];
  if (parallel) {
    for (var index = 1; index < concurrency; index++) {
      final extra = await createSession();
      sessions.add(extra);
      closedExtra.add(extra);
      workers.add(extra);
    }
    for (final worker in closedExtra) {
      worker.useTestIndex(merged.index);
    }
  }
  final total = workJobs.length + resumed;
  final large =
      workJobs.isNotEmpty &&
      (total >= 100 || estimate.estimate.durationMs >= 10000);
  final interactive = large ? onProgress : null;
  var executed = 0;
  var decided = 0;
  var observedWorkMs = 0.0;
  var completedCostMs = 0.0;
  var skippedCostMs = 0.0;
  final retries = RetryCounts();
  double elapsedMs() => stopwatch.elapsedMicroseconds / 1000.0;
  double remainingEstimate() =>
      remainingMs(estimate, completedCostMs, observedWorkMs, skippedCostMs);
  MutationProgress progressState() => MutationProgress(
    completed: resumed + executed + decided,
    total: total,
    elapsedMs: elapsedMs(),
    remainingMs: remainingEstimate(),
  );
  void updateProgress() {
    interactive?.call(progressState());
  }

  updateProgress();
  Timer? heartbeat;
  if (large) {
    if (interactive != null) {
      heartbeat = Timer.periodic(const Duration(seconds: 1), (_) {
        updateProgress();
      });
    } else {
      heartbeat = Timer.periodic(progressHeartbeatInterval, (_) {
        log(formatHeartbeat(progressState()));
      });
    }
  }

  void logStatus(String status, Mutant mutant) {
    if (interactive != null) {
      updateProgress();
      return;
    }
    final suffix = large && executed < workJobs.length
        ? ' (${formatDuration(remainingEstimate())})'
        : '';
    log(
      '[${resumed + executed + decided}/$total] ${status.padRight(8)} '
      '${relativePath(root, mutant.file)}:${mutant.location.start.line} '
      '${oneLine(mutant.original)} -> ${oneLine(mutant.replacement)}$suffix',
    );
  }

  final unsettled =
      await runSharded<_ShardedEntry>(
        workers: workers.length,
        jobs: sharded,
        shouldStop: expired,
        allShards: options.killMatrix,
        precheck: typecheckState == null
            ? null
            : (entry) async {
                final mutant = entry.job.entry.mutant;
                final key = mutant.key;
                final _TypecheckVerdict? verdict;
                if (typecheckState.isChecked(key)) {
                  verdict = typecheckState.verdictOf(key);
                } else {
                  verdict = await typecheckState.waitForVerdict(key);
                }
                if (verdict == null) {
                  return false;
                }
                decided++;
                skippedCostMs += estimate.costs[key] ?? 0;
                _settleJobByTypecheck(tally, entry.job, verdict);
                logStatus(verdict.status.wireName, mutant);
                return true;
              },
        run: (worker, entry, tests) async {
          final mutant = entry.job.entry.mutant;
          final runOptions = RunMutantOptions(
            timeoutMs: entry.job.entry.timeoutMs,
            stallMs: _stallBudget(tests, testDurations),
            isStatic: entry.job.entry.isStatic,
            hitLimit: math.max(10000, (merged.hits[mutant.key] ?? 0) * 100),
            earlyExit: options.killMatrix ? false : null,
          );
          final retried = await runWithTimeoutRetry(
            (RunMutantOptions opts) =>
                workers[worker].runMutant(mutant.key, <String>[...tests], opts),
            runOptions,
          );
          final message = retries.count(
            retried.retried,
            retried.outcome.status,
          );
          if (message != null) {
            log(
              '$message: ${retried.outcome.status.wireName} '
              '${relativePath(root, mutant.file)}:${mutant.location.start.line}',
            );
          }
          final outcome = retried.outcome;
          final reason = outcome.reason;
          if (reason == null) {
            return outcome;
          }
          return MutantRunResult(
            status: outcome.status,
            killedBy: outcome.killedBy,
            attribution: outcome.attribution,
            durationMs: outcome.durationMs,
            timeoutCause: outcome.timeoutCause,
            reason: _portableReason(reason, root),
          );
        },
        onDone: (entry, outcome) {
          final job = entry.job;
          final mutant = job.entry.mutant;
          checkpoint?.save(job, outcome);
          executed++;
          completedCostMs += estimate.costs[mutant.key] ?? 0;
          observedWorkMs += outcome.durationMs;
          final failures = failuresOf(outcome, killMatrix: options.killMatrix);
          final coveredBy =
              tally.report[job.index]?.coveredBy ?? const <String>[];
          final settled = TallyEntry(
            mutant: mutant,
            status: outcome.status,
            source: 'run',
            killedBy: failures.killedBy,
            attribution: failures.attribution,
            coveredBy: coveredBy,
            reason: outcome.reason,
            matrix: failures.matrix,
          );
          tally.settle(
            job.index,
            settled,
            resultOf(settled, durationMs: outcome.durationMs),
          );
          logStatus(outcome.status.wireName, mutant);
        },
      ).whenComplete(() {
        heartbeat?.cancel();
        if (interactive != null) {
          interactive(progressState());
        }
      });
  if (interactive != null) {
    onProgress?.call(null);
  }
  for (final entry in unsettled) {
    final job = entry.job;
    tally.notRun.budget++;
    tally.skip(
      job.index,
      job.entry.mutant,
      tally.report[job.index]?.coveredBy ?? const <String>[],
    );
  }
  if (tally.notRun.budget > 0) {
    log(
      'time budget of ${options.timeBudget}s exhausted: '
      '${tally.notRun.budget} mutants not run',
    );
  }
  return _ExecuteResult(
    executed: executed,
    workers: workers.length,
    timeoutRetries: retries.timeout,
    runtimeErrorRetries: retries.runtimeError,
    estimate: estimate.estimate,
  );
}

/// Resolves options for `mutator select-tests` and ranks impacted tests.
Future<SelectionReport> selectTestsForCli(ResolvedOptions resolved) {
  final root = canonicalizeWorkspacePath(resolved.root);
  final run = resolved.run;
  final shardValue = run.shard;
  final shard = shardValue == null
      ? null
      : ci_shard.Shard(index: shardValue.index, total: shardValue.total);
  return selectTestsSince(
    root: root,
    since: run.since!,
    include: run.include,
    exclude: run.exclude,
    shard: shard,
    sharedCache: run.sharedCache,
    settingsOptions: MutationSettingsOptions(
      root: root,
      callGraph: run.callGraph,
      typecheck: run.typecheck,
      typecheckTsconfig: run.typecheckTsconfig,
      excludedMutators: run.excludedMutators,
      enabledMutators: run.enabledMutators,
      skipSubsumed: run.skipSubsumed,
      skipHangs: run.skipHangs,
      minimalRelational: run.minimalRelational,
      playwrightSourceCoverage: run.playwrightSourceCoverage,
    ),
    setup: MutationSetup(runner: run.runner, arid: run.arid),
  );
}

/// Runs mutation testing according to [options] and returns the final report.
Future<Report> runMutation(RunOptions options) async {
  final stopwatch = Stopwatch()..start();
  final log = options.log ?? (String _) {};
  final policyShard = options.shard;
  final coreShard = policyShard == null
      ? null
      : ci_shard.validateShard(
          ci_shard.Shard(index: policyShard.index, total: policyShard.total),
        );
  bool owns(String key) =>
      coreShard == null || ci_shard.ownsMutant(key, coreShard);
  final root = canonicalizeWorkspacePath(options.root);
  final setup = await _resolveSetup(root, options, log);
  final external = setup.runner == RunnerKind.external;
  final collected = external
      ? null
      : _collectSources(root, setup.files, setup.instrumentOptions);
  final session = await _createSession(setup, root, options);
  final sessions = <Session>[session];
  CheckpointStore? checkpoint;
  _TypecheckState? typecheckState;
  Future<void>? earlyFuture;
  try {
    final rawMutants = external ? session.mutants() : collected!.mutants;
    final mutants = <Mutant>[
      for (final mutant in rawMutants)
        if (p.isAbsolute(mutant.file))
          mutant
        else
          _copyMutantFile(mutant, p.normalize(p.join(root, mutant.file))),
    ];
    if (options.only != null) {
      final known = <String>{for (final mutant in mutants) mutant.key};
      final unknown = <String>[
        for (final key in options.only!)
          if (!known.contains(key)) key,
      ];
      if (unknown.isNotEmpty) {
        throw ConfigError('--only: no mutant with key ${unknown.join(', ')}');
      }
    }
    final sources = external
        ? _externalSources(root, mutants)
        : collected!.sources;
    final graphSources = external
        ? const <CallGraphSource>[]
        : collected!.graphSources;
    final sourceHashes = external
        ? <String, String>{
            for (final mutant in mutants)
              relativePath(root, mutant.file): hash(
                File(mutant.file).existsSync()
                    ? File(mutant.file).readAsStringSync()
                    : '',
              ),
          }
        : collected!.sourceHashes;
    final testFileList = <String>[
      for (final file in await session.testFiles()) relativePath(root, file),
    ]..sort();
    final mutated = <String>{
      for (final mutant in mutants) relativePath(root, mutant.file),
    };
    final envFiles = environmentFiles(root, <String>[
      for (final file in session.configFiles()) relativePath(root, file),
    ]);
    final settingsOptions = MutationSettingsOptions(
      root: root,
      callGraph: options.callGraph,
      typecheck: options.typecheck,
      typecheckTsconfig: options.typecheckTsconfig,
      excludedMutators: options.excludedMutators,
      enabledMutators: options.enabledMutators,
      skipSubsumed: options.skipSubsumed,
      skipHangs: options.skipHangs,
      minimalRelational: options.minimalRelational,
      playwrightSourceCoverage: options.playwrightSourceCoverage,
    );
    final envHash = environmentHash(
      root,
      mutationSettings(
        settingsOptions,
        MutationSetup(
          runner: options.runner,
          arid: setup.arid,
          pluginsFingerprint: setup.pluginsFingerprint,
        ),
      ),
      envFiles,
    );
    final paths = snapshotFiles(
      root,
      include: options.include,
      exclude: options.exclude,
      shard: policyShard,
      sharedCache: options.sharedCache,
      snapshotPath: options.snapshotPath,
      environment: options.sharedCache ? envHash : null,
    );
    final snapshotPath = paths.first;
    CliSnapshot? previous;
    for (final path in paths) {
      previous = readSnapshot(path, root);
      if (previous != null) {
        break;
      }
    }
    final valid =
        previous != null &&
        previous.toolVersion == SNAPSHOT_VERSION &&
        previous.envHash == envHash &&
        previous.index != null;
    final reusable = valid && !external ? previous : null;
    final legacy = reusable == null && !external
        ? legacyComparison(previous, envHash)
        : null;
    final comparisonTests = reusable?.tests ?? legacy?.tests;
    final comparisonResults = reusable?.results ?? legacy?.results;
    final comparisonReview = reusable?.testReview ?? legacy?.testReview;
    final comparisonAvailable = comparisonTests != null;
    final comparisonReplaced = reusable == null && legacy != null;
    final previousTypecheck = _parseTypecheckCache(reusable?.typecheckJson);
    final initialTestFiles = testFileHashes(
      root,
      testFileList,
      _parseStringListMap(reusable?.extra['deps']),
      mutated,
      TestInputs(
        reads: _parseStringListMap(reusable?.extra['reads']),
        env: _parseStringListMap(reusable?.extra['env']),
      ),
    );
    final packageName = _readPackageName(root);
    final importResolve = _importResolver(
      setup.files,
      root: root,
      packageName: packageName,
    );
    final dryPlan = planDryRun(
      root: root,
      previous: previous,
      valid: valid,
      testFiles: initialTestFiles,
      sources: sources,
      resolve: importResolve,
      owns: owns,
    );
    final collectFiles = (dryPlan.all || options.fullDryRun)
        ? null
        : dryPlan.files;
    final dryFiles = collectFiles == null
        ? <String>{...initialTestFiles.keys}
        : <String>{...collectFiles};
    final sourceCount = external
        ? mutants.map((Mutant m) => relativePath(root, m.file)).toSet().length
        : setup.files.length;
    log(
      'dry run: ${dryFiles.length}/${testFileList.length} test files, '
      '$sourceCount source files',
    );
    final lines = options.since == null
        ? null
        : changesSince(root, options.since!).lines;
    final touched = lines == null
        ? null
        : diffTouched(root, lines, mutants, options.scope);
    final sampled = options.mutantsPerLine == null
        ? null
        : selectPerLine(mutants, options.mutantsPerLine!);
    final expired = options.timeBudget == null
        ? null
        : () =>
              stopwatch.elapsedMicroseconds / 1000.0 >=
              options.timeBudget! * 1000.0;

    if (options.typecheck != TypecheckMode.disabled) {
      typecheckState = _TypecheckState(root, previousTypecheck);
      if (touched != null) {
        final earlyMutants = <Mutant>[
          for (final mutant in mutants)
            if (owns(mutant.key) &&
                mutant.ignored == null &&
                touched.contains(mutant.key) &&
                (sampled == null || sampled.contains(mutant.key)))
              mutant,
        ];
        if (earlyMutants.isNotEmpty) {
          earlyFuture = _guardBackground(
            typecheckState.checkMutants(earlyMutants),
          );
        }
      }
    }

    final dryStarted = Stopwatch()..start();
    final rawDry = await session.dryRun(
      collectFiles?.map((String file) => p.join(root, file)).toList(),
    );
    final dry = external ? _transposeExternalCoverage(rawDry) : rawDry;
    final dryRunMs = dryStarted.elapsedMicroseconds / 1000.0;
    if (dryFiles.isNotEmpty) {
      log('dry run finished in ${(dryRunMs / 1000).toStringAsFixed(1)}s');
    }
    if (dry.failed.isNotEmpty) {
      throw BaselineError(formatBaselineFailure(dry, root: root));
    }
    var merged = mergeDryRun(
      root: root,
      previous: reusable,
      dry: dry,
      dryFiles: dryFiles,
      testFiles: initialTestFiles,
      mutants: mutants,
    );
    final finalTestFiles = testFileHashes(
      root,
      testFileList,
      merged.deps,
      mutated,
      TestInputs(reads: merged.reads, env: merged.env),
    );
    final finalTests = _applyFingerprints(
      merged.tests,
      finalTestFiles,
      dryFiles,
    );
    merged = _withTests(merged, finalTests);
    session.useTestIndex(merged.index);

    final entries = plan(
      PlanInput(
        mutants: mutants,
        tests: finalTests,
        coverage: merged.coverage,
        staticKeys: merged.staticKeys,
        staticTests: _staticTestsOf(merged),
        infection: dry.infected == null
            ? null
            : InfectionData(
                infected: dry.infected!,
                observed: <String>{for (final test in dry.tests) test.id},
              ),
        previous: reusable?.core,
        toolVersion: SNAPSHOT_VERSION,
        envHash: envHash,
        related: options.callGraph
            ? relatedScopes(buildCallGraph(graphSources, importResolve))
            : null,
        affected: dryPlan.all
            ? null
            : AffectedChanges(
                tests: <String>{
                  ..._testsOf(merged.tests, dryPlan.stale.toSet()),
                  ...?dryPlan.affectedTests,
                },
                scopes: dryPlan.impacted.toSet(),
              ),
        options: PlanOptions(
          timeoutFactor: options.timeoutFactor,
          timeoutMs: options.timeoutMs,
        ),
        killMatrix: options.killMatrix,
      ),
    );

    final priorTestReview = comparisonReview;
    final priorDetections = <PriorDetection>[
      ..._parsePriorDetections(priorTestReview?['regressions']),
      ..._parsePriorDetections(priorTestReview?['pendingRechecks']),
    ];
    final priorSelection = <SelectionReason>[
      ..._parseSelectionReasons(priorTestReview?['selection']),
      for (final detection in priorDetections)
        SelectionReason(
          key: detection.key,
          reason: 'changedTest',
          tests: detection.previousKillers,
        ),
    ];
    final priorTestChanges = _parseTestChanges(priorTestReview?['tests']);
    final diffFiles = options.includeTestChanges && options.since != null
        ? changedFiles(root, options.since!, untracked: true).toSet()
        : null;
    final changedTests = comparisonAvailable
        ? changedTestIds(comparisonTests, finalTests)
        : <String>{};
    if (diffFiles != null) {
      final helpers = <String>{
        for (final file in diffFiles)
          if (!mutated.contains(file)) file,
      };
      final ids = <String>[
        for (final test in finalTests) test.id,
        ...comparisonTests?.map((TestInfo test) => test.id) ?? const <String>[],
        for (final reason in priorSelection) ...reason.tests,
      ];
      for (final id in ids) {
        final file = testFileOf(id);
        if (diffFiles.contains(file) ||
            (merged.deps[file]?.any(helpers.contains) ?? false)) {
          changedTests.add(id);
        }
      }
    }
    final selectionReasons = diffFiles == null
        ? const <SelectionReason>[]
        : testChangeSelection(
            root: root,
            changed: changedTests,
            mutants: mutants,
            coverage: merged.coverage,
            previous: comparisonResults ?? const <MutantResult>[],
            deps: merged.deps,
            prior: priorSelection,
          );
    final testChanges = diffFiles != null && comparisonAvailable
        ? reviewTestChanges(
            comparisonTests,
            finalTests,
            diffFiles,
            priorTestChanges,
          )
        : comparisonAvailable
        ? compareTests(comparisonTests, finalTests)
        : null;
    final selected = touched == null
        ? null
        : <String>{
            ...touched,
            for (final reason in selectionReasons) reason.key,
          };
    final sinceFocusMap = selected == null
        ? null
        : sinceFocus(
            selected,
            comparisonResults ?? const <MutantResult>[],
            finalTests,
            priorDetections,
          );
    final inScope = options.only != null
        ? _selectOnly(options.only!, sinceFocusMap, mutants)
        : sinceFocusMap;
    final assignedEntries = coreShard == null
        ? entries
        : <PlanEntry>[
            for (final entry in entries)
              if (owns(entry.mutant.key)) entry,
          ];
    if (coreShard != null) {
      log(
        'shard ${coreShard.index}/${coreShard.total}: '
        '${assignedEntries.length}/${mutants.length} mutants',
      );
    }
    final classified = classifyPlan(
      assignedEntries,
      merged.coverage,
      inScope: inScope,
      sampled: sampled,
    );
    final tally = classified.tally;
    var jobs = classified.jobs;
    final notInfected = classified.notInfected;
    final unreached = classified.noCoverage;
    final undecided = <Mutant>[
      for (final index in <int>[...notInfected, ...unreached])
        tally.report[index]!.mutant,
    ];
    if (earlyFuture != null) {
      await earlyFuture;
    }
    final alongside =
        jobs.isNotEmpty &&
        (options.typecheck ?? TypecheckMode.auto) == TypecheckMode.auto &&
        earlyFuture == null &&
        expired == null;
    if (!alongside) {
      if (typecheckState != null) {
        final toCheck = _dedupeMutants(<Mutant>[
          for (final job in jobs) job.entry.mutant,
          ...undecided,
        ]);
        await typecheckState.checkMutants(toCheck, expired: expired);
      }
      applyTypecheck(
        tally,
        jobs,
        notInfected,
        typecheckState?.verdicts ?? TypecheckVerdicts(),
        noCoverage: unreached,
      );
    }

    final weakFlag = options.weakMutation ?? true;
    final jobCountBeforeCheckpoint = jobs.length;
    if (jobs.isNotEmpty) {
      final inputs = checkpointInputs(
        <Object?>[
          SNAPSHOT_VERSION,
          root,
          envHash,
          weakFlag,
          options.killMatrix,
          options.timeoutMs,
          options.timeoutFactor,
          _sortedEntries(sourceHashes),
          _sortedEntries(finalTestFiles),
        ],
        externalStamp: session is ExternalAdapterSession
            ? session.fingerprint
            : null,
      );
      checkpoint = openCheckpoint(
        '$snapshotPath.resume.sqlite',
        '$snapshotPath.resume.jsonl',
        inputs,
      );
      jobs = checkpoint.restore(jobs, tally, killMatrix: options.killMatrix);
    }
    final resumed = jobCountBeforeCheckpoint - jobs.length;

    var cachedVerdicts = 0;
    Future<void>? streamedFuture;
    _TypecheckState? streamedState;
    if (alongside && typecheckState != null) {
      final candidates = _dedupeMutants(<Mutant>[
        for (final job in jobs) job.entry.mutant,
        ...undecided,
      ]);
      typecheckState.applyCache(candidates);
      final remaining = <Job>[];
      for (final job in jobs) {
        final key = job.entry.mutant.key;
        final verdict = typecheckState.verdictOf(key);
        if (typecheckState.isChecked(key) && verdict != null) {
          _settleJobByTypecheck(tally, job, verdict);
          cachedVerdicts++;
        } else {
          remaining.add(job);
        }
      }
      jobs = remaining;
      streamedState = typecheckState;
      streamedFuture = _guardBackground(
        typecheckState.startStreamed(
          _dedupeMutants(<Mutant>[
            for (final job in jobs) job.entry.mutant,
            ...undecided,
          ]),
        ),
      );
    }
    final decidedNotes = <String>[
      if (typecheckState != null && typecheckState.errors.isNotEmpty)
        '${typecheckState.errors.length} do not type-check',
      if (typecheckState != null && typecheckState.equivalent.isNotEmpty)
        '${typecheckState.equivalent.length} equivalent by types',
      if (cachedVerdicts > 0)
        '$cachedVerdicts decided by the cached type check',
    ];
    log(
      '${assignedEntries.length} mutants, ${jobs.length} to run'
      '${decidedNotes.isEmpty ? '' : ' (${decidedNotes.join(', ')})'}'
      '${alongside && jobs.isNotEmpty ? ', type-checked alongside' : ''}',
    );
    if (resumed > 0) {
      log(
        'resumed $resumed/$jobCountBeforeCheckpoint mutants from checkpoint, '
        '${jobs.length} left to run',
      );
    }

    final fileOverheadMs = math.max(
      100.0,
      (dryRunMs -
              dry.tests.fold<double>(
                0,
                (double sum, TestInfo test) => sum + test.durationMs,
              )) /
          math.max(1, dryFiles.length),
    );
    final previousDurations = <String, double>{
      for (final result in reusable?.results ?? const <MutantResult>[])
        if (result.durationMs != null) result.key: result.durationMs!,
    };
    final executeResult = await _executeJobs(
      jobs: jobs,
      tally: tally,
      session: session,
      sessions: sessions,
      createSession: () => _createSession(setup, root, options),
      root: root,
      log: log,
      merged: merged,
      stopwatch: stopwatch,
      options: options,
      checkpoint: checkpoint,
      typecheckState: streamedState,
      expired: expired,
      previousDurations: previousDurations,
      fileOverheadMs: fileOverheadMs,
      resumed: resumed,
      onProgress: options.onProgress,
    );
    if (streamedFuture != null && streamedState != null) {
      await streamedFuture;
      applyTypecheck(
        tally,
        const <Job>[],
        notInfected,
        streamedState.verdicts,
        noCoverage: unreached,
      );
    }

    if (coreShard != null) {
      for (final entry in entries) {
        if (!owns(entry.mutant.key) && entry.mutant.ignored == null) {
          tally.results.add(
            toResult(
              entry.mutant,
              MutantStatus.pending,
              const <String>[],
              List<String>.of(merged.coverage[entry.mutant.key] ?? const []),
            ),
          );
        }
      }
    }

    final focusedEntries = <ReportEntry>[
      for (var index = 0; index < assignedEntries.length; index++)
        () {
          final held = tally.report[index]!;
          final focus = inScope?[held.mutant.key];
          return ReportEntry(
            mutant: held.mutant,
            status: held.status,
            source: _reportSource(held.source),
            killedBy: held.killedBy,
            attribution: held.attribution,
            coveredBy: held.coveredBy,
            focus: focus == null
                ? null
                : focus == 'recheck'
                ? ReportFocus.recheck
                : ReportFocus.diff,
            reason: held.reason,
            matrix: held.matrix,
          );
        }(),
    ];
    final review = reviewDetections(
      comparisonResults ?? const <MutantResult>[],
      focusedEntries,
      priorDetections,
      comparisonReplaced,
    );
    final savedTestFiles = <String, String>{
      for (final entry in finalTestFiles.entries)
        entry.key: dryFiles.contains(entry.key)
            ? entry.value
            : (initialTestFiles[entry.key] ?? entry.value),
    };
    final snapshotSources = <String, SnapshotSourceInfo>{
      for (final entry in sources.entries)
        entry.key: SnapshotSourceInfo(
          scopes: entry.value.scopes,
          loads: entry.value.loads,
        ),
    };
    var snapshot = buildSnapshot(
      root,
      reusable,
      envHash: envHash,
      envFiles: envFiles,
      results: tally.results,
      mutants: mutants,
      merged: merged,
      testFiles: savedTestFiles,
      sources: snapshotSources,
      typecheckTimedOut: const <String>{},
    );
    final extra = <String, Object?>{};
    final typecheckCache = typecheckState?.finalCache();
    if (typecheckCache != null) {
      extra['typecheck'] = typecheckCache.toJson();
    }
    if (diffFiles != null ||
        review.regressions.isNotEmpty ||
        review.history.pendingRechecks.isNotEmpty ||
        priorTestReview != null) {
      extra['testReview'] = _encodeTestReview(
        selection: diffFiles != null
            ? selectionReasons
            : _parseSelectionReasons(priorTestReview?['selection']),
        tests:
            (diffFiles != null ? testChanges : priorTestChanges) ??
            TestChanges(
              added: const <String>[],
              changed: const <String>[],
              removed: testChanges?.removed ?? const <String>[],
            ),
        history: review.history,
      );
    }
    if (extra.isNotEmpty) {
      snapshot = snapshot.withExtra(extra);
    }
    writeSnapshot(snapshotPath, snapshot, root);
    if ((options.snapshotPath == null || options.snapshotPath!.isEmpty) &&
        coreShard == null &&
        !options.sharedCache &&
        (options.include == null || options.include!.isEmpty) &&
        (options.exclude == null || options.exclude!.isEmpty)) {
      publishSnapshot(snapshotPath, p.join(root, '.mutator', 'snapshot.json'));
    }
    checkpoint?.finish();

    final sinceChanged = options.since == null
        ? const <String>[]
        : changedFiles(root, options.since!, untracked: true);
    final uncollected = options.since == null
        ? const <String>[]
        : uncollectedTests(sinceChanged, <String>{
            for (final file in finalTestFiles.keys) file,
          });
    final skippedInDiffList = lines == null
        ? const <SkippedTest>[]
        : skippedInDiff(root, lines);

    final accepted = <String, String>{
      if (options.accepted != null)
        for (final entry in options.accepted!.entries)
          if (owns(entry.key)) entry.key: entry.value,
    };
    AcceptanceResult? acceptance;
    if (accepted.isNotEmpty) {
      final judged = staleJudge(
        fileOf: options.acceptedFiles ?? const <String, String>{},
        mutated: mutated,
        exists: (String file) => File(p.join(root, file)).existsSync(),
      );
      acceptance = applyAcceptance(focusedEntries, accepted, judged);
    }
    final finalEntries = acceptance?.entries ?? focusedEntries;

    final KillMatrixAnalysis? killMatrix = options.killMatrix
        ? analyzeKillMatrix(
            <MatrixRow>[
              for (final entry
                  in (inScope == null
                      ? focusedEntries
                      : focusedEntries.where(
                          (ReportEntry e) => e.focus == ReportFocus.diff,
                        )))
                MatrixRow(
                  key: entry.mutant.key,
                  status: entry.status,
                  killedBy: entry.killedBy,
                  attribution: entry.attribution,
                  coveredBy: entry.coveredBy,
                  matrix: entry.matrix,
                  reason: entry.reason,
                ),
            ],
            <String>[for (final test in finalTests) test.id],
          )
        : null;
    final critical = criticalMutants(finalEntries, root, options.critical);
    final scoreEntries = inScope == null
        ? finalEntries
        : finalEntries
              .where((ReportEntry e) => e.focus == ReportFocus.diff)
              .toList();
    final reportScore = status_policy.score(
      scoreEntries.map((ReportEntry entry) => entry.status),
    );
    final reportExtras = ReportExtras(
      timeoutRetries: executeResult.timeoutRetries.retried > 0
          ? gate.RetryCounts(
              retried: executeResult.timeoutRetries.retried,
              confirmed: executeResult.timeoutRetries.confirmed,
            )
          : null,
      runtimeErrorRetries: executeResult.runtimeErrorRetries.retried > 0
          ? gate.RetryCounts(
              retried: executeResult.runtimeErrorRetries.retried,
              confirmed: executeResult.runtimeErrorRetries.confirmed,
            )
          : null,
      uncollectedTests: uncollected.isEmpty ? null : uncollected,
      skippedTests: skippedInDiffList.isEmpty ? null : skippedInDiffList,
      acceptance: acceptance == null
          ? null
          : AcceptanceSummary(
              killed: acceptance.killed,
              stale: acceptance.stale,
              compileError: acceptance.compileError,
            ),
      selectionReasons: diffFiles == null || selectionReasons.isEmpty
          ? null
          : selectionReasons,
      regressions: review.regressions.isEmpty
          ? null
          : <RegressionInfo>[
              for (final r in review.regressions)
                RegressionInfo(
                  key: r.key,
                  status: r.status.wireName,
                  previousKillers: r.previousKillers,
                  previousFiles: r.previousFiles,
                ),
            ],
      testChanges: testChanges,
      comparison: comparisonAvailable
          ? (comparisonReplaced ? 'replaced' : 'available')
          : 'unavailable',
      estimate: jobCountBeforeCheckpoint == 0
          ? null
          : RunEstimateInfo(
              durationMs: executeResult.estimate.durationMs,
              workers: executeResult.workers,
              mutants: jobCountBeforeCheckpoint,
              historySamples: executeResult.estimate.historySamples,
            ),
    );
    return Report(
      shard: policyShard,
      entries: finalEntries,
      executed: executeResult.executed,
      dryRunFiles: dryFiles.toList()..sort(),
      score: reportScore,
      scope: inScope == null ? ReportScope.all : ReportScope.diff,
      durationMs: stopwatch.elapsedMicroseconds / 1000.0,
      notRun: NotRunCounts(
        sampled: tally.notRun.sampled,
        budget: tally.notRun.budget,
      ),
      criticalMutants: critical.isEmpty ? null : critical,
      killMatrix: killMatrix,
      extras: reportExtras,
    );
  } finally {
    if (earlyFuture != null) {
      try {
        await earlyFuture;
      } on Object {
        // The run is already unwinding; cleanup still proceeds.
      }
    }
    final state = typecheckState;
    if (state != null) {
      await state.close();
    }
    checkpoint?.close();
    for (final session in sessions) {
      await session.close();
    }
  }
}

/// Every mutant of the target files, without running tests.
Future<List<Mutant>> listMutants(RunOptions options) async {
  final log = options.log ?? (String _) {};
  final root = canonicalizeWorkspacePath(options.root);
  final setup = await _resolveSetup(root, options, log);
  if (setup.runner == RunnerKind.external) {
    final session = await _createSession(setup, root, options);
    try {
      return <Mutant>[
        for (final mutant in session.mutants())
          if (p.isAbsolute(mutant.file))
            mutant
          else
            _copyMutantFile(mutant, p.normalize(p.join(root, mutant.file))),
      ];
    } finally {
      await session.close();
    }
  }
  return _collectSources(root, setup.files, setup.instrumentOptions).mutants;
}

/// Skipped candidates (relative files, 1-based columns) from instrumentation.
Future<SkippedList> listSkipped(RunOptions options) async {
  final log = options.log ?? (String _) {};
  final root = canonicalizeWorkspacePath(options.root);
  final setup = await _resolveSetup(root, options, log);
  if (setup.runner == RunnerKind.external) {
    return SkippedList(
      skipped: const <SkippedCandidate>[],
      mutants: await listMutants(options),
    );
  }
  final collected = _collectSources(root, setup.files, setup.instrumentOptions);
  final skipped = <SkippedCandidate>[
    for (final skip in collected.skipped)
      SkippedCandidate(
        key: skip.key,
        file: relativePath(root, skip.file),
        mutator: skip.mutator,
        range: skip.range,
        location: Location(
          start: Position(
            line: skip.location.start.line,
            column: skip.location.start.column + 1,
          ),
          end: Position(
            line: skip.location.end.line,
            column: skip.location.end.column + 1,
          ),
        ),
        original: skip.original,
        replacement: skip.replacement,
        rule: skip.rule,
        category: skip.category,
        heuristic: skip.heuristic,
        by: skip.by,
      ),
  ];
  return SkippedList(skipped: skipped, mutants: collected.mutants);
}

/// Formats skipped candidates for the `mutator skipped` text output.
String formatSkipped(List<SkippedCandidate> skipped) {
  final byRule = <String, int>{};
  final lines = <String>[
    for (final skip in skipped)
      () {
        byRule[skip.rule] = (byRule[skip.rule] ?? 0) + 1;
        final kind =
            '${skip.category.wireName}${skip.heuristic ? ', heuristic' : ''}';
        final by = skip.by == null ? '' : ' by ${skip.by}';
        return '${skip.file}:${skip.location.start.line} ${skip.mutator} '
            '${oneLine(skip.original)} -> ${oneLine(skip.replacement)}  '
            '${skip.rule} ($kind)$by';
      }(),
  ];
  final counts = byRule.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) {
        return byCount;
      }
      return a.key.compareTo(b.key);
    });
  final summary = counts
      .map((entry) => '${entry.key} ${entry.value}')
      .join(', ');
  final tail =
      'skipped: ${skipped.length}${counts.isEmpty ? '' : ' ($summary)'}';
  return '${<String>[...lines, tail].join('\n')}\n';
}
