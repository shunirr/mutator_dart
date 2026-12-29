import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/core/ci_shard.dart' as ci;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart'
    show RunnerKind, Shard, TypecheckMode;
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

String _dartExe() {
  final exe = Platform.resolvedExecutable;
  return p.basenameWithoutExtension(exe).toLowerCase() == 'dart' ? exe : 'dart';
}

String _cliScript() => p.join(Directory.current.path, 'bin', 'mutator.dart');

Future<void> _copyDir(String src, String dst) async {
  await Directory(dst).create(recursive: true);
  await for (final entity in Directory(src).list(followLinks: false)) {
    final base = p.basename(entity.path);
    final target = p.join(dst, base);
    if (entity is Directory) {
      await _copyDir(entity.path, target);
    } else if (entity is File) {
      await entity.copy(target);
    }
  }
}

Future<void> _pubGet(String dir) async {
  var result = await Process.run(_dartExe(), const <String>[
    'pub',
    'get',
    '--offline',
  ], workingDirectory: dir);
  if (result.exitCode != 0) {
    result = await Process.run(_dartExe(), const <String>[
      'pub',
      'get',
    ], workingDirectory: dir);
  }
  expect(
    result.exitCode,
    0,
    reason: 'dart pub get failed in $dir:\n${result.stdout}\n${result.stderr}',
  );
}

Future<ProcessResult> _cli(
  List<String> args, {
  String? cwd,
  Map<String, String>? environment,
}) => Process.run(
  _dartExe(),
  <String>[_cliScript(), ...args],
  workingDirectory: cwd ?? Directory.current.path,
  environment: <String, String>{...Platform.environment, ...?environment},
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<ProcessResult> _git(String dir, List<String> args) => Process.run(
  'git',
  <String>[
    '-c',
    'user.name=Test',
    '-c',
    'user.email=test@example.com',
    ...args,
  ],
  workingDirectory: dir,
  stdoutEncoding: utf8,
  stderrEncoding: utf8,
);

Future<void> _initGitRepo(String dir) async {
  expect((await _git(dir, const <String>['init'])).exitCode, 0);
  File(p.join(dir, '.gitignore')).writeAsStringSync('.dart_tool/\n.mutator/\n');
  expect((await _git(dir, const <String>['add', '.'])).exitCode, 0);
  expect(
    (await _git(dir, const <String>['commit', '-m', 'baseline'])).exitCode,
    0,
  );
}

Future<void> _writeProject(String dir, {required bool full}) async {
  Directory(p.join(dir, 'lib')).createSync(recursive: true);
  Directory(p.join(dir, 'test')).createSync(recursive: true);
  File(p.join(dir, 'pubspec.yaml')).writeAsStringSync('''
name: calc_pkg
description: Hermetic mutation CLI fixture package.
version: 0.1.0
publish_to: none

environment:
  sdk: '>=3.8.0 <4.0.0'

dev_dependencies:
  test: ^1.25.0
''');
  if (full) {
    File(p.join(dir, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;

bool isAboveZero(int x) => x > 0;

String greeting() => 'hello';

int uncovered(int x) => x * 2;
''');
    File(p.join(dir, 'test', 'calc_test.dart')).writeAsStringSync('''
// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/calc.dart';

void main() {
  test('add adds', () {
    expect(add(1, 2), 3);
  });

  test('add also adds', () {
    expect(add(4, 5), 9);
  });

  test('isAboveZero checks sign', () {
    expect(isAboveZero(1), isTrue);
    expect(isAboveZero(-1), isFalse);
  });

  test('greeting says hello', () {
    expect(greeting(), 'hello');
  });
}
''');
  } else {
    File(p.join(dir, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;
''');
    File(p.join(dir, 'test', 'calc_test.dart')).writeAsStringSync('''
// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/calc.dart';

void main() {
  test('add adds', () {
    expect(add(1, 2), 3);
  });
}
''');
  }
}

RunOptions _options(
  String root, {
  TypecheckMode typecheck = TypecheckMode.disabled,
  bool killMatrix = false,
  int? mutantsPerLine,
  double? timeBudget,
  String? since,
  Shard? shard,
  Set<String>? only,
}) => RunOptions(
  root: root,
  typecheck: typecheck,
  concurrency: 1,
  killMatrix: killMatrix,
  mutantsPerLine: mutantsPerLine,
  timeBudget: timeBudget,
  since: since,
  shard: shard,
  only: only,
);

void main() {
  if (_mutationSwitching) {
    test(
      'skipped during self-hosted mutation run',
      () {},
      skip: 'heavy subprocess test',
    );
    return;
  }
  late Directory templates;
  late String fullTemplate;
  late String smallTemplate;
  var counter = 0;

  Future<String> copyTemplate(String template) async {
    final dir = await Directory.systemTemp.createTemp('mutator_run_test_');
    addTearDown(() async {
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    });
    final target = p.join(dir.path, 'pkg_${counter++}');
    await _copyDir(template, target);
    return target;
  }

  setUpAll(() async {
    templates = await Directory.systemTemp.createTemp('mutator_run_templates_');
    fullTemplate = p.join(templates.path, 'full');
    smallTemplate = p.join(templates.path, 'small');
    await _writeProject(fullTemplate, full: true);
    await _writeProject(smallTemplate, full: false);
    await _pubGet(fullTemplate);
    await _pubGet(smallTemplate);
  });

  tearDownAll(() async {
    if (templates.existsSync()) {
      await templates.delete(recursive: true);
    }
  });

  group('list commands', () {
    test(
      'listMutants and listSkipped inspect production without running tests',
      () async {
        final root = await copyTemplate(fullTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        expect(mutants, isNotEmpty);
        expect(mutants.map((Mutant m) => m.key).toSet().length, mutants.length);
        expect(mutants.every((Mutant m) => p.isAbsolute(m.file)), isTrue);
        expect(
          mutants.any((Mutant m) => m.mutator == 'ArithmeticOperator'),
          isTrue,
        );

        final skipped = await listSkipped(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        expect(skipped.skipped, isNotEmpty);
        expect(skipped.mutants, hasLength(mutants.length));
        for (final candidate in skipped.skipped) {
          expect(candidate.file, 'lib/calc.dart');
          expect(candidate.location.start.line, greaterThanOrEqualTo(1));
          expect(candidate.location.start.column, greaterThanOrEqualTo(1));
        }
        final text = formatSkipped(skipped.skipped);
        expect(text, contains('lib/calc.dart:'));
        expect(text, contains('skipped: ${skipped.skipped.length}'));
        expect(text.endsWith('\n'), isTrue);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );
  });

  group('runMutation orchestration', () {
    test(
      'runs mutants, writes an atomic snapshot, and reuses verdicts next run',
      () async {
        final root = await copyTemplate(fullTemplate);
        final logs = <String>[];
        final report = await runMutation(
          RunOptions(
            root: root,
            typecheck: TypecheckMode.disabled,
            concurrency: 1,
            log: logs.add,
          ),
        );
        expect(report.entries, isNotEmpty);
        expect(report.executed, greaterThan(0));
        expect(report.dryRunFiles, contains('test/calc_test.dart'));
        expect(
          report.entries.any(
            (ReportEntry e) => e.status == MutantStatus.killed,
          ),
          isTrue,
        );
        expect(
          report.entries.any(
            (ReportEntry e) => e.status == MutantStatus.survived,
          ),
          isTrue,
        );
        expect(
          report.entries.any(
            (ReportEntry e) => e.status == MutantStatus.noCoverage,
          ),
          isTrue,
        );
        expect(report.score, inInclusiveRange(0, 1));
        expect(logs.any((String line) => line.startsWith('dry run:')), isTrue);
        final snapshotPath = p.join(
          root,
          '.mutator',
          'scopes',
          'snapshot.json',
        );
        final published = p.join(root, '.mutator', 'snapshot.json');
        expect(File(snapshotPath).existsSync(), isTrue);
        expect(File(published).existsSync(), isTrue);
        final decoded = jsonDecode(
          File(published).readAsStringSync(),
        ) as Map<String, Object?>;
        expect(decoded['toolVersion'], isNotNull);

        final secondLogs = <String>[];
        final second = await runMutation(
          RunOptions(
            root: root,
            typecheck: TypecheckMode.disabled,
            concurrency: 1,
            log: secondLogs.add,
          ),
        );
        expect(second.executed, 0);
        expect(
          second.entries.where(
            (ReportEntry e) => e.source == ReportSource.reuse,
          ),
          isNotEmpty,
        );
        expect(
          secondLogs.any((String line) => line.contains('0 to run')),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--only selects a single key and marks the report as a diff scope',
      () async {
        final root = await copyTemplate(smallTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final target = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' &&
              m.original == '+' &&
              m.replacement == '-',
        );
        final report = await runMutation(
          _options(root, only: <String>{target.key}),
        );
        expect(report.scope, ReportScope.diff);
        final focused = report.entries
            .where((ReportEntry e) => e.focus != null)
            .toList();
        expect(focused, hasLength(1));
        expect(focused.single.mutant.key, target.key);
        expect(focused.single.focus, ReportFocus.diff);
        expect(report.score, 1);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test('--since limits the report to mutants in git diff lines', () async {
      final root = await copyTemplate(smallTemplate);
      await _initGitRepo(root);
      File(p.join(root, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;

int subtract(int a, int b) => a - b;
''');
      final report = await runMutation(_options(root, since: 'HEAD'));
      expect(report.scope, ReportScope.diff);
      final focused = report.entries
          .where((ReportEntry e) => e.focus != null)
          .toList();
      expect(focused, isNotEmpty);
      expect(
        focused.every(
          (ReportEntry e) =>
              e.focus == ReportFocus.diff && e.mutant.location.start.line >= 3,
        ),
        isTrue,
      );
      expect(
        focused.any((ReportEntry e) => e.mutant.scope.id == 'subtract'),
        isTrue,
      );
    }, timeout: const Timeout(Duration(seconds: 300)));

    test(
      '--shard 1/2 and 2/2 partition mutant keys deterministically',
      () async {
        final rootA = await copyTemplate(smallTemplate);
        final rootB = await copyTemplate(smallTemplate);
        final allMutants = await listMutants(
          RunOptions(root: rootA, typecheck: TypecheckMode.disabled),
        );
        final first = await runMutation(
          _options(rootA, shard: const Shard(index: 1, total: 2)),
        );
        final second = await runMutation(
          _options(rootB, shard: const Shard(index: 2, total: 2)),
        );
        expect(first.shard?.index, 1);
        expect(first.shard?.total, 2);
        expect(second.shard?.index, 2);
        final firstKeys = <String>{
          for (final entry in first.entries) entry.mutant.key,
        };
        final secondKeys = <String>{
          for (final entry in second.entries) entry.mutant.key,
        };
        expect(firstKeys.intersection(secondKeys), isEmpty);
        expect(
          firstKeys.union(secondKeys),
          equals(<String>{for (final m in allMutants) m.key}),
        );
        for (final key in firstKeys) {
          expect(
            ci.ownsMutant(key, const ci.Shard(index: 1, total: 2)),
            isTrue,
          );
        }
        for (final key in secondKeys) {
          expect(
            ci.ownsMutant(key, const ci.Shard(index: 2, total: 2)),
            isTrue,
          );
        }
        expect(
          File(
            p.join(rootA, '.mutator', 'scopes', 'snapshot-shard-1-of-2.json'),
          ).existsSync(),
          isTrue,
        );
        expect(
          File(
            p.join(rootB, '.mutator', 'scopes', 'snapshot-shard-2-of-2.json'),
          ).existsSync(),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--mutants-per-line leaves excess mutants pending and counted',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(_options(root, mutantsPerLine: 1));
        expect(report.notRun.sampled, greaterThan(0));
        expect(
          report.entries.any(
            (ReportEntry e) =>
                e.status == MutantStatus.pending &&
                e.source == ReportSource.skipped,
          ),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--time-budget 0 stops before starting mutants and leaves them pending',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(_options(root, timeBudget: 0));
        expect(report.notRun.budget, greaterThan(0));
        expect(
          report.entries.where(
            (ReportEntry e) => e.status == MutantStatus.pending,
          ),
          isNotEmpty,
        );
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--kill-matrix runs all shards and reports a matrix analysis',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(_options(root, killMatrix: true));
        expect(report.killMatrix, isNotNull);
        expect(report.killMatrix!.mutants.full, greaterThan(0));
        expect(
          report.entries.any(
            (ReportEntry e) => e.status == MutantStatus.killed && e.matrix,
          ),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      'acceptance marks undetected mutants ignored and reports critical keys',
      () async {
        final root = await copyTemplate(fullTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final survivor = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'EqualityOperator' &&
              m.original == '>' &&
              m.replacement == '>=',
        );
        final report = await runMutation(
          RunOptions(
            root: root,
            typecheck: TypecheckMode.disabled,
            concurrency: 1,
            only: <String>{survivor.key},
            accepted: <String, String>{survivor.key: 'equivalent: test'},
            acceptedFiles: <String, String>{survivor.key: 'lib/calc.dart'},
            critical: const <String>['lib/**'],
          ),
        );
        final entry = report.entries.firstWhere(
          (ReportEntry entry) => entry.mutant.key == survivor.key,
        );
        expect(entry.status, MutantStatus.ignored);
        expect(entry.accepted, 'equivalent: test');
        expect(report.criticalMutants, contains(survivor.key));
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );
  });

  group('CLI subprocess integration', () {
    if (_mutationSwitching) {
      test(
        'skipped during self-hosted mutation run',
        () {},
        skip: 'heavy subprocess test',
      );
      return;
    }
    test('exit codes 0, 1, 2 and 4', () async {
      final root = await copyTemplate(smallTemplate);
      final mutants = await listMutants(
        RunOptions(root: root, typecheck: TypecheckMode.disabled),
      );
      final killed = mutants.firstWhere(
        (Mutant m) =>
            m.mutator == 'ArithmeticOperator' &&
            m.original == '+' &&
            m.replacement == '-',
      );
      final ok = await _cli(<String>[
        '--root',
        root,
        '--only',
        killed.key,
        '--no-typecheck',
        '--reporter',
        'text',
      ]);
      expect(ok.exitCode, 0, reason: '${ok.stdout}\n${ok.stderr}');
      expect(ok.stdout as String, contains('score (selected): 100.0%'));

      final invalid = await _cli(<String>['--shard', '0/4']);
      expect(invalid.exitCode, 1);
      expect(invalid.stderr as String, contains('--shard'));

      final unknownKey = await _cli(<String>[
        '--root',
        root,
        '--only',
        'nosuchkey',
        '--no-typecheck',
      ]);
      expect(unknownKey.exitCode, 1);
      expect(
        unknownKey.stderr as String,
        contains('--only: no mutant with key nosuchkey'),
      );

      final fullRoot = await copyTemplate(fullTemplate);
      final fullMutants = await listMutants(
        RunOptions(root: fullRoot, typecheck: TypecheckMode.disabled),
      );
      final survivor = fullMutants.firstWhere(
        (Mutant m) =>
            m.mutator == 'EqualityOperator' &&
            m.original == '>' &&
            m.replacement == '>=',
      );
      final gated = await _cli(<String>[
        '--root',
        fullRoot,
        '--only',
        survivor.key,
        '--no-typecheck',
        '--fail-on-survived',
      ]);
      expect(gated.exitCode, 2, reason: '${gated.stdout}\n${gated.stderr}');
      expect(gated.stderr as String, contains('quality gate failed'));

      final broken = await copyTemplate(smallTemplate);
      File(p.join(broken, 'test', 'calc_test.dart')).writeAsStringSync('''
import 'package:test/test.dart';

void main() {
  test('fails', () {
    expect(1, 2);
  });
}
''');
      final baseline = await _cli(<String>['--root', broken, '--no-typecheck']);
      expect(
        baseline.exitCode,
        4,
        reason: '${baseline.stdout}\n${baseline.stderr}',
      );
      expect(baseline.stderr as String, contains('tests fail without mutants'));
    }, timeout: const Timeout(Duration(seconds: 300)));

    test(
      'reporters text/json/html/agent/simplify write valid outputs',
      () async {
        final root = await copyTemplate(smallTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final killed = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' &&
              m.original == '+' &&
              m.replacement == '-',
        );
        final reportDir = p.join(root, 'reports');
        final combined = await _cli(<String>[
          '--root',
          root,
          '--only',
          killed.key,
          '--no-typecheck',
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
        expect(
          combined.exitCode,
          0,
          reason: '${combined.stdout}\n${combined.stderr}',
        );
        final stdout = combined.stdout as String;
        expect(stdout, contains('Killed'));
        expect(stdout, contains('may be unnecessary'));
        expect(combined.stderr as String, contains('report written to'));
        final jsonFile = File(p.join(reportDir, 'mutation.json'));
        final htmlFile = File(p.join(reportDir, 'index.html'));
        expect(jsonFile.existsSync(), isTrue);
        expect(htmlFile.existsSync(), isTrue);
        final mte =
            jsonDecode(jsonFile.readAsStringSync()) as Map<String, Object?>;
        expect(mte['schemaVersion'], '2');
        expect(mte['files'], isA<Map<String, Object?>>());
        expect(
          htmlFile.readAsStringSync(),
          contains('<mutation-test-report-app'),
        );

        final agent = await _cli(
          <String>[
            '--root',
            root,
            '--only',
            killed.key,
            '--no-typecheck',
            '--reporter',
            'agent',
          ],
          environment: const <String, String>{'GITHUB_ACTIONS': 'true'},
        );
        expect(agent.exitCode, 0, reason: '${agent.stdout}\n${agent.stderr}');
        final decoded =
            jsonDecode(agent.stdout as String) as Map<String, Object?>;
        expect(decoded['version'], 1);
        expect(
          (decoded['counts'] as Map<String, Object?>)['Killed'],
          1,
          reason: agent.stdout as String,
        );
        expect(agent.stdout as String, isNot(contains('::warning')));
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      'accept records keys with where metadata and rejects unknown keys',
      () async {
        final root = await copyTemplate(smallTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final target = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' &&
              m.original == '+' &&
              m.replacement == '-',
        );
        final accepted = await _cli(<String>[
          'accept',
          target.key,
          '--reason',
          'equivalent',
          '--root',
          root,
        ]);
        expect(
          accepted.exitCode,
          0,
          reason: '${accepted.stdout}\n${accepted.stderr}',
        );
        expect(accepted.stderr as String, contains('accepted 1 mutant(s)'));
        final saved = jsonDecode(
          File(p.join(root, 'mutator.accepted.json')).readAsStringSync(),
        ) as Map<String, Object?>;
        expect(
          saved[target.key],
          equals(<String, Object?>{
            'reason': 'equivalent',
            'where':
                'lib/calc.dart:${target.location.start.line}:'
                '${target.location.start.column + 1} + -> -',
          }),
        );

        final unknown = await _cli(<String>[
          'accept',
          'nosuchkey',
          '--reason',
          'x',
          '--root',
          root,
        ]);
        expect(unknown.exitCode, 1);
        expect(
          unknown.stderr as String,
          contains('accept: no mutant with key nosuchkey'),
        );
        final missingReason = await _cli(<String>[
          'accept',
          target.key,
          '--root',
          root,
        ]);
        expect(missingReason.exitCode, 1);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test('select-tests ranks impacted tests from a warm snapshot', () async {
      final root = await copyTemplate(smallTemplate);
      await _initGitRepo(root);
      await runMutation(_options(root));
      File(p.join(root, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a - b;
''');
      final json = await _cli(<String>[
        'select-tests',
        '--since',
        'HEAD',
        '--format',
        'json',
        '--no-typecheck',
        '--root',
        root,
      ]);
      expect(json.exitCode, 0, reason: '${json.stdout}\n${json.stderr}');
      final decoded = jsonDecode(json.stdout as String) as Map<String, Object?>;
      expect(decoded['schemaVersion'], 1);
      expect(decoded['basis'], 'snapshot');
      expect(decoded['since'], 'HEAD');
      final files = decoded['files']! as List<Object?>;
      expect(files, contains('test/calc_test.dart'));
      expect(json.stderr as String, contains('select-tests:'));

      final filesOnly = await _cli(<String>[
        'select-tests',
        '--since',
        'HEAD',
        '--format',
        'files',
        '--no-typecheck',
        '--root',
        root,
      ]);
      expect(filesOnly.exitCode, 0);
      expect(
        (filesOnly.stdout as String).split('\n'),
        contains('test/calc_test.dart'),
      );
    }, timeout: const Timeout(Duration(seconds: 300)));

    test('skipped lists instrumentation candidates in text and JSON', () async {
      final root = await copyTemplate(fullTemplate);
      final json = await _cli(<String>[
        'skipped',
        '--format',
        'json',
        '--no-typecheck',
        '--root',
        root,
      ]);
      expect(json.exitCode, 0, reason: '${json.stdout}\n${json.stderr}');
      final decoded = jsonDecode(json.stdout as String) as Map<String, Object?>;
      final skipped = decoded['skipped']! as List<Object?>;
      expect(skipped, isNotEmpty);
      expect((skipped.first! as Map<String, Object?>)['file'], 'lib/calc.dart');

      final text = await _cli(<String>['skipped', '--root', root]);
      expect(text.exitCode, 0);
      expect(text.stdout as String, contains('skipped: '));
    }, timeout: const Timeout(Duration(seconds: 300)));

    test(
      'init-skill copies, refuses modified copies, and --force overwrites',
      () async {
        final dir = await Directory.systemTemp.createTemp('mutator_cli_skill_');
        addTearDown(() async {
          if (dir.existsSync()) {
            await dir.delete(recursive: true);
          }
        });
        final first = await _cli(<String>['init-skill', '--dir', dir.path]);
        expect(first.exitCode, 0, reason: '${first.stdout}\n${first.stderr}');
        expect(
          first.stdout as String,
          contains('wrote ${p.join(dir.path, 'mutation-test-loop')}'),
        );
        expect(
          File(p.join(dir.path, 'mutator', 'SKILL.md')).existsSync(),
          isTrue,
        );
        final again = await _cli(<String>['init-skill', '--dir', dir.path]);
        expect(again.exitCode, 0);
        expect(again.stdout as String, contains('is up to date'));
        final modified = File(p.join(dir.path, 'mutator', 'SKILL.md'))
          ..writeAsStringSync('my custom skill\n');
        final refused = await _cli(<String>['init-skill', '--dir', dir.path]);
        expect(refused.exitCode, 1);
        expect(
          refused.stderr as String,
          contains('differs from the shipped skill'),
        );
        final forced = await _cli(<String>[
          'init-skill',
          '--dir',
          dir.path,
          '--force',
        ]);
        expect(forced.exitCode, 0);
        expect(modified.readAsStringSync(), isNot('my custom skill\n'));
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );
  });

  group('runner selection and typecheck', () {
    if (_mutationSwitching) {
      test(
        'skipped during self-hosted mutation run',
        () {},
        skip: 'heavy subprocess test',
      );
      return;
    }
    test(
      'default typecheck runs alongside execution and records a cache',
      () async {
        final root = await copyTemplate(smallTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final killed = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' &&
              m.original == '+' &&
              m.replacement == '-',
        );
        final result = await _cli(<String>[
          '--root',
          root,
          '--only',
          killed.key,
          '--reporter',
          'agent',
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        final decoded =
            jsonDecode(result.stdout as String) as Map<String, Object?>;
        expect((decoded['counts'] as Map<String, Object?>)['Killed'], 1);
        final snapshot = jsonDecode(
          File(p.join(root, '.mutator', 'snapshot.json')).readAsStringSync(),
        ) as Map<String, Object?>;
        expect(snapshot.containsKey('typecheck'), isTrue);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--runner dart-kernel compiles once and runs the selected mutant',
      () async {
        final root = await copyTemplate(smallTemplate);
        final mutants = await listMutants(
          RunOptions(root: root, typecheck: TypecheckMode.disabled),
        );
        final killed = mutants.firstWhere(
          (Mutant m) =>
              m.mutator == 'ArithmeticOperator' &&
              m.original == '+' &&
              m.replacement == '-',
        );
        final result = await _cli(<String>[
          '--root',
          root,
          '--runner',
          'dart-kernel',
          '--only',
          killed.key,
          '--no-typecheck',
          '--reporter',
          'agent',
        ]);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stderr as String, contains('runner: dart-kernel'));
        final decoded =
            jsonDecode(result.stdout as String) as Map<String, Object?>;
        expect((decoded['counts'] as Map<String, Object?>)['Killed'], 1);
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );

    test(
      '--runner external speaks protocol 1 with an adapter subprocess',
      () async {
        final dir = await Directory.systemTemp.createTemp('mutator_cli_ext_');
        addTearDown(() async {
          if (dir.existsSync()) {
            await dir.delete(recursive: true);
          }
        });
        Directory(p.join(dir.path, 'src')).createSync(recursive: true);
        File(p.join(dir.path, 'src', 'add.toy'))
            .writeAsStringSync('one\ntwo\nthree\nfour\n');
        final adapter = File(p.join(dir.path, 'adapter.py'));
        adapter.writeAsStringSync(r'''
import json, sys
req = json.load(sys.stdin)
op = req.get("op")
out = {"protocol": 1, "op": op}
if op == "describe":
    out.update(name="toy", extension=".toy", globalPaths=["tests/", "config"])
elif op == "fingerprint":
    out["stamp"] = "stamp-v1"
elif op == "baseline":
    out["passed"] = True
elif op == "discover":
    out["records"] = [
        {"id": "m1", "file": "src/add.toy", "line": 2, "end": 2, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a"]},
        {"id": "m2", "file": "src/add.toy", "line": 3, "end": 3, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a", "test_b"]},
    ]
elif op == "execute":
    ids = req["ids"]
    inventory = {site["id"]: site for site in req["inventory"]}
    outcomes = {"m1": "CaughtMutant", "m2": "MissedMutant"}
    rows = []
    for key in ids:
        row = dict(inventory[key])
        row["outcome"] = outcomes[key]
        rows.append(row)
    out["records"] = rows
json.dump(out, sys.stdout)
''');
        final result = await _cli(
          <String>[
            '--root',
            dir.path,
            '--runner',
            'external',
            '--reporter',
            'text',
          ],
          environment: <String, String>{
            'MUTATOR_EXTERNAL_COMMAND': 'python3 ${adapter.path}',
          },
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stderr as String, contains('runner: external'));
        expect(result.stdout as String, contains('Killed 1'));
        expect(result.stdout as String, contains('Survived 1'));
      },
      timeout: const Timeout(Duration(seconds: 300)),
    );
  });

  group('report invariants', () {
    test(
      'formatSkipped handles duplicate rules sorted by frequency then name',
      () {
        SkippedCandidate candidate(String rule, {String? by}) =>
            SkippedCandidate(
              key: 'k$rule',
              file: 'lib/a.dart',
              mutator: 'FnValue',
              range: const Range(start: 0, end: 1),
              location: const Location(
                start: Position(line: 1, column: 0),
                end: Position(line: 1, column: 1),
              ),
              original: 'a',
              replacement: 'b',
              rule: rule,
              category: SkipCategory.duplicate,
              by: by,
            );
        final formatted = formatSkipped(<SkippedCandidate>[
          candidate('z-rule'),
          candidate('a-rule'),
          candidate('z-rule'),
        ]);
        expect(formatted, contains('skipped: 3 (z-rule 2, a-rule 1)'));
      },
    );

    test('runMutation populates Report.extras and expands enabledMutators additively', () async {
      final dir = Directory.systemTemp.createTempSync('mutator_additive_');
      addTearDown(() {
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      });
      final root = dir.resolveSymbolicLinksSync();
      File(p.join(root, 'pubspec.yaml')).writeAsStringSync('''
name: sample_pkg
environment:
  sdk: ^3.13.0
dev_dependencies:
  test: any
''');
      File(p.join(root, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          File(
            p.join(Directory.current.path, '.dart_tool', 'package_config.json'),
          ).readAsStringSync(),
        );
      File(p.join(root, 'lib', 'sample.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
int sumList(int x) {
  final xs = <int>[x, 2];
  return xs.first + 1;
}
''');
      File(p.join(root, 'test', 'sample_test.dart'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('''
// ignore_for_file: avoid_relative_lib_imports

import 'package:test/test.dart';

import '../lib/sample.dart';

void main() {
  test('sumList adds one', () {
    expect(sumList(3), 4);
  });
}
''');
      final report = await runMutation(
        RunOptions(
          root: root,
          runner: RunnerKind.dartKernel,
          enabledMutators: const <String>['ArrayElement'],
          typecheck: TypecheckMode.disabled,
          concurrency: 1,
        ),
      );
      final mutators = <String>{
        for (final entry in report.entries) entry.mutant.mutator,
      };
      expect(mutators, contains('ArrayElement'));
      expect(mutators, contains('ArithmeticOperator'));
      expect(report.extras, isNotNull);
      expect(report.extras!.comparison, equals('unavailable'));
      expect(report.extras!.estimate, isNotNull);
    }, timeout: const Timeout(Duration(seconds: 300)));
  });
}
