// Rank tests for a diff from the last run, or from static imports before the
// first run. Emits the selection.schema.json v1 wire report.

import 'dart:io';

import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../ast/facts.dart' show scanImports;
import '../ast/scope_tracker.dart' show extractScopes;
import '../cache/consumers.dart' show loadersOf;
import '../cache/reuse.dart'
    show
        MutationSettingsOptions,
        MutationSetup,
        environmentHash,
        mutationSettings,
        snapshotVersion;
import '../cache/snapshot_paths.dart' show snapshotFiles;
import '../cache/snapshot_store.dart' show CliSnapshot, readSnapshot;
import '../core/ci_shard.dart' show Shard, ownsMutant;
import '../core/classify.dart' show killingTests;
import '../core/paths.dart' show normalizeRelativePath, relativePath;
import '../core/runner_contract.dart' show testFileOf;
import '../core/types.dart';
import '../policy/config.dart'
    as policy
    show Shard, defaultExclude, defaultInclude;
import '../policy/kill_matrix.dart' show MatrixRow, hasFullMatrix;
import 'since.dart' show changesSince, isTestFile;

/// Thrown when a snapshot cannot be used for test selection.
class SnapshotError implements Exception {
  const SnapshotError(this.message);

  final String message;

  @override
  String toString() => 'SnapshotError: $message';
}

/// A selected test, or a whole test file when [test] is absent.
@immutable
final class Picked {
  const Picked({
    this.test,
    required this.file,
    this.kills,
    this.covers,
    required this.reason,
  });

  final String? test;
  final String file;

  /// Observed kills in changed scopes. Early exit can hide other killers.
  final int? kills;

  /// Mutants in the changed scopes this test executed.
  final int? covers;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
    if (test != null) 'test': test,
    'file': file,
    if (kills != null) 'kills': kills,
    if (covers != null) 'covers': covers,
    'reason': reason,
  };
}

/// Positive evidence for ordering files: one row per changed source scope and
/// detecting test file.
@immutable
final class TestFileDetection {
  const TestFileDetection({
    required this.source,
    required this.file,
    required this.scopeId,
    required this.kills,
    required this.fullMatrixKills,
  });

  final String source;
  final String file;
  final String scopeId;

  /// Each mutant counts once per file even if several tests in it failed.
  final int kills;

  /// Subset of kills for which the complete set of detecting tests was known.
  final int fullMatrixKills;

  Map<String, Object?> toJson() => <String, Object?>{
    'source': source,
    'scopeId': scopeId,
    'file': file,
    'kills': kills,
    'fullMatrixKills': fullMatrixKills,
  };
}

/// Ranked selection categories.
@immutable
final class Selection {
  Selection({
    required List<Picked> killers,
    required List<Picked> covering,
    required List<Picked> changedTests,
    required List<TestFileDetection> detections,
  }) : killers = List<Picked>.unmodifiable(killers),
       covering = List<Picked>.unmodifiable(covering),
       changedTests = List<Picked>.unmodifiable(changedTests),
       detections = List<TestFileDetection>.unmodifiable(detections);

  final List<Picked> killers;
  final List<Picked> covering;
  final List<Picked> changedTests;
  final List<TestFileDetection> detections;
}

/// Whether selection came from a warm snapshot or static imports.
enum SelectionBasis {
  snapshot('snapshot'),
  static('static');

  const SelectionBasis(this.wireName);

  final String wireName;
}

/// Wire format of `mutator select-tests --format json` (schema v1).
@immutable
final class SelectionReport {
  SelectionReport({
    required this.since,
    required this.basis,
    required Selection selection,
  }) : killers = basis == SelectionBasis.static
           ? const <Picked>[]
           : List<Picked>.unmodifiable(selection.killers),
       covering = List<Picked>.unmodifiable(selection.covering),
       changedTests = List<Picked>.unmodifiable(selection.changedTests),
       detections = basis == SelectionBasis.static
           ? const <TestFileDetection>[]
           : List<TestFileDetection>.unmodifiable(selection.detections);

  final String since;
  final SelectionBasis basis;
  final List<Picked> killers;
  final List<Picked> covering;
  final List<Picked> changedTests;
  final List<TestFileDetection> detections;

  /// Unique test files in rank order: killers, detections, covering, changed.
  List<String> get files => selectionFiles(
    Selection(
      killers: killers,
      covering: covering,
      changedTests: changedTests,
      detections: detections,
    ),
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'basis': basis.wireName,
    'since': since,
    'files': files,
    'killers': killers.map((Picked e) => e.toJson()).toList(),
    'covering': covering.map((Picked e) => e.toJson()).toList(),
    'changedTests': changedTests.map((Picked e) => e.toJson()).toList(),
    'detections': detections.map((TestFileDetection e) => e.toJson()).toList(),
  };
}

/// Input to [selectTests].
@immutable
final class SelectionInput {
  SelectionInput({
    required this.root,
    this.shard,
    required List<MutantResult> results,
    required List<TestInfo> tests,
    this.index,
    required Map<String, Set<String>> scopes,
    required List<String> changed,
    required Set<String> sources,
    required Map<String, String> testFiles,
    required Map<String, List<String>> deps,
    Map<String, List<String>>? sourceCoverage,
    List<String> sourceCoverageIncomplete = const <String>[],
  }) : results = List<MutantResult>.unmodifiable(results),
       tests = List<TestInfo>.unmodifiable(tests),
       scopes = Map<String, Set<String>>.unmodifiable(<String, Set<String>>{
         for (final entry in scopes.entries)
           entry.key: Set<String>.unmodifiable(entry.value),
       }),
       changed = List<String>.unmodifiable(changed),
       sources = Set<String>.unmodifiable(sources),
       testFiles = Map<String, String>.unmodifiable(testFiles),
       deps = Map<String, List<String>>.unmodifiable(<String, List<String>>{
         for (final entry in deps.entries)
           entry.key: List<String>.unmodifiable(entry.value),
       }),
       sourceCoverage = sourceCoverage == null
           ? null
           : Map<String, List<String>>.unmodifiable(<String, List<String>>{
               for (final entry in sourceCoverage.entries)
                 entry.key: List<String>.unmodifiable(entry.value),
             }),
       sourceCoverageIncomplete = List<String>.unmodifiable(
         sourceCoverageIncomplete,
       );

  final String root;

  /// Other shards supply coverage, but cannot rule out importers.
  final Shard? shard;

  /// Snapshot results with absolute files.
  final List<MutantResult> results;

  /// Tests collected by the run that wrote the snapshot.
  final List<TestInfo> tests;

  /// Test ID -> relative module path; prefer recorded paths over parsing IDs.
  final Map<String, String>? index;

  /// Changed scopes: absolute file -> scope IDs.
  final Map<String, Set<String>> scopes;

  /// Files of the diff, relative to [root].
  final List<String> changed;

  /// Sources whose impact can be narrowed to individual scopes, relative to root.
  final Set<String> sources;

  /// Snapshot test files (relative) keyed to their hashes.
  final Map<String, String> testFiles;

  /// Relative test files and the local files each imports.
  final Map<String, List<String>> deps;

  final Map<String, List<String>>? sourceCoverage;
  final List<String> sourceCoverageIncomplete;
}

final class _DetectionRow {
  _DetectionRow({
    required this.source,
    required this.scopeId,
    required this.file,
  });

  final String source;
  final String scopeId;
  final String file;
  int kills = 0;
  int fullMatrixKills = 0;

  TestFileDetection freeze() => TestFileDetection(
    source: source,
    file: file,
    scopeId: scopeId,
    kills: kills,
    fullMatrixKills: fullMatrixKills,
  );
}

String _plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

int _compareDetection(_DetectionRow a, _DetectionRow b) {
  final bySource = a.source.compareTo(b.source);
  if (bySource != 0) {
    return bySource;
  }
  final byScope = a.scopeId.compareTo(b.scopeId);
  if (byScope != 0) {
    return byScope;
  }
  return a.file.compareTo(b.file);
}

/// Ranks tests and test files for a diff from a warm snapshot.
Selection selectTests(SelectionInput input) {
  final root = input.root;
  final scopes = input.scopes;
  final present = <String>{for (final test in input.tests) test.id};
  String fileOf(String id) => input.index?[id] ?? testFileOf(id);

  final detections = <String, _DetectionRow>{};
  final kills = <String, int>{};
  final covers = <String, int>{};
  final where = <String, Set<String>>{};
  final seen = <String>{};

  void bump(Map<String, int> counts, String test, String at) {
    counts[test] = (counts[test] ?? 0) + 1;
    (where[test] ??= <String>{}).add(at);
  }

  for (final r in input.results) {
    final member = scopes[r.file];
    if (member == null || !member.contains(r.scopeId)) {
      continue;
    }
    final source = relativePath(root, r.file);
    final at = '$source#${r.scopeId}';
    final shard = input.shard;
    if (shard == null || ownsMutant(r.key, shard)) {
      seen.add('${r.file}#${r.scopeId}');
    }
    if (r.status == MutantStatus.killed) {
      final files = <String>{
        for (final file in r.attribution?.files ?? const <String>[])
          if (input.testFiles.containsKey(file)) file,
      };
      final killedBy = killingTests(r);
      for (final test in killedBy.toSet()) {
        if (present.contains(test)) {
          bump(kills, test, at);
          files.add(fileOf(test));
        } else if (r.attribution == null &&
            r.killedBy.length == 1 &&
            input.testFiles.containsKey(test)) {
          // A legacy single-path kill has no accompanying test or load error.
          files.add(test);
        }
      }
      final row = MatrixRow(
        key: r.key,
        status: r.status,
        killedBy: r.killedBy,
        attribution: r.attribution,
        coveredBy: r.coveredBy,
        matrix: r.matrix,
        reason: r.reason,
      );
      final full = hasFullMatrix(row) && r.killedBy.every(present.contains);
      for (final file in files) {
        final key = '$source\u0000${r.scopeId}\u0000$file';
        final detection = detections[key] ??= _DetectionRow(
          source: source,
          scopeId: r.scopeId,
          file: file,
        );
        detection.kills++;
        if (full) {
          detection.fullMatrixKills++;
        }
      }
    }
    for (final test in r.coveredBy.toSet()) {
      if (present.contains(test)) {
        bump(covers, test, at);
      }
    }
  }

  List<String> rank(Map<String, int> counts) {
    final keys = counts.keys.toList();
    keys.sort((String a, String b) {
      final byKills = counts[b]! - counts[a]!;
      if (byKills != 0) {
        return byKills;
      }
      final byCovers = (covers[b] ?? 0) - (covers[a] ?? 0);
      if (byCovers != 0) {
        return byCovers;
      }
      return a.compareTo(b);
    });
    return keys;
  }

  String scopesOf(String test) => (where[test]!.toList()..sort()).join(', ');

  final killers = <Picked>[
    for (final test in rank(kills))
      Picked(
        test: test,
        file: fileOf(test),
        kills: kills[test]!,
        covers: covers[test] ?? 0,
        reason:
            'killed ${_plural(kills[test]!, 'mutant')} in ${scopesOf(test)}',
      ),
  ];

  final coverCounts = <String, int>{
    for (final entry in covers.entries)
      if (!kills.containsKey(entry.key)) entry.key: entry.value,
  };
  final covering = <Picked>[
    for (final test in rank(coverCounts))
      Picked(
        test: test,
        file: fileOf(test),
        covers: covers[test]!,
        reason:
            'covers ${_plural(covers[test]!, 'mutant')} in ${scopesOf(test)}',
      ),
  ];

  // Scope coverage also sees code without mutants. Retain incomplete
  // collectors as candidates: a missing observation is not proof they cannot
  // reach it.
  for (final entry in scopes.entries) {
    final file = entry.key;
    final rel = relativePath(root, file);
    final ids = entry.value.toList()..sort();
    for (final id in ids) {
      final at = '$rel#$id';
      final observedRaw = input.sourceCoverage?[at];
      final observed = observedRaw?.where(present.contains).toList();
      for (final test in observed ?? const <String>[]) {
        if (!kills.containsKey(test) && !covers.containsKey(test)) {
          covering.add(
            Picked(test: test, file: fileOf(test), reason: 'executed $at'),
          );
        }
      }
      for (final test in input.sourceCoverageIncomplete) {
        final module = fileOf(test);
        if (present.contains(test) &&
            (input.deps[module]?.contains(rel) ?? false) &&
            !kills.containsKey(test) &&
            !covers.containsKey(test) &&
            !(observed?.contains(test) ?? false)) {
          covering.add(
            Picked(file: module, reason: 'incomplete source coverage for $at'),
          );
        }
      }
      if (seen.contains('$file#$id')) {
        continue;
      }
      if (observed != null && observed.isNotEmpty) {
        continue;
      }
      final loaders = loadersOf(rel, input.deps, input.testFiles);
      if (input.sourceCoverage != null && loaders.isEmpty) {
        final allTestFiles = input.testFiles.keys.toList()..sort();
        for (final testFile in allTestFiles) {
          covering.add(
            Picked(file: testFile, reason: 'no source coverage for $at'),
          );
        }
      } else {
        for (final loader in loaders) {
          covering.add(
            Picked(
              file: loader,
              reason: 'imports $rel (no snapshot data for $id)',
            ),
          );
        }
      }
    }
  }

  final changedTests = <Picked>[
    for (final file in input.changed)
      if (input.testFiles.containsKey(file) || isTestFile(file))
        Picked(file: file, reason: 'changed'),
  ];
  final direct = <String>{for (final row in changedTests) row.file};
  for (final file in input.changed) {
    if (input.sources.contains(file)) {
      continue;
    }
    for (final loader in loadersOf(file, input.deps, input.testFiles)) {
      if (!direct.contains(loader)) {
        changedTests.add(Picked(file: loader, reason: 'imports $file'));
      }
    }
  }

  final detectionRows = detections.values.toList()..sort(_compareDetection);
  return Selection(
    killers: killers,
    covering: covering,
    changedTests: changedTests,
    detections: <TestFileDetection>[
      for (final row in detectionRows) row.freeze(),
    ],
  );
}

/// Unique test files in rank order (killers, detections, covering, changed).
List<String> selectionFiles(Selection selection) {
  final files = <String>{};
  for (final row in selection.killers) {
    files.add(row.file);
  }
  for (final row in selection.detections) {
    files.add(row.file);
  }
  for (final row in selection.covering) {
    files.add(row.file);
  }
  for (final row in selection.changedTests) {
    files.add(row.file);
  }
  return files.toList();
}

/// Select for the diff against [since] without running tests.
///
/// A missing snapshot falls back to static import scanning. An incompatible
/// snapshot throws [SnapshotError].
Future<SelectionReport> selectTestsSince({
  required String root,
  required String since,
  String? snapshotPath,
  Shard? shard,
  bool sharedCache = false,
  List<String>? include,
  List<String>? exclude,
  MutationSettingsOptions? settingsOptions,
  MutationSetup setup = const MutationSetup(),
}) async {
  final realRoot = Directory(root).resolveSymbolicLinksSync();
  final candidates = snapshotFiles(
    realRoot,
    snapshotPath: snapshotPath,
    include: include,
    exclude: exclude,
    shard: shard == null
        ? null
        : policy.Shard(index: shard.index, total: shard.total),
    sharedCache: sharedCache,
  );

  SelectionReport staticReport() {
    final matches = _selectStatic(realRoot, since);
    return SelectionReport(
      since: since,
      basis: SelectionBasis.static,
      selection: Selection(
        killers: const <Picked>[],
        covering: <Picked>[
          for (final match in matches)
            if (match.reason != 'changed') match,
        ],
        changedTests: <Picked>[
          for (final match in matches)
            if (match.reason == 'changed') match,
        ],
        detections: const <TestFileDetection>[],
      ),
    );
  }

  if (candidates.isEmpty ||
      !candidates.any((String path) => File(path).existsSync())) {
    return staticReport();
  }

  final baseSettings =
      settingsOptions ?? MutationSettingsOptions(root: realRoot);
  final settings = _settingsForRoot(baseSettings, realRoot);
  final settingsJson = mutationSettings(settings, setup);

  String hashFor(CliSnapshot snapshot) => environmentHash(
    realRoot,
    settingsJson,
    snapshot.envFiles ?? const <String>[],
  );

  String? matching;
  for (final candidate in candidates) {
    final cached = readSnapshot(candidate, realRoot);
    if (cached != null &&
        cached.toolVersion == snapshotVersion &&
        cached.envFiles != null &&
        cached.envHash == hashFor(cached)) {
      matching = candidate;
      break;
    }
  }
  final chosen =
      matching ??
      candidates.firstWhere(
        (String path) => File(path).existsSync(),
        orElse: () => candidates.first,
      );
  final snapshot = readSnapshot(chosen, realRoot);
  final display = _displayPath(chosen);
  if (snapshot == null) {
    throw SnapshotError('no snapshot at $display: run `mutator` once first');
  }
  if (snapshot.toolVersion != snapshotVersion ||
      snapshot.envFiles == null ||
      snapshot.index == null) {
    throw SnapshotError(
      '$display was written by another mutator version: run `mutator` once first',
    );
  }
  if (snapshot.envHash != hashFor(snapshot)) {
    throw SnapshotError(
      '$display is from another environment (lockfile, tsconfig, runner '
      'config, node version or mutation options changed): run `mutator` once first',
    );
  }

  final changes = changesSince(realRoot, since);
  final lines = changes.lines;
  final changedSet = <String>{...lines.keys, ...changes.removed};
  final changed = changedSet.toList()..sort();

  final rawScopes = _mapOrNull(snapshot.extra['scopes']);
  final previousScopes = _parseScopes(rawScopes);
  final hasScopes = previousScopes != null;
  final scopedSources = _discoverSourceFiles(realRoot, include, exclude);

  final historical = <String, List<MutantResult>>{};
  for (final result in snapshot.results) {
    (historical[result.file] ??= <MutantResult>[]).add(result);
  }

  final scopes = <String, Set<String>>{};
  for (final rel in changed) {
    final absolute = p.normalize(p.join(realRoot, rel));
    var current = const <Scope>[];
    if (scopedSources.contains(rel)) {
      if (lines.containsKey(rel)) {
        final source = File(absolute).readAsStringSync();
        current = extractScopes(absolute, source);
      }
    }
    final currentIds = <String>{for (final scope in current) scope.id};
    final previous = previousScopes?[rel];
    final previousIds = hasScopes
        ? (previous?.keys.toList() ?? const <String>[])
        : <String>[
            for (final result in historical[absolute] ?? const <MutantResult>[])
              result.scopeId,
          ];
    final selected = <String>{};
    final missing = <String>[
      for (final id in previousIds)
        if (!currentIds.contains(id)) id,
    ];
    selected.addAll(missing);

    final bindings = <String>{for (final scope in current) ...?scope.declares};
    final declaredLost =
        previous != null &&
        previous.values.any(
          (_SnapshotScope scope) => (scope.declares ?? const <String>[]).any(
            (String name) => !bindings.contains(name),
          ),
        );
    // Dart top-level functions are their own scopes; losing one can remove an
    // exported or imported name without a top-level statement scope.
    final topLevelLost = previousIds.any(
      (String id) => !currentIds.contains(id) && _isTopLevelBindingId(id),
    );
    final lostBinding = declaredLost || topLevelLost;
    var dropSource = current.isEmpty || lostBinding;
    if (!hasScopes) {
      if (missing.isNotEmpty) {
        dropSource = true;
      }
    }
    if (dropSource) {
      scopedSources.remove(rel);
    }
    if (lines.containsKey(rel)) {
      final numbers = lines[rel];
      final historicalIds = <String>{
        for (final result in historical[absolute] ?? const <MutantResult>[])
          result.scopeId,
      };
      for (final scope in current) {
        if (!historicalIds.contains(scope.id) &&
            previous?[scope.id]?.hash == scope.hash) {
          continue;
        }
        if (numbers == null ||
            numbers.any(
              (int line) =>
                  scope.location.start.line <= line &&
                  line <= scope.location.end.line,
            )) {
          selected.add(scope.id);
        }
      }
    }
    if (selected.isNotEmpty) {
      scopes[absolute] = selected;
    }
  }

  final selection = selectTests(
    SelectionInput(
      root: realRoot,
      shard: shard,
      results: snapshot.results,
      tests: snapshot.tests,
      index: _parseIndex(snapshot),
      scopes: scopes,
      changed: changed,
      sources: scopedSources,
      testFiles: _parseTestFiles(snapshot),
      deps: _parseStringListMap(snapshot.extra['deps']),
      sourceCoverage: snapshot.extra.containsKey('sourceCoverage')
          ? _parseStringListMap(snapshot.extra['sourceCoverage'])
          : null,
      sourceCoverageIncomplete: _stringList(
        snapshot.extra['sourceCoverageIncomplete'],
      ),
    ),
  );

  // Test files deleted since the snapshot cannot run.
  final existing = <String>{
    for (final file in selectionFiles(selection))
      if (_isFile(realRoot, file)) file,
  };
  return SelectionReport(
    since: since,
    basis: SelectionBasis.snapshot,
    selection: Selection(
      killers: <Picked>[
        for (final row in selection.killers)
          if (existing.contains(row.file)) row,
      ],
      covering: <Picked>[
        for (final row in selection.covering)
          if (existing.contains(row.file)) row,
      ],
      changedTests: <Picked>[
        for (final row in selection.changedTests)
          if (existing.contains(row.file)) row,
      ],
      detections: <TestFileDetection>[
        for (final row in selection.detections)
          if (existing.contains(row.file)) row,
      ],
    ),
  );
}

// ---- static fallback -------------------------------------------------------

final RegExp _globalConfigPattern = RegExp(
  r'(^|/)(?:pubspec\.(?:yaml|lock)|analysis_options\.yaml|dart_test\.yaml|'
  r'build\.yaml)$',
);

final RegExp _packageScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');

bool _isFile(String root, String rel) =>
    FileSystemEntity.isFileSync(p.join(root, rel));

bool _isTopLevelBindingId(String id) =>
    !id.contains('>') && !id.contains('.') && !id.startsWith('<');

List<Picked> _selectStatic(String root, String since) {
  final changes = changesSince(root, since);
  final edits = <String, List<int>?>{};
  void addChange(String raw, List<int>? numbers) {
    final file = normalizeRelativePath(raw);
    if (numbers == null || numbers.isEmpty) {
      edits[file] = null;
      return;
    }
    if (!edits.containsKey(file)) {
      edits[file] = numbers;
      return;
    }
    final previous = edits[file];
    if (previous != null) {
      edits[file] = <int>{...previous, ...numbers}.toList()..sort();
    }
  }

  for (final entry in changes.lines.entries) {
    addChange(entry.key, entry.value);
  }
  for (final removed in changes.removed) {
    addChange(removed, null);
  }
  if (edits.isEmpty) {
    return const <Picked>[];
  }
  final changed = edits.keys.toList()..sort();
  final testFiles = <String>[
    for (final file in _listDartFiles(root))
      if (isTestFile(file) && _isFile(root, file)) file,
  ]..sort();
  if (testFiles.isEmpty) {
    return const <Picked>[];
  }

  final packageName = _packageName(root);
  final matches = <Picked>[];
  for (final test in testFiles) {
    final runtime = <String>{};
    var opaque = false;

    void visit(String rel) {
      if (!runtime.add(rel)) {
        return;
      }
      final file = File(p.join(root, rel));
      if (!file.existsSync()) {
        return;
      }
      try {
        final source = file.readAsStringSync();
        final scan = scanImports(p.join(root, rel), source);
        if (scan.opaqueLoads) {
          opaque = true;
        }
        for (final uri in scan.loads) {
          final target = _resolveDartImport(root, rel, uri, packageName);
          if (target != null) {
            visit(target);
          }
        }
      } on Object {
        opaque = true;
      }
    }

    visit(test);
    for (final file in changed) {
      final global = _globalConfigPattern.hasMatch(file);
      final deleted = !_isFile(root, file);
      String? reason;
      if (test == file) {
        reason = 'changed';
      } else if (global) {
        reason = 'project configuration changed';
      } else if (deleted) {
        reason = 'removed dependency';
      } else if (runtime.contains(file)) {
        reason = 'imports $file';
      } else if (opaque) {
        reason = 'unresolved dependency for $file';
      } else {
        reason = null;
      }
      if (reason != null) {
        matches.add(Picked(file: test, reason: reason));
      }
    }
  }
  return matches;
}

String? _resolveDartImport(
  String root,
  String from,
  String uri,
  String? packageName,
) {
  if (uri.startsWith('package:')) {
    final rest = uri.substring('package:'.length);
    if (!rest.contains('/')) {
      return null;
    }
    if (rest.startsWith('/')) {
      return null;
    }
    final parts = rest.split('/');
    if (packageName == null) {
      return null;
    }
    if (parts.first != packageName) {
      return null;
    }
    final target = p.posix.normalize(
      p.posix.join('lib', parts.skip(1).join('/')),
    );
    return target.startsWith('../') ? null : target;
  }
  if (uri.startsWith('dart:')) {
    return null;
  }
  if (_packageScheme.hasMatch(uri)) {
    return null;
  }
  final target = p.posix.normalize(p.posix.join(p.posix.dirname(from), uri));
  if (target == '..') {
    return null;
  }
  if (target.startsWith('../')) {
    return null;
  }
  return target;
}

String? _packageName(String root) {
  final manifest = File(p.join(root, 'pubspec.yaml'));
  if (!manifest.existsSync()) {
    return null;
  }
  try {
    final match = RegExp(
      r'^\s*name\s*:\s*([A-Za-z0-9_]+)',
      multiLine: true,
    ).firstMatch(manifest.readAsStringSync());
    return match?.group(1);
  } on FileSystemException {
    return null;
  }
}

List<String> _listDartFiles(String root) {
  const skipped = <String>{
    '.git',
    '.dart_tool',
    '.mutator',
    'build',
    '.tmp',
    'node_modules',
  };
  final out = <String>[];
  void walk(Directory dir) {
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final entity in entities) {
      final name = p.basename(entity.path);
      if (entity is Directory) {
        if (!skipped.contains(name)) {
          walk(entity);
        }
      } else if (entity is File) {
        if (name.endsWith('.dart')) {
          final rel = relativePath(root, entity.path);
          if (!rel.startsWith('../')) {
            out.add(rel);
          }
        }
      }
    }
  }

  walk(Directory(root));
  out.sort();
  return out;
}

Set<String> _discoverSourceFiles(
  String root,
  List<String>? include,
  List<String>? exclude,
) {
  final includes = <Glob>[
    for (final pattern in include ?? policy.defaultInclude)
      Glob(pattern, context: p.posix),
  ];
  final excludes = <Glob>[
    for (final pattern in <String>[...policy.defaultExclude, ...?exclude])
      Glob(pattern, context: p.posix),
  ];
  return <String>{
    for (final file in _listDartFiles(root))
      if (includes.any((Glob glob) => glob.matches(file)) &&
          !excludes.any((Glob glob) => glob.matches(file)))
        file,
  };
}

// ---- snapshot parsing ------------------------------------------------------

final class _SnapshotScope {
  _SnapshotScope({required this.hash, this.declares});

  final String hash;
  final List<String>? declares;
}

String _displayPath(String path) {
  final rel = p.relative(path, from: Directory.current.path);
  return rel.isEmpty ? path : rel;
}

MutationSettingsOptions _settingsForRoot(
  MutationSettingsOptions options,
  String root,
) => MutationSettingsOptions(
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

Map<String, Map<String, _SnapshotScope>>? _parseScopes(
  Map<String, Object?>? raw,
) {
  if (raw == null) {
    return null;
  }
  final out = <String, Map<String, _SnapshotScope>>{};
  for (final entry in raw.entries) {
    final scopes = _mapOrNull(entry.value);
    if (scopes == null) {
      continue;
    }
    final parsed = <String, _SnapshotScope>{};
    for (final scope in scopes.entries) {
      final map = _mapOrNull(scope.value);
      if (map == null) {
        continue;
      }
      final hash = map['hash'];
      parsed[scope.key] = _SnapshotScope(
        hash: hash is String ? hash : '',
        declares: _stringListOrNull(map['declares']),
      );
    }
    out[entry.key] = parsed;
  }
  return out;
}

Map<String, String>? _parseIndex(CliSnapshot snapshot) {
  final raw = snapshot.index;
  if (raw == null) {
    return null;
  }
  final out = <String, String>{};
  for (final entry in raw.entries) {
    final map = _mapOrNull(entry.value);
    if (map == null) {
      continue;
    }
    final module = map['module'];
    if (module is String) {
      out[entry.key] = module;
    }
  }
  return out;
}

Map<String, String> _parseTestFiles(CliSnapshot snapshot) {
  final raw = snapshot.testFiles;
  if (raw == null) {
    return const <String, String>{};
  }
  return <String, String>{
    for (final entry in raw.entries)
      entry.key: entry.value is String ? entry.value as String : '',
  };
}

Map<String, List<String>> _parseStringListMap(Object? raw) {
  final map = _mapOrNull(raw);
  if (map == null) {
    return const <String, List<String>>{};
  }
  final out = <String, List<String>>{};
  for (final entry in map.entries) {
    final list = _stringListOrNull(entry.value);
    if (list != null) {
      out[entry.key] = list;
    }
  }
  return out;
}

List<String> _stringList(Object? raw) =>
    _stringListOrNull(raw) ?? const <String>[];

List<String>? _stringListOrNull(Object? raw) {
  if (raw is! List) {
    return null;
  }
  return <String>{
    for (final item in raw)
      if (item is String) item,
  }.toList();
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
