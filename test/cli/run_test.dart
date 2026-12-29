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
    templates = await Directory.systemTemp.createTemp('mutator_run_templates_');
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
      timeout: const Timeout(Duration(seconds: 600)),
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
      timeout: const Timeout(Duration(seconds: 600)),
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
          buildRunOptions(root, only: <String>{target.key}),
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
      timeout: const Timeout(Duration(seconds: 600)),
    );

    test('--since limits the report to mutants in git diff lines', () async {
      final root = await copyTemplate(smallTemplate);
      await initGitRepo(root);
      File(p.join(root, 'lib', 'calc.dart')).writeAsStringSync('''
int add(int a, int b) => a + b;

int subtract(int a, int b) => a - b;
''');
      final report = await runMutation(buildRunOptions(root, since: 'HEAD'));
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
    }, timeout: const Timeout(Duration(seconds: 600)));

    test(
      '--shard 1/2 and 2/2 partition mutant keys deterministically',
      () async {
        final rootA = await copyTemplate(smallTemplate);
        final rootB = await copyTemplate(smallTemplate);
        final allMutants = await listMutants(
          RunOptions(root: rootA, typecheck: TypecheckMode.disabled),
        );
        final first = await runMutation(
          buildRunOptions(rootA, shard: const Shard(index: 1, total: 2)),
        );
        final second = await runMutation(
          buildRunOptions(rootB, shard: const Shard(index: 2, total: 2)),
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
      timeout: const Timeout(Duration(seconds: 600)),
    );

    test(
      '--mutants-per-line leaves excess mutants pending and counted',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(
          buildRunOptions(root, mutantsPerLine: 1),
        );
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
      timeout: const Timeout(Duration(seconds: 600)),
    );

    test(
      '--time-budget 0 stops before starting mutants and leaves them pending',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(buildRunOptions(root, timeBudget: 0));
        expect(report.notRun.budget, greaterThan(0));
        expect(
          report.entries.where(
            (ReportEntry e) => e.status == MutantStatus.pending,
          ),
          isNotEmpty,
        );
      },
      timeout: const Timeout(Duration(seconds: 600)),
    );

    test(
      '--kill-matrix runs all shards and reports a matrix analysis',
      () async {
        final root = await copyTemplate(smallTemplate);
        final report = await runMutation(
          buildRunOptions(root, killMatrix: true),
        );
        expect(report.killMatrix, isNotNull);
        expect(report.killMatrix!.mutants.full, greaterThan(0));
        expect(
          report.entries.any(
            (ReportEntry e) => e.status == MutantStatus.killed && e.matrix,
          ),
          isTrue,
        );
      },
      timeout: const Timeout(Duration(seconds: 600)),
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
      timeout: const Timeout(Duration(seconds: 600)),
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
    }, timeout: const Timeout(Duration(seconds: 600)));
  });
}
