// Command line + config file -> options. Precedence: CLI flags > config file > defaults.

import 'dart:io';

import 'package:args/args.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'config.dart';

/// Parsed raw command-line flag values.
@immutable
final class CliValues {
  CliValues({
    this.since,
    this.includeTestChanges,
    this.sharedCache,
    this.scope,
    List<String>? include,
    List<String>? exclude,
    this.config,
    this.jestConfig,
    this.bunConfig,
    this.playwrightConfig,
    this.runner,
    this.configFile,
    this.root,
    this.concurrency,
    this.maxWorkers,
    this.maxHeapMb,
    this.shard,
    List<String>? reporter,
    List<String>? only,
    this.reportDir,
    this.failOnSurvived,
    this.fullDryRun,
    this.arid,
    this.experimentalCallgraph,
    this.typecheck,
    this.typecheckTsconfig,
    this.weakMutation,
    this.skipSubsumed,
    this.skipHangs,
    this.minimalRelational,
    List<String>? plugin,
    List<String>? excludeMutator,
    List<String>? enableMutator,
    List<String>? aridCallee,
    this.thresholdBreak,
    this.mutantsPerLine,
    this.timeBudget,
    List<String>? critical,
    this.killMatrix,
    this.watch,
    this.watchThrottleMs = 1000,
    this.help = false,
    this.version = false,
  }) : include = include == null ? null : List<String>.unmodifiable(include),
       exclude = exclude == null ? null : List<String>.unmodifiable(exclude),
       reporter = reporter == null ? null : List<String>.unmodifiable(reporter),
       only = only == null ? null : List<String>.unmodifiable(only),
       plugin = plugin == null ? null : List<String>.unmodifiable(plugin),
       excludeMutator = excludeMutator == null
           ? null
           : List<String>.unmodifiable(excludeMutator),
       enableMutator = enableMutator == null
           ? null
           : List<String>.unmodifiable(enableMutator),
       aridCallee = aridCallee == null
           ? null
           : List<String>.unmodifiable(aridCallee),
       critical = critical == null ? null : List<String>.unmodifiable(critical);

  final String? since;
  final bool? includeTestChanges;
  final bool? sharedCache;
  final String? scope;
  final List<String>? include;
  final List<String>? exclude;
  final String? config;
  final String? jestConfig;
  final String? bunConfig;
  final String? playwrightConfig;
  final String? runner;
  final String? configFile;
  final String? root;
  final String? concurrency;
  final String? maxWorkers;
  final String? maxHeapMb;
  final String? shard;
  final List<String>? reporter;
  final List<String>? only;
  final String? reportDir;
  final bool? failOnSurvived;
  final bool? fullDryRun;
  final bool? arid;
  final bool? experimentalCallgraph;
  final bool? typecheck;
  final String? typecheckTsconfig;
  final bool? weakMutation;
  final bool? skipSubsumed;
  final bool? skipHangs;
  final bool? minimalRelational;
  final List<String>? plugin;
  final List<String>? excludeMutator;
  final List<String>? enableMutator;
  final List<String>? aridCallee;
  final String? thresholdBreak;
  final String? mutantsPerLine;
  final String? timeBudget;
  final List<String>? critical;
  final bool? killMatrix;
  final bool? watch;
  final int watchThrottleMs;
  final bool help;
  final bool version;
}

/// Parsed arguments for `mutator accept <key>... --reason <text> [options]`.
@immutable
final class AcceptCliValues {
  AcceptCliValues({
    required List<String> keys,
    this.reason,
    required this.values,
  }) : keys = List<String>.unmodifiable(keys);

  final List<String> keys;
  final String? reason;
  final CliValues values;
}

/// Output format for `mutator skipped`.
enum SkippedFormat {
  text('text'),
  json('json');

  const SkippedFormat(this.wireName);

  final String wireName;

  static SkippedFormat fromWireName(String value) {
    for (final format in values) {
      if (format.wireName == value) {
        return format;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown SkippedFormat');
  }
}

/// Parsed arguments for `mutator skipped`.
@immutable
final class SkippedCliValues {
  const SkippedCliValues({required this.format, required this.values});

  final SkippedFormat format;
  final CliValues values;
}

/// Output format for `mutator select-tests`.
enum SelectFormat {
  files('files'),
  json('json');

  const SelectFormat(this.wireName);

  final String wireName;

  static SelectFormat fromWireName(String value) {
    for (final format in values) {
      if (format.wireName == value) {
        return format;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown SelectFormat');
  }
}

/// Parsed arguments for `mutator select-tests`.
@immutable
final class SelectCliValues {
  const SelectCliValues({required this.format, required this.values});

  final SelectFormat format;
  final CliValues values;
}

/// Parsed arguments for `mutator init-skill`.
@immutable
final class InitSkillCliValues {
  const InitSkillCliValues({this.dir, required this.force, required this.help});

  final String? dir;
  final bool force;
  final bool help;
}

/// Resolved execution options derived from CLI flags, config file, and defaults.
@immutable
final class RunOptionsConfig {
  RunOptionsConfig({
    this.scope = DiffScope.node,
    this.since,
    this.includeTestChanges = false,
    this.sharedCache = false,
    List<String>? include,
    List<String>? exclude,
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
    List<String>? plugins,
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
    Set<String>? only,
  }) : include = include == null ? null : List<String>.unmodifiable(include),
       exclude = exclude == null ? null : List<String>.unmodifiable(exclude),
       plugins = plugins == null ? null : List<String>.unmodifiable(plugins),
       excludedMutators = excludedMutators == null
           ? null
           : List<String>.unmodifiable(excludedMutators),
       enabledMutators = enabledMutators == null
           ? null
           : List<String>.unmodifiable(enabledMutators),
       only = only == null ? null : Set<String>.unmodifiable(only);

  final DiffScope scope;
  final String? since;
  final bool includeTestChanges;
  final bool sharedCache;
  final List<String>? include;
  final List<String>? exclude;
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
  final AridSetting? arid;
  final List<String>? plugins;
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
  final Set<String>? only;
}

/// Complete resolved options for a CLI invocation.
@immutable
final class ResolvedOptions {
  ResolvedOptions({
    required this.root,
    this.configPath,
    required this.run,
    required Set<Reporter> reporters,
    required this.reportDir,
    required this.thresholds,
    required this.failOnSurvived,
    required List<String> critical,
    this.watch = false,
    this.watchThrottleMs = 1000,
    this.help = false,
    this.version = false,
  }) : reporters = Set<Reporter>.unmodifiable(reporters),
       critical = List<String>.unmodifiable(critical);

  final String root;
  final String? configPath;
  final RunOptionsConfig run;
  final Set<Reporter> reporters;
  final String reportDir;
  final Thresholds thresholds;
  final bool failOnSurvived;
  final List<String> critical;
  final bool watch;
  final int watchThrottleMs;
  final bool help;
  final bool version;
}

const Map<String, String> _flagNames = <String, String>{
  'since': '--since',
  'scope': '--scope',
  'include': '--include',
  'exclude': '--exclude',
  'concurrency': '--concurrency',
  'maxWorkers': '--max-workers',
  'maxHeapMb': '--max-heap-mb',
  'shard': '--shard',
  'vitestConfig': '--config',
  'jestConfig': '--jest-config',
  'bunConfig': '--bun-config',
  'playwrightConfig': '--playwright-config',
  'typecheckTsconfig': '--typecheck-tsconfig',
  'runner': '--runner',
  'reporters': '--reporter',
  'reportDir': '--report-dir',
  'thresholds.break': '--threshold-break',
  'plugins': '--plugin',
  'excludedMutators': '--exclude-mutator',
  'enabledMutators': '--enable-mutator',
  'mutantsPerLine': '--mutants-per-line',
  'timeBudget': '--time-budget',
  'critical': '--critical',
};

final RegExp _leadingPathPattern = RegExp(r'^[\w.]+');

ArgParser _buildBaseParser() {
  return ArgParser()
    ..addOption('since', help: 'Git ref: only run mutants inside git diff.')
    ..addFlag(
      'include-test-changes',
      defaultsTo: null,
      help: 'With --since, also select mutants covered by changed tests.',
    )
    ..addFlag(
      'shared-cache',
      defaultsTo: null,
      help: 'Share snapshots in Git common dir across worktrees.',
    )
    ..addOption('scope', help: 'Diff granularity: node or scope.')
    ..addMultiOption(
      'include',
      splitCommas: false,
      help: 'Globs of sources to mutate.',
    )
    ..addMultiOption(
      'exclude',
      splitCommas: false,
      help: 'Globs of sources to skip.',
    )
    ..addOption('config', help: 'Vitest config file.')
    ..addOption('jest-config', help: 'Jest config file.')
    ..addOption('bun-config', help: 'bunfig.toml file.')
    ..addOption('playwright-config', help: 'Playwright config file.')
    ..addOption('runner', help: 'Test runner to use.')
    ..addOption('config-file', help: 'Path to mutator.yaml / mutator.json.')
    ..addOption('root', help: 'Project root directory.')
    ..addOption(
      'concurrency',
      abbr: 'j',
      help: 'Parallel test-runner sessions.',
    )
    ..addOption('max-workers', help: 'Maximum active test workers.')
    ..addOption('max-heap-mb', help: 'Max worker VM old-gen heap in MiB.')
    ..addOption('shard', help: 'CI shard partition INDEX/COUNT.')
    ..addMultiOption(
      'reporter',
      splitCommas: false,
      help: 'Reporters to run (text, json, html, agent, simplify).',
    )
    ..addMultiOption(
      'only',
      splitCommas: false,
      help: 'Run and report only these mutant keys.',
    )
    ..addOption('report-dir', help: 'Output directory for json/html reports.')
    ..addFlag(
      'fail-on-survived',
      defaultsTo: null,
      help: 'Exit 2 when a mutant survives.',
    )
    ..addFlag(
      'full-dry-run',
      defaultsTo: null,
      help: 'Collect coverage from every test file.',
    )
    ..addFlag(
      'arid',
      defaultsTo: null,
      help: 'Suppress mutants in logging-only arid code.',
    )
    ..addFlag(
      'experimental-callgraph',
      defaultsTo: null,
      help: 'Use static call graph for survivor invalidation.',
    )
    ..addFlag(
      'typecheck',
      defaultsTo: null,
      help: 'Type-check mutants before running them.',
    )
    ..addOption(
      'typecheck-tsconfig',
      help: 'Tsconfig file for mutant type checking.',
    )
    ..addFlag(
      'weak-mutation',
      defaultsTo: null,
      help: 'Skip covered mutants that no test infects.',
    )
    ..addFlag(
      'skip-subsumed',
      defaultsTo: null,
      help: 'Skip coarse mutants that contain a finer mutant.',
    )
    ..addFlag(
      'skip-hangs',
      defaultsTo: null,
      help: 'Skip mutants likely to hang loops.',
    )
    ..addFlag(
      'minimal-relational',
      defaultsTo: null,
      help: 'Use subsumption-minimal relational operators.',
    )
    ..addMultiOption(
      'plugin',
      splitCommas: false,
      help: 'Plugin modules providing custom mutators.',
    )
    ..addMultiOption(
      'exclude-mutator',
      splitCommas: false,
      help: 'Mutator names to skip.',
    )
    ..addMultiOption(
      'enable-mutator',
      splitCommas: false,
      help: 'Opt-in mutator names to enable.',
    )
    ..addMultiOption(
      'arid-callee',
      splitCommas: false,
      help: 'Logging call patterns for arid suppression.',
    )
    ..addOption('threshold-break', help: 'Exit 2 when score (%) is below N.')
    ..addOption('mutants-per-line', help: 'Max mutants per source line.')
    ..addOption('time-budget', help: 'Seconds before stopping new mutant runs.')
    ..addMultiOption(
      'critical',
      splitCommas: false,
      help: 'Globs of critical sources.',
    )
    ..addFlag(
      'kill-matrix',
      defaultsTo: null,
      help: 'Run all covering tests without early exit.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show help.')
    ..addFlag('version', abbr: 'v', negatable: false, help: 'Show version.');
}

/// Exposes the shared CLI option parser for usage text generation.
ArgParser buildCliArgParser() => _buildBaseParser()
  ..addFlag('watch', defaultsTo: null, help: 'Watch for file changes.')
  ..addOption(
    'watch-throttle',
    help: 'Watch debounce interval in milliseconds (default 1000).',
  );

CliValues _extractCliValues(
  ArgResults results, {
  int watchThrottleMs = 1000,
  bool includeWatch = false,
}) {
  List<String>? multi(String name) =>
      results.wasParsed(name) ? results.multiOption(name) : null;

  String? opt(String name) =>
      results.wasParsed(name) ? results.option(name) : null;

  bool? flag(String name) =>
      results.wasParsed(name) ? (results[name] as bool?) : null;

  return CliValues(
    since: opt('since'),
    includeTestChanges: flag('include-test-changes'),
    sharedCache: flag('shared-cache'),
    scope: opt('scope'),
    include: multi('include'),
    exclude: multi('exclude'),
    config: opt('config'),
    jestConfig: opt('jest-config'),
    bunConfig: opt('bun-config'),
    playwrightConfig: opt('playwright-config'),
    runner: opt('runner'),
    configFile: opt('config-file'),
    root: opt('root'),
    concurrency: opt('concurrency'),
    maxWorkers: opt('max-workers'),
    maxHeapMb: opt('max-heap-mb'),
    shard: opt('shard'),
    reporter: multi('reporter'),
    only: multi('only'),
    reportDir: opt('report-dir'),
    failOnSurvived: flag('fail-on-survived'),
    fullDryRun: flag('full-dry-run'),
    arid: flag('arid'),
    experimentalCallgraph: flag('experimental-callgraph'),
    typecheck: flag('typecheck'),
    typecheckTsconfig: opt('typecheck-tsconfig'),
    weakMutation: flag('weak-mutation'),
    skipSubsumed: flag('skip-subsumed'),
    skipHangs: flag('skip-hangs'),
    minimalRelational: flag('minimal-relational'),
    plugin: multi('plugin'),
    excludeMutator: multi('exclude-mutator'),
    enableMutator: multi('enable-mutator'),
    aridCallee: multi('arid-callee'),
    thresholdBreak: opt('threshold-break'),
    mutantsPerLine: opt('mutants-per-line'),
    timeBudget: opt('time-budget'),
    critical: multi('critical'),
    killMatrix: flag('kill-matrix'),
    watch: includeWatch ? flag('watch') : null,
    watchThrottleMs: watchThrottleMs,
    help: results.flag('help'),
    version: results.flag('version'),
  );
}

/// Parses default `mutator` CLI arguments.
CliValues parseCli(List<String> argv) {
  final parser = buildCliArgParser();
  final ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (error) {
    throw ConfigError('command line: ${error.message}');
  }
  if (results.rest.isNotEmpty) {
    throw ConfigError(
      'command line: unexpected argument "${results.rest.first}"',
    );
  }
  final rawThrottle = results.wasParsed('watch-throttle')
      ? results.option('watch-throttle')
      : null;
  final int watchThrottleMs;
  if (rawThrottle == null) {
    watchThrottleMs = 1000;
  } else {
    final trimmed = rawThrottle.trim();
    final parsed = int.tryParse(trimmed);
    if (trimmed.isEmpty ||
        parsed == null ||
        parsed < 0 ||
        parsed > 2147483647) {
      throw const ConfigError(
        'command line: --watch-throttle must be an integer between 0 and 2147483647 milliseconds',
      );
    }
    watchThrottleMs = parsed;
  }
  return _extractCliValues(
    results,
    watchThrottleMs: watchThrottleMs,
    includeWatch: true,
  );
}

/// Parses `mutator accept <key>... --reason <text> [options]`.
AcceptCliValues parseAcceptCli(List<String> argv) {
  final parser = _buildBaseParser()
    ..addOption('reason', help: 'Reason the mutants are accepted.');
  final ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (error) {
    throw ConfigError('accept: ${error.message}');
  }
  final reason = results.wasParsed('reason') ? results.option('reason') : null;
  return AcceptCliValues(
    keys: results.rest,
    reason: reason,
    values: _extractCliValues(results),
  );
}

/// Parses `mutator skipped [--format text|json] [options]`.
SkippedCliValues parseSkippedCli(List<String> argv) {
  final parser = _buildBaseParser()
    ..addOption('format', help: 'Output format: text or json.');
  final ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (error) {
    throw ConfigError('skipped: ${error.message}');
  }
  if (results.rest.isNotEmpty) {
    throw ConfigError('skipped: unexpected argument "${results.rest.first}"');
  }
  final rawFormat = results.wasParsed('format')
      ? (results.option('format') ?? 'text')
      : 'text';
  final SkippedFormat format;
  try {
    format = SkippedFormat.fromWireName(rawFormat);
  } on ArgumentError {
    final allowed = SkippedFormat.values
        .map((SkippedFormat f) => f.wireName)
        .join(', ');
    throw ConfigError(
      'skipped: --format must be one of $allowed (got $rawFormat)',
    );
  }
  return SkippedCliValues(format: format, values: _extractCliValues(results));
}

/// Parses `mutator select-tests --since <ref> [--format files|json] [options]`.
SelectCliValues parseSelectCli(List<String> argv) {
  final parser = _buildBaseParser()
    ..addOption('format', help: 'Output format: files or json.');
  final ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (error) {
    throw ConfigError('select-tests: ${error.message}');
  }
  if (results.rest.isNotEmpty) {
    throw ConfigError(
      'select-tests: unexpected argument "${results.rest.first}"',
    );
  }
  final rawFormat = results.wasParsed('format')
      ? (results.option('format') ?? 'files')
      : 'files';
  final SelectFormat format;
  try {
    format = SelectFormat.fromWireName(rawFormat);
  } on ArgumentError {
    final allowed = SelectFormat.values
        .map((SelectFormat f) => f.wireName)
        .join(', ');
    throw ConfigError(
      'select-tests: --format must be one of $allowed (got $rawFormat)',
    );
  }
  final values = _extractCliValues(results);
  if ((values.since == null || values.since!.isEmpty) && !values.help) {
    throw const ConfigError('select-tests: --since <ref> is required');
  }
  return SelectCliValues(format: format, values: values);
}

/// Parses `mutator init-skill [--dir <dir>] [--force]`.
InitSkillCliValues parseInitSkillCli(List<String> argv) {
  final parser = ArgParser()
    ..addOption('dir', help: 'Target skills directory.')
    ..addFlag('force', negatable: false, help: 'Overwrite modified skills.')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show help.');
  final ArgResults results;
  try {
    results = parser.parse(argv);
  } on FormatException catch (error) {
    throw ConfigError('init-skill: ${error.message}');
  }
  if (results.rest.isNotEmpty) {
    throw ConfigError(
      'init-skill: unexpected argument "${results.rest.first}"',
    );
  }
  return InitSkillCliValues(
    dir: results.wasParsed('dir') ? results.option('dir') : null,
    force: results.flag('force'),
    help: results.flag('help'),
  );
}

Object? _numeric(String? value) {
  if (value == null) {
    return null;
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty) {
    return value;
  }
  final asInt = int.tryParse(trimmed);
  if (asInt != null) {
    return asInt;
  }
  final asDouble = double.tryParse(trimmed);
  if (asDouble != null && asDouble.isFinite) {
    return asDouble;
  }
  return value;
}

String _resolvePath(String base, String target) {
  final absBase = p.isAbsolute(base)
      ? p.normalize(base)
      : p.normalize(p.join(Directory.current.absolute.path, base));
  if (p.isAbsolute(target)) {
    return p.normalize(target);
  }
  return p.normalize(p.join(absBase, target));
}

MutatorConfig _cliConfig(CliValues values, String cwd) {
  final raw = <String, Object?>{
    if (values.include != null) 'include': values.include,
    if (values.exclude != null) 'exclude': values.exclude,
    if (values.since != null) 'since': values.since,
    if (values.includeTestChanges != null)
      'includeTestChanges': values.includeTestChanges,
    if (values.sharedCache != null) 'sharedCache': values.sharedCache,
    if (values.scope != null) 'scope': values.scope,
    if (values.concurrency != null) 'concurrency': _numeric(values.concurrency),
    if (values.maxWorkers != null) 'maxWorkers': _numeric(values.maxWorkers),
    if (values.maxHeapMb != null) 'maxHeapMb': _numeric(values.maxHeapMb),
    if (values.runner != null) 'runner': values.runner,
    if (values.config != null)
      'vitestConfig': _resolvePath(cwd, values.config!),
    if (values.jestConfig != null)
      'jestConfig': _resolvePath(cwd, values.jestConfig!),
    if (values.bunConfig != null)
      'bunConfig': _resolvePath(cwd, values.bunConfig!),
    if (values.playwrightConfig != null)
      'playwrightConfig': _resolvePath(cwd, values.playwrightConfig!),
    if (values.arid == false)
      'arid': false
    else if (values.aridCallee != null)
      'arid': <String, Object?>{'callees': values.aridCallee}
    else if (values.arid == true)
      'arid': true,
    if (values.experimentalCallgraph != null)
      'experimentalCallgraph': values.experimentalCallgraph,
    if (values.typecheck != null) 'typecheck': values.typecheck,
    if (values.typecheckTsconfig != null)
      'typecheckTsconfig': _resolvePath(cwd, values.typecheckTsconfig!),
    if (values.weakMutation != null) 'weakMutation': values.weakMutation,
    if (values.skipSubsumed != null) 'skipSubsumed': values.skipSubsumed,
    if (values.skipHangs != null) 'skipHangs': values.skipHangs,
    if (values.minimalRelational != null)
      'minimalRelational': values.minimalRelational,
    if (values.plugin != null) 'plugins': values.plugin,
    if (values.excludeMutator != null)
      'excludedMutators': values.excludeMutator,
    if (values.enableMutator != null) 'enabledMutators': values.enableMutator,
    if (values.fullDryRun != null) 'fullDryRun': values.fullDryRun,
    if (values.mutantsPerLine != null)
      'mutantsPerLine': _numeric(values.mutantsPerLine),
    if (values.timeBudget != null) 'timeBudget': _numeric(values.timeBudget),
    if (values.shard != null) 'shard': values.shard,
    if (values.killMatrix != null) 'killMatrix': values.killMatrix,
    if (values.reporter != null) 'reporters': values.reporter,
    if (values.reportDir != null)
      'reportDir': _resolvePath(cwd, values.reportDir!),
    if (values.thresholdBreak != null)
      'thresholds': <String, Object?>{'break': _numeric(values.thresholdBreak)},
    if (values.failOnSurvived != null) 'failOnSurvived': values.failOnSurvived,
    if (values.critical != null) 'critical': values.critical,
  };

  final errors = schemaErrors(raw, configSchema, '');
  if (errors.isNotEmpty) {
    final mapped = errors
        .map(
          (String e) => e.replaceFirstMapped(
            _leadingPathPattern,
            (Match m) => _flagNames[m.group(0)!] ?? m.group(0)!,
          ),
        )
        .toList();
    fail('command line', mapped);
  }
  return MutatorConfig.fromJson(raw);
}

bool _hasGitHead(String root) {
  try {
    final env = <String, String>{
      for (final entry in Platform.environment.entries)
        if (!entry.key.startsWith('GIT_') ||
            entry.key == 'GIT_EXEC_PATH' ||
            entry.key == 'GIT_SSH' ||
            entry.key == 'GIT_SSH_COMMAND')
          entry.key: entry.value,
    };
    final result = Process.runSync(
      'git',
      const <String>['rev-parse', '--verify', 'HEAD'],
      workingDirectory: root,
      environment: env,
      includeParentEnvironment: false,
    );
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Parses [argv] and merges CLI flags over the config file under [cwd].
Future<ResolvedOptions> resolveOptions(List<String> argv, String cwd) async =>
    resolveValues(parseCli(argv), cwd);

/// Resolves pre-parsed [values] against the config file under [cwd].
Future<ResolvedOptions> resolveValues(CliValues values, String cwd) async {
  final root = _resolvePath(cwd, values.root ?? '.');
  final cli = _cliConfig(values, cwd);
  final explicitConfigFile = values.configFile != null
      ? _resolvePath(cwd, values.configFile!)
      : null;
  final loaded = await loadConfig(root, explicitConfigFile);
  final file = loaded?.config ?? MutatorConfig();
  final config = file.merge(cli);
  fail('command line', thresholdErrors(config.thresholds));
  final thresholds = config.thresholds?.resolve() ?? defaultThresholds;

  Shard? shard;
  if (config.shard != null) {
    try {
      shard = parseShard(config.shard!);
    } on RangeError catch (error) {
      throw ConfigError('--${error.message}');
    }
  }

  var since = config.since;
  final watch = values.watch ?? false;
  if (watch && since == null && _hasGitHead(root)) {
    since = 'HEAD';
  }
  final includeTestChanges =
      config.includeTestChanges ?? (watch && since != null);

  final defaultReportPath = shard == null
      ? p.join('.mutator', 'report')
      : p.join('.mutator', 'report', shardName(shard));
  final reportDir = _resolvePath(root, config.reportDir ?? defaultReportPath);

  return ResolvedOptions(
    root: root,
    configPath: loaded?.path,
    run: RunOptionsConfig(
      scope: config.scope ?? DiffScope.node,
      since: since,
      includeTestChanges: includeTestChanges,
      sharedCache: config.sharedCache ?? false,
      include: config.include,
      exclude: config.exclude,
      runner: config.runner ?? RunnerKind.auto,
      configFile: config.vitestConfig == null
          ? null
          : _resolvePath(root, config.vitestConfig!),
      jestConfigFile: config.jestConfig == null
          ? null
          : _resolvePath(root, config.jestConfig!),
      bunConfigFile: config.bunConfig == null
          ? null
          : _resolvePath(root, config.bunConfig!),
      playwrightConfigFile: config.playwrightConfig == null
          ? null
          : _resolvePath(root, config.playwrightConfig!),
      playwrightSourceCoverage: config.playwrightSourceCoverage,
      concurrency: config.concurrency,
      maxWorkers: config.maxWorkers,
      maxHeapMb: config.maxHeapMb,
      shard: shard,
      fullDryRun: config.fullDryRun ?? false,
      callGraph: config.experimentalCallgraph ?? false,
      arid: config.arid,
      plugins: config.plugins,
      weakMutation: config.weakMutation == false ? false : null,
      skipSubsumed: config.skipSubsumed ?? false,
      skipHangs: config.skipHangs ?? false,
      minimalRelational: config.minimalRelational ?? false,
      excludedMutators: config.excludedMutators,
      enabledMutators: config.enabledMutators,
      mutantsPerLine: config.mutantsPerLine,
      timeBudget: config.timeBudget,
      typecheck: config.typecheck,
      typecheckTsconfig: config.typecheckTsconfig == null
          ? null
          : _resolvePath(root, config.typecheckTsconfig!),
      killMatrix: config.killMatrix ?? false,
      only: values.only != null && values.only!.isNotEmpty
          ? values.only!.toSet()
          : null,
    ),
    reporters: (config.reporters ?? const <Reporter>[Reporter.text]).toSet(),
    reportDir: reportDir,
    thresholds: thresholds,
    failOnSurvived: config.failOnSurvived ?? false,
    critical: config.critical ?? const <String>[],
    watch: watch,
    watchThrottleMs: values.watchThrottleMs,
    help: values.help,
    version: values.version,
  );
}
