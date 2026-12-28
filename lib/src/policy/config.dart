// mutator.yaml / mutator.json: same fields as the CLI flags, validated against
// `configSchema` (also published as schema/mutator.config.schema.json).

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Supported output reporters.
enum Reporter {
  text('text'),
  json('json'),
  html('html'),
  agent('agent'),
  simplify('simplify');

  const Reporter(this.wireName);

  final String wireName;

  static Reporter fromWireName(String value) {
    for (final reporter in values) {
      if (reporter.wireName == value) {
        return reporter;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown Reporter');
  }
}

/// Diff granularity when `--since` is active.
enum DiffScope {
  node('node'),
  scope('scope');

  const DiffScope(this.wireName);

  final String wireName;

  static DiffScope fromWireName(String value) {
    for (final scope in values) {
      if (scope.wireName == value) {
        return scope;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown DiffScope');
  }
}

/// Supported test runner identifiers.
enum RunnerKind {
  dartTest('dart-test'),
  flutterTest('flutter-test'),
  dartKernel('dart-kernel'),
  external('external'),
  vitest('vitest'),
  jest('jest'),
  bun('bun'),
  playwright('playwright'),
  auto('auto');

  const RunnerKind(this.wireName);

  final String wireName;

  static RunnerKind fromWireName(String value) {
    for (final runner in values) {
      if (runner.wireName == value) {
        return runner;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown RunnerKind');
  }
}

/// Type-checking mode for planned mutants.
enum TypecheckMode {
  enabled,
  disabled,
  auto;

  Object toJson() => switch (this) {
    TypecheckMode.enabled => true,
    TypecheckMode.disabled => false,
    TypecheckMode.auto => 'auto',
  };

  static TypecheckMode fromJson(Object value) => switch (value) {
    true => TypecheckMode.enabled,
    false => TypecheckMode.disabled,
    'auto' => TypecheckMode.auto,
    _ => throw ArgumentError.value(value, 'value', 'Unknown TypecheckMode'),
  };
}

/// Resolved score threshold bands and break gate.
@immutable
final class Thresholds {
  const Thresholds({required this.high, required this.low, this.breakAt});

  final double high;
  final double low;
  final double? breakAt;

  Thresholds copyWith({
    double? high,
    double? low,
    double? breakAt,
    bool clearBreakAt = false,
  }) => Thresholds(
    high: high ?? this.high,
    low: low ?? this.low,
    breakAt: clearBreakAt ? null : (breakAt ?? this.breakAt),
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Thresholds &&
          other.high == high &&
          other.low == low &&
          other.breakAt == breakAt;

  @override
  int get hashCode => Object.hash(high, low, breakAt);

  @override
  String toString() => 'Thresholds(high: $high, low: $low, break: $breakAt)';
}

/// Partial thresholds as specified in a config file or CLI overrides.
@immutable
final class ThresholdsPatch {
  const ThresholdsPatch({this.high, this.low, this.breakAt, this.hasBreakAt});

  factory ThresholdsPatch.fromJson(Map<String, Object?> json) =>
      ThresholdsPatch(
        high: (json['high'] as num?)?.toDouble(),
        low: (json['low'] as num?)?.toDouble(),
        breakAt: (json['break'] as num?)?.toDouble(),
        hasBreakAt: json.containsKey('break'),
      );

  final double? high;
  final double? low;
  final double? breakAt;
  final bool? hasBreakAt;

  ThresholdsPatch merge(ThresholdsPatch? other) {
    if (other == null) {
      return this;
    }
    final otherHasBreak = other.hasBreakAt ?? (other.breakAt != null);
    return ThresholdsPatch(
      high: other.high ?? high,
      low: other.low ?? low,
      breakAt: otherHasBreak ? other.breakAt : breakAt,
      hasBreakAt: otherHasBreak || (hasBreakAt ?? (breakAt != null)),
    );
  }

  Thresholds resolve([Thresholds defaults = defaultThresholds]) {
    final breakExplicit = hasBreakAt ?? (breakAt != null);
    return Thresholds(
      high: high ?? defaults.high,
      low: low ?? defaults.low,
      breakAt: breakExplicit ? breakAt : defaults.breakAt,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    if (high != null) 'high': _jsonNumber(high!),
    if (low != null) 'low': _jsonNumber(low!),
    if (hasBreakAt ?? (breakAt != null))
      'break': breakAt == null ? null : _jsonNumber(breakAt!),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ThresholdsPatch &&
          other.high == high &&
          other.low == low &&
          other.breakAt == breakAt &&
          (other.hasBreakAt ?? (other.breakAt != null)) ==
              (hasBreakAt ?? (breakAt != null));

  @override
  int get hashCode =>
      Object.hash(high, low, breakAt, hasBreakAt ?? (breakAt != null));
}

/// Default thresholds (`high: 80`, `low: 60`, `break: null`).
const Thresholds defaultThresholds = Thresholds(high: 80, low: 60);

/// Alias matching upstream `DEFAULT_THRESHOLDS` identifier.
// ignore: constant_identifier_names
const Thresholds DEFAULT_THRESHOLDS = defaultThresholds;

/// Arid suppression setting in config (`false`, `true`, or `{ callees: [...] }`).
@immutable
final class AridSetting {
  AridSetting._({required this.enabled, List<String>? callees})
    : callees = callees == null ? null : List<String>.unmodifiable(callees);

  factory AridSetting.disabled() => AridSetting._(enabled: false);

  factory AridSetting.enabled({List<String>? callees}) =>
      AridSetting._(enabled: true, callees: callees);

  factory AridSetting.fromJson(Object? json) {
    if (json is bool) {
      return json ? AridSetting.enabled() : AridSetting.disabled();
    }
    if (json is Map<String, Object?>) {
      return AridSetting.enabled(
        callees: _readNullableStringList(json['callees']),
      );
    }
    throw ArgumentError.value(json, 'json', 'Invalid arid setting');
  }

  final bool enabled;
  final List<String>? callees;

  Object toJson() {
    if (!enabled) {
      return false;
    }
    return <String, Object?>{if (callees != null) 'callees': callees};
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AridSetting &&
          other.enabled == enabled &&
          _nullableListEquals(other.callees, callees);

  @override
  int get hashCode => Object.hash(enabled, _nullableListHash(callees));
}

/// One-based partition of mutant keys, independent of coverage and timings.
@immutable
final class Shard {
  const Shard({required this.index, required this.total});

  final int index;
  final int total;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Shard && other.index == index && other.total == total;

  @override
  int get hashCode => Object.hash(index, total);

  @override
  String toString() => 'Shard(index: $index, total: $total)';
}

/// Validates [shard] invariants (`1 <= index <= total`).
Shard validateShard(Shard shard) {
  if (shard.index < 1 || shard.total < 1 || shard.index > shard.total) {
    throw RangeError(
      'shard must be INDEX/COUNT with integers 1 <= INDEX <= COUNT',
    );
  }
  return shard;
}

final RegExp _shardPattern = RegExp(r'^[1-9]\d*/[1-9]\d*$');

/// Parses a `INDEX/COUNT` shard string into a validated [Shard].
Shard parseShard(String value) {
  if (!_shardPattern.hasMatch(value)) {
    throw RangeError(
      'shard must be INDEX/COUNT with integers 1 <= INDEX <= COUNT',
    );
  }
  final parts = value.split('/');
  final index = int.tryParse(parts[0]);
  final total = int.tryParse(parts[1]);
  if (index == null || total == null) {
    throw RangeError(
      'shard must be INDEX/COUNT with integers 1 <= INDEX <= COUNT',
    );
  }
  return validateShard(Shard(index: index, total: total));
}

/// Canonical folder/cache suffix for [shard].
String shardName(Shard shard) => 'shard-${shard.index}-of-${shard.total}';

/// Default source globs mutated when `include` is not specified.
const List<String> defaultInclude = <String>['lib/**/*.dart'];

/// Alias matching upstream `DEFAULT_INCLUDE` identifier.
// ignore: constant_identifier_names
const List<String> DEFAULT_INCLUDE = defaultInclude;

/// Default excluded globs including Dart codegen outputs.
const List<String> defaultExclude = <String>[
  'test/**',
  '**/*_test.dart',
  '**/*.g.dart',
  '**/*.freezed.dart',
  '**/*.gr.dart',
  '**/*.mocks.dart',
  '**/*.pb.dart',
  '**/*.pbenum.dart',
  '**/*.pbjson.dart',
  '**/.dart_tool/**',
  '**/.mutator/**',
];

/// Alias matching upstream `DEFAULT_EXCLUDE` identifier.
// ignore: constant_identifier_names
const List<String> DEFAULT_EXCLUDE = defaultExclude;

/// Validated configuration loaded from `mutator.yaml`, `mutator.json`, or CLI.
@immutable
final class MutatorConfig {
  MutatorConfig({
    this.schema,
    List<String>? include,
    List<String>? exclude,
    this.since,
    this.includeTestChanges,
    this.sharedCache,
    this.scope,
    this.concurrency,
    this.maxWorkers,
    this.maxHeapMb,
    this.shard,
    this.runner,
    this.vitestConfig,
    this.jestConfig,
    this.bunConfig,
    this.playwrightConfig,
    this.playwrightSourceCoverage,
    this.arid,
    this.experimentalCallgraph,
    this.fullDryRun,
    List<Reporter>? reporters,
    this.reportDir,
    this.thresholds,
    this.failOnSurvived,
    this.typecheck,
    this.typecheckTsconfig,
    this.weakMutation,
    this.minimalRelational,
    this.skipHangs,
    this.skipSubsumed,
    List<String>? plugins,
    List<String>? excludedMutators,
    List<String>? enabledMutators,
    this.mutantsPerLine,
    this.timeBudget,
    List<String>? critical,
    this.killMatrix,
  }) : include = include == null ? null : List<String>.unmodifiable(include),
       exclude = exclude == null ? null : List<String>.unmodifiable(exclude),
       reporters = reporters == null
           ? null
           : List<Reporter>.unmodifiable(reporters),
       plugins = plugins == null ? null : List<String>.unmodifiable(plugins),
       excludedMutators = excludedMutators == null
           ? null
           : List<String>.unmodifiable(excludedMutators),
       enabledMutators = enabledMutators == null
           ? null
           : List<String>.unmodifiable(enabledMutators),
       critical = critical == null ? null : List<String>.unmodifiable(critical);

  factory MutatorConfig.fromJson(Map<String, Object?> json) => MutatorConfig(
    schema: json[r'$schema'] as String?,
    include: _readNullableStringList(json['include']),
    exclude: _readNullableStringList(json['exclude']),
    since: json['since'] as String?,
    includeTestChanges: json['includeTestChanges'] as bool?,
    sharedCache: json['sharedCache'] as bool?,
    scope: json['scope'] == null
        ? null
        : DiffScope.fromWireName(json['scope']! as String),
    concurrency: (json['concurrency'] as num?)?.toInt(),
    maxWorkers: (json['maxWorkers'] as num?)?.toInt(),
    maxHeapMb: (json['maxHeapMb'] as num?)?.toInt(),
    shard: json['shard'] as String?,
    runner: json['runner'] == null
        ? null
        : RunnerKind.fromWireName(json['runner']! as String),
    vitestConfig: json['vitestConfig'] as String?,
    jestConfig: json['jestConfig'] as String?,
    bunConfig: json['bunConfig'] as String?,
    playwrightConfig: json['playwrightConfig'] as String?,
    playwrightSourceCoverage: json['playwrightSourceCoverage'] as bool?,
    arid: json.containsKey('arid') ? AridSetting.fromJson(json['arid']) : null,
    experimentalCallgraph: json['experimentalCallgraph'] as bool?,
    fullDryRun: json['fullDryRun'] as bool?,
    reporters: json['reporters'] == null
        ? null
        : (json['reporters']! as List<Object?>)
              .map((Object? e) => Reporter.fromWireName(e! as String))
              .toList(),
    reportDir: json['reportDir'] as String?,
    thresholds: json['thresholds'] == null
        ? null
        : ThresholdsPatch.fromJson(json['thresholds']! as Map<String, Object?>),
    failOnSurvived: json['failOnSurvived'] as bool?,
    typecheck: json.containsKey('typecheck')
        ? TypecheckMode.fromJson(json['typecheck']!)
        : null,
    typecheckTsconfig: json['typecheckTsconfig'] as String?,
    weakMutation: json['weakMutation'] as bool?,
    minimalRelational: json['minimalRelational'] as bool?,
    skipHangs: json['skipHangs'] as bool?,
    skipSubsumed: json['skipSubsumed'] as bool?,
    plugins: _readNullableStringList(json['plugins']),
    excludedMutators: _readNullableStringList(json['excludedMutators']),
    enabledMutators: _readNullableStringList(json['enabledMutators']),
    mutantsPerLine: (json['mutantsPerLine'] as num?)?.toInt(),
    timeBudget: (json['timeBudget'] as num?)?.toDouble(),
    critical: _readNullableStringList(json['critical']),
    killMatrix: json['killMatrix'] as bool?,
  );

  final String? schema;
  final List<String>? include;
  final List<String>? exclude;
  final String? since;
  final bool? includeTestChanges;
  final bool? sharedCache;
  final DiffScope? scope;
  final int? concurrency;
  final int? maxWorkers;
  final int? maxHeapMb;
  final String? shard;
  final RunnerKind? runner;
  final String? vitestConfig;
  final String? jestConfig;
  final String? bunConfig;
  final String? playwrightConfig;
  final bool? playwrightSourceCoverage;
  final AridSetting? arid;
  final bool? experimentalCallgraph;
  final bool? fullDryRun;
  final List<Reporter>? reporters;
  final String? reportDir;
  final ThresholdsPatch? thresholds;
  final bool? failOnSurvived;
  final TypecheckMode? typecheck;
  final String? typecheckTsconfig;
  final bool? weakMutation;
  final bool? minimalRelational;
  final bool? skipHangs;
  final bool? skipSubsumed;
  final List<String>? plugins;
  final List<String>? excludedMutators;
  final List<String>? enabledMutators;
  final int? mutantsPerLine;
  final double? timeBudget;
  final List<String>? critical;
  final bool? killMatrix;

  /// Merges [other] on top of `this`, preserving per-field precedence.
  MutatorConfig merge(MutatorConfig other) => MutatorConfig(
    schema: other.schema ?? schema,
    include: other.include ?? include,
    exclude: other.exclude ?? exclude,
    since: other.since ?? since,
    includeTestChanges: other.includeTestChanges ?? includeTestChanges,
    sharedCache: other.sharedCache ?? sharedCache,
    scope: other.scope ?? scope,
    concurrency: other.concurrency ?? concurrency,
    maxWorkers: other.maxWorkers ?? maxWorkers,
    maxHeapMb: other.maxHeapMb ?? maxHeapMb,
    shard: other.shard ?? shard,
    runner: other.runner ?? runner,
    vitestConfig: other.vitestConfig ?? vitestConfig,
    jestConfig: other.jestConfig ?? jestConfig,
    bunConfig: other.bunConfig ?? bunConfig,
    playwrightConfig: other.playwrightConfig ?? playwrightConfig,
    playwrightSourceCoverage:
        other.playwrightSourceCoverage ?? playwrightSourceCoverage,
    arid: other.arid ?? arid,
    experimentalCallgraph: other.experimentalCallgraph ?? experimentalCallgraph,
    fullDryRun: other.fullDryRun ?? fullDryRun,
    reporters: other.reporters ?? reporters,
    reportDir: other.reportDir ?? reportDir,
    thresholds: thresholds?.merge(other.thresholds) ?? other.thresholds,
    failOnSurvived: other.failOnSurvived ?? failOnSurvived,
    typecheck: other.typecheck ?? typecheck,
    typecheckTsconfig: other.typecheckTsconfig ?? typecheckTsconfig,
    weakMutation: other.weakMutation ?? weakMutation,
    minimalRelational: other.minimalRelational ?? minimalRelational,
    skipHangs: other.skipHangs ?? skipHangs,
    skipSubsumed: other.skipSubsumed ?? skipSubsumed,
    plugins: other.plugins ?? plugins,
    excludedMutators: other.excludedMutators ?? excludedMutators,
    enabledMutators: other.enabledMutators ?? enabledMutators,
    mutantsPerLine: other.mutantsPerLine ?? mutantsPerLine,
    timeBudget: other.timeBudget ?? timeBudget,
    critical: other.critical ?? critical,
    killMatrix: other.killMatrix ?? killMatrix,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    if (schema != null) r'$schema': schema,
    if (include != null) 'include': include,
    if (exclude != null) 'exclude': exclude,
    if (since != null) 'since': since,
    if (includeTestChanges != null) 'includeTestChanges': includeTestChanges,
    if (sharedCache != null) 'sharedCache': sharedCache,
    if (scope != null) 'scope': scope!.wireName,
    if (concurrency != null) 'concurrency': concurrency,
    if (maxWorkers != null) 'maxWorkers': maxWorkers,
    if (maxHeapMb != null) 'maxHeapMb': maxHeapMb,
    if (shard != null) 'shard': shard,
    if (runner != null) 'runner': runner!.wireName,
    if (vitestConfig != null) 'vitestConfig': vitestConfig,
    if (jestConfig != null) 'jestConfig': jestConfig,
    if (bunConfig != null) 'bunConfig': bunConfig,
    if (playwrightConfig != null) 'playwrightConfig': playwrightConfig,
    if (playwrightSourceCoverage != null)
      'playwrightSourceCoverage': playwrightSourceCoverage,
    if (arid != null) 'arid': arid!.toJson(),
    if (experimentalCallgraph != null)
      'experimentalCallgraph': experimentalCallgraph,
    if (fullDryRun != null) 'fullDryRun': fullDryRun,
    if (reporters != null)
      'reporters': reporters!.map((Reporter r) => r.wireName).toList(),
    if (reportDir != null) 'reportDir': reportDir,
    if (thresholds != null) 'thresholds': thresholds!.toJson(),
    if (failOnSurvived != null) 'failOnSurvived': failOnSurvived,
    if (typecheck != null) 'typecheck': typecheck!.toJson(),
    if (typecheckTsconfig != null) 'typecheckTsconfig': typecheckTsconfig,
    if (weakMutation != null) 'weakMutation': weakMutation,
    if (minimalRelational != null) 'minimalRelational': minimalRelational,
    if (skipHangs != null) 'skipHangs': skipHangs,
    if (skipSubsumed != null) 'skipSubsumed': skipSubsumed,
    if (plugins != null) 'plugins': plugins,
    if (excludedMutators != null) 'excludedMutators': excludedMutators,
    if (enabledMutators != null) 'enabledMutators': enabledMutators,
    if (mutantsPerLine != null) 'mutantsPerLine': mutantsPerLine,
    if (timeBudget != null) 'timeBudget': _jsonNumber(timeBudget!),
    if (critical != null) 'critical': critical,
    if (killMatrix != null) 'killMatrix': killMatrix,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MutatorConfig &&
          other.schema == schema &&
          _nullableListEquals(other.include, include) &&
          _nullableListEquals(other.exclude, exclude) &&
          other.since == since &&
          other.includeTestChanges == includeTestChanges &&
          other.sharedCache == sharedCache &&
          other.scope == scope &&
          other.concurrency == concurrency &&
          other.maxWorkers == maxWorkers &&
          other.maxHeapMb == maxHeapMb &&
          other.shard == shard &&
          other.runner == runner &&
          other.vitestConfig == vitestConfig &&
          other.jestConfig == jestConfig &&
          other.bunConfig == bunConfig &&
          other.playwrightConfig == playwrightConfig &&
          other.playwrightSourceCoverage == playwrightSourceCoverage &&
          other.arid == arid &&
          other.experimentalCallgraph == experimentalCallgraph &&
          other.fullDryRun == fullDryRun &&
          _nullableListEquals(other.reporters, reporters) &&
          other.reportDir == reportDir &&
          other.thresholds == thresholds &&
          other.failOnSurvived == failOnSurvived &&
          other.typecheck == typecheck &&
          other.typecheckTsconfig == typecheckTsconfig &&
          other.weakMutation == weakMutation &&
          other.minimalRelational == minimalRelational &&
          other.skipHangs == skipHangs &&
          other.skipSubsumed == skipSubsumed &&
          _nullableListEquals(other.plugins, plugins) &&
          _nullableListEquals(other.excludedMutators, excludedMutators) &&
          _nullableListEquals(other.enabledMutators, enabledMutators) &&
          other.mutantsPerLine == mutantsPerLine &&
          other.timeBudget == timeBudget &&
          _nullableListEquals(other.critical, critical) &&
          other.killMatrix == killMatrix;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    schema,
    _nullableListHash(include),
    _nullableListHash(exclude),
    since,
    includeTestChanges,
    sharedCache,
    scope,
    concurrency,
    maxWorkers,
    maxHeapMb,
    shard,
    runner,
    vitestConfig,
    jestConfig,
    bunConfig,
    playwrightConfig,
    playwrightSourceCoverage,
    arid,
    experimentalCallgraph,
    fullDryRun,
    _nullableListHash(reporters),
    reportDir,
    thresholds,
    failOnSurvived,
    typecheck,
    typecheckTsconfig,
    weakMutation,
    minimalRelational,
    skipHangs,
    skipSubsumed,
    _nullableListHash(plugins),
    _nullableListHash(excludedMutators),
    _nullableListHash(enabledMutators),
    mutantsPerLine,
    timeBudget,
    _nullableListHash(critical),
    killMatrix,
  ]);
}

/// Config search filenames in precedence order (`mutator.yaml` primary).
const List<String> configFileNames = <String>[
  'mutator.yaml',
  'mutator.yml',
  'mutator.json',
  'mutator.config.json',
];

/// Thrown when configuration files or CLI flags are malformed.
class ConfigError implements Exception {
  const ConfigError(this.message);

  final String message;

  @override
  String toString() => 'ConfigError: $message';
}

/// Subset of JSON Schema Draft-07 understood by the strict config validator.
@immutable
final class SchemaNode {
  const SchemaNode({
    this.schema,
    this.title,
    this.description,
    this.types,
    this.enumValues,
    this.items,
    this.properties,
    this.additionalProperties,
    this.anyOf,
    this.minimum,
    this.maximum,
  });

  final String? schema;
  final String? title;
  final String? description;
  final List<String>? types;
  final List<Object?>? enumValues;
  final SchemaNode? items;
  final Map<String, SchemaNode>? properties;
  final bool? additionalProperties;
  final List<SchemaNode>? anyOf;
  final num? minimum;
  final num? maximum;

  Map<String, Object?> toJson() => <String, Object?>{
    if (schema != null) r'$schema': schema,
    if (title != null) 'title': title,
    if (description != null) 'description': description,
    if (types != null) 'type': types!.length == 1 ? types!.first : types,
    if (enumValues != null) 'enum': enumValues,
    if (items != null) 'items': items!.toJson(),
    if (additionalProperties != null)
      'additionalProperties': additionalProperties,
    if (anyOf != null)
      'anyOf': anyOf!.map((SchemaNode s) => s.toJson()).toList(),
    if (minimum != null) 'minimum': minimum,
    if (maximum != null) 'maximum': maximum,
    if (properties != null)
      'properties': <String, Object?>{
        for (final entry in properties!.entries)
          entry.key: entry.value.toJson(),
      },
  };
}

SchemaNode _stringArray(String description) => SchemaNode(
  description: description,
  types: const <String>['array'],
  items: const SchemaNode(types: <String>['string']),
);

SchemaNode _percent(
  String description, {
  List<String> types = const <String>['number'],
}) => SchemaNode(
  description: description,
  types: types,
  minimum: 0,
  maximum: 100,
);

final Map<String, SchemaNode> _configProperties = <String, SchemaNode>{
  r'$schema': const SchemaNode(types: <String>['string']),
  'include': _stringArray('Globs (relative to the root) of sources to mutate.'),
  'exclude': _stringArray('Globs of sources to skip.'),
  'since': const SchemaNode(
    description: r'Git ref: only run mutants inside `git diff <since>`.',
    types: <String>['string'],
  ),
  'includeTestChanges': const SchemaNode(
    description:
        'With since, also select mutants covered or imported by changed tests.',
    types: <String>['boolean'],
  ),
  'sharedCache': const SchemaNode(
    description: 'Store snapshots in the Git common directory for reuse across worktrees; separate scopes and environments.',
    types: <String>['boolean'],
  ),
  'scope': const SchemaNode(
    description:
        'Diff granularity: changed nodes, or whole enclosing functions.',
    enumValues: <Object?>['node', 'scope'],
  ),
  'concurrency': const SchemaNode(
    description: 'Parallel test-runner sessions.',
    types: <String>['integer'],
    minimum: 1,
  ),
  'maxWorkers': const SchemaNode(
    description: 'Maximum active test workers across all sessions, including the dry run.',
    types: <String>['integer'],
    minimum: 1,
    maximum: 9007199254740991,
  ),
  'maxHeapMb': const SchemaNode(
    description: 'Maximum old-gen heap size in MiB for each test worker VM (--old_gen_heap_size).',
    types: <String>['integer'],
    minimum: 1,
  ),
  'shard': const SchemaNode(
    description: 'CI partition of mutant keys as one-based INDEX/COUNT, e.g. 1/4. Separate snapshots and default report directories per shard.',
    types: <String>['string'],
  ),
  'runner': const SchemaNode(
    description: 'Test runner; auto picks Dart or Flutter test runner.',
    enumValues: <Object?>[
      'dart-test',
      'flutter-test',
      'dart-kernel',
      'external',
      'vitest',
      'jest',
      'bun',
      'playwright',
      'auto',
    ],
  ),
  'vitestConfig': const SchemaNode(
    description: 'Vitest config file, relative to the root.',
    types: <String>['string'],
  ),
  'jestConfig': const SchemaNode(
    description: 'Jest config file, relative to the root (experimental, native ESM only).',
    types: <String>['string'],
  ),
  'bunConfig': const SchemaNode(
    description: "bunfig.toml for Bun's test runner, relative to the root (experimental).",
    types: <String>['string'],
  ),
  'playwrightConfig': const SchemaNode(
    description: 'Playwright config file, relative to the root; explicitly selects the slower browser mutation runner (experimental: Vite dev server required).',
    types: <String>['string'],
  ),
  'playwrightSourceCoverage': const SchemaNode(
    description: 'Experimental Chromium-only V8 coverage in dry runs, remapped through inline source maps to original source scopes. Adds CPU and memory overhead; default false.',
    types: <String>['boolean'],
  ),
  'arid': SchemaNode(
    description: 'Arid (logging-only) code suppression: false runs those mutants too; callees replaces the logging call patterns.',
    anyOf: <SchemaNode>[
      const SchemaNode(types: <String>['boolean']),
      SchemaNode(
        types: const <String>['object'],
        additionalProperties: false,
        properties: <String, SchemaNode>{
          'callees': _stringArray('Logging call patterns, e.g. "metrics.*".'),
        },
      ),
    ],
  ),
  'experimentalCallgraph': const SchemaNode(
    description: 'Re-run only survivors connected to changed code in the static call graph.',
    types: <String>['boolean'],
  ),
  'fullDryRun': const SchemaNode(
    description: 'Collect coverage from every test file.',
    types: <String>['boolean'],
  ),
  'reporters': const SchemaNode(
    description: 'Reporters to run.',
    types: <String>['array'],
    items: SchemaNode(
      enumValues: <Object?>['text', 'json', 'html', 'agent', 'simplify'],
    ),
  ),
  'reportDir': const SchemaNode(
    description: 'Where json/html reports go, relative to the root.',
    types: <String>['string'],
  ),
  'thresholds': SchemaNode(
    description: 'Mutation score thresholds in percent.',
    types: const <String>['object'],
    additionalProperties: false,
    properties: <String, SchemaNode>{
      'high': _percent(
        'Score at or above which the result is high (default 80).',
      ),
      'low': _percent(
        'Score at or above which the result is low; below is danger (default 60).',
      ),
      'break': _percent(
        'Exit 2 when the score is below this (default null: never).',
        types: <String>['number', 'null'],
      ),
    },
  ),
  'failOnSurvived': const SchemaNode(
    description: 'Exit 2 when a mutant survives.',
    types: <String>['boolean'],
  ),
  'typecheck': const SchemaNode(
    description: 'Type-check mutants before running them.',
    enumValues: <Object?>[true, false, 'auto'],
  ),
  'typecheckTsconfig': const SchemaNode(
    description: 'The tsconfig mutants are type-checked with, relative to the root (default tsconfig.json).',
    types: <String>['string'],
  ),
  'weakMutation': const SchemaNode(
    description: 'Decide covered mutants that no test reaches with a different value as Survived without running them (default true).',
    types: <String>['boolean'],
  ),
  'minimalRelational': const SchemaNode(
    description: 'Mutate relational operators with the subsumption-minimal set (< -> <=, !=, false) and skip replacements a .length / indexOf lower bound proves equivalent (default false).',
    types: <String>['boolean'],
  ),
  'skipHangs': const SchemaNode(
    description: 'Skip mutants that reverse a for update, empty a loop body that advances the loop, or make a forward loop step nonpositive (default false).',
    types: <String>['boolean'],
  ),
  'skipSubsumed': const SchemaNode(
    description: 'Skip coarse mutants (statement, block, literal and body removals) that have a finer mutant inside them (default false).',
    types: <String>['boolean'],
  ),
  'plugins': _stringArray(
    'Plugin modules (relative paths or package names) providing custom mutators.',
  ),
  'excludedMutators': _stringArray(
    'Mutators to skip, built-in or custom, by name.',
  ),
  'enabledMutators': _stringArray(
    'Opt-in mutators to run (ArrayElement, ObjectProperty).',
  ),
  'mutantsPerLine': const SchemaNode(
    description: 'Run at most this many mutants per source line, most productive mutators first (default: unlimited).',
    types: <String>['integer'],
    minimum: 1,
  ),
  'timeBudget': const SchemaNode(
    description: 'Seconds from the start of the run (dry run included) after which no further mutant is type-checked and no new mutant run starts; the rest stay pending (default: unlimited).',
    types: <String>['number'],
    minimum: 0,
  ),
  'critical': _stringArray(
    'Globs (relative to the root) of critical sources: any undetected mutant there that is not accepted fails the run (exit 2), whatever the thresholds.',
  ),
  'killMatrix': const SchemaNode(
    description: 'Run every covering test for every mutant (no early exit) and report tests that kill nothing or whose kills another test subsumes. Slower: meant for occasional runs.',
    types: <String>['boolean'],
  ),
};

/// All valid top-level configuration keys.
final List<String> configKeys = List<String>.unmodifiable(
  _configProperties.keys,
);

/// Alias matching upstream `CONFIG_KEYS` identifier.
// ignore: non_constant_identifier_names
final List<String> CONFIG_KEYS = configKeys;

/// Draft-07 schema used to validate `mutator.yaml` and `mutator.json`.
final SchemaNode configSchema = SchemaNode(
  schema: 'http://json-schema.org/draft-07/schema#',
  title: 'mutator config',
  types: const <String>['object'],
  additionalProperties: false,
  properties: _configProperties,
);

String _typeOf(Object? value) {
  if (value == null) {
    return 'null';
  }
  if (value is List<Object?>) {
    return 'array';
  }
  if (value is Map<Object?, Object?>) {
    return 'object';
  }
  if (value is bool) {
    return 'boolean';
  }
  if (value is String) {
    return 'string';
  }
  if (value is int) {
    return 'integer';
  }
  if (value is double) {
    if (!value.isFinite) {
      return 'non-finite';
    }
    return value == value.truncateToDouble() ? 'integer' : 'number';
  }
  return value.runtimeType.toString();
}

String _describeSchema(SchemaNode schema) {
  if (schema.enumValues != null) {
    return 'one of ${schema.enumValues!.map(jsonEncode).join(', ')}';
  }
  if (schema.anyOf != null) {
    return schema.anyOf!.map(_describeSchema).join(' | ');
  }
  return (schema.types ?? const <String>['any']).join(' | ');
}

/// Validates [value] against [schema] and returns errors formatted as `<path> <message>`.
List<String> schemaErrors(Object? value, SchemaNode schema, String path) {
  final at = path.isEmpty ? 'config' : path;
  if (schema.anyOf != null) {
    final branches = schema.anyOf!
        .map((SchemaNode s) => schemaErrors(value, s, path))
        .toList();
    if (branches.any((List<String> errs) => errs.isEmpty)) {
      return const <String>[];
    }
    for (var i = 0; i < schema.anyOf!.length; i++) {
      final candidate = schema.anyOf![i];
      if (candidate.types != null &&
          schemaErrors(
            value,
            SchemaNode(types: candidate.types),
            path,
          ).isEmpty) {
        return branches[i];
      }
    }
    return <String>['$at must be ${_describeSchema(schema)}'];
  }
  if (schema.enumValues != null && !_enumContains(schema.enumValues!, value)) {
    return <String>['$at must be ${_describeSchema(schema)}'];
  }
  if (schema.types != null) {
    final actual = _typeOf(value);
    final ok = schema.types!.any(
      (String t) => t == actual || (t == 'number' && actual == 'integer'),
    );
    if (!ok) {
      return <String>['$at must be ${_describeSchema(schema)}'];
    }
  }
  if (value is num) {
    if (!value.isFinite) {
      return <String>['$at must be ${_describeSchema(schema)}'];
    }
    if (schema.minimum != null && value < schema.minimum!) {
      return <String>['$at must be >= ${schema.minimum}'];
    }
    if (schema.maximum != null && value > schema.maximum!) {
      return <String>['$at must be <= ${schema.maximum}'];
    }
  }
  if (value is List<Object?> && schema.items != null) {
    final items = schema.items!;
    final errors = <String>[];
    for (var i = 0; i < value.length; i++) {
      errors.addAll(schemaErrors(value[i], items, '$path[$i]'));
    }
    return errors;
  }
  if (value is Map<Object?, Object?> && schema.properties != null) {
    final props = schema.properties!;
    final errors = <String>[];
    for (final entry in value.entries) {
      if (entry.key is! String) {
        final keyLabel = '${entry.key}';
        final keyPath = path.isEmpty ? keyLabel : '$path.$keyLabel';
        errors.add('unknown key "$keyPath"');
        continue;
      }
      final key = entry.key! as String;
      final sub = props[key];
      final keyPath = path.isEmpty ? key : '$path.$key';
      if (sub == null) {
        if (schema.additionalProperties == false) {
          errors.add('unknown key "$keyPath"');
        }
      } else {
        errors.addAll(schemaErrors(entry.value, sub, keyPath));
      }
    }
    return errors;
  }
  return const <String>[];
}

bool _enumContains(List<Object?> allowed, Object? value) {
  for (final item in allowed) {
    if (item == value) {
      return true;
    }
  }
  return false;
}

/// Checks threshold consistency (`high >= low`), returning error messages if invalid.
List<String> thresholdErrors(ThresholdsPatch? thresholds) {
  final high = thresholds?.high ?? defaultThresholds.high;
  final low = thresholds?.low ?? defaultThresholds.low;
  if (high < low) {
    return <String>[
      'thresholds.high (${_formatNum(high)}) must be >= thresholds.low (${_formatNum(low)})',
    ];
  }
  return const <String>[];
}

/// Throws a [ConfigError] prefixed with [source] when [errors] is non-empty.
void fail(String source, List<String> errors) {
  if (errors.isNotEmpty) {
    throw ConfigError(errors.map((String e) => '$source: $e').join('\n'));
  }
}

/// Validates raw decoded config [value] and returns a typed [MutatorConfig].
MutatorConfig validateConfig(Object? value, String source) {
  final errors = schemaErrors(value, configSchema, '');
  if (errors.isNotEmpty) {
    fail(source, errors);
  }
  final map = _normalizeStringMap(value! as Map<Object?, Object?>);
  final config = MutatorConfig.fromJson(map);
  fail(source, thresholdErrors(config.thresholds));
  if (config.shard != null) {
    try {
      parseShard(config.shard!);
    } on RangeError catch (error) {
      throw ConfigError('$source: ${error.message}');
    }
  }
  return config;
}

/// Loaded config file path and validated [MutatorConfig].
@immutable
final class LoadedConfig {
  const LoadedConfig({required this.path, required this.config});

  final String path;
  final MutatorConfig config;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LoadedConfig && other.path == path && other.config == config;

  @override
  int get hashCode => Object.hash(path, config);
}

/// Loads [file] or the first present entry in [configFileNames] under [root].
Future<LoadedConfig?> loadConfig(String root, [String? file]) async =>
    loadConfigSync(root, file);

/// Synchronous loader for `mutator.yaml` / `mutator.json` under [root].
LoadedConfig? loadConfigSync(String root, [String? file]) {
  String? path = file;
  if (path == null) {
    for (final name in configFileNames) {
      final candidate = p.join(root, name);
      if (File(candidate).existsSync()) {
        path = candidate;
        break;
      }
    }
  }
  if (path == null) {
    return null;
  }
  final configFile = File(path);
  if (!configFile.existsSync()) {
    throw ConfigError('config file not found: $path');
  }
  final name = p.basename(path);
  final content = configFile.readAsStringSync();
  final Object? raw;
  if (path.endsWith('.json')) {
    try {
      raw = jsonDecode(content);
    } on FormatException catch (error) {
      throw ConfigError('$name: invalid JSON (${error.message})');
    }
  } else if (path.endsWith('.yaml') || path.endsWith('.yml')) {
    try {
      raw = _yamlToPlain(loadYaml(content, sourceUrl: configFile.uri));
    } on YamlException catch (error) {
      throw ConfigError('$name: invalid YAML (${error.message})');
    }
  } else {
    throw ConfigError('$name: unsupported config file format');
  }
  return LoadedConfig(path: path, config: validateConfig(raw, name));
}

Object? _yamlToPlain(Object? value) {
  if (value is YamlMap) {
    final out = <Object?, Object?>{};
    for (final entry in value.nodes.entries) {
      final keyNode = entry.key;
      final key = keyNode is YamlScalar ? keyNode.value : _yamlToPlain(keyNode);
      out[key] = _yamlToPlain(entry.value);
    }
    return out;
  }
  if (value is YamlList) {
    return value.nodes.map<Object?>(_yamlToPlain).toList();
  }
  if (value is YamlScalar) {
    return value.value;
  }
  return value;
}

Map<String, Object?> _normalizeStringMap(Map<Object?, Object?> map) =>
    <String, Object?>{
      for (final entry in map.entries)
        entry.key! as String: _normalizeValue(entry.value),
    };

Object? _normalizeValue(Object? value) {
  if (value is Map<Object?, Object?>) {
    return _normalizeStringMap(value);
  }
  if (value is List<Object?>) {
    return value.map<Object?>(_normalizeValue).toList();
  }
  return value;
}

num _jsonNumber(double value) =>
    value.isFinite && value == value.truncateToDouble() ? value.toInt() : value;

String _formatNum(double value) =>
    value.isFinite && value == value.truncateToDouble()
    ? value.toInt().toString()
    : value.toString();

List<String>? _readNullableStringList(Object? value) {
  if (value == null) {
    return null;
  }
  return (value as List<Object?>).map((Object? e) => e! as String).toList();
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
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

int _nullableListHash<T>(List<T>? list) =>
    list == null ? 0 : Object.hashAll(list);
