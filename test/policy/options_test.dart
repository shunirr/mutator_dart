import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/options.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late List<Directory> createdDirs;

  setUp(() {
    createdDirs = <Directory>[];
  });

  tearDown(() {
    for (final dir in createdDirs) {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    }
  });

  String project([Map<String, Object?>? config]) {
    final dir = Directory.systemTemp.createTempSync('mutator-options-');
    createdDirs.add(dir);
    if (config != null) {
      File(p.join(dir.path, 'mutator.json'))
          .writeAsStringSync(jsonEncode(config));
    }
    return dir.path;
  }

  Future<ResolvedOptions> resolve(
    String root, [
    List<String> argv = const <String>[],
  ]) => resolveOptions(<String>['--root', root, ...argv], root);

  group('resolveOptions', () {
    test(
      '--watch respects an explicit base and works outside a Git worktree',
      () async {
        final root = project();
        expect(
          (await resolve(root, const <String>['--watch'])).run.since,
          isNull,
        );
        final withSince = await resolve(root, const <String>[
          '--watch',
          '--since',
          'main',
        ]);
        expect(withSince.run.since, equals('main'));
        expect(withSince.run.includeTestChanges, isTrue);

        final negated = await resolve(root, const <String>[
          '--watch',
          '--since',
          'main',
          '--no-include-test-changes',
        ]);
        expect(negated.run.includeTestChanges, isFalse);
      },
    );

    test(
      '--watch inside a git repo with HEAD defaults since to HEAD',
      () async {
        final root = project();
        final init = Process.runSync('git', const <String>[
          'init',
        ], workingDirectory: root);
        expect(init.exitCode, equals(0));
        File(p.join(root, 'a.dart')).writeAsStringSync('int f() => 1;\n');
        Process.runSync('git', const <String>[
          'add',
          '.',
        ], workingDirectory: root);
        final commit = Process.runSync('git', const <String>[
          '-c',
          'user.name=Test',
          '-c',
          'user.email=test@example.com',
          'commit',
          '-m',
          'init',
        ], workingDirectory: root);
        expect(commit.exitCode, equals(0));

        final watched = await resolve(root, const <String>['--watch']);
        expect(watched.run.since, equals('HEAD'));
        expect(watched.run.includeTestChanges, isTrue);
      },
    );

    test('watch throttle accepts millisecond intervals in range', () {
      expect(parseCli(const <String>['--watch']).watchThrottleMs, equals(1000));
      expect(
        parseCli(const <String>['--watch', '--watch-throttle', '0'])
            .watchThrottleMs,
        equals(0),
      );
      expect(
        parseCli(const <String>['--watch', '--watch-throttle', '2500'])
            .watchThrottleMs,
        equals(2500),
      );
      for (final invalid in const <String>[
        '-1',
        '',
        '1.5',
        'slow',
        '2147483648',
      ]) {
        expect(
          () => parseCli(<String>['--watch', '--watch-throttle=$invalid']),
          throwsA(
            isA<ConfigError>().having(
              (ConfigError e) => e.message,
              'message',
              contains('--watch-throttle'),
            ),
          ),
        );
      }
    });

    test('defaults', () async {
      final root = project();
      final options = await resolve(root);
      expect(options.root, equals(root));
      expect(options.configPath, isNull);
      expect(options.reporters, equals(const <Reporter>{Reporter.text}));
      expect(options.reportDir, equals(p.join(root, '.mutator', 'report')));
      expect(options.thresholds, equals(const Thresholds(high: 80, low: 60)));
      expect(options.failOnSurvived, isFalse);
      expect(options.run.scope, equals(DiffScope.node));
      expect(options.run.fullDryRun, isFalse);
      expect(options.run.callGraph, isFalse);
      expect(options.run.typecheck, isNull);
      expect(options.run.maxHeapMb, isNull);
    });

    test('config file fields map onto run options', () async {
      final root = project(<String, Object?>{
        'include': <String>['lib/**'],
        'exclude': <String>['lib/x.dart'],
        'since': 'main',
        'scope': 'scope',
        'concurrency': 3,
        'maxHeapMb': 2048,
        'vitestConfig': 'vitest.unit.ts',
        'arid': <String, Object?>{
          'callees': <String>['metrics.*'],
        },
        'experimentalCallgraph': true,
        'fullDryRun': true,
        'reporters': <String>['json'],
        'reportDir': 'out',
        'thresholds': <String, Object?>{'break': 70},
        'failOnSurvived': true,
        'typecheck': 'auto',
      });
      final options = await resolve(root);
      expect(options.configPath, equals(p.join(root, 'mutator.json')));
      expect(options.reporters, equals(const <Reporter>{Reporter.json}));
      expect(options.reportDir, equals(p.join(root, 'out')));
      expect(
        options.thresholds,
        equals(const Thresholds(high: 80, low: 60, breakAt: 70)),
      );
      expect(options.failOnSurvived, isTrue);
      expect(options.run.typecheck, equals(TypecheckMode.auto));
      expect(options.run.include, equals(const <String>['lib/**']));
      expect(options.run.exclude, equals(const <String>['lib/x.dart']));
      expect(options.run.since, equals('main'));
      expect(options.run.scope, equals(DiffScope.scope));
      expect(options.run.concurrency, equals(3));
      expect(options.run.maxHeapMb, equals(2048));
      expect(options.run.configFile, equals(p.join(root, 'vitest.unit.ts')));
      expect(options.run.arid?.callees, equals(const <String>['metrics.*']));
      expect(options.run.callGraph, isTrue);
      expect(options.run.fullDryRun, isTrue);
    });

    test(
      '--only selects mutant keys; agent and simplify are reporters',
      () async {
        final options = await resolve(project(), const <String>[
          '--only',
          'a',
          '--only',
          'b',
          '--reporter',
          'agent',
        ]);
        expect(options.run.only, equals(const <String>{'a', 'b'}));
        expect(options.reporters, equals(const <Reporter>{Reporter.agent}));

        final simplify = await resolve(project(), const <String>[
          '--reporter',
          'simplify',
          '--reporter',
          'text',
        ]);
        expect(
          simplify.reporters,
          equals(const <Reporter>{Reporter.simplify, Reporter.text}),
        );
      },
    );

    test('typecheck: config value, overridden by --no-typecheck', () async {
      final root = project(<String, Object?>{'typecheck': true});
      expect(
        (await resolve(root)).run.typecheck,
        equals(TypecheckMode.enabled),
      );
      expect(
        (await resolve(root, const <String>['--no-typecheck'])).run.typecheck,
        equals(TypecheckMode.disabled),
      );
      expect((await resolve(project())).run.typecheck, isNull);
    });

    test(
      'typecheckTsconfig: relative to root in config, to cwd for CLI',
      () async {
        final root = project(<String, Object?>{
          'typecheckTsconfig': 'tsconfig.mutants.json',
        });
        expect(
          (await resolve(root)).run.typecheckTsconfig,
          equals(p.join(root, 'tsconfig.mutants.json')),
        );
        final cwd = project();
        final cli = await resolveOptions(<String>[
          '--root',
          root,
          '--typecheck-tsconfig',
          'config/tsconfig.json',
        ], cwd);
        expect(
          cli.run.typecheckTsconfig,
          equals(p.join(cwd, 'config', 'tsconfig.json')),
        );
        expect((await resolve(project())).run.typecheckTsconfig, isNull);
      },
    );

    test('CLI flags override the config file', () async {
      final root = project(<String, Object?>{
        'since': 'main',
        'scope': 'scope',
        'reporters': <String>['json'],
        'failOnSurvived': true,
        'arid': false,
        'maxHeapMb': 1024,
        'thresholds': <String, Object?>{'break': 70, 'high': 95},
      });
      final options = await resolve(root, const <String>[
        '--since',
        'dev',
        '--scope',
        'node',
        '--reporter',
        'html',
        '--no-fail-on-survived',
        '--arid-callee',
        'x.*',
        '--threshold-break',
        '40',
        '--max-heap-mb',
        '4096',
      ]);
      expect(options.reporters, equals(const <Reporter>{Reporter.html}));
      expect(options.failOnSurvived, isFalse);
      expect(
        options.thresholds,
        equals(const Thresholds(high: 95, low: 60, breakAt: 40)),
      );
      expect(options.run.since, equals('dev'));
      expect(options.run.scope, equals(DiffScope.node));
      expect(options.run.arid?.enabled, isTrue);
      expect(options.run.arid?.callees, equals(const <String>['x.*']));
      expect(options.run.maxHeapMb, equals(4096));
    });

    test('--no-arid disables and --arid re-enables arid suppression', () async {
      expect(
        (await resolve(project(), const <String>[
          '--no-arid',
        ])).run.arid?.enabled,
        isFalse,
      );
      final root = project(<String, Object?>{'arid': false});
      expect((await resolve(root)).run.arid?.enabled, isFalse);
      expect(
        (await resolve(root, const <String>['--arid'])).run.arid?.enabled,
        isTrue,
      );
    });

    test('--config-file picks an explicit config', () async {
      final root = project(<String, Object?>{'since': 'a'});
      File(p.join(root, 'ci.yaml')).writeAsStringSync('since: b\n');
      final options = await resolve(root, <String>[
        '--config-file',
        p.join(root, 'ci.yaml'),
      ]);
      expect(options.run.since, equals('b'));
      expect(options.configPath, equals(p.join(root, 'ci.yaml')));
    });

    test('invalid flags are ConfigErrors naming the flag', () async {
      final root = project();
      await expectLater(
        resolve(root, const <String>['--scope', 'file']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('command line: --scope must be one of "node", "scope"'),
          ),
        ),
      );
      await expectLater(
        resolve(root, const <String>['--reporter', 'xml']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('--reporter[0] must be one of'),
          ),
        ),
      );
      await expectLater(
        resolve(root, const <String>['-j', 'many']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('--concurrency must be integer'),
          ),
        ),
      );
      await expectLater(
        resolve(root, const <String>['--threshold-break', 'x']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('--threshold-break must be number'),
          ),
        ),
      );
      await expectLater(
        resolve(root, const <String>['--max-heap-mb', '0']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('--max-heap-mb must be >= 1'),
          ),
        ),
      );
      await expectLater(
        resolve(root, const <String>['--bogus']),
        throwsA(isA<ConfigError>()),
      );
      await expectLater(
        resolve(root, const <String>['extra-arg']),
        throwsA(isA<ConfigError>()),
      );
    });

    test('merged thresholds stay consistent', () async {
      await expectLater(
        resolve(
          project(<String, Object?>{
            'thresholds': <String, Object?>{'low': 90},
          }),
        ),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('thresholds.high (80) must be >= thresholds.low (90)'),
          ),
        ),
      );
    });

    test('globs with braces are not split on commas', () async {
      final options = await resolve(project(), const <String>[
        '--include',
        'lib/**/*.{dart,g.dart}',
      ]);
      expect(
        options.run.include,
        equals(const <String>['lib/**/*.{dart,g.dart}']),
      );
    });
  });

  group('runner, plugins, critical, and large-run options', () {
    test('runner options from config and CLI; unknown runner fails', () async {
      final root = project(<String, Object?>{
        'runner': 'dart-kernel',
        'jestConfig': 'jest.unit.js',
      });
      final fromFile = await resolve(root);
      expect(fromFile.run.runner, equals(RunnerKind.dartKernel));
      expect(fromFile.run.jestConfigFile, equals(p.join(root, 'jest.unit.js')));
      expect(
        (await resolve(root, const <String>[
          '--runner',
          'flutter-test',
        ])).run.runner,
        equals(RunnerKind.flutterTest),
      );
      expect((await resolve(project())).run.runner, equals(RunnerKind.auto));

      await expectLater(
        resolve(project(), const <String>['--runner', 'mocha']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('--runner must be one of'),
          ),
        ),
      );
    });

    test(
      'plugins, excludedMutators, enabledMutators, and critical globs',
      () async {
        final root = project(<String, Object?>{
          'plugins': <String>['./a.dart'],
          'excludedMutators': <String>['Regex'],
          'enabledMutators': <String>['ArrayElement'],
          'critical': <String>['lib/auth/**'],
        });
        final fromFile = await resolve(root);
        expect(fromFile.run.plugins, equals(const <String>['./a.dart']));
        expect(fromFile.run.excludedMutators, equals(const <String>['Regex']));
        expect(
          fromFile.run.enabledMutators,
          equals(const <String>['ArrayElement']),
        );
        expect(fromFile.critical, equals(const <String>['lib/auth/**']));

        final overridden = await resolve(root, const <String>[
          '--plugin',
          './b.dart',
          '--exclude-mutator',
          'FnValue',
          '--enable-mutator',
          'ObjectProperty',
          '--critical',
          'lib/pay/**',
          '--critical',
          'lib/acl.dart',
        ]);
        expect(overridden.run.plugins, equals(const <String>['./b.dart']));
        expect(
          overridden.run.excludedMutators,
          equals(const <String>['FnValue']),
        );
        expect(
          overridden.run.enabledMutators,
          equals(const <String>['ObjectProperty']),
        );
        expect(
          overridden.critical,
          equals(const <String>['lib/pay/**', 'lib/acl.dart']),
        );
      },
    );

    test(
      'maxWorkers, shard, mutantsPerLine, timeBudget, weakMutation, killMatrix',
      () async {
        final root = project(<String, Object?>{
          'maxWorkers': 4,
          'shard': '1/4',
          'mutantsPerLine': 2,
          'timeBudget': 300,
          'includeTestChanges': true,
          'sharedCache': true,
          'killMatrix': true,
          'weakMutation': false,
        });
        final fromFile = await resolve(root);
        expect(fromFile.run.maxWorkers, equals(4));
        expect(fromFile.run.shard, equals(const Shard(index: 1, total: 4)));
        expect(fromFile.run.mutantsPerLine, equals(2));
        expect(fromFile.run.timeBudget, equals(300.0));
        expect(fromFile.run.includeTestChanges, isTrue);
        expect(fromFile.run.sharedCache, isTrue);
        expect(fromFile.run.killMatrix, isTrue);
        expect(fromFile.run.weakMutation, isFalse);

        final overridden = await resolve(root, const <String>[
          '-j',
          '2',
          '--max-workers',
          '7',
          '--shard',
          '2/4',
          '--mutants-per-line',
          '1',
          '--time-budget',
          '600',
          '--no-include-test-changes',
          '--no-shared-cache',
          '--no-kill-matrix',
          '--weak-mutation',
        ]);
        expect(overridden.run.concurrency, equals(2));
        expect(overridden.run.maxWorkers, equals(7));
        expect(overridden.run.shard, equals(const Shard(index: 2, total: 4)));
        expect(
          overridden.reportDir,
          equals(p.join(root, '.mutator', 'report', 'shard-2-of-4')),
        );
        expect(overridden.run.mutantsPerLine, equals(1));
        expect(overridden.run.timeBudget, equals(600.0));
        expect(overridden.run.includeTestChanges, isFalse);
        expect(overridden.run.sharedCache, isFalse);
        expect(overridden.run.killMatrix, isFalse);
        expect(overridden.run.weakMutation, isNull);

        for (final badArgs in const <List<String>>[
          <String>['--max-workers', '0'],
          <String>['--max-workers', '1.5'],
          <String>['--shard', '5/4'],
          <String>['--shard', '0/4'],
          <String>['--mutants-per-line', '0'],
          <String>['--mutants-per-line', '1.5'],
          <String>['--time-budget=-1'],
          <String>['--time-budget', 'soon'],
        ]) {
          await expectLater(
            resolve(project(), badArgs),
            throwsA(isA<ConfigError>()),
          );
        }
      },
    );
  });

  group('subcommand parsers', () {
    test('parseAcceptCli parses keys, --reason, and target flags', () {
      final parsed = parseAcceptCli(const <String>[
        'k1',
        'k2',
        '--reason',
        'equivalent',
        '--since',
        'main',
      ]);
      expect(parsed.keys, equals(const <String>['k1', 'k2']));
      expect(parsed.reason, equals('equivalent'));
      expect(parsed.values.since, equals('main'));
      expect(
        () => parseAcceptCli(const <String>['--unknown-flag']),
        throwsA(isA<ConfigError>()),
      );
    });

    test('parseSkippedCli validates format', () {
      expect(
        parseSkippedCli(const <String>[]).format,
        equals(SkippedFormat.text),
      );
      expect(
        parseSkippedCli(const <String>['--format', 'json', '--since', 'HEAD'])
            .format,
        equals(SkippedFormat.json),
      );
      expect(
        () => parseSkippedCli(const <String>['--format', 'xml']),
        throwsA(isA<ConfigError>()),
      );
    });

    test(
      'parseSelectCli requires --since unless --help and validates format',
      () {
        final ok = parseSelectCli(const <String>[
          '--since',
          'main',
          '--format',
          'json',
        ]);
        expect(ok.format, equals(SelectFormat.json));
        expect(ok.values.since, equals('main'));
        expect(parseSelectCli(const <String>['--help']).values.help, isTrue);
        expect(
          () => parseSelectCli(const <String>[]),
          throwsA(isA<ConfigError>()),
        );
        expect(
          () => parseSelectCli(const <String>[
            '--since',
            'main',
            '--format',
            'yaml',
          ]),
          throwsA(isA<ConfigError>()),
        );
      },
    );

    test('parseInitSkillCli parses --dir, --force, and --help', () {
      final parsed = parseInitSkillCli(const <String>[
        '--dir',
        '.skills',
        '--force',
      ]);
      expect(parsed.dir, equals('.skills'));
      expect(parsed.force, isTrue);
      expect(parsed.help, isFalse);
      expect(
        () => parseInitSkillCli(const <String>['extra']),
        throwsA(isA<ConfigError>()),
      );
    });
  });

  group('kiri_check PBT CLI precedence', () {
    final sinceArb = constantFrom(const <String>['main', 'develop', 'HEAD~1']);
    final scopeArb = constantFrom(DiffScope.values);
    final intArb = integer(min: 1, max: 32);
    final heapArb = integer(min: 128, max: 8192);
    final boolArb = boolean();

    property('explicit CLI flag always overrides config file field', () {
      forAll(combine6(sinceArb, scopeArb, intArb, heapArb, boolArb, boolArb), (
        (String, DiffScope, int, int, bool, bool) args,
      ) async {
        final cliSince = args.$1;
        final cliScope = args.$2;
        final cliConcurrency = args.$3;
        final cliHeap = args.$4;
        final cliKillMatrix = args.$5;
        final cliFailOnSurvived = args.$6;

        final root = project(<String, Object?>{
          'since': 'config-ref',
          'scope': cliScope == DiffScope.node ? 'scope' : 'node',
          'concurrency': cliConcurrency + 1,
          'maxHeapMb': cliHeap + 64,
          'killMatrix': !cliKillMatrix,
          'failOnSurvived': !cliFailOnSurvived,
          'thresholds': <String, Object?>{'break': 90},
        });

        final resolved = await resolve(root, <String>[
          '--since',
          cliSince,
          '--scope',
          cliScope.wireName,
          '--concurrency',
          '$cliConcurrency',
          '--max-heap-mb',
          '$cliHeap',
          if (cliKillMatrix) '--kill-matrix' else '--no-kill-matrix',
          if (cliFailOnSurvived)
            '--fail-on-survived'
          else
            '--no-fail-on-survived',
          '--threshold-break',
          '55',
        ]);

        expect(resolved.run.since, equals(cliSince));
        expect(resolved.run.scope, equals(cliScope));
        expect(resolved.run.concurrency, equals(cliConcurrency));
        expect(resolved.run.maxHeapMb, equals(cliHeap));
        expect(resolved.run.killMatrix, equals(cliKillMatrix));
        expect(resolved.failOnSurvived, equals(cliFailOnSurvived));
        expect(resolved.thresholds.breakAt, equals(55.0));
      }, maxExamples: 30);
    });
  });
}
