import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/run.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart' show TypecheckMode;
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
    test('select-tests ranks impacted tests from a warm snapshot', () async {
      final root = await copyTemplate(smallTemplate);
      await initGitRepo(root);
      await runMutation(buildRunOptions(root));
      File(p.join(root, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a - b;
''');
      final json = await runCli(<String>[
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

      final filesOnly = await runCli(<String>[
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
    }, timeout: const Timeout(Duration(seconds: 600)));

    test('skipped lists instrumentation candidates in text and JSON', () async {
      final root = await copyTemplate(fullTemplate);
      final json = await runCli(<String>[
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

      final text = await runCli(<String>['skipped', '--root', root]);
      expect(text.exitCode, 0);
      expect(text.stdout as String, contains('skipped: '));
    }, timeout: const Timeout(Duration(seconds: 600)));

    test(
      'init-skill copies, refuses modified copies, and --force overwrites',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'mutatorrunCli_skill_',
        );
        addTearDown(() async {
          if (dir.existsSync()) {
            await dir.delete(recursive: true);
          }
        });
        final first = await runCli(<String>['init-skill', '--dir', dir.path]);
        expect(first.exitCode, 0, reason: '${first.stdout}\n${first.stderr}');
        expect(
          first.stdout as String,
          contains('wrote ${p.join(dir.path, 'mutation-test-loop')}'),
        );
        expect(
          File(p.join(dir.path, 'mutator', 'SKILL.md')).existsSync(),
          isTrue,
        );
        final again = await runCli(<String>['init-skill', '--dir', dir.path]);
        expect(again.exitCode, 0);
        expect(again.stdout as String, contains('is up to date'));
        final modified = File(p.join(dir.path, 'mutator', 'SKILL.md'))
          ..writeAsStringSync('my custom skill\n');
        final refused = await runCli(<String>['init-skill', '--dir', dir.path]);
        expect(refused.exitCode, 1);
        expect(
          refused.stderr as String,
          contains('differs from the shipped skill'),
        );
        final forced = await runCli(<String>[
          'init-skill',
          '--dir',
          dir.path,
          '--force',
        ]);
        expect(forced.exitCode, 0);
        expect(modified.readAsStringSync(), isNot('my custom skill\n'));
      },
      timeout: const Timeout(Duration(seconds: 600)),
    );
  });

  group('runner selection and typecheck', () {
    if (mutationSwitching) {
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
        final result = await runCli(<String>[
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
      timeout: const Timeout(Duration(seconds: 600)),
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
        final result = await runCli(<String>[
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
      timeout: const Timeout(Duration(seconds: 600)),
    );

    test(
      '--runner external speaks protocol 1 with an adapter subprocess',
      () async {
        final dir = await Directory.systemTemp.createTemp('mutatorrunCli_ext_');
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
import json, os, sys, time
from pathlib import Path
root = Path(__file__).parent
req = json.load(sys.stdin)
op = req.get("op")
out = {"protocol": 1, "op": op}
if op == "describe":
    out.update(name="toy", extension=".toy", globalPaths=["tests/", "config"])
elif op == "fingerprint":
    out["stamp"] = (root / "stamp").read_text()
elif op == "baseline":
    out["passed"] = True
elif op == "discover":
    out["records"] = [
        {"id": "m1", "file": "src/add.toy", "line": 2, "end": 2, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a"]},
        {"id": "m2", "file": "src/add.toy", "line": 3, "end": 3, "scope": [1, 4], "operator": "replace", "coveredBy": ["test_a", "test_b"]},
    ]
elif op == "execute":
    ids = req["ids"]
    mode = os.environ["ADAPTER_MODE"]
    with (root / "executions").open("a") as log:
        print(ids[0], file=log)
    if mode == "interrupt" and len((root / "executions").read_text().splitlines()) == 2:
        sys.exit(9)
    if mode == "parallel":
        assert req["jobs"] == 1
        (root / (ids[0] + ".ready")).touch()
        for attempt in range(200):
            if len(list(root.glob("*.ready"))) == 2:
                break
            time.sleep(0.025)
        else:
            sys.exit(8)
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
        final stamp = File(p.join(dir.path, 'stamp'))..writeAsStringSync('v1');
        final log = File(p.join(dir.path, 'executions'));
        Future<ProcessResult> runAdapter(String mode) => runCli(
          [
            '--root',
            dir.path,
            '--runner',
            'external',
            '--reporter',
            'text',
            '--concurrency',
            mode == 'parallel' ? '2' : '1',
            '--max-workers',
            '2',
          ],
          environment: {
            'MUTATOR_EXTERNAL_COMMAND': 'python3 ${adapter.path}',
            'ADAPTER_MODE': mode,
          },
        );
        final interrupted = await runAdapter('interrupt');
        expect(interrupted.exitCode, isNot(0));
        expect(log.readAsLinesSync(), hasLength(2));
        stamp.writeAsStringSync('v2');
        log.deleteSync();
        final result = await runAdapter('resume');
        expect(log.readAsLinesSync(), unorderedEquals(['m1', 'm2']));
        stamp.writeAsStringSync('v3');
        final parallel = await runAdapter('parallel');
        expect(
          parallel.exitCode,
          0,
          reason: '${parallel.stdout}\n${parallel.stderr}',
        );
        expect(parallel.stdout, contains('Killed 1'));
        expect(parallel.stdout, contains('Survived 1'));
        expect(File(p.join(dir.path, 'm1.ready')).existsSync(), isTrue);
        expect(File(p.join(dir.path, 'm2.ready')).existsSync(), isTrue);
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
        expect(result.stderr as String, contains('runner: external'));
        expect(result.stdout as String, contains('Killed 1'));
        expect(result.stdout as String, contains('Survived 1'));
      },
      timeout: const Timeout(Duration(seconds: 600)),
    );
  });
}
