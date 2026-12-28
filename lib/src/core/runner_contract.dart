// Runner contract mirroring packages/core/src/runner.ts and RunReport from classify.ts.
// Implemented by DartTestSession, KernelIsolateSession, and ExternalAdapterSession.

import 'package:meta/meta.dart';

import 'types.dart';

/// Suffix of a runtime read path whose directory was listed recursively.
const String recursiveReadSuffix = '\u0000**';

/// Alias matching upstream `RECURSIVE_READ` identifier.
// ignore: constant_identifier_names
const String RECURSIVE_READ = recursiveReadSuffix;

/// Where a test lives; deterministic so the index can be shared across sessions.
@immutable
final class TestLocation {
  const TestLocation({
    required this.moduleId,
    required this.taskId,
    this.projectName,
  });

  factory TestLocation.fromJson(Map<String, Object?> json) => TestLocation(
    moduleId: json['moduleId']! as String,
    taskId: json['taskId']! as String,
    projectName: json['projectName'] as String?,
  );

  final String moduleId;
  final String taskId;
  final String? projectName;

  Map<String, Object?> toJson() => <String, Object?>{
    'moduleId': moduleId,
    'taskId': taskId,
    if (projectName != null) 'projectName': projectName,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TestLocation &&
          other.moduleId == moduleId &&
          other.taskId == taskId &&
          other.projectName == projectName;

  @override
  int get hashCode => Object.hash(moduleId, taskId, projectName);

  @override
  String toString() =>
      'TestLocation(moduleId: $moduleId, taskId: $taskId, projectName: $projectName)';
}

/// A subprocess spawned by a test during dry run.
@immutable
final class SpawnedCommand {
  SpawnedCommand({required List<String> argv, required this.cwd})
    : argv = List<String>.unmodifiable(argv);

  factory SpawnedCommand.fromJson(Map<String, Object?> json) => SpawnedCommand(
    argv: (json['argv']! as List<Object?>)
        .map((Object? e) => e! as String)
        .toList(),
    cwd: json['cwd']! as String,
  );

  final List<String> argv;
  final String cwd;

  Map<String, Object?> toJson() => <String, Object?>{'argv': argv, 'cwd': cwd};

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpawnedCommand &&
          _listEquals(other.argv, argv) &&
          other.cwd == cwd;

  @override
  int get hashCode => Object.hash(Object.hashAll(argv), cwd);

  @override
  String toString() => 'SpawnedCommand(argv: $argv, cwd: $cwd)';
}

/// Output of a baseline dry run without any active mutant.
@immutable
final class DryRunResult {
  DryRunResult({
    required List<TestInfo> tests,
    required Map<String, List<String>> coverage,
    required Set<String> staticKeys,
    required List<String> failed,
    Map<String, String>? failures,
    required Map<String, int> hits,
    required Map<String, TestLocation> index,
    required Map<String, Set<String>> staticByFile,
    required Map<String, List<String>> deps,
    Map<String, List<String>>? infected,
    Map<String, List<SpawnedCommand>>? spawns,
    Map<String, List<String>>? reads,
    Map<String, List<String>>? env,
    Map<String, List<String>>? sourceCoverage,
    Set<String>? sourceCoverageIncomplete,
  }) : tests = List<TestInfo>.unmodifiable(tests),
       coverage = _unmodifiableListMap(coverage),
       staticKeys = Set<String>.unmodifiable(staticKeys),
       failed = List<String>.unmodifiable(failed),
       failures = failures == null
           ? null
           : Map<String, String>.unmodifiable(failures),
       hits = Map<String, int>.unmodifiable(hits),
       index = Map<String, TestLocation>.unmodifiable(index),
       staticByFile = _unmodifiableSetMap(staticByFile),
       deps = _unmodifiableListMap(deps),
       infected = infected == null ? null : _unmodifiableListMap(infected),
       spawns = spawns == null ? null : _unmodifiableListMap(spawns),
       reads = reads == null ? null : _unmodifiableListMap(reads),
       env = env == null ? null : _unmodifiableListMap(env),
       sourceCoverage = sourceCoverage == null
           ? null
           : _unmodifiableListMap(sourceCoverage),
       sourceCoverageIncomplete = sourceCoverageIncomplete == null
           ? null
           : Set<String>.unmodifiable(sourceCoverageIncomplete);

  /// Empty baseline dry-run result (mirrors upstream `emptyDryRun()`).
  factory DryRunResult.empty() => DryRunResult(
    tests: const <TestInfo>[],
    coverage: const <String, List<String>>{},
    staticKeys: const <String>{},
    failed: const <String>[],
    hits: const <String, int>{},
    index: const <String, TestLocation>{},
    staticByFile: const <String, Set<String>>{},
    deps: const <String, List<String>>{},
  );

  final List<TestInfo> tests;
  final Map<String, List<String>> coverage;
  final Set<String> staticKeys;
  final List<String> failed;
  final Map<String, String>? failures;
  final Map<String, int> hits;
  final Map<String, TestLocation> index;
  final Map<String, Set<String>> staticByFile;
  final Map<String, List<String>> deps;
  final Map<String, List<String>>? infected;
  final Map<String, List<SpawnedCommand>>? spawns;
  final Map<String, List<String>>? reads;
  final Map<String, List<String>>? env;
  final Map<String, List<String>>? sourceCoverage;
  final Set<String>? sourceCoverageIncomplete;

  @override
  String toString() =>
      'DryRunResult(tests: ${tests.length}, failed: ${failed.length})';
}

/// Options controlling execution of a single mutant run.
@immutable
final class RunMutantOptions {
  const RunMutantOptions({
    required this.timeoutMs,
    this.stallMs,
    this.isStatic = false,
    this.hitLimit,
    this.earlyExit,
  });

  final double timeoutMs;
  final double? stallMs;
  final bool isStatic;
  final int? hitLimit;
  final bool? earlyExit;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunMutantOptions &&
          other.timeoutMs == timeoutMs &&
          other.stallMs == stallMs &&
          other.isStatic == isStatic &&
          other.hitLimit == hitLimit &&
          other.earlyExit == earlyExit;

  @override
  int get hashCode =>
      Object.hash(timeoutMs, stallMs, isStatic, hitLimit, earlyExit);

  @override
  String toString() =>
      'RunMutantOptions(timeoutMs: $timeoutMs, stallMs: $stallMs, isStatic: $isStatic)';
}

/// Why a mutant execution timed out.
enum TimeoutCause {
  hitLimit('hitLimit'),
  time('time');

  const TimeoutCause(this.wireName);

  final String wireName;

  static TimeoutCause fromJson(String value) {
    for (final cause in values) {
      if (cause.wireName == value) {
        return cause;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown TimeoutCause');
  }

  String toJson() => wireName;
}

/// Outcome returned by [Session.runMutant].
@immutable
final class MutantRunResult {
  MutantRunResult({
    required this.status,
    required List<String> killedBy,
    this.attribution,
    required this.durationMs,
    this.timeoutCause,
    this.reason,
  }) : killedBy = List<String>.unmodifiable(killedBy) {
    if (status != MutantStatus.killed &&
        status != MutantStatus.survived &&
        status != MutantStatus.timeout &&
        status != MutantStatus.runtimeError) {
      throw ArgumentError.value(
        status,
        'status',
        'MutantRunResult status must be Killed, Survived, Timeout, or RuntimeError',
      );
    }
  }

  factory MutantRunResult.fromJson(Map<String, Object?> json) =>
      MutantRunResult(
        status: MutantStatus.fromJson(json['status']! as String),
        killedBy: (json['killedBy']! as List<Object?>)
            .map((Object? e) => e! as String)
            .toList(),
        attribution: json['attribution'] == null
            ? null
            : KillAttribution.fromJson(
                json['attribution']! as Map<String, Object?>,
              ),
        durationMs: (json['durationMs']! as num).toDouble(),
        timeoutCause: json['timeoutCause'] == null
            ? null
            : TimeoutCause.fromJson(json['timeoutCause']! as String),
        reason: json['reason'] as String?,
      );

  final MutantStatus status;
  final List<String> killedBy;
  final KillAttribution? attribution;
  final double durationMs;
  final TimeoutCause? timeoutCause;
  final String? reason;

  Map<String, Object?> toJson() => <String, Object?>{
    'status': status.toJson(),
    'killedBy': killedBy,
    if (attribution != null) 'attribution': attribution!.toJson(),
    'durationMs': durationMs,
    if (timeoutCause != null) 'timeoutCause': timeoutCause!.toJson(),
    if (reason != null) 'reason': reason,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MutantRunResult &&
          other.status == status &&
          _listEquals(other.killedBy, killedBy) &&
          other.attribution == attribution &&
          other.durationMs == durationMs &&
          other.timeoutCause == timeoutCause &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(
    status,
    Object.hashAll(killedBy),
    attribution,
    durationMs,
    timeoutCause,
    reason,
  );

  @override
  String toString() =>
      'MutantRunResult(status: ${status.wireName}, durationMs: $durationMs)';
}

/// Single test observation within a normalized [RunReport].
@immutable
final class RunTestReport {
  RunTestReport({
    required this.id,
    this.fileOnly,
    required this.failed,
    required List<String> messages,
  }) : messages = List<String>.unmodifiable(messages);

  final String id;
  final String? fileOnly;
  final bool failed;
  final List<String> messages;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunTestReport &&
          other.id == id &&
          other.fileOnly == fileOnly &&
          other.failed == failed &&
          _listEquals(other.messages, messages);

  @override
  int get hashCode =>
      Object.hash(id, fileOnly, failed, Object.hashAll(messages));

  @override
  String toString() => 'RunTestReport(id: $id, failed: $failed)';
}

/// Error raised by a test file outside individual tests (e.g. module load failure).
@immutable
final class FileErrorReport {
  const FileErrorReport({required this.file, required this.message});

  final String file;
  final String message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FileErrorReport &&
          other.file == file &&
          other.message == message;

  @override
  int get hashCode => Object.hash(file, message);

  @override
  String toString() => 'FileErrorReport(file: $file, message: $message)';
}

/// Normalized mutant run output fed into `classifyRun`.
@immutable
final class RunReport {
  RunReport({
    required List<RunTestReport> tests,
    required List<FileErrorReport> fileErrors,
    required List<String> runErrors,
    required Set<String> selected,
  }) : tests = List<RunTestReport>.unmodifiable(tests),
       fileErrors = List<FileErrorReport>.unmodifiable(fileErrors),
       runErrors = List<String>.unmodifiable(runErrors),
       selected = Set<String>.unmodifiable(selected);

  final List<RunTestReport> tests;
  final List<FileErrorReport> fileErrors;
  final List<String> runErrors;
  final Set<String> selected;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunReport &&
          _listEquals(other.tests, tests) &&
          _listEquals(other.fileErrors, fileErrors) &&
          _listEquals(other.runErrors, runErrors) &&
          _setEquals(other.selected, selected);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(tests),
    Object.hashAll(fileErrors),
    Object.hashAll(runErrors),
    Object.hashAllUnordered(selected),
  );

  @override
  String toString() =>
      'RunReport(tests: ${tests.length}, fileErrors: ${fileErrors.length}, runErrors: ${runErrors.length})';
}

/// Portable subset of [InstrumentOptions] that survives JSON serialization.
@immutable
final class PortableFlags {
  PortableFlags({
    this.arid,
    List<MutatorName>? excludedMutators,
    this.weak,
    this.subsumeCoarse,
    this.minimalRelational,
    this.skipHangs,
    List<String>? enabledMutators,
  }) : excludedMutators = excludedMutators == null
           ? null
           : List<MutatorName>.unmodifiable(excludedMutators),
       enabledMutators = enabledMutators == null
           ? null
           : List<String>.unmodifiable(enabledMutators);

  factory PortableFlags.fromInstrumentOptions(InstrumentOptions options) =>
      PortableFlags(
        arid: options.arid,
        excludedMutators: options.excludedMutators,
        weak: options.weak,
        subsumeCoarse: options.subsumeCoarse,
        minimalRelational: options.minimalRelational,
        skipHangs: options.skipHangs,
        enabledMutators: options.enabledMutators,
      );

  factory PortableFlags.fromJson(Map<String, Object?> json) => PortableFlags(
    arid: json.containsKey('arid') ? AridOptions.fromJson(json['arid']) : null,
    excludedMutators: json['excludedMutators'] == null
        ? null
        : (json['excludedMutators']! as List<Object?>)
              .map((Object? e) => e! as String)
              .toList(),
    weak: json['weak'] as bool?,
    subsumeCoarse: json['subsumeCoarse'] as bool?,
    minimalRelational: json['minimalRelational'] as bool?,
    skipHangs: json['skipHangs'] as bool?,
    enabledMutators: json['enabledMutators'] == null
        ? null
        : (json['enabledMutators']! as List<Object?>)
              .map((Object? e) => e! as String)
              .toList(),
  );

  final AridOptions? arid;
  final List<MutatorName>? excludedMutators;
  final bool? weak;
  final bool? subsumeCoarse;
  final bool? minimalRelational;
  final bool? skipHangs;
  final List<String>? enabledMutators;

  Map<String, Object?> toJson() => <String, Object?>{
    if (arid != null) 'arid': arid!.toJson(),
    if (excludedMutators != null) 'excludedMutators': excludedMutators,
    if (weak != null) 'weak': weak,
    if (subsumeCoarse != null) 'subsumeCoarse': subsumeCoarse,
    if (minimalRelational != null) 'minimalRelational': minimalRelational,
    if (skipHangs != null) 'skipHangs': skipHangs,
    if (enabledMutators != null) 'enabledMutators': enabledMutators,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PortableFlags &&
          other.arid == arid &&
          _nullableListEquals(other.excludedMutators, excludedMutators) &&
          other.weak == weak &&
          other.subsumeCoarse == subsumeCoarse &&
          other.minimalRelational == minimalRelational &&
          other.skipHangs == skipHangs &&
          _nullableListEquals(other.enabledMutators, enabledMutators);

  @override
  int get hashCode => Object.hash(
    arid,
    excludedMutators == null ? 0 : Object.hashAll(excludedMutators!),
    weak,
    subsumeCoarse,
    minimalRelational,
    skipHangs,
    enabledMutators == null ? 0 : Object.hashAll(enabledMutators!),
  );
}

/// Test-runner session contract driven by the CLI orchestration engine.
abstract class Session {
  List<Mutant> mutants();

  /// Absolute paths of the project's test files.
  Future<List<String>> testFiles();

  /// Tests importing [sources] for cold runs with explicit includes, or `null` if unsupported.
  Future<List<String>?> relatedTestFiles(List<String> sources) async => null;

  /// Whether the runner config purposefully excludes absolute [file].
  bool excludesTestFile(String file) => false;

  /// Absolute paths of runner config and setup files every test depends on.
  List<String> configFiles();

  /// Runs tests without mutants (optionally limited to [files]) and collects coverage.
  Future<DryRunResult> dryRun([List<String>? files]);

  /// Executes [testIds] with mutant [key] active.
  Future<MutantRunResult> runMutant(
    String key,
    List<String> testIds,
    RunMutantOptions options,
  );

  /// Reuses another session's dry-run test index.
  void useTestIndex(Map<String, TestLocation> index);

  Future<void> close();
}

/// Thrown when a runner session cannot start due to user project setup issues.
class RunnerSetupError implements Exception {
  const RunnerSetupError(this.message);

  final String message;

  @override
  String toString() => 'RunnerSetupError: $message';
}

/// Extracts `<test file>` from a test ID formatted as `<test file>#<full name>`.
String testFileOf(String testId) {
  final idx = testId.indexOf('#');
  return idx < 0 ? '' : testId.substring(0, idx);
}

/// Numbers repeated IDs `#2`, `#3`, ... in encounter order.
String Function(String id) numberDuplicates() {
  final seen = <String, int>{};
  return (String id) {
    final n = (seen[id] ?? 0) + 1;
    seen[id] = n;
    return n > 1 ? '$id#$n' : id;
  };
}

/// Formats an error and optional stack trace into a concise baseline excerpt.
String describeError(Object error, [StackTrace? stackTrace]) {
  final text = error.toString();
  if (stackTrace == null) {
    return text;
  }
  final lines = stackTrace.toString().split('\n');
  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) {
      return '$text\n$trimmed';
    }
  }
  return text;
}

// ---- internal helpers -------------------------------------------------------

Map<String, List<T>> _unmodifiableListMap<T>(Map<String, List<T>> map) =>
    Map<String, List<T>>.unmodifiable(<String, List<T>>{
      for (final entry in map.entries)
        entry.key: List<T>.unmodifiable(entry.value),
    });

Map<String, Set<T>> _unmodifiableSetMap<T>(Map<String, Set<T>> map) =>
    Map<String, Set<T>>.unmodifiable(<String, Set<T>>{
      for (final entry in map.entries)
        entry.key: Set<T>.unmodifiable(entry.value),
    });

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
  return _listEquals(a, b);
}

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (a.length != b.length) {
    return false;
  }
  return a.containsAll(b);
}
