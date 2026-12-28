import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/policy/config.dart';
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

  String project(Map<String, String> files) {
    final dir = Directory.systemTemp.createTempSync('mutator-config-');
    createdDirs.add(dir);
    for (final entry in files.entries) {
      final file = File(p.join(dir.path, entry.key));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry.value);
    }
    return dir.path;
  }

  final fullRaw = <String, Object?>{
    r'$schema':
        './node_modules/@mizchi/mutator/schema/mutator.config.schema.json',
    'include': <Object?>['lib/**/*.dart'],
    'exclude': <Object?>['lib/gen/**'],
    'since': 'main',
    'scope': 'scope',
    'concurrency': 2,
    'maxHeapMb': 1024,
    'shard': '1/4',
    'runner': 'dart-test',
    'vitestConfig': 'vitest.unit.config.ts',
    'arid': <String, Object?>{
      'callees': <Object?>['metrics.*'],
    },
    'experimentalCallgraph': true,
    'fullDryRun': false,
    'reporters': <Object?>['text', 'html'],
    'reportDir': 'reports/mutation',
    'thresholds': <String, Object?>{'high': 90, 'low': 70, 'break': 50},
    'failOnSurvived': true,
    'typecheck': 'auto',
    'typecheckTsconfig': 'tsconfig.mutants.json',
    'mutantsPerLine': 1,
    'timeBudget': 600,
    'critical': <Object?>['lib/src/auth/**'],
    'killMatrix': false,
  };

  group('validateConfig', () {
    test('accepts every documented field and empty config', () {
      final validated = validateConfig(fullRaw, 'mutator.json');
      expect(validated.toJson(), equals(fullRaw));
      expect(validateConfig(<String, Object?>{}, 'x').toJson(), isEmpty);
      final withNullableBreak = validateConfig(<String, Object?>{
        'arid': false,
        'typecheck': true,
        'thresholds': <String, Object?>{'break': null},
      }, 'x');
      expect(withNullableBreak.arid?.enabled, isFalse);
      expect(withNullableBreak.typecheck, equals(TypecheckMode.enabled));
      expect(withNullableBreak.thresholds?.breakAt, isNull);
    });

    test('rejects invalid shapes, unknown keys, out-of-range numbers, and bad shards', () {
      const cases = <(Object?, String)>[
        (<String, Object?>{'foo': 1}, 'unknown key "foo"'),
        (<String, Object?>{'include': 'src/**'}, 'include must be array'),
        (
          <String, Object?>{
            'include': <Object?>['a', 1],
          },
          'include[1] must be string',
        ),
        (
          <String, Object?>{'scope': 'file'},
          'scope must be one of "node", "scope"',
        ),
        (<String, Object?>{'concurrency': 1.5}, 'concurrency must be integer'),
        (<String, Object?>{'concurrency': 0}, 'concurrency must be >= 1'),
        (<String, Object?>{'maxHeapMb': 0}, 'maxHeapMb must be >= 1'),
        (<String, Object?>{'maxHeapMb': 1.5}, 'maxHeapMb must be integer'),
        (<String, Object?>{'shard': '5/4'}, 'shard must be INDEX/COUNT'),
        (<String, Object?>{'shard': '0/4'}, 'shard must be INDEX/COUNT'),
        (
          <String, Object?>{
            'reporters': <Object?>['xml'],
          },
          'reporters[0] must be one of "text", "json", "html", "agent", "simplify"',
        ),
        (
          <String, Object?>{
            'thresholds': <String, Object?>{'break': '50'},
          },
          'thresholds.break must be number | null',
        ),
        (
          <String, Object?>{
            'thresholds': <String, Object?>{'high': 120},
          },
          'thresholds.high must be <= 100',
        ),
        (
          <String, Object?>{
            'thresholds': <String, Object?>{'medium': 1},
          },
          'unknown key "thresholds.medium"',
        ),
        (
          <String, Object?>{
            'arid': <String, Object?>{'callee': <Object?>[]},
          },
          'unknown key "arid.callee"',
        ),
        (<String, Object?>{'arid': 'off'}, 'arid must be boolean | object'),
        (
          <String, Object?>{'critical': 'src/auth/**'},
          'critical must be array',
        ),
        (
          <String, Object?>{'typecheck': 'yes'},
          'typecheck must be one of true, false, "auto"',
        ),
        (
          <String, Object?>{'typecheckTsconfig': true},
          'typecheckTsconfig must be string',
        ),
        (<Object?>[], 'config must be object'),
      ];

      for (final (Object? input, String expectedMessage) in cases) {
        expect(
          () => validateConfig(input, 'mutator.json'),
          throwsA(
            isA<ConfigError>().having(
              (ConfigError e) => e.message,
              'message',
              contains('mutator.json: $expectedMessage'),
            ),
          ),
        );
      }
    });

    test('reports high < low', () {
      expect(
        () => validateConfig(<String, Object?>{
          'thresholds': <String, Object?>{'high': 50, 'low': 60},
        }, 'c'),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('c: thresholds.high (50) must be >= thresholds.low (60)'),
          ),
        ),
      );
    });

    test('defaultExclude includes all Dart codegen patterns', () {
      expect(
        defaultExclude,
        containsAll(<String>[
          'test/**',
          '**/*_test.dart',
          '**/*.g.dart',
          '**/*.freezed.dart',
          '**/*.gr.dart',
          '**/*.mocks.dart',
          '**/*.pb.dart',
          '**/*.pbenum.dart',
          '**/*.pbjson.dart',
        ]),
      );
    });
  });

  group('loadConfig', () {
    test('no config file returns null', () async {
      expect(await loadConfig(project(<String, String>{})), isNull);
    });

    test('loads mutator.yaml as primary over mutator.json', () async {
      final root = project(<String, String>{
        'mutator.yaml': '''
since: main
concurrency: 4
thresholds:
  high: 90
  low: 75
  break: 80
reporters:
  - text
  - json
''',
        'mutator.json': jsonEncode(<String, Object?>{'since': 'other'}),
      });
      final loaded = await loadConfig(root);
      expect(loaded, isNotNull);
      expect(loaded!.path, equals(p.join(root, 'mutator.yaml')));
      expect(loaded.config.since, equals('main'));
      expect(loaded.config.concurrency, equals(4));
      expect(loaded.config.thresholds?.high, equals(90));
      expect(loaded.config.thresholds?.low, equals(75));
      expect(loaded.config.thresholds?.breakAt, equals(80));
      expect(
        loaded.config.reporters,
        equals(const <Reporter>[Reporter.text, Reporter.json]),
      );
    });

    test(
      'loads mutator.yml and mutator.json and mutator.config.json',
      () async {
        final ymlRoot = project(<String, String>{
          'mutator.yml': 'scope: scope\n',
        });
        expect(
          (await loadConfig(ymlRoot))?.config.scope,
          equals(DiffScope.scope),
        );

        final jsonRoot = project(<String, String>{
          'mutator.json': jsonEncode(<String, Object?>{'since': 'main'}),
        });
        final jsonLoaded = await loadConfig(jsonRoot);
        expect(jsonLoaded?.path, equals(p.join(jsonRoot, 'mutator.json')));
        expect(jsonLoaded?.config.since, equals('main'));

        final legacyRoot = project(<String, String>{
          'mutator.config.json': jsonEncode(<String, Object?>{
            'fullDryRun': true,
          }),
        });
        expect((await loadConfig(legacyRoot))?.config.fullDryRun, isTrue);
      },
    );

    test('explicit path wins over root lookup', () async {
      final root = project(<String, String>{
        'mutator.yaml': 'since: a\n',
        'conf/ci.json': '{"since":"b"}',
        'conf/ci.yaml': 'since: c\n',
      });
      expect(
        (await loadConfig(root, p.join(root, 'conf/ci.json')))?.config.since,
        equals('b'),
      );
      expect(
        (await loadConfig(root, p.join(root, 'conf/ci.yaml')))?.config.since,
        equals('c'),
      );
    });

    test('errors name the file for invalid JSON, YAML, missing file, or schema violations', () async {
      final root = project(<String, String>{'mutator.json': '{"since": 1}'});
      await expectLater(
        loadConfig(root),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('mutator.json: since must be string'),
          ),
        ),
      );

      final badJson = project(<String, String>{'mutator.json': '{'});
      await expectLater(
        loadConfig(badJson),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('mutator.json: invalid JSON'),
          ),
        ),
      );

      final badYaml = project(<String, String>{'mutator.yaml': 'include: [a'});
      await expectLater(
        loadConfig(badYaml),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('mutator.yaml: invalid YAML'),
          ),
        ),
      );

      await expectLater(
        loadConfig(root, p.join(root, 'missing.yaml')),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('config file not found'),
          ),
        ),
      );
    });
  });

  group('JSON schemas', () {
    test(
      'mutator.config.schema.json matches configSchema and CONFIG_KEYS 1:1',
      () {
        final published = jsonDecode(
          File('schema/mutator.config.schema.json').readAsStringSync(),
        ) as Map<String, Object?>;
        expect(published, equals(configSchema.toJson()));
        final props =
            (published['properties']! as Map<String, Object?>).keys.toList()
              ..sort();
        final keys = List<String>.of(configKeys)..sort();
        expect(props, equals(keys));
      },
    );

    test('selection.schema.json is a valid Draft-07 schema with required v1 fields', () {
      final selection = jsonDecode(
        File('schema/selection.schema.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(
        selection[r'$schema'],
        equals('http://json-schema.org/draft-07/schema#'),
      );
      expect(
        selection['required'],
        equals(const <String>[
          'schemaVersion',
          'basis',
          'since',
          'files',
          'killers',
          'covering',
          'changedTests',
          'detections',
        ]),
      );
    });
  });
}
