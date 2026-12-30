import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart' show TypecheckMode;
import 'package:mutator_dart/src/runner/process_guard.dart'
    show descendants, killAll;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_harness.dart';

void main() {
  if (mutationSwitching) {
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

  setUpAll(() async {
    templates = await Directory.systemTemp.createTemp('mutator_cli_templates_');
    fullTemplate = p.join(templates.path, 'full');
    smallTemplate = p.join(templates.path, 'small');
    await writeProject(fullTemplate, full: true);
    await writeProject(smallTemplate, full: false);
    await pubGet(fullTemplate);
    await pubGet(smallTemplate);
  });

  tearDownAll(() async {
    if (templates.existsSync()) {
      await templates.delete(recursive: true);
    }
  });

  group('CLI subprocess integration', () {
    test(
      'watch child resolves relative root and config from caller cwd',
      () async {
        final parent = Directory.systemTemp.createTempSync(
          'mutator_watch_cwd_',
        );
        addTearDown(() => parent.deleteSync(recursive: true));
        await copyDir(smallTemplate, p.join(parent.path, 'child'));
        File(p.join(parent.path, 'settings.yaml'))
            .writeAsStringSync('runner: dart-kernel\n');
        final process = await Process.start(dartExe(), [
          cliScript(),
          '--root',
          'child',
          '--config-file',
          'settings.yaml',
          '--watch',
          '--reporter',
          'agent',
          '--no-typecheck',
        ], workingDirectory: parent.path);
        addTearDown(() async {
          final children = descendants(process.pid);
          process.kill(ProcessSignal.sigkill);
          killAll(children);
          await process.exitCode;
        });
        process.stdout.drain<void>().ignore();
        final runner = await process.stderr
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .firstWhere((line) => line.startsWith('runner:'))
            .timeout(const Duration(minutes: 2));
        expect(runner, contains('dart-kernel'));
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );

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
      // Explicit dart-test must override Flutter auto-detection.
      final pubspec = File(p.join(root, 'pubspec.yaml'));
      final original = pubspec.readAsStringSync();
      pubspec.writeAsStringSync('$original\nflutter: {}\n');
      final ok = await runCli(<String>[
        '--runner',
        'dart-test',
        '--root',
        root,
        '--only',
        killed.key,
        '--no-typecheck',
        '--reporter',
        'text',
      ]);
      pubspec.writeAsStringSync(original);
      expect(ok.exitCode, 0, reason: '${ok.stdout}\n${ok.stderr}');
      expect(ok.stdout as String, contains('score (selected): 100.0%'));

      final invalid = await runCli(<String>['--shard', '0/4']);
      expect(invalid.exitCode, 1);
      expect(invalid.stderr as String, contains('--shard'));

      final unknownKey = await runCli(<String>[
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
      final gated = await runCli(<String>[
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
      final baseline = await runCli(<String>[
        '--root',
        broken,
        '--no-typecheck',
      ]);
      expect(
        baseline.exitCode,
        4,
        reason: '${baseline.stdout}\n${baseline.stderr}',
      );
      expect(baseline.stderr as String, contains('tests fail without mutants'));
    }, timeout: const Timeout(Duration(seconds: 600)));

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
        final combined = await runCli(<String>[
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

        final agent = await runCli(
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
      timeout: const Timeout(Duration(seconds: 600)),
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
        final accepted = await runCli(<String>[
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

        final unknown = await runCli(<String>[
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
        final missingReason = await runCli(<String>[
          'accept',
          target.key,
          '--root',
          root,
        ]);
        expect(missingReason.exitCode, 1);
      },
      timeout: const Timeout(Duration(seconds: 600)),
    );
  });
}
