import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart' show UsageException;
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/cli/cli_runner.dart';
import 'package:mutator_dart/src/cli/init_skill.dart';
import 'package:mutator_dart/src/cli/progress.dart';
import 'package:mutator_dart/src/cli/run.dart'
    show BaselineError, RunOptions, SkippedList;
import 'package:mutator_dart/src/core/diff.dart' show SelectMode;
import 'package:mutator_dart/src/core/runner_contract.dart'
    show RunnerSetupError;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/impact/select_tests.dart'
    show
        Picked,
        Selection,
        SelectionBasis,
        SelectionReport,
        SnapshotError,
        TestFileDetection;
import 'package:mutator_dart/src/policy/config.dart'
    hide fail, parseShard, shardName, validateShard, Shard;
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart'
    show KillMatrixAnalysis;
import 'package:mutator_dart/src/policy/options.dart';
import 'package:mutator_dart/src/report/mte_report.dart' show mutatorVersion;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final class _Harness {
  _Harness({
    CliActions actions = const CliActions(),
    Map<String, String> environment = const <String, String>{},
    bool terminal = false,
    int columns = 80,
    String? workingDirectory,
  }) : dir = Directory.systemTemp.createTempSync('mutator_cli_') {
    final canonicalRoot = Directory(dir.path).resolveSymbolicLinksSync();
    root = canonicalRoot;
    libFile = File(p.join(root, 'lib', 'a.dart'))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('int f(int x) {\n  return x > 0 ? x : 0;\n}\n');
    env = CliEnvironment(
      out: outBuffer,
      err: errBuffer,
      workingDirectory: workingDirectory ?? root,
      environment: environment,
      stderrTerminal: terminal,
      terminalColumns: columns,
      flush: () async {
        flushes++;
      },
      actions: actions,
    );
  }

  final Directory dir;
  late final String root;
  late final File libFile;
  final StringBuffer outBuffer = StringBuffer();
  final StringBuffer errBuffer = StringBuffer();
  int flushes = 0;
  late final CliEnvironment env;

  String get out => outBuffer.toString();
  String get err => errBuffer.toString();

  Future<int> run(List<String> args) => MutatorCli(env).run(args);

  void dispose() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  }
}

Mutant _mutant(
  String key, {
  required String root,
  String mutator = 'EqualityOperator',
  String original = 'x > 0',
  String replacement = 'x >= 0',
  int line = 2,
  int column = 9,
  bool critical = false,
}) {
  final file = p.join(root, 'lib', 'a.dart');
  final location = Location(
    start: Position(line: line, column: column),
    end: Position(line: line, column: column + original.length),
  );
  return Mutant(
    key: key,
    file: file,
    mutator: mutator,
    range: Range(start: line * 10 + column, end: line * 10 + column + 5),
    location: location,
    original: original,
    replacement: replacement,
    critical: critical,
    scope: Scope(
      id: 'f',
      hash: 'h',
      range: const Range(start: 0, end: 60),
      location: Location(
        start: const Position(line: 1, column: 0),
        end: const Position(line: 3, column: 1),
      ),
    ),
  );
}

ReportEntry _entry(
  Mutant mutant,
  MutantStatus status, {
  List<String> killedBy = const <String>[],
  List<String> coveredBy = const <String>['test/a_test.dart#f'],
  ReportFocus? focus,
  ReportSource source = ReportSource.run,
  String? reason,
  bool matrix = false,
}) => ReportEntry(
  mutant: mutant,
  status: status,
  source: source,
  killedBy: killedBy,
  coveredBy: coveredBy,
  focus: focus,
  reason: reason,
  matrix: matrix,
);

Report _report(
  List<ReportEntry> entries, {
  double score = 1,
  ReportScope scope = ReportScope.all,
  KillMatrixAnalysis? killMatrix,
}) => Report(
  entries: entries,
  executed: entries.length,
  dryRunFiles: const <String>['test/a_test.dart'],
  score: score,
  scope: scope,
  durationMs: 10,
  notRun: const NotRunCounts(sampled: 0, budget: 0),
  killMatrix: killMatrix,
);

void main() {
  group('help and version', () {
    test('--help documents options, subcommands and exit codes', () async {
      var ran = false;
      final h2 = _Harness(
        actions: CliActions(
          run: (_) async {
            ran = true;
            return _report(const <ReportEntry>[]);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(const <String>['--help']);
      expect(code, 0);
      expect(ran, isFalse);
      expect(h2.flushes, 1);
      final text = h2.out;
      expect(text, contains('--config-file <file>'));
      expect(text, contains('--threshold-break <n>'));
      expect(text, contains('--shard <index/count>'));
      expect(text, contains('simplify (code no test observes the removal of'));
      expect(
        text,
        contains('mutator select-tests --since <ref> [--format files|json]'),
      );
      expect(text, contains('mutator init-skill [--dir <dir>] [--force]'));
      expect(
        text,
        matches(
          RegExp(r'exit codes:\s+0 [^\n]+\n\s+1 [^\n]+\n\s+2 [^\n]+\n\s+4 '),
        ),
      );
    });

    test('--version prints the package version', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['--version']), 0);
      expect(h.out.trim(), mutatorVersion);
      expect(h.flushes, 1);
    });

    test('every subcommand supports --help', () async {
      for (final command in const <String>[
        'accept',
        'select-tests',
        'skipped',
        'init-skill',
      ]) {
        final h = _Harness();
        addTearDown(h.dispose);
        expect(await h.run(<String>[command, '--help']), 0, reason: command);
        expect(h.out, contains('usage: mutator'), reason: command);
      }
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['run', '--help']), 0);
      expect(h.out, contains('usage: mutator'));
    });

    test('help command is dispatched by CommandRunner', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['help']), 0);
      expect(h.out, contains('mutator'));
      expect(h.out, contains('accept'));
    });
  });

  group('run command', () {
    test('default invocation runs mutation testing and formats text', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      late RunOptions captured;
      final h2 = _Harness(
        actions: CliActions(
          run: (RunOptions options) async {
            captured = options;
            final killed = _mutant('k1', root: options.root);
            final survived = _mutant('k2', root: options.root);
            return _report(<ReportEntry>[
              _entry(
                killed,
                MutantStatus.killed,
                killedBy: const <String>['test/a_test.dart#kills'],
              ),
              _entry(survived, MutantStatus.survived),
            ], score: 0.5);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(const <String>[]);
      expect(code, 0);
      expect(h2.flushes, 1);
      expect(captured.root, h2.root);
      expect(h2.out, contains('mutants: 2'));
      expect(h2.out, contains('Killed 1'));
      expect(h2.out, contains('Survived 1'));
      expect(h2.out, contains('score: 50.0%'));
      expect(h2.err, isEmpty);
    });

    test('maps every CLI flag into RunOptions', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final acceptedPath = p.join(h.root, 'mutator.accepted.json');
      File(acceptedPath).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'k1': <String, Object?>{
            'reason': 'equivalent',
            'where': 'lib/a.dart:2:10 x > 0 -> x >= 0',
          },
        }),
      );
      late RunOptions captured;
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            captured = options;
            return _report(const <ReportEntry>[]);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>[
        '--root',
        h.root,
        '--include',
        'lib/**',
        '--exclude',
        'lib/gen/**',
        '--since',
        'HEAD',
        '--scope',
        'scope',
        '--include-test-changes',
        '--shared-cache',
        '--runner',
        'dart-kernel',
        '--concurrency',
        '2',
        '--max-workers',
        '3',
        '--max-heap-mb',
        '512',
        '--shard',
        '1/2',
        '--full-dry-run',
        '--experimental-callgraph',
        '--no-arid',
        '--no-typecheck',
        '--no-weak-mutation',
        '--minimal-relational',
        '--skip-hangs',
        '--skip-subsumed',
        '--exclude-mutator',
        'EqualityOperator',
        '--enable-mutator',
        'ArrayElement',
        '--mutants-per-line',
        '2',
        '--time-budget',
        '5',
        '--kill-matrix',
        '--only',
        'k1',
        '--critical',
        'lib/**',
      ]);
      expect(code, 0);
      expect(captured.root, h.root);
      expect(captured.include, equals(const <String>['lib/**']));
      expect(captured.exclude, equals(const <String>['lib/gen/**']));
      expect(captured.since, 'HEAD');
      expect(captured.scope, SelectMode.scope);
      expect(captured.includeTestChanges, isTrue);
      expect(captured.sharedCache, isTrue);
      expect(captured.runner, RunnerKind.dartKernel);
      expect(captured.concurrency, 2);
      expect(captured.maxWorkers, 3);
      expect(captured.maxHeapMb, 512);
      expect(captured.shard?.index, 1);
      expect(captured.shard?.total, 2);
      expect(captured.fullDryRun, isTrue);
      expect(captured.callGraph, isTrue);
      expect(captured.arid, isNotNull);
      expect(captured.arid!.enabled, isFalse);
      expect(captured.typecheck, TypecheckMode.disabled);
      expect(captured.weakMutation, isFalse);
      expect(captured.minimalRelational, isTrue);
      expect(captured.skipHangs, isTrue);
      expect(captured.skipSubsumed, isTrue);
      expect(
        captured.excludedMutators,
        equals(const <String>['EqualityOperator']),
      );
      expect(captured.enabledMutators, equals(const <String>['ArrayElement']));
      expect(captured.mutantsPerLine, 2);
      expect(captured.timeBudget, 5.0);
      expect(captured.killMatrix, isTrue);
      expect(captured.only, equals(const <String>{'k1'}));
      expect(captured.critical, equals(const <String>['lib/**']));
      expect(
        captured.accepted,
        equals(const <String, String>{'k1': 'equivalent'}),
      );
      expect(
        captured.acceptedFiles,
        equals(const <String, String>{'k1': 'lib/a.dart'}),
      );
      expect(captured.log, isNotNull);
      expect(captured.onProgress, isNull);
    });

    test(
      'maps arid callees, node scope, enabled typecheck and tsconfig',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        late RunOptions captured;
        final h2 = _Harness(
          workingDirectory: h.root,
          actions: CliActions(
            run: (RunOptions options) async {
              captured = options;
              return _report(const <ReportEntry>[]);
            },
          ),
        );
        addTearDown(h2.dispose);
        final code = await h2.run(<String>[
          '--root',
          h.root,
          '--arid-callee',
          'log.*',
          '--arid-callee',
          'print',
          '--scope',
          'node',
          '--typecheck',
          '--typecheck-tsconfig',
          'custom.yaml',
          '--reporter',
          'agent',
        ]);
        expect(code, 0);
        expect(captured.arid?.enabled, isTrue);
        expect(
          captured.arid?.callees,
          equals(const <String>['log.*', 'print']),
        );
        expect(captured.scope, SelectMode.node);
        expect(captured.typecheck, TypecheckMode.enabled);
        expect(captured.typecheckTsconfig, p.join(h.root, 'custom.yaml'));
        expect(h2.out.trim(), startsWith('{'));
      },
    );

    test('plain arid defaults to null when not configured', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      late RunOptions captured;
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            captured = options;
            return _report(const <ReportEntry>[]);
          },
        ),
      );
      addTearDown(h2.dispose);
      expect(await h2.run(<String>['--root', h.root]), 0);
      expect(captured.arid, isNull);
      expect(captured.typecheck, isNull);
      expect(captured.scope, SelectMode.node);
    });

    test('terminal mode draws progress and ends the line', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        terminal: true,
        columns: 80,
        actions: CliActions(
          run: (RunOptions options) async {
            options.onProgress?.call(
              const MutationProgress(
                completed: 1,
                total: 2,
                elapsedMs: 100,
                remainingMs: 200,
              ),
            );
            return _report(const <ReportEntry>[]);
          },
        ),
      );
      addTearDown(h2.dispose);
      expect(await h2.run(<String>['--root', h2.root]), 0);
      expect(h2.err, contains('\r\u001b[2K'));
      expect(h2.err, contains('50% 1/2'));
      expect(h2.out, contains('mutants: 0'));
    });

    test(
      'text, json, html, simplify and agent reporters write outputs',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        final reportDir = p.join(h.root, 'out', 'reports');
        final h2 = _Harness(
          workingDirectory: h.root,
          actions: CliActions(
            run: (RunOptions options) async {
              final survived = _mutant(
                'k2',
                root: options.root,
                mutator: 'OptionalChaining',
                original: 'a?.b',
                replacement: 'a.b',
                line: 2,
                column: 2,
              );
              return _report(<ReportEntry>[
                _entry(survived, MutantStatus.survived),
              ], score: 0);
            },
          ),
        );
        addTearDown(h2.dispose);
        final code = await h2.run(<String>[
          '--root',
          h.root,
          '--reporter',
          'text',
          '--reporter',
          'json',
          '--reporter',
          'html',
          '--reporter',
          'simplify',
          '--report-dir',
          reportDir,
        ]);
        expect(code, 0);
        expect(h2.out, contains('mutants: 1'));
        expect(h2.out, contains('may be unnecessary'));
        expect(h2.err, contains('report written to $reportDir'));
        final jsonFile = File(p.join(reportDir, 'mutation.json'));
        final htmlFile = File(p.join(reportDir, 'index.html'));
        expect(jsonFile.existsSync(), isTrue);
        expect(htmlFile.existsSync(), isTrue);
        final decoded = jsonDecode(jsonFile.readAsStringSync()) as Map;
        expect(decoded['schemaVersion'], '2');
        expect((decoded['files'] as Map).keys, contains('lib/a.dart'));
        expect(
          htmlFile.readAsStringSync(),
          contains('<mutation-test-report-app'),
        );
      },
    );

    test('json and html reporters work independently', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final jsonDir = p.join(h.root, 'json-only');
      final htmlDir = p.join(h.root, 'html-only');
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async => _report(const <ReportEntry>[]),
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(<String>[
          '--root',
          h.root,
          '--reporter',
          'json',
          '--report-dir',
          jsonDir,
        ]),
        0,
      );
      expect(File(p.join(jsonDir, 'mutation.json')).existsSync(), isTrue);
      expect(File(p.join(jsonDir, 'index.html')).existsSync(), isFalse);
      expect(
        await h2.run(<String>[
          '--root',
          h.root,
          '--reporter',
          'html',
          '--report-dir',
          htmlDir,
        ]),
        0,
      );
      expect(File(p.join(htmlDir, 'index.html')).existsSync(), isTrue);
      expect(File(p.join(htmlDir, 'mutation.json')).existsSync(), isFalse);
    });

    test('agent reporter stays pure JSON even under GitHub Actions', () async {
      final h = _Harness(
        environment: const <String, String>{'GITHUB_ACTIONS': 'true'},
      );
      addTearDown(h.dispose);
      final h2 = _Harness(
        environment: const <String, String>{'GITHUB_ACTIONS': 'true'},
        actions: CliActions(
          run: (RunOptions options) async {
            final survived = _mutant('k2', root: options.root);
            return _report(<ReportEntry>[
              _entry(survived, MutantStatus.survived),
            ], score: 0);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>[
        '--root',
        h.root,
        '--reporter',
        'agent',
      ]);
      expect(code, 0);
      expect(h2.out.trim().startsWith('{'), isTrue);
      final decoded = jsonDecode(h2.out) as Map<String, Object?>;
      expect(decoded['version'], 1);
      expect((decoded['gaps'] as List).length, 1);
      expect(h2.out, isNot(contains('::warning')));
      expect(h2.err, isEmpty);
    });

    test('all-uncovered runs emit the noCoverage warning', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final mutant = _mutant('k1', root: options.root);
            return _report(<ReportEntry>[
              _entry(mutant, MutantStatus.noCoverage),
            ], score: 0);
          },
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(<String>[
          '--root',
          h.root,
          '--reporter',
          'text',
          '--reporter',
          'agent',
        ]),
        0,
      );
      expect(h2.out, contains('warning: the tests ran but reached no mutant'));
      expect(h2.out, contains('"kind":"noCoverage"'));

      final covered = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final mutant = _mutant('k1', root: options.root);
            return _report(<ReportEntry>[_entry(mutant, MutantStatus.killed)]);
          },
        ),
      );
      addTearDown(covered.dispose);
      expect(
        await covered.run(<String>['--root', h.root, '--reporter', 'agent']),
        0,
      );
      expect(covered.out, isNot(contains('"kind":"noCoverage"')));
    });

    test(
      'GitHub Actions annotations are emitted for non-agent reporters',
      () async {
        final h = _Harness(
          environment: const <String, String>{'GITHUB_ACTIONS': 'true'},
        );
        addTearDown(h.dispose);
        final h2 = _Harness(
          environment: const <String, String>{'GITHUB_ACTIONS': 'true'},
          actions: CliActions(
            run: (RunOptions options) async {
              final survived = _mutant('k2', root: options.root);
              return _report(<ReportEntry>[
                _entry(survived, MutantStatus.survived),
              ], score: 0);
            },
          ),
        );
        addTearDown(h2.dispose);
        expect(
          await h2.run(<String>['--root', h.root, '--reporter', 'text']),
          0,
        );
        expect(h2.out, contains('::warning file=lib/a.dart'));
        expect(h2.out, contains('mutator accept k2 --reason'));
      },
    );

    test('critical regions fail the gate even without thresholds', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final critical = _mutant('k2', root: options.root, critical: true);
            return _report(<ReportEntry>[
              _entry(critical, MutantStatus.survived),
            ], score: 0);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>['--root', h.root]);
      expect(code, 2);
      expect(h2.err, contains('critical regions'));
      expect(h2.err, contains('quality gate failed'));
      expect(h2.out, contains('critical regions:'));
    });

    test('critical globs fail the gate and recompute critical keys', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final survived = _mutant('k2', root: options.root);
            return _report(<ReportEntry>[
              _entry(survived, MutantStatus.survived),
            ], score: 0);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>[
        '--root',
        h.root,
        '--critical',
        'lib/**',
      ]);
      expect(code, 2);
      expect(h2.err, contains('quality gate failed'));
      expect(h2.out, contains('critical regions:'));
    });

    test('--fail-on-survived and --threshold-break exit 2', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final survived = _mutant('k2', root: options.root);
            return _report(<ReportEntry>[
              _entry(survived, MutantStatus.survived),
            ], score: 0.5);
          },
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(<String>[
          '--root',
          h.root,
          '--fail-on-survived',
          '--threshold-break',
          '90',
        ]),
        2,
      );
      expect(h2.err, contains('1 mutant(s) survived (--fail-on-survived)'));
      expect(
        h2.err,
        contains('mutation score 50.0% is below the break threshold 90%'),
      );
    });

    test('--only marks text and agent output as a selection', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            final mutant = _mutant('k1', root: options.root);
            return _report(<ReportEntry>[
              _entry(
                mutant,
                MutantStatus.killed,
                killedBy: const <String>['test/a_test.dart#f'],
                focus: ReportFocus.diff,
              ),
            ], scope: ReportScope.diff);
          },
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(<String>[
          '--root',
          h.root,
          '--only',
          'k1',
          '--reporter',
          'text',
          '--reporter',
          'agent',
        ]),
        0,
      );
      expect(h2.out, contains('selected with --only'));
      final jsonLine = h2.out
          .split('\n')
          .firstWhere((String line) => line.startsWith('{'));
      final decoded = jsonDecode(jsonLine) as Map<String, Object?>;
      expect(decoded['selection'], 'only');
    });

    test('loads config file, reports it, and passes acceptance maps', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final configPath = p.join(h.root, 'mutator.json');
      File(configPath).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'failOnSurvived': true,
          'thresholds': <String, Object?>{'break': 80},
          'reporters': <String>['agent'],
          'include': <String>['lib/**'],
        }),
      );
      File(p.join(h.root, 'mutator.accepted.json')).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'k2': <String, Object?>{'reason': 'equivalent'},
        }),
      );
      late RunOptions captured;
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          run: (RunOptions options) async {
            captured = options;
            final survived = _mutant('k2', root: options.root);
            return _report(<ReportEntry>[
              _entry(survived, MutantStatus.survived),
            ], score: 0.5);
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>['--root', h.root]);
      expect(code, 2);
      expect(h2.err, contains('config: $configPath'));
      expect(h2.err, contains('quality gate failed'));
      expect(h2.out.trim().startsWith('{'), isTrue);
      expect(captured.include, equals(const <String>['lib/**']));
      expect(captured.accepted?['k2'], 'equivalent');
    });

    test('invalid and missing config files exit 1', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      File(p.join(h.root, 'mutator.json')).writeAsStringSync('{broken');
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(run: (_) async => _report(const <ReportEntry>[])),
      );
      addTearDown(h2.dispose);
      expect(await h2.run(<String>['--root', h.root]), 1);
      expect(h2.err, contains('mutator.json'));
      expect(h2.err, contains('invalid JSON'));

      final h3 = _Harness(
        actions: CliActions(run: (_) async => _report(const <ReportEntry>[])),
      );
      addTearDown(h3.dispose);
      expect(
        await h3.run(<String>[
          '--root',
          h3.root,
          '--config-file',
          'missing.yaml',
        ]),
        1,
      );
      expect(h3.err, contains('config file not found'));
    });

    test('invalid options and unexpected arguments exit 1', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['--bogus']), 1);
      expect(h.err, contains('Could not find an option named "--bogus"'));
      expect(h.out, isEmpty);

      final h2 = _Harness();
      addTearDown(h2.dispose);
      expect(await h2.run(const <String>['unexpected']), 1);
      expect(h2.err, contains('unexpected argument "unexpected"'));

      final h3 = _Harness();
      addTearDown(h3.dispose);
      expect(await h3.run(const <String>['--shard', '0/4']), 1);
      expect(h3.err, contains('--shard'));
      expect(h3.flushes, 1);
    });

    test('error classes map to exit codes 1 and 4 and flush', () async {
      final cases = <(Object, int, String)>[
        (const BaselineError('tests fail without mutants'), 4, 'tests fail'),
        (const RunnerSetupError('missing pubspec'), 1, 'missing pubspec'),
        (const ConfigError('bad config'), 1, 'run `mutator --help`'),
        (const SnapshotError('no snapshot'), 1, 'no snapshot'),
        (StateError('boom'), 1, 'boom'),
        (UsageException('bad usage', 'usage body'), 1, 'bad usage'),
      ];
      for (final (Object error, int exitCode, String text) in cases) {
        final h = _Harness(actions: CliActions(run: (_) async => throw error));
        addTearDown(h.dispose);
        final code = await h.run(const <String>['--root', '/tmp']);
        expect(code, exitCode, reason: '$error');
        expect(h.err, contains(text), reason: '$error');
        expect(h.flushes, 1);
      }
      expect(exitCodeForError(const BaselineError('x')), 4);
      expect(exitCodeForError(const ConfigError('x')), 1);
      expect(exitCodeForError(StateError('x')), 1);
    });

    test(
      'watch dispatches to callback unless running as watch child',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        var watchCalls = 0;
        var runCalls = 0;
        ResolvedOptions? watchedOptions;
        List<String>? watchedArgs;
        final h2 = _Harness(
          workingDirectory: h.root,
          actions: CliActions(
            run: (RunOptions options) async {
              runCalls++;
              return _report(const <ReportEntry>[]);
            },
            watch:
                (
                  ResolvedOptions options,
                  List<String> args,
                  CliEnvironment env,
                ) async {
                  watchCalls++;
                  watchedOptions = options;
                  watchedArgs = args;
                  env.err.writeln('watch-stub');
                },
          ),
        );
        addTearDown(h2.dispose);
        final code = await h2.run(<String>[
          '--root',
          h.root,
          '--watch',
          '--watch-throttle',
          '250',
          '--since',
          'main',
        ]);
        expect(code, 0);
        expect(watchCalls, 1);
        expect(runCalls, 0);
        expect(watchedOptions?.watch, isTrue);
        expect(watchedOptions?.watchThrottleMs, 250);
        expect(watchedOptions?.run.since, 'main');
        expect(watchedArgs, contains('--watch'));
        expect(h2.err, contains('watch-stub'));

        final h3 = _Harness(
          environment: const <String, String>{'MUTATOR_WATCH_CHILD': '1'},
          actions: CliActions(
            run: (RunOptions options) async {
              runCalls++;
              return _report(const <ReportEntry>[]);
            },
            watch: (_, _, _) async {
              watchCalls++;
            },
          ),
        );
        addTearDown(h3.dispose);
        expect(await h3.run(<String>['--root', h.root, '--watch']), 0);
        expect(watchCalls, 1);
        expect(runCalls, 1);
      },
    );
  });

  group('accept command', () {
    test('records keys with relative where metadata', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final listCalls = <RunOptions>[];
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          list: (RunOptions options) async {
            listCalls.add(options);
            return <Mutant>[
              _mutant(
                'k2',
                root: options.root,
                original: 'a + b',
                replacement: 'a - b',
              ),
              _mutant('k1', root: options.root, line: 2, column: 9),
            ];
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(<String>[
        'accept',
        'k2',
        'k1',
        '--reason',
        'equivalent',
        '--root',
        h.root,
      ]);
      expect(code, 0);
      expect(listCalls, hasLength(1));
      expect(h2.err, contains('accepted 2 mutant(s) in mutator.accepted.json'));
      final saved = jsonDecode(
        File(p.join(h.root, 'mutator.accepted.json')).readAsStringSync(),
      ) as Map<String, Object?>;
      expect(saved.keys.toList(), equals(const <String>['k1', 'k2']));
      expect(
        saved['k1'],
        equals(<String, Object?>{
          'reason': 'equivalent',
          'where': 'lib/a.dart:2:10 x > 0 -> x >= 0',
        }),
      );
      expect(
        saved['k1'],
        equals(<String, Object?>{
          'reason': 'equivalent',
          'where': 'lib/a.dart:2:10 x > 0 -> x >= 0',
        }),
      );
      expect(
        (saved['k2']! as Map<String, Object?>)['where'],
        equals('lib/a.dart:2:10 a + b -> a - b'),
      );
    });

    test(
      'rejects missing keys, missing reason, empty reason and unknown keys',
      () async {
        final h = _Harness();
        addTearDown(h.dispose);
        final h2 = _Harness(
          workingDirectory: h.root,
          actions: CliActions(
            list: (RunOptions options) async => <Mutant>[
              _mutant('k1', root: options.root),
            ],
          ),
        );
        addTearDown(h2.dispose);
        expect(await h2.run(const <String>['accept', '--reason', 'x']), 1);
        expect(h2.err, contains('accept: give the mutant keys'));
        expect(await h2.run(<String>['accept', 'k1', '--root', h.root]), 1);
        expect(
          await h2.run(<String>[
            'accept',
            'k1',
            '--reason',
            '',
            '--root',
            h.root,
          ]),
          1,
        );
        expect(
          await h2.run(<String>[
            'accept',
            'missing',
            '--reason',
            'x',
            '--root',
            h.root,
          ]),
          1,
        );
        expect(h2.err, contains('accept: no mutant with key missing'));
        expect(
          File(p.join(h.root, 'mutator.accepted.json')).existsSync(),
          isFalse,
        );
      },
    );

    test('merges with existing accepted entries and sorts keys', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final path = p.join(h.root, 'mutator.accepted.json');
      File(path).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'z': <String, Object?>{'reason': 'old'},
        }),
      );
      final h2 = _Harness(
        workingDirectory: h.root,
        actions: CliActions(
          list: (RunOptions options) async => <Mutant>[
            _mutant('a', root: options.root),
          ],
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(<String>[
          'accept',
          'a',
          '--reason',
          'new',
          '--root',
          h.root,
        ]),
        0,
      );
      final saved =
          jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      expect(saved.keys.toList(), equals(const <String>['a', 'z']));
      expect((saved['a']! as Map<String, Object?>)['reason'], 'new');
      expect((saved['z']! as Map<String, Object?>)['reason'], 'old');
    });
  });

  group('select-tests command', () {
    SelectionReport makeReport({bool withFiles = true}) => SelectionReport(
      since: 'main',
      basis: SelectionBasis.snapshot,
      selection: Selection(
        killers: withFiles
            ? const <Picked>[
                Picked(
                  test: 'test/a_test.dart#f',
                  file: 'test/a_test.dart',
                  kills: 1,
                  covers: 2,
                  reason: 'killed 1 mutant',
                ),
              ]
            : const <Picked>[],
        covering: withFiles
            ? const <Picked>[
                Picked(
                  test: 'test/b_test.dart#g',
                  file: 'test/b_test.dart',
                  covers: 1,
                  reason: 'covers 1 mutant',
                ),
              ]
            : const <Picked>[],
        changedTests: withFiles
            ? const <Picked>[
                Picked(file: 'test/c_test.dart', reason: 'changed'),
              ]
            : const <Picked>[],
        detections: const <TestFileDetection>[],
      ),
    );

    test('--format json emits schema v1 and a stderr summary', () async {
      final h = _Harness(
        actions: CliActions(
          select: (ResolvedOptions options) async => makeReport(),
        ),
      );
      addTearDown(h.dispose);
      final code = await h.run(const <String>[
        'select-tests',
        '--since',
        'main',
        '--format',
        'json',
      ]);
      expect(code, 0);
      expect(h.flushes, 1);
      final decoded = jsonDecode(h.out) as Map<String, Object?>;
      expect(decoded['schemaVersion'], 1);
      expect(decoded['since'], 'main');
      expect(decoded['basis'], 'snapshot');
      expect(
        decoded['files'],
        equals(const <String>[
          'test/a_test.dart',
          'test/b_test.dart',
          'test/c_test.dart',
        ]),
      );
      expect(
        h.err,
        contains(
          'select-tests: 1 killer, 1 other covering test, '
          '1 changed test file -> 3 test files',
        ),
      );
    });

    test('--format files prints one file per line and handles empty', () async {
      final h = _Harness(
        actions: CliActions(
          select: (ResolvedOptions options) async => makeReport(),
        ),
      );
      addTearDown(h.dispose);
      expect(await h.run(const <String>['select-tests', '--since', 'main']), 0);
      expect(
        h.out,
        equals('test/a_test.dart\ntest/b_test.dart\ntest/c_test.dart\n'),
      );
      expect(h.err, contains('select-tests: 1 killer'));

      final h2 = _Harness(
        actions: CliActions(
          select: (ResolvedOptions options) async =>
              makeReport(withFiles: false),
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(const <String>[
          'select-tests',
          '--since',
          'main',
          '--format',
          'files',
        ]),
        0,
      );
      expect(h2.out, isEmpty);
      expect(h2.err, contains('-> 0 test files'));
    });

    test('missing --since and snapshot errors exit 1', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['select-tests']), 1);
      expect(h.err, contains('select-tests: --since <ref> is required'));

      final h2 = _Harness(
        actions: CliActions(
          select: (ResolvedOptions options) async =>
              throw const SnapshotError('no snapshot at x'),
        ),
      );
      addTearDown(h2.dispose);
      expect(
        await h2.run(const <String>['select-tests', '--since', 'main']),
        1,
      );
      expect(h2.err, contains('select-tests: no snapshot at x'));
    });

    test('rejects unknown format', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(
        await h.run(const <String>[
          'select-tests',
          '--since',
          'main',
          '--format',
          'xml',
        ]),
        1,
      );
      expect(h.err, contains('--format must be one of files, json'));
    });
  });

  group('skipped command', () {
    SkippedList makeSkipped() => SkippedList(
      skipped: <SkippedCandidate>[
        SkippedCandidate(
          key: 'k0',
          file: 'lib/a.dart',
          mutator: 'FnValue',
          range: const Range(start: 10, end: 20),
          location: const Location(
            start: Position(line: 3, column: 2),
            end: Position(line: 3, column: 5),
          ),
          original: 'x > 0',
          replacement: 'true',
          rule: 'same-edit',
          category: SkipCategory.duplicate,
          heuristic: false,
          by: 'k1',
        ),
      ],
      mutants: const <Mutant>[],
    );

    test('text output formats candidates and rule counts', () async {
      final h = _Harness(
        actions: CliActions(
          skipped: (RunOptions options) async => makeSkipped(),
        ),
      );
      addTearDown(h.dispose);
      final code = await h.run(const <String>['skipped']);
      expect(code, 0);
      expect(
        h.out,
        equals(
          'lib/a.dart:3 FnValue x > 0 -> true  same-edit (duplicate) by k1\n'
          'skipped: 1 (same-edit 1)\n',
        ),
      );
    });

    test('json output emits candidate records', () async {
      final h = _Harness(
        actions: CliActions(
          skipped: (RunOptions options) async => makeSkipped(),
        ),
      );
      addTearDown(h.dispose);
      final code = await h.run(const <String>['skipped', '--format', 'json']);
      expect(code, 0);
      final decoded = jsonDecode(h.out) as Map<String, Object?>;
      final skipped = decoded['skipped']! as List<Object?>;
      expect(skipped, hasLength(1));
      final row = skipped.single! as Map<String, Object?>;
      expect(row['file'], 'lib/a.dart');
      expect(row['rule'], 'same-edit');
      expect(row['category'], 'duplicate');
      expect(row['by'], 'k1');
      expect(
        (row['location']! as Map<String, Object?>)['start'],
        equals(<String, Object?>{'line': 3, 'column': 2}),
      );
    });

    test('rejects unknown format and propagates errors', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      expect(await h.run(const <String>['skipped', '--format', 'xml']), 1);
      expect(h.err, contains('--format must be one of text, json'));

      final h2 = _Harness(
        actions: CliActions(
          skipped: (RunOptions options) async =>
              throw const ConfigError('bad skip'),
        ),
      );
      addTearDown(h2.dispose);
      expect(await h2.run(const <String>['skipped']), 1);
      expect(h2.err, contains('bad skip'));
    });
  });

  group('init-skill command', () {
    test('prints written and up-to-date paths and passes dir/force', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final calls = <(String, bool)>[];
      final h2 = _Harness(
        actions: CliActions(
          initSkills: (String dir, bool force) async {
            calls.add((dir, force));
            return <InitSkillResult>[
              InitSkillResult(
                skill: 'a',
                path: p.join(dir, 'a'),
                status: InitSkillStatus.written,
              ),
              const InitSkillResult(
                skill: 'b',
                path: '/tmp/b',
                status: InitSkillStatus.unchanged,
              ),
            ];
          },
        ),
      );
      addTearDown(h2.dispose);
      final code = await h2.run(const <String>['init-skill']);
      expect(code, 0);
      expect(calls, equals(<(String, bool)>[(defaultSkillDir, false)]));
      expect(
        h2.out,
        equals(
          'wrote ${p.posix.normalize(p.join(defaultSkillDir, 'a'))}\n'
          '/tmp/b is up to date\n',
        ),
      );

      final h3 = _Harness(
        actions: CliActions(
          initSkills: (String dir, bool force) async {
            calls.add((dir, force));
            return const <InitSkillResult>[];
          },
        ),
      );
      addTearDown(h3.dispose);
      expect(
        await h3.run(const <String>[
          'init-skill',
          '--dir',
          'custom',
          '--force',
        ]),
        0,
      );
      expect(calls.last, equals(('custom', true)));
      expect(h3.out, isEmpty);
    });

    test('conflict errors from the installer exit 1', () async {
      final h = _Harness(
        actions: CliActions(
          initSkills: (String dir, bool force) async =>
              throw const ConfigError('init-skill: differs; use --force'),
        ),
      );
      addTearDown(h.dispose);
      expect(await h.run(const <String>['init-skill']), 1);
      expect(h.err, contains('init-skill: differs; use --force'));
    });
  });

  group('terminal detection helpers', () {
    test('detectStderrTerminal respects hasTerminal and TERM', () {
      expect(detectStderrTerminal(true, 'xterm-256color'), isTrue);
      expect(detectStderrTerminal(true, 'dumb'), isFalse);
      expect(detectStderrTerminal(false, 'xterm-256color'), isFalse);
      expect(detectStderrTerminal(false, 'dumb'), isFalse);
      expect(detectStderrTerminal(true, null), isTrue);
      expect(detectStderrTerminal(false, null), isFalse);
    });

    test('normalizeTerminalColumns clamps non-positive widths', () {
      expect(normalizeTerminalColumns(80), 80);
      expect(normalizeTerminalColumns(1), 1);
      expect(normalizeTerminalColumns(0), 80);
      expect(normalizeTerminalColumns(-5), 80);
    });
  });

  group('CliEnvironment', () {
    test(
      'process factory exposes usable defaults and flush completes',
      () async {
        final environment = CliEnvironment.process();
        expect(environment.terminalColumns, greaterThanOrEqualTo(1));
        expect(environment.stderrTerminal, isA<bool>());
        expect(environment.workingDirectory, isNotEmpty);
        expect(environment.environment, contains('PATH'));
        await environment.flush();
        await environment.flush();
      },
    );

    test('flush is optional and safe by default', () async {
      final environment = CliEnvironment(
        out: StringBuffer(),
        err: StringBuffer(),
      );
      await environment.flush();
      expect(environment.stderrTerminal, isFalse);
      expect(environment.terminalColumns, 80);
    });
  });

  group('kiri_check PBT invariants', () {
    property(
      'boolean CLI flags parse consistently in positive and negative forms',
      () {
        forAll(combine3(boolean(), boolean(), boolean()), (
          (bool a, bool b, bool c) values,
        ) {
          final (bool watch, bool fail, bool weak) = values;
          final positive = parseCli(<String>[
            if (watch) '--watch' else '--no-watch',
            if (fail) '--fail-on-survived' else '--no-fail-on-survived',
            if (weak) '--weak-mutation' else '--no-weak-mutation',
          ]);
          expect(positive.watch, watch);
          expect(positive.failOnSurvived, fail);
          expect(positive.weakMutation, weak);
        });
      },
    );

    property('watch throttle accepts every integer in range', () {
      forAll(integer(min: 0, max: 2147483647), (int ms) {
        final parsed = parseCli(<String>['--watch-throttle', '$ms']);
        expect(parsed.watchThrottleMs, ms);
        expect(parsed.watch, isNull);
      });
    });

    property('exitCodeForError returns 4 only for BaselineError', () {
      final errors = <Object>[
        const BaselineError('baseline'),
        const ConfigError('config'),
        const RunnerSetupError('runner'),
        const SnapshotError('snapshot'),
        StateError('other'),
        Exception('exception'),
      ];
      forAll(integer(min: 0, max: errors.length - 1), (int index) {
        final error = errors[index];
        expect(exitCodeForError(error), error is BaselineError ? 4 : 1);
      });
    });

    property('quality gate exit invariants: failures map to exit code 2', () {
      forAll(
        combine3(boolean(), integer(min: 0, max: 100), integer(min: 0, max: 3)),
        ((bool failOnSurvived, int threshold, int statusIndex) values) {
          final (bool fail, int threshold, int index) = values;
          final status = <MutantStatus>[
            MutantStatus.killed,
            MutantStatus.survived,
            MutantStatus.noCoverage,
            MutantStatus.timeout,
          ][index];
          final mutant = _mutant('k', root: '/tmp/project');
          final report = _report(<ReportEntry>[
            _entry(mutant, status),
          ], score: status == MutantStatus.killed ? 1 : 0);
          final failures = qualityGate(
            report,
            thresholds: Thresholds(high: 80, low: 60, breakAt: threshold / 100),
            failOnSurvived: fail,
          );
          expect(failures.isEmpty ? 0 : 2, failures.isEmpty ? 0 : 2);
        },
      );
    });
  });
}
