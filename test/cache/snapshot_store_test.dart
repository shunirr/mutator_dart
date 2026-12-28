import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/cache/snapshot_paths.dart';
import 'package:mutator_dart/src/cache/snapshot_store.dart';
import 'package:mutator_dart/src/core/hash.dart' show hash;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/config.dart'
    show ConfigError, Shard, defaultInclude;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

MutantResult _result(
  String key,
  String file, {
  String scopeId = 'Scope.method',
  String scopeHash = 'h',
  MutantStatus status = MutantStatus.killed,
  List<String> killedBy = const <String>[],
  KillAttribution? attribution,
  List<String> coveredBy = const <String>[],
  double? durationMs,
  String? reason,
  bool matrix = false,
}) => MutantResult(
  key: key,
  file: file,
  scopeId: scopeId,
  scopeHash: scopeHash,
  status: status,
  killedBy: killedBy,
  attribution: attribution,
  coveredBy: coveredBy,
  durationMs: durationMs,
  reason: reason,
  matrix: matrix,
);

CliSnapshot _snapshot({
  String root = '/project',
  List<TestInfo> tests = const <TestInfo>[],
  List<MutantResult> results = const <MutantResult>[],
  Map<String, Object?> extra = const <String, Object?>{},
}) => CliSnapshot(
  toolVersion: 'v',
  envHash: 'e',
  results: results,
  tests: tests,
  extra: extra,
);

List<String> _tmpFiles(String directory, {String suffix = '.tmp'}) => <String>[
  for (final entity in Directory(directory).listSync(followLinks: false))
    if (p.basename(entity.path).endsWith(suffix)) entity.path,
]..sort();

void main() {
  group('snapshot format v2', () {
    final root = p.normalize('/project');
    final tests = <TestInfo>[
      for (var i = 0; i < 200; i++)
        TestInfo(
          id: 'test/some/long/path/file-${i % 20}.test.dart#describe block > case number $i',
          fingerprint: 'fp$i',
          durationMs: i.toDouble(),
        ),
    ];
    final results = <MutantResult>[
      for (var i = 0; i < 2000; i++)
        _result(
          'k$i',
          p.join(root, 'lib', 'module-${i % 30}.dart'),
          scopeId: 'Scope${i % 50}.method',
          scopeHash: 'h${i % 50}',
          status: i % 3 == 0
              ? MutantStatus.killed
              : i % 3 == 1
              ? MutantStatus.survived
              : MutantStatus.noCoverage,
          killedBy: i % 3 == 0 ? <String>[tests[i % 200].id] : const <String>[],
          coveredBy: i % 3 == 2
              ? const <String>[]
              : <String>[
                  for (final test in tests.sublist(i % 150, (i % 150) + 40))
                    test.id,
                ],
          durationMs: i % 2 == 1 ? i.toDouble() : null,
          reason: i % 3 == 1 && i % 4 < 2 ? 'notInfected' : null,
          matrix: i % 3 == 0 && i % 5 < 2,
        ),
    ];
    final snapshot = _snapshot(
      root: root,
      tests: tests,
      results: results,
      extra: <String, Object?>{
        'extra': <String, Object?>{
          'nested': <String>['kept as is'],
        },
      },
    );

    test('keeps named, whole-file and load failures distinct even when all have the same spelling', () {
      final dir = Directory.systemTemp.createTempSync('snap_attr_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final id = tests[0].id;
      final attribution = KillAttribution(
        tests: <String>[id],
        files: <String>[id],
        loadErrors: <String>[id],
      );
      final mixed = _snapshot(
        root: root,
        tests: tests,
        results: <MutantResult>[
          for (final r in <MutantResult>[results[0], results[3]])
            _result(
              r.key,
              r.file,
              scopeId: r.scopeId,
              scopeHash: r.scopeHash,
              status: r.status,
              killedBy: <String>[id],
              attribution: attribution,
              coveredBy: r.coveredBy,
              durationMs: r.durationMs,
              reason: r.reason,
              matrix: r.matrix,
            ),
        ],
      );
      writeSnapshot(path, mixed, root);
      expect(readSnapshot(path, root), equals(mixed));
    });

    test(
      'round-trips exactly (paths relative on disk, absolute in memory)',
      () {
        final dir = Directory.systemTemp.createTempSync('snap_roundtrip_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = p.join(dir.path, 'snapshot.json');
        writeSnapshot(path, snapshot, root);
        expect(readSnapshot(path, root), equals(snapshot));

        final disk = File(path).readAsStringSync();
        final decoded = jsonDecode(disk) as Map<String, Object?>;
        expect(decoded['format'], equals(2));
        expect(decoded['rows'], isA<List<Object?>>());
        expect(decoded['ids'], isA<List<Object?>>());
        expect(decoded['strings'], isA<List<Object?>>());
        expect(disk.contains(root), isFalse);
        expect(
          (decoded['strings']! as List<Object?>).every(
            (Object? s) => !p.isAbsolute(s! as String),
          ),
          isTrue,
        );
      },
    );

    test('keeps the reason of mutants proven equivalent by types', () {
      final dir = Directory.systemTemp.createTempSync('snap_equiv_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final equivalent = _result(
        results[2].key,
        results[2].file,
        scopeId: results[2].scopeId,
        scopeHash: results[2].scopeHash,
        status: MutantStatus.ignored,
        reason: 'equivalent: a.b is never nullish',
      );
      final withEquivalent = _snapshot(
        root: root,
        tests: tests,
        results: <MutantResult>[...results, equivalent],
      );
      writeSnapshot(path, withEquivalent, root);
      expect(readSnapshot(path, root), equals(withEquivalent));
    });

    test('stores repeated test ids, files and scopes once', () {
      final dir = Directory.systemTemp.createTempSync('snap_compact_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      writeSnapshot(path, snapshot, root);
      final naive = jsonEncode(<String, Object?>{
        'toolVersion': snapshot.toolVersion,
        'envHash': snapshot.envHash,
        'tests': <Object?>[for (final t in snapshot.tests) t.toJson()],
        'results': <Object?>[for (final r in snapshot.results) r.toJson()],
        ...snapshot.extra,
      }).length;
      expect(File(path).lengthSync(), lessThan(naive / 5));
    });

    test('reads the previous (uncompacted) format', () {
      final dir = Directory.systemTemp.createTempSync('snap_legacy_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final legacy = <String, Object?>{
        'toolVersion': 'v',
        'envHash': 'e',
        'tests': <Object?>[for (final t in tests) t.toJson()],
        'results': <Object?>[
          for (final r in snapshot.results)
            <String, Object?>{
              ...r.toJson(),
              'file': p.relative(r.file, from: root).replaceAll('\\', '/'),
            },
        ],
        'extra': snapshot.extra['extra'],
      };
      File(path).writeAsStringSync(jsonEncode(legacy));
      expect(readSnapshot(path, root), equals(snapshot));
    });

    test('legacy results keep absolute paths and extra fields', () {
      final dir = Directory.systemTemp.createTempSync('snap_legacy_abs_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final absoluteFile = p.join(root, 'lib', 'a.dart');
      final legacy = <String, Object?>{
        'toolVersion': 'v',
        'envHash': 'e',
        'tests': const <Object?>[],
        'results': <Object?>[_result('k', absoluteFile).toJson()],
        'custom': <String, Object?>{'a': 1},
      };
      File(path).writeAsStringSync(jsonEncode(legacy));
      final read = readSnapshot(path, root)!;
      expect(read.results.single.file, equals(absoluteFile));
      expect(read.tests, isEmpty);
      expect(
        read.extra,
        equals(<String, Object?>{
          'custom': <String, Object?>{'a': 1},
        }),
      );
    });

    test('encodes optional row fields compactly and decodes them back', () {
      final dir = Directory.systemTemp.createTempSync('snap_fields_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final full = _snapshot(
        root: root,
        tests: tests.sublist(0, 2),
        results: <MutantResult>[
          _result('plain', p.join(root, 'lib', 'a.dart')),
          _result('duration', p.join(root, 'lib', 'b.dart'), durationMs: 12.3),
          _result(
            'reason',
            p.join(root, 'lib', 'c.dart'),
            status: MutantStatus.survived,
            reason: 'notInfected',
            durationMs: 0.1,
          ),
          _result(
            'string-reason',
            p.join(root, 'lib', 'd.dart'),
            status: MutantStatus.ignored,
            reason: 'type error: missing_return',
          ),
          _result(
            'matrix',
            p.join(root, 'lib', 'e.dart'),
            durationMs: 5,
            matrix: true,
          ),
          _result(
            'attribution',
            p.join(root, 'lib', 'f.dart'),
            attribution: KillAttribution(
              tests: <String>[tests[0].id],
              files: <String>['file.test.dart#broken'],
              loadErrors: <String>['load.dart'],
            ),
          ),
          _result(
            'matrix-attribution',
            p.join(root, 'lib', 'g.dart'),
            matrix: true,
            durationMs: 7.5,
            reason: 'error: boom',
            attribution: KillAttribution(
              tests: <String>[tests[1].id],
              files: const <String>[],
              loadErrors: const <String>[],
            ),
          ),
        ],
      );
      writeSnapshot(path, full, root);
      final decoded =
          jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
      final rows = decoded['rows']! as List<Object?>;
      expect((rows[0]! as List<Object?>).length, equals(7));
      expect((rows[1]! as List<Object?>).length, equals(8));
      expect((rows[2]! as List<Object?>).length, equals(9));
      expect((rows[3]! as List<Object?>).length, equals(9));
      expect((rows[4]! as List<Object?>).length, equals(10));
      expect((rows[5]! as List<Object?>).length, equals(11));
      expect((rows[6]! as List<Object?>).length, equals(11));
      expect((rows[1]! as List<Object?>)[7], equals(12.3));
      expect((rows[2]! as List<Object?>)[7], equals(0.1));
      expect((rows[2]! as List<Object?>)[8], equals(1));

      final read = readSnapshot(path, root)!;
      expect(read, equals(full));
      expect(read.results[1].durationMs, equals(12.3));
      expect(read.results[2].durationMs, equals(0.1));
      expect(read.results[2].reason, equals('notInfected'));
      expect(read.results[3].reason, equals('type error: missing_return'));
      expect(read.results[4].matrix, isTrue);
      expect(read.results[4].reason, isNull);
      expect(read.results[6].matrix, isTrue);
      expect(read.results[6].reason, equals('error: boom'));
    });

    test('omits empty reasons and rounds durations like JS Math.round', () {
      final dir = Directory.systemTemp.createTempSync('snap_round_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final vals = <double>[-1.25, -0.04, 0.04, 0.05, 1.25, 11.1];
      final snap = _snapshot(
        root: root,
        results: <MutantResult>[
          _result('empty-reason', p.join(root, 'lib', 'a.dart'), reason: ''),
          for (var i = 0; i < vals.length; i++)
            _result(
              'r$i',
              p.join(root, 'lib', 'r$i.dart'),
              durationMs: vals[i],
              reason: 'notInfected',
            ),
        ],
      );
      writeSnapshot(path, snap, root);
      final read = readSnapshot(path, root)!;
      expect(read.results[0].reason, isNull);
      expect(read.results[0].durationMs, isNull);
      expect(<double?>[
        for (final r in read.results.skip(1)) r.durationMs,
      ], equals(<double>[-1.2, 0, 0, 0.1, 1.3, 11.1]));
    });

    test(
      'writes the same compact disk shape without trailing absolute paths',
      () {
        final dir = Directory.systemTemp.createTempSync('snap_deterministic_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final pathA = p.join(dir.path, 'a.json');
        final pathB = p.join(dir.path, 'b.json');
        writeSnapshot(pathA, snapshot, root);
        writeSnapshot(pathB, snapshot, root);
        expect(
          File(pathA).readAsStringSync(),
          equals(File(pathB).readAsStringSync()),
        );
      },
    );

    test('returns null for missing, malformed and invalid snapshots', () {
      final dir = Directory.systemTemp.createTempSync('snap_invalid_');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(readSnapshot(p.join(dir.path, 'missing.json'), root), isNull);

      final invalidPath = p.join(dir.path, 'invalid.json');
      File(invalidPath).writeAsStringSync('{not json');
      expect(readSnapshot(invalidPath, root), isNull);

      File(invalidPath).writeAsStringSync('[]');
      expect(readSnapshot(invalidPath, root), isNull);

      File(invalidPath)
          .writeAsStringSync(jsonEncode(<String, Object?>{'toolVersion': 'v'}));
      expect(readSnapshot(invalidPath, root), isNull);

      expect(
        decodeSnapshot(<String, Object?>{'tests': const <Object?>[]}, root),
        isNull,
      );
      expect(decodeSnapshot('string', root), isNull);
      expect(
        decodeSnapshot(<String, Object?>{
          'tests': const <Object?>[],
          'format': 2,
          'rows': const <Object?>[],
          'ids': const <Object?>[],
          'strings': const <Object?>[],
        }, root),
        isNull,
      );

      // Malformed format 2 rows.
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'format': 2,
          'ids': const <Object?>[],
          'strings': const <Object?>[],
          'rows': <Object?>[
            <Object?>['short'],
          ],
        }, root),
        isNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'format': 2,
          'ids': const <Object?>[],
          'strings': <Object?>['src/a.dart', 's'],
          'rows': <Object?>[
            <Object?>[
              'k',
              0,
              1,
              'h',
              'UnknownStatus',
              const <Object?>[],
              const <Object?>[],
            ],
          ],
        }, root),
        isNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'format': 2,
          'ids': const <Object?>[],
          'strings': const <Object?>[],
          'rows': <Object?>[
            <Object?>[
              'k',
              0,
              0,
              'h',
              'Killed',
              const <Object?>[],
              const <Object?>[],
            ],
          ],
        }, root),
        isNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'format': 2,
          'ids': const <Object?>[],
          'strings': <Object?>['src/a.dart', 's'],
          'rows': <Object?>[
            <Object?>[
              'k',
              0,
              1,
              'h',
              'Killed',
              const <Object?>[],
              const <Object?>[],
              null,
              0,
              0,
              <Object?>['bad'],
            ],
          ],
        }, root),
        isNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'format': 2,
          'ids': const <Object?>[],
          'strings': <Object?>['src/a.dart', 's'],
          'rows': <Object?>[
            <Object?>[
              'k',
              0,
              1,
              'h',
              'Killed',
              <Object?>['x'],
              const <Object?>[],
            ],
          ],
        }, root),
        isNull,
      );

      // Malformed legacy results.
      expect(
        decodeSnapshot(<String, Object?>{
          'tests': const <Object?>[],
          'results': const <Object?>[1],
        }, root),
        isNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'tests': const <Object?>[],
          'results': <Object?>[
            <String, Object?>{'key': 'k'},
          ],
        }, root),
        isNull,
      );
      // Missing toolVersion/envHash in rest.
      expect(
        decodeSnapshot(<String, Object?>{
          'tests': const <Object?>[],
          'results': const <Object?>[],
        }, root),
        isNull,
      );
    });

    test('CliSnapshot equality compares list lengths and contents', () {
      final a = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'fp', durationMs: 1),
        ],
        results: <MutantResult>[_result('k1', '/project/lib/a.dart')],
      );
      final b = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'fp', durationMs: 1),
          TestInfo(id: 't2', fingerprint: 'fp2', durationMs: 2),
        ],
        results: <MutantResult>[_result('k1', '/project/lib/a.dart')],
      );
      final c = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'fp', durationMs: 1),
        ],
        results: <MutantResult>[
          _result('k1', '/project/lib/a.dart'),
          _result('k2', '/project/lib/b.dart'),
        ],
      );
      final d = _snapshot(
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'other', durationMs: 1),
        ],
        results: <MutantResult>[_result('k1', '/project/lib/a.dart')],
      );
      expect(a, equals(a));
      expect(a == b, isFalse);
      expect(a == c, isFalse);
      expect(a == d, isFalse);
      expect(a.hashCode, equals(a.hashCode));
      expect(
        _snapshot(extra: const <String, Object?>{'x': 1}) ==
            _snapshot(extra: const <String, Object?>{'x': 2}),
        isFalse,
      );
      expect(
        _snapshot(extra: const <String, Object?>{'x': 1}) ==
            _snapshot(extra: const <String, Object?>{'y': 1}),
        isFalse,
      );
      expect(CliSnapshot.fromRunSnapshot(a.core, extra: a.extra), equals(a));
      expect(a.core.tests, equals(a.tests));
      expect(a.toString(), contains('CliSnapshot'));
    });

    test('decodes non-string map keys and non-map extras defensively', () {
      expect(decodeSnapshot(<Object?, Object?>{1: 'x'}, root), isNull);
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': const <Object?>[],
          'results': const <Object?>[],
          'listExtra': <Object?>[1, 2],
        }, root),
        isNotNull,
      );
      expect(
        decodeSnapshot(<String, Object?>{
          'toolVersion': 'v',
          'envHash': 'e',
          'tests': <Object?>[
            <String, Object?>{'id': 't', 'fingerprint': 'f', 'durationMs': 1.5},
          ],
          'results': const <Object?>[],
        }, root)!.tests.single.durationMs,
        equals(1.5),
      );
    });
  });

  group('atomic writes and publishSnapshot', () {
    test(
      'writeSnapshot creates parent directories and replaces atomically',
      () {
        final dir = Directory.systemTemp.createTempSync('snap_atomic_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final path = p.join(dir.path, 'nested', 'dir', 'snapshot.json');
        final first = _snapshot(
          results: <MutantResult>[
            _result('a', p.join('/project', 'lib', 'a.dart')),
          ],
        );
        final second = _snapshot(
          results: <MutantResult>[
            _result('b', p.join('/project', 'lib', 'b.dart')),
          ],
        );
        writeSnapshot(path, first, '/project');
        expect(readSnapshot(path, '/project'), equals(first));
        writeSnapshot(path, second, '/project');
        expect(readSnapshot(path, '/project'), equals(second));
        expect(_tmpFiles(p.dirname(path)), isEmpty);
      },
    );

    test('simulated mid-write failure leaves prior snapshot intact and cleans .tmp files', () {
      final dir = Directory.systemTemp.createTempSync('snap_fail_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = p.join(dir.path, 'snapshot.json');
      final before = _snapshot(
        results: <MutantResult>[
          _result('before', p.join('/project', 'lib', 'a.dart')),
        ],
      );
      final after = _snapshot(
        results: <MutantResult>[
          _result('after', p.join('/project', 'lib', 'b.dart')),
        ],
      );
      writeSnapshot(path, before, '/project');
      final originalBytes = File(path).readAsStringSync();
      String? tempSeen;
      expect(
        () => writeSnapshot(
          path,
          after,
          '/project',
          beforeCommit: (String temporary) {
            tempSeen = temporary;
            expect(File(temporary).existsSync(), isTrue);
            throw StateError('simulated mid-write failure');
          },
        ),
        throwsA(isA<StateError>()),
      );
      expect(tempSeen, isNotNull);
      expect(tempSeen!.endsWith('.tmp'), isTrue);
      expect(File(path).readAsStringSync(), equals(originalBytes));
      expect(readSnapshot(path, '/project'), equals(before));
      expect(File(tempSeen!).existsSync(), isFalse);
      expect(_tmpFiles(dir.path), isEmpty);
    });

    test('publishSnapshot copies atomically and preserves the source', () {
      final dir = Directory.systemTemp.createTempSync('snap_publish_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final scoped = p.join(dir.path, 'scopes', 'snapshot.json');
      final latest = p.join(dir.path, 'latest', 'snapshot.json');
      final snap = _snapshot(
        results: <MutantResult>[
          _result('a', p.join('/project', 'lib', 'a.dart')),
        ],
      );
      writeSnapshot(scoped, snap, '/project');
      publishSnapshot(scoped, latest);
      expect(
        File(latest).readAsStringSync(),
        equals(File(scoped).readAsStringSync()),
      );
      expect(File(scoped).existsSync(), isTrue);
      expect(_tmpFiles(p.dirname(latest)), isEmpty);

      // Publishing onto itself is a no-op and does not touch missing paths.
      publishSnapshot(latest, latest);

      final replacement = _snapshot(
        results: <MutantResult>[
          _result('b', p.join('/project', 'lib', 'b.dart')),
        ],
      );
      writeSnapshot(scoped, replacement, '/project');
      final latestBefore = File(latest).readAsStringSync();
      expect(
        () => publishSnapshot(
          scoped,
          latest,
          beforeCommit: (String temporary) {
            expect(File(temporary).existsSync(), isTrue);
            throw StateError('simulated publish failure');
          },
        ),
        throwsA(isA<StateError>()),
      );
      expect(File(latest).readAsStringSync(), equals(latestBefore));
      expect(_tmpFiles(p.dirname(latest)), isEmpty);

      publishSnapshot(scoped, latest);
      expect(
        File(latest).readAsStringSync(),
        equals(File(scoped).readAsStringSync()),
      );
    });
  });

  group('snapshotPaths', () {
    const root = '/p';
    final defaults = <String>[
      p.join(root, '.mutator', 'scopes', 'snapshot.json'),
      p.join(root, '.mutator', 'snapshot.json'),
    ];

    test('no include / exclude: the default scope', () {
      expect(snapshotFiles(root), equals(defaults));
    });

    test('the default include written out is still the default scope', () {
      expect(snapshotFiles(root, include: defaultInclude), equals(defaults));
      expect(
        snapshotFiles(root, include: defaultInclude, exclude: const <String>[]),
        equals(defaults),
      );
      expect(
        snapshotFiles(
          root,
          include: <String>[...defaultInclude, ...defaultInclude],
        ),
        equals(defaults),
      );
    });

    test('another include, or an exclude, is its own scope', () {
      expect(
        snapshotFiles(root, include: const <String>['lib/**/*.other.dart'])[0],
        isNot(defaults[0]),
      );
      expect(
        snapshotFiles(root, exclude: const <String>['lib/gen/**'])[0],
        isNot(defaults[0]),
      );
      expect(
        snapshotFiles(
          root,
          include: const <String>['lib/**/*.dart'],
          exclude: const <String>['lib/gen/**'],
        )[0],
        isNot(snapshotFiles(root, include: const <String>['lib/**/*.dart'])[0]),
      );
      expect(
        snapshotFiles(root, exclude: const <String>['b/**', 'a/**'])[0],
        equals(snapshotFiles(root, exclude: const <String>['a/**', 'b/**'])[0]),
      );
    });

    test(
      'snapshotPath overrides resolved paths and empty values fall through',
      () {
        expect(
          snapshotFiles(root, snapshotPath: '/custom/snap.json'),
          equals(<String>['/custom/snap.json']),
        );
        expect(snapshotFiles(root, snapshotPath: ''), equals(defaults));
      },
    );

    test('shards keep separate snapshot files', () {
      final shard1 = snapshotFiles(
        root,
        shard: const Shard(index: 1, total: 2),
      );
      final shard2 = snapshotFiles(
        root,
        shard: const Shard(index: 2, total: 2),
      );
      expect(
        shard1,
        equals(<String>[
          p.join(root, '.mutator', 'scopes', 'snapshot-shard-1-of-2.json'),
        ]),
      );
      expect(shard2, isNot(equals(shard1)));
      expect(
        snapshotFiles(
          root,
          include: const <String>['lib/**/*.dart'],
          shard: const Shard(index: 1, total: 2),
        )[0],
        contains('shard-1-of-2'),
      );
    });

    test('shared cache requires a git repository', () {
      final dir = Directory.systemTemp.createTempSync('mutator_paths_nogit_');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(
        () => snapshotFiles(dir.path, sharedCache: true, environment: 'env'),
        throwsA(isA<ConfigError>()),
      );
    });

    test('shared cache resolves under git common dir keyed by environment', () {
      final repo = Directory.systemTemp.createTempSync('mutator_paths_git_');
      addTearDown(() => repo.deleteSync(recursive: true));
      final init = Process.runSync('git', const <String>[
        'init',
        '-q',
      ], workingDirectory: repo.path);
      expect(init.exitCode, equals(0));
      final rootPath = Directory(repo.path).resolveSymbolicLinksSync();
      final envPath = snapshotFiles(
        rootPath,
        sharedCache: true,
        environment: 'env1',
      );
      expect(envPath, hasLength(1));
      expect(p.basename(envPath[0]), equals('snapshot-env1.json'));
      final common = Process.runSync('git', const <String>[
        'rev-parse',
        '--path-format=absolute',
        '--git-common-dir',
      ], workingDirectory: repo.path);
      final commonPath = p.normalize((common.stdout as String).trim());
      expect(
        envPath[0],
        equals(
          p.join(
            commonPath,
            'mutator',
            hash(_gitPrefix(rootPath)),
            'snapshot-env1.json',
          ),
        ),
      );

      // No environment: list matching files sorted; missing directory yields [].
      expect(snapshotFiles(rootPath, sharedCache: true), isEmpty);
      final directory = p.dirname(envPath[0]);
      Directory(directory).createSync(recursive: true);
      File(p.join(directory, 'snapshot-b.json')).writeAsStringSync('b');
      File(p.join(directory, 'snapshot-a.json')).writeAsStringSync('a');
      File(p.join(directory, 'other.json')).writeAsStringSync('other');
      File(p.join(directory, 'snapshot-wrong.txt')).writeAsStringSync('txt');
      File(p.join(directory, 'wrong-a.json')).writeAsStringSync('wrong');
      expect(
        snapshotFiles(rootPath, sharedCache: true),
        equals(<String>[
          p.join(directory, 'snapshot-a.json'),
          p.join(directory, 'snapshot-b.json'),
        ]),
      );

      // Custom scope selections and shards are separate shared caches.
      final custom = snapshotFiles(
        rootPath,
        sharedCache: true,
        include: const <String>['lib/**/*.other.dart'],
        environment: 'envX',
      );
      expect(custom[0], isNot(equals(envPath[0])));
      expect(p.basename(custom[0]), endsWith('-envX.json'));
      final sharded = snapshotFiles(
        rootPath,
        sharedCache: true,
        shard: const Shard(index: 1, total: 2),
        environment: 'env1',
      );
      expect(p.basename(sharded[0]), equals('snapshot-shard-1-of-2-env1.json'));
      final customDir = p.dirname(custom[0]);
      Directory(customDir).createSync(recursive: true);
      File(custom[0]).writeAsStringSync('custom');
      expect(
        snapshotFiles(
          rootPath,
          sharedCache: true,
          include: const <String>['lib/**/*.other.dart'],
        ),
        equals(<String>[custom[0]]),
      );

      // A monorepo subdirectory hashes its git prefix differently.
      final subdir = Directory(p.join(repo.path, 'sub'))..createSync();
      final subPath = snapshotFiles(
        subdir.path,
        sharedCache: true,
        environment: 'e',
      );
      expect(p.basename(subPath[0]), equals('snapshot-e.json'));
      expect(p.dirname(subPath[0]), isNot(equals(p.dirname(envPath[0]))));
    });
  });

  group('kiri_check PBT', () {
    late Directory tempDir;

    setUpAll(() {
      tempDir = Directory.systemTemp.createTempSync('mutator_snap_pbt_');
    });

    tearDownAll(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final nonEmpty = string(minLength: 1, maxLength: 8);
    final statusArb = constantFrom(MutantStatus.values);
    final reasonArb = constantFrom(const <String?>[
      null,
      'notInfected',
      'equivalent: a.b is never nullish',
      'type error: missing_return',
      'error: boom',
    ]);
    final refsArb = list(integer(min: 0, max: 6), maxLength: 4);
    final filePoolArb = constantFrom(const <String>[
      'lib/a.dart',
      'lib/src/deep/b.dart',
      'lib/with space/c.dart',
      'lib/unicode_é.dart',
      'bin/main.dart',
    ]);
    final resultArb = combine8(
      nonEmpty,
      filePoolArb,
      constantFrom(const <String>['main', 'Class.method', '<top:abcdef>']),
      constantFrom(const <String>['h1', 'h2', 'h3']),
      statusArb,
      refsArb,
      refsArb,
      combine5(
        integer(min: -1, max: 5000),
        reasonArb,
        boolean(),
        boolean(),
        combine3(refsArb, refsArb, refsArb),
      ),
    );
    final testArb = combine3(nonEmpty, nonEmpty, integer(min: 0, max: 1000));
    final extraArb = combine3(
      nonEmpty,
      boolean(),
      list(integer(min: 0, max: 50), maxLength: 3),
    );

    CliSnapshot buildSnapshotForTest(
      String root,
      List<(String, String, int)> rawTests,
      List<
        (
          String,
          String,
          String,
          String,
          MutantStatus,
          List<int>,
          List<int>,
          (int, String?, bool, bool, (List<int>, List<int>, List<int>)),
        )
      >
      rawResults,
      (String, bool, List<int>) rawExtra,
    ) {
      final tests = <TestInfo>[
        for (var i = 0; i < rawTests.length; i++)
          TestInfo(
            id: 't$i-${rawTests[i].$1}',
            fingerprint: rawTests[i].$2,
            durationMs: rawTests[i].$3 / 10,
          ),
      ];
      String ref(int index, String prefix) =>
          index < tests.length ? tests[index].id : '$prefix-$index';
      final results = <MutantResult>[];
      for (var i = 0; i < rawResults.length; i++) {
        final raw = rawResults[i];
        final opts = raw.$8;
        final tenths = opts.$1;
        final reason = opts.$2;
        final matrix = opts.$3;
        final hasAttribution = opts.$4;
        final attrRefs = opts.$5;
        results.add(
          _result(
            'k$i-${raw.$1}',
            p.join(root, raw.$2),
            scopeId: raw.$3,
            scopeHash: raw.$4,
            status: raw.$5,
            killedBy: <String>[for (final r in raw.$6) ref(r, 'gone')],
            coveredBy: <String>[for (final r in raw.$7) ref(r, 'gone')],
            durationMs: tenths < 0 ? null : tenths / 10,
            reason: reason,
            matrix: matrix,
            attribution: hasAttribution
                ? KillAttribution(
                    tests: <String>[for (final r in attrRefs.$1) ref(r, 'aux')],
                    files: <String>[for (final r in attrRefs.$2) ref(r, 'aux')],
                    loadErrors: <String>[
                      for (final r in attrRefs.$3) ref(r, 'aux'),
                    ],
                  )
                : null,
          ),
        );
      }
      return _snapshot(
        root: root,
        tests: tests,
        results: results,
        extra: <String, Object?>{
          'meta': <String, Object?>{
            'name': rawExtra.$1,
            'flag': rawExtra.$2,
            'items': rawExtra.$3,
          },
        },
      );
    }

    property('lossless round-trip isomorphism for arbitrary snapshots', () {
      forAll(
        combine4(
          list(testArb, maxLength: 5),
          list(resultArb, maxLength: 8),
          extraArb,
          integer(min: 0, max: 3),
        ),
        (tuple) {
          const root = '/work/project';
          final snapshot = buildSnapshotForTest(
            root,
            tuple.$1,
            tuple.$2,
            tuple.$3,
          );
          final path = p.join(
            tempDir.path,
            'roundtrip_${tuple.$4}_${DateTime.now().microsecondsSinceEpoch}.json',
          );
          addTearDown(() {
            final file = File(path);
            if (file.existsSync()) {
              file.deleteSync();
            }
          });
          writeSnapshot(path, snapshot, root);
          final decoded =
              jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
          expect(decoded['format'], equals(2));
          final read = readSnapshot(path, root);
          expect(read, equals(snapshot));
        },
        maxExamples: 60,
      );
    });

    property('path portability: rootA snapshot reads cleanly under rootB', () {
      forAll(
        combine3(
          list(filePoolArb, minLength: 1, maxLength: 5),
          integer(min: 0, max: 1000000),
          boolean(),
        ),
        (tuple) {
          final rootA = '/checkout/rootA-${tuple.$2}';
          final rootB = '/ci/workspace/rootB-${tuple.$2}';
          final files = <String>[
            for (var i = 0; i < tuple.$1.length; i++)
              p.join(rootA, tuple.$1[i]),
          ];
          final snapshot = _snapshot(
            root: rootA,
            tests: <TestInfo>[
              TestInfo(
                id: 't@file',
                fingerprint: 'fp',
                durationMs: tuple.$3 ? 1.5 : 2,
              ),
            ],
            results: <MutantResult>[
              for (var i = 0; i < files.length; i++)
                _result(
                  'k$i',
                  files[i],
                  scopeId: 'scope$i',
                  coveredBy: <String>[if (tuple.$3) 't@file'],
                  durationMs: i.toDouble(),
                ),
            ],
          );
          final path = p.join(
            tempDir.path,
            'portable_${tuple.$2}_${DateTime.now().microsecondsSinceEpoch}.json',
          );
          addTearDown(() {
            final file = File(path);
            if (file.existsSync()) {
              file.deleteSync();
            }
          });
          writeSnapshot(path, snapshot, rootA);
          final disk = File(path).readAsStringSync();
          expect(disk.contains(rootA), isFalse);
          expect(disk.contains('/checkout'), isFalse);

          final fromB = readSnapshot(path, rootB)!;
          expect(fromB.tests, equals(snapshot.tests));
          expect(fromB.extra, equals(snapshot.extra));
          for (var i = 0; i < files.length; i++) {
            expect(
              fromB.results[i].file,
              equals(p.normalize(p.join(rootB, tuple.$1[i]))),
            );
            expect(fromB.results[i].file.contains(rootA), isFalse);
          }
        },
        maxExamples: 50,
      );
    });
  });
}

String _gitPrefix(String root) {
  final result = Process.runSync('git', const <String>[
    'rev-parse',
    '--show-prefix',
  ], workingDirectory: root);
  return (result.stdout as String).trim();
}
