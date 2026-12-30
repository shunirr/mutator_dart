// CLI dispatch: CommandRunner for the default run plus accept, select-tests,
// skipped and init-skill, with exact exit codes and flushed streams.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../core/diff.dart' show SelectMode;
import '../core/paths.dart' show normalizeRelativePath, relativePath;
import '../core/runner_contract.dart' show RunnerSetupError;
import '../core/types.dart';
import '../impact/select_tests.dart' show SelectionReport, SnapshotError;
import '../policy/accepted.dart'
    show acceptedFileName, acceptMutants, readAccepted, readAcceptedFiles;
import '../policy/config.dart';
import '../policy/critical.dart' show criticalMutants;
import '../policy/gate.dart';
import '../policy/options.dart';
import '../report/agent_report.dart' show formatAgentReport;
import '../report/mte_report.dart'
    show formatHtml, formatMutationTestingJson, mutatorVersion;
import '../report/simplify_report.dart' show formatSimplify, simplifyCandidates;
import '../report/text_report.dart'
    show ReportExtras, formatAnnotations, formatSummary, oneLine;
import '../runner/shadow_workspace.dart' show canonicalizeWorkspacePath;
import 'init_skill.dart';
import 'progress.dart';
import 'run.dart';
import 'watch.dart';

/// Callback used to run a full mutation invocation.
typedef RunMutationCallback = Future<Report> Function(RunOptions options);

/// Callback used to list mutants without executing tests.
typedef ListMutantsCallback = Future<List<Mutant>> Function(RunOptions options);

/// Callback used to list skipped candidates without executing tests.
typedef ListSkippedCallback = Future<SkippedList> Function(RunOptions options);

/// Callback used to rank impacted tests for `select-tests`.
typedef SelectTestsCallback = Future<SelectionReport> Function(
  ResolvedOptions options,
);

/// Callback used to install shipped skills for `init-skill`.
typedef InitSkillsCallback = Future<List<InitSkillResult>> Function(
  String dir,
  bool force,
);

/// Callback used to run the watch loop.
typedef WatchCallback = Future<void> Function(
  ResolvedOptions options,
  List<String> args,
  CliEnvironment environment,
);

/// Injectable command implementations for tests and embedding.
final class CliActions {
  const CliActions({
    this.run,
    this.list,
    this.skipped,
    this.select,
    this.initSkills,
    this.watch,
  });

  final RunMutationCallback? run;
  final ListMutantsCallback? list;
  final ListSkippedCallback? skipped;
  final SelectTestsCallback? select;
  final InitSkillsCallback? initSkills;
  final WatchCallback? watch;
}

/// Streams, working directory, environment and flush hook for one CLI run.
final class CliEnvironment {
  CliEnvironment({
    required this.out,
    required this.err,
    String? workingDirectory,
    Map<String, String>? environment,
    this.stderrTerminal = false,
    this.terminalColumns = 80,
    this._flush,
    this.actions = const CliActions(),
  }) : workingDirectory = workingDirectory ?? Directory.current.path,
       environment = environment ?? Platform.environment;

  factory CliEnvironment.process() {
    var columns = 80;
    try {
      if (stderr.hasTerminal) {
        columns = stderr.terminalColumns;
      }
    } on Object {
      columns = 80;
    }
    final environment = <String, String>{
      for (final entry in Platform.environment.entries) entry.key: entry.value,
    };
    return CliEnvironment(
      out: stdout,
      err: stderr,
      environment: environment,
      stderrTerminal: detectStderrTerminal(
        stderr.hasTerminal,
        environment['TERM'],
      ),
      terminalColumns: normalizeTerminalColumns(columns),
      flush: () async {
        await stdout.flush();
        await stderr.flush();
      },
    );
  }

  final StringSink out;
  final StringSink err;
  final String workingDirectory;
  final Map<String, String> environment;
  final bool stderrTerminal;
  final int terminalColumns;
  final CliActions actions;
  final Future<void> Function()? _flush;

  Future<void> flush() async {
    final callback = _flush;
    if (callback != null) {
      await callback();
    }
  }
}

/// Whether stderr is an interactive terminal (respecting `TERM=dumb`).
bool detectStderrTerminal(bool hasTerminal, String? term) =>
    hasTerminal && term != 'dumb';

/// Normalizes reported terminal columns to a positive width.
int normalizeTerminalColumns(int columns) => columns <= 0 ? 80 : columns;

/// Maps a thrown CLI error to the documented process exit code (`1` or `4`).
int exitCodeForError(Object error) => error is BaselineError ? 4 : 1;

const String _usageHeader =
    '''
usage: mutator [options]
       mutator accept <key>... --reason <text>   record undetected mutants as accepted ($acceptedFileName)
       mutator select-tests --since <ref> [--format files|json]
                       rank the tests a change can break, using static imports on a first run or a cached ranking
       mutator skipped [--format text|json]
                       list the candidates skip rules removed (duplicates, subsumed call removals, ...) with the rule and the mutant that justifies each; runs no test
       mutator init-skill [--dir <dir>] [--force]
                       copy the agent skills shipped with mutator (mutation-test-loop, mutator) into <dir>/<skill>/ (default dir: .claude/skills); --force overwrites copies that differ from the shipped ones

  --watch              rerun on edits (Git defaults: --since HEAD --include-test-changes)
  --watch-throttle <ms>  wait before the first run and batch changes in fixed intervals (default: 1000)
  --since <ref>        only run and report mutants inside `git diff <ref>` (+ those whose killing tests are gone)
  --scope node|scope   diff granularity: changed nodes, or whole enclosing functions (default: node)
  --include-test-changes  with --since, also check code covered or imported by changed tests
  --shared-cache       reuse snapshots across worktrees through Git's common directory
  --include <glob>     sources to mutate, repeatable (default: lib/**/*.dart)
  --exclude <glob>     sources to skip, repeatable
  --runner <name>      dart-test, flutter-test, dart-kernel, external or auto (default)
  --config-file <file> mutator config YAML/JSON file (default: <root>/mutator.yaml or mutator.json)
  --root <dir>         project root (default: cwd)
  -j, --concurrency <n>  parallel test-runner sessions
  --max-workers <n>    total test workers across sessions
  --max-heap-mb <n>    max old-gen heap in MiB for each worker VM
  --shard <index/count>  CI partition of mutant keys, e.g. 1/4 (one-based; independent cache/report)
  --full-dry-run       collect coverage from every test file
  --experimental-callgraph  re-run only survivors connected to changed code
  --no-arid            also run mutants in logging-only code
  --[no-]typecheck     type-check mutants with package:analyzer first (default: auto)
  --typecheck-tsconfig <file>  named compiler config to type-check mutants with
  --no-weak-mutation   run covered mutants even when no test reaches them with a different value
  --minimal-relational  mutate relational operators with the minimal set
  --skip-hangs         skip mutations likely to hang loops
  --skip-subsumed      skip coarse mutants containing a finer mutant
  --plugin <module>    plugin module (repeatable)
  --exclude-mutator <name>  skip a mutator, repeatable
  --enable-mutator <name>  run an opt-in mutator (ArrayElement, ObjectProperty), repeatable
  --arid-callee <pat>  logging call pattern, repeatable
  --mutants-per-line <n>  run at most n mutants per source line, most productive first
  --time-budget <s>    after s seconds, type-check and start no further mutant
  --kill-matrix        run every covering test for every mutant (no early exit)
  --only <key>         run and report only this mutant (repeatable)
  --reporter <name>    text (default), json, html, agent (JSON for coding agents, on stdout),
                       simplify (code no test observes the removal of: it may be unnecessary;
                       no effect on the score or the gate); repeatable
  --report-dir <dir>   where json/html reports go (default: <root>/.mutator/report)
  --threshold-break <n>  exit 2 when the mutation score (%) is below n
  --fail-on-survived   exit 2 when a mutant survives
  --critical <glob>    critical sources, repeatable: exit 2 on any undetected mutant there
                       that is not accepted (also `// mutator-critical` before a function)
  -h, --help
  -v, --version
''';

String _usageText() =>
    '''
$_usageHeader

Boolean flags can be negated (--no-fail-on-survived) to override the config file.
After the baseline, estimated mutant execution time is shown; large runs show progress and ETA.
After interruption, repeat the command to reuse completed mutant verdicts.

exit codes:
  0  ok
  1  invalid options or config file
  2  quality gate failed (score below --threshold-break, a survivor with --fail-on-survived, or an undetected critical mutant)
  4  tests fail without mutants (baseline)
''';

AridOptions? _aridFromSetting(AridSetting? setting) {
  if (setting == null) {
    return null;
  }
  if (!setting.enabled) {
    return AridOptions.disabled();
  }
  return AridOptions.enabled(callees: setting.callees);
}

SelectMode _selectMode(DiffScope scope) =>
    scope == DiffScope.scope ? SelectMode.scope : SelectMode.node;

/// Entry point for all CLI invocations; returns the process exit code.
final class MutatorCli {
  MutatorCli(this.environment) {
    _runner = _CliCommandRunner(this)
      ..addCommand(_RunCommand(this))
      ..addCommand(_AcceptCommand(this))
      ..addCommand(_SelectTestsCommand(this))
      ..addCommand(_SkippedCommand(this))
      ..addCommand(_InitSkillCommand(this));
  }

  final CliEnvironment environment;
  late final CommandRunner<int> _runner;

  StringSink get out => environment.out;
  StringSink get err => environment.err;

  void writeUsage() {
    out.write(_usageText());
  }

  RunMutationCallback get _run => environment.actions.run ?? runMutation;
  ListMutantsCallback get _list => environment.actions.list ?? listMutants;
  ListSkippedCallback get _skipped =>
      environment.actions.skipped ?? listSkipped;
  SelectTestsCallback get _select =>
      environment.actions.select ?? selectTestsForCli;
  InitSkillsCallback get _initSkills =>
      environment.actions.initSkills ??
      (String dir, bool force) => initSkills(dir, force: force);
  WatchCallback get _watch => environment.actions.watch ?? _watchDefault;

  Future<int> run(List<String> args) async {
    try {
      final result = await _runner.run(_normalize(args));
      return result ?? 0;
    } on Object catch (error) {
      return _handleError(error);
    } finally {
      try {
        await environment.flush();
      } on Object {
        // A reader that closed its pipe early needs no further output.
      }
    }
  }

  List<String> _normalize(List<String> args) {
    if (args.isEmpty) {
      return const <String>['run'];
    }
    final first = args.first;
    if (first == 'run' ||
        first == 'accept' ||
        first == 'select-tests' ||
        first == 'skipped' ||
        first == 'init-skill' ||
        first == 'help') {
      return args;
    }
    return <String>['run', ...args];
  }

  int _handleError(Object error) {
    if (error is UsageException) {
      err.writeln(error.message);
      err.writeln(error.usage);
    } else if (error is ConfigError) {
      err.writeln(error.message);
      err.writeln();
      err.writeln('run `mutator --help` for usage');
    } else if (error is SnapshotError) {
      err.writeln('select-tests: ${error.message}');
    } else if (error is RunnerSetupError) {
      err.writeln(error.message);
    } else if (error is BaselineError) {
      err.writeln(error.message);
    } else {
      err.writeln(error.toString());
    }
    return exitCodeForError(error);
  }

  /// Converts resolved CLI/config options into orchestrator [RunOptions].
  RunOptions runOptionsFor(
    ResolvedOptions resolved, {
    Map<String, String> accepted = const <String, String>{},
    Map<String, String> acceptedFiles = const <String, String>{},
    void Function(String message)? log,
    void Function(MutationProgress? progress)? onProgress,
  }) {
    final run = resolved.run;
    return RunOptions(
      root: canonicalizeWorkspacePath(resolved.root),
      include: run.include,
      exclude: run.exclude,
      since: run.since,
      includeTestChanges: run.includeTestChanges,
      scope: _selectMode(run.scope),
      sharedCache: run.sharedCache,
      runner: run.runner,
      configFile: run.configFile,
      jestConfigFile: run.jestConfigFile,
      bunConfigFile: run.bunConfigFile,
      playwrightConfigFile: run.playwrightConfigFile,
      playwrightSourceCoverage: run.playwrightSourceCoverage,
      concurrency: run.concurrency,
      maxWorkers: run.maxWorkers,
      maxHeapMb: run.maxHeapMb,
      shard: run.shard,
      fullDryRun: run.fullDryRun,
      callGraph: run.callGraph,
      arid: _aridFromSetting(run.arid),
      weakMutation: run.weakMutation,
      skipSubsumed: run.skipSubsumed,
      skipHangs: run.skipHangs,
      minimalRelational: run.minimalRelational,
      excludedMutators: run.excludedMutators,
      enabledMutators: run.enabledMutators,
      mutantsPerLine: run.mutantsPerLine,
      timeBudget: run.timeBudget,
      typecheck: run.typecheck,
      typecheckTsconfig: run.typecheckTsconfig,
      killMatrix: run.killMatrix,
      accepted: accepted.isEmpty ? null : accepted,
      acceptedFiles: acceptedFiles.isEmpty ? null : acceptedFiles,
      only: run.only,
      critical: resolved.critical,
      log: log,
      onProgress: onProgress,
    );
  }

  Future<void> _watchDefault(
    ResolvedOptions resolved,
    List<String> args,
    CliEnvironment environment,
  ) => runWatchCommand(
    root: canonicalizeWorkspacePath(resolved.root),
    workingDirectory: environment.workingDirectory,
    throttleMs: resolved.watchThrottleMs,
    args: args,
    environment: environment.environment,
    log: environment.err.writeln,
    extraIgnoredAbsolute: <String>{resolved.reportDir},
  );
}

final class _CliCommandRunner extends CommandRunner<int> {
  _CliCommandRunner(this.cli)
    : super(
        'mutator',
        'Diff-driven incremental mutation testing for Dart and Flutter.',
      );

  final MutatorCli cli;

  @override
  void printUsage() {
    cli.writeUsage();
  }
}

abstract class _CliCommand extends Command<int> {
  _CliCommand(this.cli);

  final MutatorCli cli;

  @override
  ArgParser get argParser => _parser;
  final ArgParser _parser = ArgParser.allowAnything();

  @override
  void printUsage() {
    cli.writeUsage();
  }
}

final class _RunCommand extends _CliCommand {
  _RunCommand(super.cli);

  @override
  String get name => 'run';

  @override
  String get description => 'Run mutation testing (default command).';

  @override
  Future<int> run() async {
    final values = parseCli(argResults!.rest);
    if (values.help) {
      cli.writeUsage();
      return 0;
    }
    if (values.version) {
      cli.out.writeln(mutatorVersion);
      return 0;
    }
    final resolved = await resolveValues(
      values,
      cli.environment.workingDirectory,
    );
    final root = canonicalizeWorkspacePath(resolved.root);
    if (resolved.run.plugins != null && resolved.run.plugins!.isNotEmpty) {
      throw const ConfigError(
        '--plugin / YAML plugins are not dynamically loaded by mutator_dart yet; '
        'pass MutatorPlugin instances via RunOptions.plugins in Dart code',
      );
    }
    final configPath = resolved.configPath;
    if (configPath != null) {
      cli.err.writeln('config: $configPath');
    }
    if (resolved.watch &&
        cli.environment.environment['MUTATOR_WATCH_CHILD'] != '1') {
      await cli._watch(resolved, argResults!.rest, cli.environment);
      return 0;
    }
    final accepted = readAccepted(p.join(root, acceptedFileName));
    final acceptedFiles = readAcceptedFiles(p.join(root, acceptedFileName));
    final TerminalProgress? terminal = cli.environment.stderrTerminal
        ? TerminalProgress(cli.err, columns: cli.environment.terminalColumns)
        : null;
    final options = cli.runOptionsFor(
      resolved,
      accepted: accepted,
      acceptedFiles: acceptedFiles,
      log: terminal != null ? terminal.log : cli.err.writeln,
      onProgress: terminal?.onProgress,
    );
    final Report report;
    try {
      report = await cli._run(options);
    } finally {
      terminal?.endLine();
    }
    final critical = criticalMutants(report.entries, root, resolved.critical);
    final finalReport = critical.isEmpty
        ? report
        : report.copyWith(criticalMutants: critical);
    final reportedEntries = reported(finalReport);
    final noCoverage =
        reportedEntries.isNotEmpty &&
        finalReport.dryRunFiles.isNotEmpty &&
        reportedEntries.every(
          (ReportEntry entry) =>
              entry.status == MutantStatus.noCoverage ||
              entry.status == MutantStatus.ignored,
        );
    final extras = (finalReport.extras ?? const ReportExtras()).copyWith(
      selectionOnly: options.only != null,
      noCoverage: noCoverage,
    );
    final reportRoot = root;
    if (resolved.reporters.contains(Reporter.text)) {
      cli.out.writeln(
        formatSummary(
          finalReport,
          reportRoot,
          thresholds: resolved.thresholds,
          extras: extras,
        ),
      );
    }
    if (resolved.reporters.contains(Reporter.simplify)) {
      if (resolved.reporters.contains(Reporter.text)) {
        cli.out.writeln();
      }
      cli.out.writeln(
        formatSimplify(simplifyCandidates(finalReport, reportRoot)),
      );
    }
    if (resolved.reporters.contains(Reporter.agent)) {
      cli.out.writeln(
        formatAgentReport(finalReport, reportRoot, extras: extras),
      );
    }
    if (resolved.reporters.contains(Reporter.json) ||
        resolved.reporters.contains(Reporter.html)) {
      Directory(resolved.reportDir).createSync(recursive: true);
      final json = formatMutationTestingJson(
        finalReport,
        reportRoot,
        thresholds: resolved.thresholds,
        extras: extras,
      );
      if (resolved.reporters.contains(Reporter.json)) {
        File(p.join(resolved.reportDir, 'mutation.json'))
            .writeAsStringSync(jsonEncode(json));
      }
      if (resolved.reporters.contains(Reporter.html)) {
        File(p.join(resolved.reportDir, 'index.html'))
            .writeAsStringSync(formatHtml(json));
      }
      cli.err.writeln('report written to ${resolved.reportDir}');
    }
    final githubActions =
        (cli.environment.environment['GITHUB_ACTIONS'] ?? '').isNotEmpty;
    if (githubActions && !resolved.reporters.contains(Reporter.agent)) {
      final annotations = formatAnnotations(
        finalReport,
        reportRoot,
        extras: extras,
      );
      if (annotations.isNotEmpty) {
        cli.out.writeln(annotations);
      }
    }
    final failures = qualityGate(
      finalReport,
      thresholds: resolved.thresholds,
      failOnSurvived: resolved.failOnSurvived,
    );
    for (final failure in failures) {
      cli.err.writeln('quality gate failed: $failure');
    }
    return failures.isNotEmpty ? 2 : 0;
  }
}

final class _AcceptCommand extends _CliCommand {
  _AcceptCommand(super.cli);

  @override
  String get name => 'accept';

  @override
  String get description => 'Record undetected mutants as accepted.';

  @override
  Future<int> run() async {
    final values = parseAcceptCli(argResults!.rest);
    if (values.values.help) {
      cli.writeUsage();
      return 0;
    }
    final reason = values.reason;
    if (values.keys.isEmpty || reason == null || reason.isEmpty) {
      throw const ConfigError(
        'accept: give the mutant keys (from --reporter agent, or the `id`s in '
        'mutation.json) and --reason <text>',
      );
    }
    final resolved = await resolveValues(
      values.values,
      cli.environment.workingDirectory,
    );
    final root = canonicalizeWorkspacePath(resolved.root);
    final mutants = await cli._list(cli.runOptionsFor(resolved));
    final byKey = <String, Mutant>{
      for (final mutant in mutants) mutant.key: mutant,
    };
    final unknown = <String>[
      for (final key in values.keys)
        if (!byKey.containsKey(key)) key,
    ];
    if (unknown.isNotEmpty) {
      throw ConfigError('accept: no mutant with key ${unknown.join(', ')}');
    }
    final where = <String, String>{};
    for (final key in values.keys) {
      final mutant = byKey[key]!;
      where[key] =
          '${relativePath(root, mutant.file)}:'
          '${mutant.location.start.line}:'
          '${mutant.location.start.column + 1} '
          '${oneLine(mutant.original)} -> ${oneLine(mutant.replacement)}';
    }
    acceptMutants(p.join(root, acceptedFileName), values.keys, reason, where);
    cli.err.writeln(
      'accepted ${values.keys.length} mutant(s) in $acceptedFileName',
    );
    return 0;
  }
}

final class _SelectTestsCommand extends _CliCommand {
  _SelectTestsCommand(super.cli);

  @override
  String get name => 'select-tests';

  @override
  String get description => 'Rank tests a change can break.';

  @override
  Future<int> run() async {
    final values = parseSelectCli(argResults!.rest);
    if (values.values.help) {
      cli.writeUsage();
      return 0;
    }
    final resolved = await resolveValues(
      values.values,
      cli.environment.workingDirectory,
    );
    final selection = await cli._select(resolved);
    if (values.format == SelectFormat.json) {
      cli.out.writeln(
        const JsonEncoder.withIndent('  ').convert(selection.toJson()),
      );
    } else if (selection.files.isNotEmpty) {
      cli.out.writeln(selection.files.join('\n'));
    }
    String count(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
    cli.err.writeln(
      'select-tests: ${count(selection.killers.length, 'killer')}, '
      '${count(selection.covering.length, 'other covering test')}, '
      '${count(selection.changedTests.length, 'changed test file')} -> '
      '${count(selection.files.length, 'test file')}',
    );
    return 0;
  }
}

final class _SkippedCommand extends _CliCommand {
  _SkippedCommand(super.cli);

  @override
  String get name => 'skipped';

  @override
  String get description => 'List candidates removed by skip rules.';

  @override
  Future<int> run() async {
    final values = parseSkippedCli(argResults!.rest);
    if (values.values.help) {
      cli.writeUsage();
      return 0;
    }
    final resolved = await resolveValues(
      values.values,
      cli.environment.workingDirectory,
    );
    final result = await cli._skipped(cli.runOptionsFor(resolved));
    if (values.format == SkippedFormat.json) {
      cli.out.writeln(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'skipped': <Map<String, Object?>>[
            for (final skip in result.skipped) skip.toJson(),
          ],
        }),
      );
    } else {
      cli.out.write(formatSkipped(result.skipped));
    }
    return 0;
  }
}

final class _InitSkillCommand extends _CliCommand {
  _InitSkillCommand(super.cli);

  @override
  String get name => 'init-skill';

  @override
  String get description => 'Copy shipped agent skills into the project.';

  @override
  Future<int> run() async {
    final values = parseInitSkillCli(argResults!.rest);
    if (values.help) {
      cli.writeUsage();
      return 0;
    }
    final dir = values.dir ?? defaultSkillDir;
    final results = await cli._initSkills(dir, values.force);
    for (final result in results) {
      final shown = p.isAbsolute(result.path)
          ? result.path
          : normalizeRelativePath(result.path);
      cli.out.writeln(
        result.status == InitSkillStatus.written
            ? 'wrote $shown'
            : '$shown is up to date',
      );
    }
    return 0;
  }
}

/// Runs the CLI with [args] and returns the exit code.
Future<int> runCli(List<String> args, {CliEnvironment? environment}) =>
    MutatorCli(environment ?? CliEnvironment.process()).run(args);
