// ignore_for_file: constant_identifier_names
import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/ast/scope_tracker.dart' show extractScopes;
import 'package:mutator_dart/src/cache/reuse.dart'
    show
        MutationSettingsOptions,
        MutationSetup,
        environmentFiles,
        environmentHash,
        mutationSettings,
        snapshotVersion;
import 'package:mutator_dart/src/cache/snapshot_store.dart'
    show CliSnapshot, writeSnapshot;
import 'package:mutator_dart/src/core/ci_shard.dart' show Shard, ownsMutant;
import 'package:mutator_dart/src/core/classify.dart' show classifyRun;
import 'package:mutator_dart/src/core/runner_contract.dart'
    show FileErrorReport, MutantRunResult, RunReport, RunTestReport;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/exec/shard_scheduler.dart'
    show ShardedJob, runSharded;
import 'package:mutator_dart/src/impact/select_tests.dart';
import 'package:mutator_dart/src/policy/config.dart' show ConfigError;
import 'package:mutator_dart/src/policy/kill_matrix.dart'
    show MatrixRow, analyzeKillMatrix;
import 'package:mutator_dart/src/policy/options.dart' show parseSelectCli;
import 'package:mutator_dart/src/runner/dart_test_session.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const String _unitRoot = '/p';
const String A1 = 'test/a_test.dart#double';
const String A2 = 'test/a_test.dart#combo';
const String B1 = 'test/b_test.dart#greet';
const String C1 = 'test/c_test.dart#other';

int _keyCounter = 0;

MutantResult _result(
  String file,
  String scopeId,
  MutantStatus status,
  List<String> killedBy,
  List<String> coveredBy, {
  String? key,
  bool matrix = false,
  KillAttribution? attribution,
}) => MutantResult(
  key: key ?? 'k${_keyCounter++}',
  file: '$_unitRoot/$file',
  scopeId: scopeId,
  scopeHash: 'old',
  status: status,
  killedBy: killedBy,
  attribution: attribution,
  coveredBy: coveredBy,
  matrix: matrix,
);

SelectionInput _base({
  String root = _unitRoot,
  Shard? shard,
  List<MutantResult>? results,
  List<TestInfo>? tests,
  Map<String, String>? index,
  Map<String, Set<String>>? scopes,
  List<String>? changed,
  Set<String>? sources,
  Map<String, String>? testFiles,
  Map<String, List<String>>? deps,
  Map<String, List<String>>? sourceCoverage,
  List<String>? sourceCoverageIncomplete,
}) => SelectionInput(
  root: root,
  shard: shard,
  results:
      results ??
      <MutantResult>[
        _result(
          'src/a.dart',
          'double',
          MutantStatus.killed,
          <String>[A1],
          <String>[A1, A2],
        ),
        _result(
          'src/a.dart',
          'double',
          MutantStatus.killed,
          <String>[A1],
          <String>[A1, A2],
        ),
        _result(
          'src/a.dart',
          'double',
          MutantStatus.killed,
          <String>[A2],
          <String>[A1, A2],
        ),
        _result(
          'src/a.dart',
          'double',
          MutantStatus.survived,
          const <String>[],
          <String>[A1, A2, B1],
        ),
        _result(
          'src/a.dart',
          'isPositive',
          MutantStatus.killed,
          <String>[C1],
          <String>[C1],
        ),
        _result(
          'src/b.dart',
          'greet',
          MutantStatus.killed,
          <String>[B1],
          <String>[B1],
        ),
      ],
  tests:
      tests ??
      <TestInfo>[
        for (final id in <String>[A1, A2, B1, C1])
          TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
      ],
  index: index,
  scopes:
      scopes ??
      <String, Set<String>>{
        '$root/src/a.dart': <String>{'double'},
      },
  changed: changed ?? <String>['src/a.dart'],
  sources: sources ?? <String>{'src/a.dart', 'src/b.dart', 'src/new.dart'},
  testFiles:
      testFiles ??
      <String, String>{
        'test/a_test.dart': 'h',
        'test/b_test.dart': 'h',
        'test/c_test.dart': 'h',
      },
  deps:
      deps ??
      <String, List<String>>{
        'test/a_test.dart': <String>['src/a.dart', 'test/helper.dart'],
        'test/b_test.dart': <String>['src/b.dart'],
        'test/c_test.dart': <String>['src/a.dart'],
      },
  sourceCoverage: sourceCoverage,
  sourceCoverageIncomplete: sourceCoverageIncomplete ?? const <String>[],
);

List<Map<String, Object?>> _jsonRows(List<Picked> rows) =>
    <Map<String, Object?>>[for (final row in rows) row.toJson()];

void _validateSelectionSchema(Object? data) {
  final schema = jsonDecode(
    File('schema/selection.schema.json').readAsStringSync(),
  ) as Map<String, Object?>;
  expect(data, isA<Map<String, Object?>>());
  final map = data! as Map<String, Object?>;
  final required = (schema['required']! as List<Object?>).cast<String>();
  for (final field in required) {
    expect(map.containsKey(field), isTrue, reason: 'missing $field');
  }
  expect(map['schemaVersion'], equals(1));
  expect(map['basis'], anyOf(equals('snapshot'), equals('static')));
  expect(map['since'], isA<String>());
  expect((map['since']! as String).isNotEmpty, isTrue);

  final files = map['files']! as List<Object?>;
  expect(files.toSet().length, equals(files.length));
  for (final file in files) {
    expect(file, isA<String>());
    expect((file! as String).isNotEmpty, isTrue);
  }

  void validatePick(Object? raw, {bool killer = false}) {
    expect(raw, isA<Map<String, Object?>>());
    final row = raw! as Map<String, Object?>;
    expect(row['file'], isA<String>());
    expect((row['file']! as String).isNotEmpty, isTrue);
    expect(row['reason'], isA<String>());
    if (row.containsKey('test')) {
      expect(row['test'], isA<String>());
    }
    if (row.containsKey('kills')) {
      expect(row['kills'], isA<int>());
      expect(row['kills']! as int, greaterThanOrEqualTo(1));
    }
    if (row.containsKey('covers')) {
      expect(row['covers'], isA<int>());
      expect(row['covers']! as int, greaterThanOrEqualTo(0));
    }
    if (killer) {
      expect(row.containsKey('test'), isTrue);
      expect(row.containsKey('kills'), isTrue);
      expect(row.containsKey('covers'), isTrue);
    }
  }

  for (final raw in map['killers']! as List<Object?>) {
    validatePick(raw, killer: true);
  }
  for (final raw in map['covering']! as List<Object?>) {
    validatePick(raw);
  }
  for (final raw in map['changedTests']! as List<Object?>) {
    validatePick(raw);
  }
  for (final raw in map['detections']! as List<Object?>) {
    expect(raw, isA<Map<String, Object?>>());
    final row = raw! as Map<String, Object?>;
    expect(row['source'], isA<String>());
    expect((row['source']! as String).isNotEmpty, isTrue);
    expect(row['scopeId'], isA<String>());
    expect(row['file'], isA<String>());
    expect((row['file']! as String).isNotEmpty, isTrue);
    expect(row['kills'], isA<int>());
    expect(row['kills']! as int, greaterThanOrEqualTo(1));
    expect(row['fullMatrixKills'], isA<int>());
    expect(row['fullMatrixKills']! as int, greaterThanOrEqualTo(0));
  }
  if (map['basis'] == 'static') {
    expect(map['killers'], isEmpty);
    expect(map['detections'], isEmpty);
  }
}

void main() {
  group('selectTests', () {
    test(
      'credits a failing test but not another module that failed to load',
      () {
        final verdict = classifyRun(
          RunReport(
            selected: <String>{A1},
            tests: <RunTestReport>[
              RunTestReport(
                id: A1,
                failed: true,
                messages: const <String>['failed'],
              ),
            ],
            fileErrors: const <FileErrorReport>[
              FileErrorReport(file: 'test/b_test.dart', message: 'cannot load'),
            ],
            runErrors: const <String>[],
          ),
        );
        final row = MutantResult(
          key: _result(
            'src/a.dart',
            'double',
            MutantStatus.killed,
            const <String>[],
            const <String>[],
          ).key,
          file: '$_unitRoot/src/a.dart',
          scopeId: 'double',
          scopeHash: 'old',
          status: verdict.status,
          killedBy: verdict.killedBy,
          attribution: verdict.attribution,
          coveredBy: const <String>[A1],
          matrix: true,
        );
        final selection = selectTests(_base(results: <MutantResult>[row]));
        expect(
          selection.detections
              .map((TestFileDetection d) => d.toJson())
              .toList(),
          equals(<Map<String, Object?>>[
            <String, Object?>{
              'source': 'src/a.dart',
              'scopeId': 'double',
              'file': 'test/a_test.dart',
              'kills': 1,
              'fullMatrixKills': 0,
            },
          ]),
        );
        expect(selectionFiles(selection), equals(<String>['test/a_test.dart']));
      },
    );

    test('a whole-file failure can have the same path as a collected test ID', () {
      const path = 'test/a_test.dart#other_test.dart';
      final verdict = classifyRun(
        RunReport(
          selected: <String>{B1},
          tests: <RunTestReport>[
            RunTestReport(
              id: B1,
              fileOnly: path,
              failed: true,
              messages: const <String>[],
            ),
          ],
          fileErrors: const <FileErrorReport>[],
          runErrors: const <String>[],
        ),
      );
      final row = MutantResult(
        key: _result(
          'src/a.dart',
          'double',
          MutantStatus.killed,
          const <String>[],
          const <String>[],
        ).key,
        file: '$_unitRoot/src/a.dart',
        scopeId: 'double',
        scopeHash: 'old',
        status: verdict.status,
        killedBy: verdict.killedBy,
        attribution: verdict.attribution,
        coveredBy: const <String>[],
        matrix: true,
      );
      final selection = selectTests(
        _base(
          tests: <TestInfo>[
            TestInfo(id: path, fingerprint: 'fp', durationMs: 1),
          ],
          testFiles: <String, String>{path: 'h', 'test/a_test.dart': 'h'},
          results: <MutantResult>[row],
        ),
      );
      expect(
        selection.detections.map((TestFileDetection d) => d.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'source': 'src/a.dart',
            'scopeId': 'double',
            'file': path,
            'kills': 1,
            'fullMatrixKills': 0,
          },
        ]),
      );
      expect(selection.killers, isEmpty);
      final matrix = analyzeKillMatrix(
        <MatrixRow>[
          MatrixRow(
            key: row.key,
            status: row.status,
            killedBy: row.killedBy,
            attribution: row.attribution,
            coveredBy: row.coveredBy,
            matrix: row.matrix,
          ),
        ],
        <String>[path],
      );
      expect(matrix.mutants.full, equals(0));
      expect(matrix.mutants.incomplete, equals(1));
      expect(matrix.observations!.single.test, equals(path));
      expect(matrix.observations!.single.kills, equals(0));
      // sinceFocus is exercised in since_test; verify its input shape here too.
      expect(row.status, equals(MutantStatus.killed));
    });

    test('matrix shards retain both kinds of detection and exclude the load-error shard', () async {
      final verdicts = <MutantRunResult>[
        MutantRunResult(
          status: MutantStatus.killed,
          killedBy: const <String>[A1],
          durationMs: 1,
        ),
        classifyRun(
          RunReport(
            selected: <String>{B1},
            tests: <RunTestReport>[
              RunTestReport(
                id: B1,
                fileOnly: 'test/b_test.dart',
                failed: true,
                messages: const <String>[],
              ),
            ],
            fileErrors: const <FileErrorReport>[],
            runErrors: const <String>[],
          ),
        ).toRunResult(1),
        MutantRunResult(
          status: MutantStatus.runtimeError,
          killedBy: const <String>['test/c_test.dart'],
          durationMs: 1,
        ),
      ];
      final results = <MutantResult>[];
      final job = _TestShardJob(<List<String>>[
        <String>['0'],
        <String>['1'],
        <String>['2'],
      ]);
      await runSharded<_TestShardJob>(
        workers: 2,
        jobs: <_TestShardJob>[job],
        allShards: true,
        run: (int worker, _TestShardJob job, List<String> shard) async =>
            verdicts[int.parse(shard.single)],
        onDone: (_TestShardJob job, MutantRunResult outcome) {
          results.add(
            MutantResult(
              key: _result(
                'src/a.dart',
                'double',
                MutantStatus.killed,
                const <String>[],
                const <String>[],
              ).key,
              file: '$_unitRoot/src/a.dart',
              scopeId: 'double',
              scopeHash: 'old',
              status: outcome.status,
              killedBy: outcome.killedBy,
              attribution: outcome.attribution,
              coveredBy: const <String>[A1],
              matrix: true,
            ),
          );
        },
      );
      final selection = selectTests(_base(results: results));
      expect(
        selection.detections
            .map((TestFileDetection d) => <Object?>[d.file, d.fullMatrixKills])
            .toList(),
        equals(<List<Object?>>[
          <Object?>['test/a_test.dart', 0],
          <Object?>['test/b_test.dart', 0],
        ]),
      );
      expect(
        selection.killers.map((Picked p) => p.test).toList(),
        equals(<String>[A1]),
      );
    });

    test('a whole-file kill is a file detection, never an individual killer or a complete matrix', () {
      const file = 'test/a_test.dart';
      final selection = selectTests(
        _base(
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              <String>[file],
              <String>[A1],
              matrix: true,
            ),
            _result(
              'src/a.dart',
              'double',
              MutantStatus.runtimeError,
              const <String>['test/b_test.dart'],
              <String>[B1],
            ),
            _result('src/a.dart', 'double', MutantStatus.killed, const <String>[
              'test/gone_test.dart',
            ], const <String>[]),
          ],
        ),
      );
      expect(
        selection.detections.map((TestFileDetection d) => d.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'source': 'src/a.dart',
            'scopeId': 'double',
            'file': file,
            'kills': 1,
            'fullMatrixKills': 0,
          },
        ]),
      );
      expect(selection.killers, isEmpty);
      expect(
        selectionFiles(selection),
        equals(<String>[file, 'test/b_test.dart']),
      );
    });

    test(
      'counts a mutation once per detecting file and scope even across tests',
      () {
        const file = 'test/a#b_test.dart';
        final index = <String, String>{A1: file, A2: file};
        final selection = selectTests(
          _base(
            index: index,
            testFiles: <String, String>{file: 'h', 'test/b_test.dart': 'h'},
            scopes: <String, Set<String>>{
              '$_unitRoot/src/a.dart': <String>{'double', 'other'},
            },
            results: <MutantResult>[
              _result(
                'src/a.dart',
                'double',
                MutantStatus.killed,
                <String>[A1, A2, B1, A1],
                <String>[A1, A2, B1],
                matrix: true,
              ),
              _result(
                'src/a.dart',
                'double',
                MutantStatus.killed,
                <String>[A2],
                <String>[A1, A2],
              ),
              _result(
                'src/a.dart',
                'other',
                MutantStatus.killed,
                <String>[A1, file],
                <String>[A1],
              ),
              _result(
                'src/a.dart',
                'other',
                MutantStatus.runtimeError,
                <String>[file],
                <String>[A1],
              ),
              _result(
                'src/a.dart',
                'other',
                MutantStatus.killed,
                const <String>['removed#test'],
                <String>[A1],
              ),
              _result(
                'src/b.dart',
                'other',
                MutantStatus.killed,
                <String>[B1],
                <String>[B1],
              ),
            ],
          ),
        );
        expect(
          selection.detections
              .map((TestFileDetection d) => d.toJson())
              .toList(),
          equals(<Map<String, Object?>>[
            <String, Object?>{
              'source': 'src/a.dart',
              'scopeId': 'double',
              'file': file,
              'kills': 2,
              'fullMatrixKills': 1,
            },
            <String, Object?>{
              'source': 'src/a.dart',
              'scopeId': 'double',
              'file': 'test/b_test.dart',
              'kills': 1,
              'fullMatrixKills': 1,
            },
            <String, Object?>{
              'source': 'src/a.dart',
              'scopeId': 'other',
              'file': file,
              'kills': 1,
              'fullMatrixKills': 0,
            },
          ]),
        );
        expect(
          selectionFiles(selection),
          equals(<String>[file, 'test/b_test.dart']),
        );
      },
    );

    test('source coverage selects scopes without mutants and retains incomplete observations', () {
      final selection = selectTests(
        _base(
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'identity'},
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#identity': <String>[A1],
          },
          sourceCoverageIncomplete: <String>[C1],
        ),
      );
      expect(
        _jsonRows(selection.covering),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'test': A1,
            'file': 'test/a_test.dart',
            'reason': 'executed src/a.dart#identity',
          },
          <String, Object?>{
            'file': 'test/c_test.dart',
            'reason': 'incomplete source coverage for src/a.dart#identity',
          },
        ]),
      );
    });

    test('source coverage guards skip known killers and check incomplete candidates', () {
      bool hasIncomplete(Selection selection, String file) =>
          selection.covering.any(
            (Picked row) =>
                row.file == file &&
                row.reason.startsWith('incomplete source coverage'),
          );

      final killedNoCovers = selectTests(
        _base(
          results: <MutantResult>[
            _result('src/a.dart', 'double', MutantStatus.killed, <String>[
              A1,
            ], const <String>[]),
          ],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[A1],
          },
        ),
      );
      expect(killedNoCovers.covering, isEmpty);

      final ghost = selectTests(
        _base(
          results: const <MutantResult>[],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/b_test.dart': <String>['src/a.dart'],
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[A1],
          },
          sourceCoverageIncomplete: const <String>['test/b_test.dart#ghost'],
        ),
      );
      expect(hasIncomplete(ghost, 'test/b_test.dart'), isFalse);

      final noDep = selectTests(
        _base(
          results: const <MutantResult>[],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/b_test.dart': <String>['src/b.dart'],
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[],
          },
          sourceCoverageIncomplete: const <String>[B1],
        ),
      );
      expect(hasIncomplete(noDep, 'test/b_test.dart'), isFalse);

      final killed = selectTests(
        _base(
          results: <MutantResult>[
            _result('src/a.dart', 'double', MutantStatus.killed, <String>[
              A1,
            ], const <String>[]),
          ],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/a_test.dart': <String>['src/a.dart'],
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[],
          },
          sourceCoverageIncomplete: const <String>[A1],
        ),
      );
      expect(hasIncomplete(killed, 'test/a_test.dart'), isFalse);

      final covered = selectTests(
        _base(
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.survived,
              const <String>[],
              <String>[B1],
            ),
          ],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/b_test.dart': <String>['src/a.dart'],
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[],
          },
          sourceCoverageIncomplete: const <String>[B1],
        ),
      );
      expect(hasIncomplete(covered, 'test/b_test.dart'), isFalse);

      final observed = selectTests(
        _base(
          results: const <MutantResult>[],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/a_test.dart': <String>['src/a.dart'],
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[A1],
          },
          sourceCoverageIncomplete: const <String>[A1],
        ),
      );
      expect(hasIncomplete(observed, 'test/a_test.dart'), isFalse);

      final nullObserved = selectTests(
        _base(
          results: const <MutantResult>[],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          deps: <String, List<String>>{
            'test/c_test.dart': <String>['src/a.dart'],
          },
          sourceCoverage: const <String, List<String>>{},
          sourceCoverageIncomplete: const <String>[C1],
        ),
      );
      expect(hasIncomplete(nullObserved, 'test/c_test.dart'), isTrue);
    });

    test(
      'ranks killers of changed scopes by kills, then other covering tests',
      () {
        final selection = selectTests(_base());
        expect(
          _jsonRows(selection.killers),
          equals(<Map<String, Object?>>[
            <String, Object?>{
              'test': A1,
              'file': 'test/a_test.dart',
              'kills': 2,
              'covers': 4,
              'reason': 'killed 2 mutants in src/a.dart#double',
            },
            <String, Object?>{
              'test': A2,
              'file': 'test/a_test.dart',
              'kills': 1,
              'covers': 4,
              'reason': 'killed 1 mutant in src/a.dart#double',
            },
          ]),
        );
        expect(
          _jsonRows(selection.covering),
          equals(<Map<String, Object?>>[
            <String, Object?>{
              'test': B1,
              'file': 'test/b_test.dart',
              'covers': 1,
              'reason': 'covers 1 mutant in src/a.dart#double',
            },
          ]),
        );
        expect(selection.changedTests, isEmpty);
        expect(
          selectionFiles(selection),
          equals(<String>['test/a_test.dart', 'test/b_test.dart']),
        );
      },
    );

    test('ranks ties using cover counts and then lexicographic test id', () {
      final selection = selectTests(
        _base(
          tests: <TestInfo>[
            for (final id in <String>['b#t', 'a#t', 'c#t', 'd#t'])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              const <String>['b#t'],
              const <String>['b#t', 'a#t', 'c#t', 'd#t'],
            ),
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              const <String>['a#t'],
              const <String>['a#t', 'c#t'],
            ),
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              const <String>['c#t'],
              const <String>['c#t', 'b#t'],
            ),
          ],
        ),
      );
      expect(
        selection.killers.map((Picked p) => p.test).toList(),
        equals(<String>['c#t', 'a#t', 'b#t']),
      );
      expect(
        selection.covering.map((Picked p) => p.test).toList(),
        equals(<String>['d#t']),
      );
      // d#t only covers; its count is highest, but it is not a killer.
      final withCover = selectTests(
        _base(
          tests: <TestInfo>[
            for (final id in <String>['a#t', 'b#t'])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              const <String>['a#t'],
              const <String>['a#t', 'b#t'],
            ),
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              const <String>['b#t'],
              const <String>['a#t', 'b#t'],
            ),
          ],
        ),
      );
      expect(
        withCover.killers.map((Picked p) => p.test).toList(),
        equals(<String>['a#t', 'b#t']),
      );
    });

    test('matches scopes by file and id, not by hash', () {
      final selection = selectTests(_base());
      expect(
        selection.killers.map((Picked p) => p.test).toList(),
        equals(<String>[A1, A2]),
      );
    });

    test('tests no longer collected are left out', () {
      final selection = selectTests(
        _base(
          tests: <TestInfo>[
            for (final id in <String>[A2, B1, C1])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
        ),
      );
      expect(
        selection.killers.map((Picked p) => p.test).toList(),
        equals(<String>[A2]),
      );
    });

    test('changed test files come last; a changed helper brings importers', () {
      final selection = selectTests(
        _base(
          changed: <String>[
            'src/a.dart',
            'test/c_test.dart',
            'test/new_test.dart',
            'test/helper.dart',
            'README.md',
          ],
        ),
      );
      expect(
        _jsonRows(selection.changedTests),
        equals(<Map<String, Object?>>[
          <String, Object?>{'file': 'test/c_test.dart', 'reason': 'changed'},
          <String, Object?>{'file': 'test/new_test.dart', 'reason': 'changed'},
          <String, Object?>{
            'file': 'test/a_test.dart',
            'reason': 'imports test/helper.dart',
          },
        ]),
      );
      expect(
        selectionFiles(selection),
        equals(<String>[
          'test/a_test.dart',
          'test/b_test.dart',
          'test/c_test.dart',
          'test/new_test.dart',
        ]),
      );
      final report = SelectionReport(
        since: 'HEAD',
        basis: SelectionBasis.snapshot,
        selection: selection,
      );
      _validateSelectionSchema(report.toJson());
    });

    test('a changed scope without snapshot data falls back to importers', () {
      final selection = selectTests(
        _base(
          scopes: <String, Set<String>>{
            '$_unitRoot/src/b.dart': <String>{'shout'},
          },
          changed: <String>['src/b.dart'],
        ),
      );
      expect(selection.killers, isEmpty);
      expect(
        _jsonRows(selection.covering),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'file': 'test/b_test.dart',
            'reason': 'imports src/b.dart (no snapshot data for shout)',
          },
        ]),
      );
    });

    test('a new source file nothing imported yet selects nothing', () {
      final selection = selectTests(
        _base(
          scopes: <String, Set<String>>{
            '$_unitRoot/src/new.dart': <String>{'f'},
          },
          changed: <String>['src/new.dart'],
        ),
      );
      expect(selectionFiles(selection), isEmpty);
    });

    test(
      'source coverage cannot exclude E2Es for a new file with no dependencies',
      () {
        final selection = selectTests(
          _base(
            scopes: <String, Set<String>>{
              '$_unitRoot/src/new.dart': <String>{'f'},
            },
            sourceCoverage: const <String, List<String>>{},
            changed: <String>['src/new.dart'],
          ),
        );
        expect(
          selectionFiles(selection),
          equals(<String>[
            'test/a_test.dart',
            'test/b_test.dart',
            'test/c_test.dart',
          ]),
        );
      },
    );

    test('a test file already selected for its tests is not repeated in the file list', () {
      final selection = selectTests(
        _base(changed: <String>['src/a.dart', 'test/a_test.dart']),
      );
      expect(
        _jsonRows(selection.changedTests),
        equals(<Map<String, Object?>>[
          <String, Object?>{'file': 'test/a_test.dart', 'reason': 'changed'},
        ]),
      );
      expect(
        selectionFiles(selection),
        equals(<String>['test/a_test.dart', 'test/b_test.dart']),
      );
    });

    test('selected observations and source coverage branches', () {
      final shard = const Shard(index: 1, total: 2);
      var ownedKey = 'key-0';
      var otherKey = 'key-1';
      for (var i = 0; i < 100; i++) {
        if (ownsMutant('key-$i', shard)) {
          ownedKey = 'key-$i';
        } else {
          otherKey = 'key-$i';
        }
      }
      final owned = selectTests(
        _base(
          shard: shard,
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              <String>[A1],
              <String>[A1],
              key: ownedKey,
            ),
          ],
        ),
      );
      expect(owned.killers, isNotEmpty);
      final filtered = selectTests(
        _base(
          shard: shard,
          results: <MutantResult>[
            _result(
              'src/a.dart',
              'double',
              MutantStatus.killed,
              <String>[A1],
              <String>[A1],
              key: otherKey,
            ),
          ],
        ),
      );
      expect(filtered.killers, isNotEmpty);
      // The unowned result still contributes scopes and covering data.
      expect(filtered.covering, isNotEmpty);
      final withObserved = selectTests(
        _base(
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'double'},
          },
          sourceCoverage: <String, List<String>>{
            'src/a.dart#double': <String>[A1, 'not-present#x'],
          },
        ),
      );
      expect(withObserved.killers, isNotEmpty);
      final unreached = selectTests(
        _base(
          results: const <MutantResult>[],
          scopes: <String, Set<String>>{
            '$_unitRoot/src/a.dart': <String>{'unreached'},
          },
          sourceCoverage: const <String, List<String>>{
            'src/a.dart#unreached': <String>[],
          },
        ),
      );
      expect(
        unreached.covering.any(
          (Picked row) =>
              row.reason ==
              'imports src/a.dart (no snapshot data for unreached)',
        ),
        isTrue,
      );
      expect(
        unreached.covering.any(
          (Picked row) => row.reason.contains('no source coverage'),
        ),
        isFalse,
      );
    });
  });

  group('mutator select-tests', () {
    late List<Directory> tempDirs;

    setUp(() {
      tempDirs = <Directory>[];
    });

    tearDown(() {
      for (final dir in tempDirs) {
        if (dir.existsSync()) {
          dir.deleteSync(recursive: true);
        }
      }
    });

    String writeFile(String root, String rel, String content) {
      final file = File(p.join(root, rel));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(content);
      return file.path;
    }

    String git(String root, List<String> args) {
      final result = Process.runSync(
        'git',
        args,
        workingDirectory: root,
        environment: <String, String>{
          ...Platform.environment,
          'GIT_AUTHOR_NAME': 'Fixture',
          'GIT_AUTHOR_EMAIL': 'fixture@example.com',
          'GIT_COMMITTER_NAME': 'Fixture',
          'GIT_COMMITTER_EMAIL': 'fixture@example.com',
        },
      );
      if (result.exitCode != 0) {
        throw StateError('git ${args.join(' ')} failed: ${result.stderr}');
      }
      return result.stdout as String;
    }

    String makeRepo(Map<String, String> files) {
      final dir = Directory.systemTemp.createTempSync('mutator-select-');
      tempDirs.add(dir);
      final root = dir.path;
      git(root, <String>['init', '-q', '-b', 'main']);
      final all = <String, String>{'.gitignore': '.mutator/\n', ...files};
      all.forEach((String rel, String content) {
        writeFile(root, rel, content);
      });
      git(root, <String>['add', '-A']);
      git(root, <String>['commit', '-q', '-m', 'init']);
      return root;
    }

    Map<String, Object?> scopesFor(String file, String source) =>
        <String, Object?>{
          for (final scope in extractScopes(file, source))
            scope.id: <String, Object?>{
              'hash': scope.hash,
              if (scope.declares != null) 'declares': scope.declares,
              if (scope.pure != null) 'pure': scope.pure,
            },
        };

    void writeSnapshotAt(
      String root, {
      required List<MutantResult> results,
      required List<TestInfo> tests,
      required Map<String, Object?> scopes,
      required Map<String, String> testFiles,
      required Map<String, List<String>> deps,
      required Map<String, String> index,
      Map<String, List<String>>? sourceCoverage,
      String? envHash,
      String? toolVersion,
      String? path,
      bool includeScopes = true,
      bool includeEnvFiles = true,
      bool includeIndex = true,
    }) {
      final envFiles = environmentFiles(root);
      final computedEnv =
          envHash ??
          environmentHash(
            root,
            mutationSettings(
              MutationSettingsOptions(root: root),
              const MutationSetup(),
            ),
            envFiles,
          );
      final snapshot = CliSnapshot(
        toolVersion: toolVersion ?? snapshotVersion,
        envHash: computedEnv,
        results: results,
        tests: tests,
        extra: <String, Object?>{
          if (includeEnvFiles) 'envFiles': envFiles,
          'testFiles': testFiles,
          'deps': deps,
          if (includeIndex)
            'index': <String, Object?>{
              for (final entry in index.entries)
                entry.key: <String, Object?>{
                  'module': entry.value,
                  'taskId': entry.key,
                },
            },
          if (includeScopes) 'scopes': scopes,
          'sourceCoverage': ?sourceCoverage,
        },
      );
      writeSnapshot(
        path ?? p.join(root, '.mutator', 'snapshot.json'),
        snapshot,
        root,
      );
    }

    MutantResult absResult({
      required String root,
      required String file,
      required String scopeId,
      required String scopeHash,
      required MutantStatus status,
      List<String> killedBy = const <String>[],
      List<String> coveredBy = const <String>[],
      String key = 'k',
      bool matrix = false,
      KillAttribution? attribution,
    }) => MutantResult(
      key: key,
      file: p.normalize(p.join(root, file)),
      scopeId: scopeId,
      scopeHash: scopeHash,
      status: status,
      killedBy: killedBy,
      attribution: attribution,
      coveredBy: coveredBy,
      matrix: matrix,
    );

    test(
      'without a snapshot, selects dependents without executing tests',
      () async {
        const aSource = 'int double(int n) {\n  return n * 2;\n}\n';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': aSource,
          'lib/b.dart': "String greet(String name) {\n  return name.length > 0 ? 'hello \$name' : 'hello';\n}\n",
          'test/a_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
          'test/b_test.dart':
              "import '../lib/b.dart';\nvoid main() {\n  greet('a');\n}\n",
        });
        writeFile(
          root,
          'lib/a.dart',
          'int double(int n) {\n  return n + n;\n}\n',
        );
        final report = await selectTestsSince(root: root, since: 'HEAD');
        expect(report.basis, equals(SelectionBasis.static));
        expect(report.killers, isEmpty);
        expect(report.detections, isEmpty);
        expect(report.files, equals(<String>['test/a_test.dart']));
        expect(report.changedTests, isEmpty);
        final json = report.toJson();
        expect(json['schemaVersion'], equals(1));
        expect(json['since'], equals('HEAD'));
        expect(json['basis'], equals('static'));
        expect(
          (json['covering']! as List<Object?>).single,
          equals(<String, Object?>{
            'file': 'test/a_test.dart',
            'reason': 'imports lib/a.dart',
          }),
        );
        _validateSelectionSchema(json);

        writeFile(
          root,
          'test/a_test.dart',
          "import '../lib/a.dart';\nvoid main() {\n  double(3);\n}\n",
        );
        final changedReport = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          changedReport.changedTests.map((Picked row) => row.toJson()).toList(),
          equals(<Map<String, Object?>>[
            <String, Object?>{'file': 'test/a_test.dart', 'reason': 'changed'},
          ]),
        );
        expect(changedReport.covering, isNotEmpty);
        _validateSelectionSchema(changedReport.toJson());
      },
    );

    test('after a snapshot, an edited function selects its killers without running', () async {
      const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
      const baseB =
          "String greet(String name) {\n  return name.length > 0 ? 'hello \$name' : 'hello';\n}\n";
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': baseA,
        'lib/b.dart': baseB,
        'test/a_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
        'test/b_test.dart':
            "import '../lib/b.dart';\nvoid main() {\n  greet('a');\n}\n",
      });
      final scopesA = scopesFor(p.normalize(p.join(root, 'lib/a.dart')), baseA);
      final doubleHash = (scopesA['double']! as Map<String, Object?>)['hash']!;
      final snapshotPath = p.join(root, '.mutator', 'snapshot.json');
      writeSnapshotAt(
        root,
        results: <MutantResult>[
          absResult(
            root: root,
            file: 'lib/a.dart',
            scopeId: 'double',
            scopeHash: doubleHash as String,
            status: MutantStatus.killed,
            killedBy: const <String>['test/a_test.dart#double'],
            coveredBy: const <String>[
              'test/a_test.dart#double',
              'test/a_test.dart#combo',
            ],
            key: 'k-double',
          ),
        ],
        tests: <TestInfo>[
          TestInfo(
            id: 'test/a_test.dart#double',
            fingerprint: 'fp',
            durationMs: 1,
          ),
          TestInfo(
            id: 'test/a_test.dart#combo',
            fingerprint: 'fp',
            durationMs: 1,
          ),
          TestInfo(
            id: 'test/b_test.dart#greet',
            fingerprint: 'fp',
            durationMs: 1,
          ),
        ],
        scopes: <String, Object?>{'lib/a.dart': scopesA},
        testFiles: <String, String>{
          'test/a_test.dart': 'hA',
          'test/b_test.dart': 'hB',
        },
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
          'test/b_test.dart': <String>['lib/b.dart'],
        },
        index: <String, String>{
          'test/a_test.dart#double': 'test/a_test.dart',
          'test/a_test.dart#combo': 'test/a_test.dart',
          'test/b_test.dart#greet': 'test/b_test.dart',
        },
      );
      final beforeBytes = File(snapshotPath).readAsStringSync();
      writeFile(
        root,
        'lib/a.dart',
        'int double(int n) {\n  return n + n;\n}\n',
      );
      final report = await selectTestsSince(root: root, since: 'HEAD');
      expect(report.basis, equals(SelectionBasis.snapshot));
      expect(report.files, equals(<String>['test/a_test.dart']));
      expect(report.killers, hasLength(1));
      expect(report.killers.single.test, equals('test/a_test.dart#double'));
      expect(report.killers.single.kills, equals(1));
      expect(report.covering, hasLength(1));
      expect(report.covering.single.test, equals('test/a_test.dart#combo'));
      expect(report.changedTests, isEmpty);
      expect(
        report.detections.map((TestFileDetection d) => d.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'source': 'lib/a.dart',
            'scopeId': 'double',
            'file': 'test/a_test.dart',
            'kills': 1,
            'fullMatrixKills': 0,
          },
        ]),
      );
      expect(
        report.killers.single.reason,
        matches(RegExp(r'^killed \d+ mutants? in lib/a\.dart#double$')),
      );
      _validateSelectionSchema(report.toJson());
      expect(File(snapshotPath).readAsStringSync(), equals(beforeBytes));

      writeFile(
        root,
        'test/b_test.dart',
        "import '../lib/b.dart';\nvoid main() {\n  greet('b');\n  greet('a');\n}\n",
      );
      final withChangedTest = await selectTestsSince(root: root, since: 'HEAD');
      expect(
        withChangedTest.files,
        equals(<String>['test/a_test.dart', 'test/b_test.dart']),
      );
      File(p.join(root, 'test/a_test.dart')).deleteSync();
      final withoutDelta = await selectTestsSince(root: root, since: 'HEAD');
      expect(withoutDelta.files, equals(<String>['test/b_test.dart']));
      expect(withoutDelta.killers, isEmpty);
      expect(withoutDelta.detections, isEmpty);
    });

    test('a load error stays out of detections after snapshot reuse', () async {
      const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': baseA,
        'test/a_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
        'test/load_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
      });
      final scopesA = scopesFor(p.normalize(p.join(root, 'lib/a.dart')), baseA);
      final doubleHash = (scopesA['double']! as Map<String, Object?>)['hash']!;
      writeSnapshotAt(
        root,
        results: <MutantResult>[
          absResult(
            root: root,
            file: 'lib/a.dart',
            scopeId: 'double',
            scopeHash: doubleHash as String,
            status: MutantStatus.killed,
            killedBy: const <String>['test/a_test.dart#double'],
            coveredBy: const <String>['test/a_test.dart#double'],
            key: 'k-mixed',
            matrix: true,
            attribution: KillAttribution(
              tests: const <String>['test/a_test.dart#double'],
              files: const <String>[],
              loadErrors: const <String>['test/load_test.dart'],
            ),
          ),
        ],
        tests: <TestInfo>[
          TestInfo(
            id: 'test/a_test.dart#double',
            fingerprint: 'fp',
            durationMs: 1,
          ),
          TestInfo(
            id: 'test/load_test.dart#loaded',
            fingerprint: 'fp',
            durationMs: 1,
          ),
        ],
        scopes: <String, Object?>{'lib/a.dart': scopesA},
        testFiles: <String, String>{
          'test/a_test.dart': 'hA',
          'test/load_test.dart': 'hL',
        },
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
          'test/load_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{
          'test/a_test.dart#double': 'test/a_test.dart',
          'test/load_test.dart#loaded': 'test/load_test.dart',
        },
      );
      writeFile(
        root,
        'lib/a.dart',
        'int double(int n) {\n  return n + n;\n}\n',
      );
      final report = await selectTestsSince(root: root, since: 'HEAD');
      expect(
        report.detections.map((TestFileDetection d) => d.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'source': 'lib/a.dart',
            'scopeId': 'double',
            'file': 'test/a_test.dart',
            'kills': 1,
            'fullMatrixKills': 0,
          },
        ]),
      );
      _validateSelectionSchema(report.toJson());
    });

    test(
      'a full matrix counts a removed function once per mutant across projects',
      () async {
        const baseMath = 'int add(int a, int b) {\n  return a + b;\n}\n';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/math.dart': baseMath,
          'test/math_test.dart':
              "import '../lib/math.dart';\nvoid main() {\n  add(1, 2);\n}\n",
        });
        final scopes = scopesFor(
          p.normalize(p.join(root, 'lib/math.dart')),
          baseMath,
        );
        final addHash =
            (scopes['add']! as Map<String, Object?>)['hash']! as String;
        const unit = 'test/math_test.dart#[unit] add';
        const integration = 'test/math_test.dart#[integration] add';
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/math.dart',
              scopeId: 'add',
              scopeHash: addHash,
              status: MutantStatus.killed,
              killedBy: const <String>[integration, unit],
              coveredBy: const <String>[integration, unit],
              key: 'm-add-1',
              matrix: true,
            ),
            absResult(
              root: root,
              file: 'lib/math.dart',
              scopeId: 'add',
              scopeHash: addHash,
              status: MutantStatus.killed,
              killedBy: const <String>[integration, unit],
              coveredBy: const <String>[integration, unit],
              key: 'm-add-2',
              matrix: true,
            ),
          ],
          tests: <TestInfo>[
            TestInfo(id: integration, fingerprint: 'fp', durationMs: 1),
            TestInfo(id: unit, fingerprint: 'fp', durationMs: 1),
          ],
          scopes: <String, Object?>{'lib/math.dart': scopes},
          testFiles: <String, String>{'test/math_test.dart': 'h'},
          deps: <String, List<String>>{
            'test/math_test.dart': <String>['lib/math.dart'],
          },
          index: <String, String>{
            integration: 'test/math_test.dart',
            unit: 'test/math_test.dart',
          },
        );
        writeFile(root, 'lib/math.dart', 'const int limit = 3 * 2;\n');
        final report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.killers.map((Picked p) => p.test).toList()..sort(),
          equals(<String>[integration, unit]),
        );
        expect(
          report.killers.map((Picked p) => p.kills).toList(),
          equals(<int>[2, 2]),
        );
        expect(
          report.detections.map((TestFileDetection d) => d.toJson()).toList(),
          equals(<Map<String, Object?>>[
            <String, Object?>{
              'source': 'lib/math.dart',
              'scopeId': 'add',
              'file': 'test/math_test.dart',
              'kills': 2,
              'fullMatrixKills': 2,
            },
          ]),
        );
        _validateSelectionSchema(report.toJson());
      },
    );

    test('a snapshot from another environment is rejected', () async {
      const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': baseA,
        'test/a_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
      });
      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: <TestInfo>[
          TestInfo(
            id: 'test/a_test.dart#double',
            fingerprint: 'fp',
            durationMs: 1,
          ),
        ],
        scopes: <String, Object?>{
          'lib/a.dart': scopesFor(
            p.normalize(p.join(root, 'lib/a.dart')),
            baseA,
          ),
        },
        testFiles: <String, String>{'test/a_test.dart': 'h'},
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{'test/a_test.dart#double': 'test/a_test.dart'},
      );
      writeFile(root, 'pubspec.yaml', 'name: fixture\nversion: 1.0.0\n');
      await expectLater(
        selectTestsSince(root: root, since: 'HEAD'),
        throwsA(
          isA<SnapshotError>().having(
            (SnapshotError error) => error.message,
            'message',
            allOf(
              contains('is from another environment'),
              contains('run `mutator` once first'),
            ),
          ),
        ),
      );
    });

    test('incompatible and missing snapshots raise SnapshotError', () async {
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': 'int a() => 1;\n',
      });
      final snapshotPath = p.join(root, '.mutator', 'snapshot.json');
      Directory(p.join(root, '.mutator')).createSync(recursive: true);
      File(snapshotPath).writeAsStringSync('not json');
      await expectLater(
        selectTestsSince(root: root, since: 'HEAD'),
        throwsA(
          isA<SnapshotError>().having(
            (SnapshotError e) => e.message,
            'message',
            contains('no snapshot at'),
          ),
        ),
      );

      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: const <TestInfo>[],
        scopes: const <String, Object?>{},
        testFiles: const <String, String>{},
        deps: const <String, List<String>>{},
        index: const <String, String>{},
        toolVersion: '0.0.18',
      );
      await expectLater(
        selectTestsSince(root: root, since: 'HEAD'),
        throwsA(
          isA<SnapshotError>().having(
            (SnapshotError e) => e.message,
            'message',
            contains('was written by another mutator version'),
          ),
        ),
      );

      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: const <TestInfo>[],
        scopes: const <String, Object?>{},
        testFiles: const <String, String>{},
        deps: const <String, List<String>>{},
        index: const <String, String>{},
        includeEnvFiles: false,
      );
      await expectLater(
        selectTestsSince(root: root, since: 'HEAD'),
        throwsA(isA<SnapshotError>()),
      );

      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: const <TestInfo>[],
        scopes: const <String, Object?>{},
        testFiles: const <String, String>{},
        deps: const <String, List<String>>{},
        index: const <String, String>{},
        includeIndex: false,
      );
      await expectLater(
        selectTestsSince(root: root, since: 'HEAD'),
        throwsA(isA<SnapshotError>()),
      );
    });

    for (final tuple in <(String, String, String?)>[
      ('delete a source', 'lib/a.dart', null),
      ('rename a source', 'lib/a.dart', 'lib/moved.dart'),
      ('delete a test helper', 'test/helper.dart', null),
    ]) {
      final (String label, String oldPath, String? newPath) = tuple;
      test('$label alongside an edit selects importers of the old path', () async {
        const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
        const baseB =
            "String greet(String name) {\n  return name.length > 0 ? 'hello \$name' : 'hello';\n}\n";
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': baseA,
          'lib/b.dart': baseB,
          'test/helper.dart': 'const int negative = -1;\n',
          'test/a_test.dart': "import '../lib/a.dart';\nimport 'helper.dart';\nvoid main() {\n  double(negative.abs());\n}\n",
          'test/b_test.dart':
              "import '../lib/b.dart';\nvoid main() {\n  greet('a');\n}\n",
        });
        final scopesA = scopesFor(
          p.normalize(p.join(root, 'lib/a.dart')),
          baseA,
        );
        final scopesB = scopesFor(
          p.normalize(p.join(root, 'lib/b.dart')),
          baseB,
        );
        final doubleHash =
            (scopesA['double']! as Map<String, Object?>)['hash']! as String;
        final greetHash =
            (scopesB['greet']! as Map<String, Object?>)['hash']! as String;
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/a.dart',
              scopeId: 'double',
              scopeHash: doubleHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/a_test.dart#double'],
              coveredBy: const <String>['test/a_test.dart#double'],
              key: 'k-a',
            ),
            absResult(
              root: root,
              file: 'lib/b.dart',
              scopeId: 'greet',
              scopeHash: greetHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/b_test.dart#greet'],
              coveredBy: const <String>['test/b_test.dart#greet'],
              key: 'k-b',
            ),
          ],
          tests: <TestInfo>[
            for (final id in <String>[
              'test/a_test.dart#double',
              'test/b_test.dart#greet',
            ])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
          scopes: <String, Object?>{
            'lib/a.dart': scopesA,
            'lib/b.dart': scopesB,
          },
          testFiles: <String, String>{
            'test/a_test.dart': 'hA',
            'test/b_test.dart': 'hB',
          },
          deps: <String, List<String>>{
            'test/a_test.dart': <String>['lib/a.dart', 'test/helper.dart'],
            'test/b_test.dart': <String>['lib/b.dart'],
          },
          index: <String, String>{
            'test/a_test.dart#double': 'test/a_test.dart',
            'test/b_test.dart#greet': 'test/b_test.dart',
          },
        );
        if (newPath != null) {
          git(root, <String>['mv', oldPath, newPath]);
        } else {
          File(p.join(root, oldPath)).deleteSync();
        }
        final first = await selectTestsSince(root: root, since: 'HEAD');
        expect(first.files, equals(<String>['test/a_test.dart']));

        writeFile(
          root,
          'lib/b.dart',
          "String greet(String name) {\n  return 0 < name.length ? 'hello \$name' : 'hello';\n}\n",
        );
        final files = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          files.files.toList()..sort(),
          equals(<String>['test/a_test.dart', 'test/b_test.dart']),
        );
        _validateSelectionSchema(files.toJson());
        File(p.join(root, 'test/a_test.dart')).deleteSync();
        final remaining = await selectTestsSince(root: root, since: 'HEAD');
        expect(remaining.files, equals(<String>['test/b_test.dart']));
      });
    }

    test(
      'ranks tests of a removed function alongside tests of an edited function',
      () async {
        const baseA = '''
int double(int n) {
  return n * 2;
}

int isPositive(int n) {
  return n > 0 ? 1 : 0;
}
''';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': baseA,
          'test/a_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
          'test/positive_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  isPositive(-1);\n}\n",
        });
        final scopes = scopesFor(
          p.normalize(p.join(root, 'lib/a.dart')),
          baseA,
        );
        final doubleHash =
            (scopes['double']! as Map<String, Object?>)['hash']! as String;
        final positiveHash =
            (scopes['isPositive']! as Map<String, Object?>)['hash']! as String;
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/a.dart',
              scopeId: 'double',
              scopeHash: doubleHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/a_test.dart#double'],
              coveredBy: const <String>['test/a_test.dart#double'],
              key: 'k-double',
            ),
            absResult(
              root: root,
              file: 'lib/a.dart',
              scopeId: 'isPositive',
              scopeHash: positiveHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/positive_test.dart#positive'],
              coveredBy: const <String>['test/positive_test.dart#positive'],
              key: 'k-positive',
            ),
          ],
          tests: <TestInfo>[
            for (final id in <String>[
              'test/a_test.dart#double',
              'test/positive_test.dart#positive',
            ])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
          scopes: <String, Object?>{'lib/a.dart': scopes},
          testFiles: <String, String>{
            'test/a_test.dart': 'hA',
            'test/positive_test.dart': 'hP',
          },
          deps: <String, List<String>>{
            'test/a_test.dart': <String>['lib/a.dart'],
            'test/positive_test.dart': <String>['lib/a.dart'],
          },
          index: <String, String>{
            'test/a_test.dart#double': 'test/a_test.dart',
            'test/positive_test.dart#positive': 'test/positive_test.dart',
          },
        );
        writeFile(
          root,
          'lib/a.dart',
          'int double(int n) {\n  return n + n;\n}\n',
        );
        final report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.files.toList()..sort(),
          equals(<String>['test/a_test.dart', 'test/positive_test.dart']),
        );
        final rows = <Picked>[...report.killers, ...report.covering];
        expect(
          rows.any(
            (Picked row) =>
                row.test == 'test/positive_test.dart#positive' &&
                row.reason.contains('lib/a.dart#isPositive'),
          ),
          isTrue,
        );
        _validateSelectionSchema(report.toJson());
      },
    );

    for (final directory in <String>['__tests__', 'a']) {
      test('selects importers of a removed helper under $directory', () async {
        const baseB =
            "String greet(String name) {\n  return name.length > 0 ? 'hello \$name' : 'hello';\n}\n";
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/b.dart': baseB,
          'test/helper.dart': 'const int negative = -1;\n',
          'test/a_test.dart':
              "import 'helper.dart';\nvoid main() {\n  negative.abs();\n}\n",
          'test/b_test.dart':
              "import '../lib/b.dart';\nvoid main() {\n  greet('a');\n}\n",
        });
        Directory(p.join(root, directory)).createSync(recursive: true);
        git(root, <String>['mv', 'test/helper.dart', '$directory/helper.dart']);
        writeFile(
          root,
          'test/a_test.dart',
          "import '../$directory/helper.dart';\nvoid main() {\n  negative.abs();\n}\n",
        );
        git(root, <String>['add', '-A']);
        git(root, <String>['commit', '-q', '-m', 'move helper']);
        final scopesB = scopesFor(
          p.normalize(p.join(root, 'lib/b.dart')),
          baseB,
        );
        final greetHash =
            (scopesB['greet']! as Map<String, Object?>)['hash']! as String;
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/b.dart',
              scopeId: 'greet',
              scopeHash: greetHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/b_test.dart#greet'],
              coveredBy: const <String>['test/b_test.dart#greet'],
              key: 'k-b',
            ),
          ],
          tests: <TestInfo>[
            for (final id in <String>[
              'test/a_test.dart#a',
              'test/b_test.dart#greet',
            ])
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ],
          scopes: <String, Object?>{'lib/b.dart': scopesB},
          testFiles: <String, String>{
            'test/a_test.dart': 'hA',
            'test/b_test.dart': 'hB',
          },
          deps: <String, List<String>>{
            'test/a_test.dart': <String>['$directory/helper.dart'],
            'test/b_test.dart': <String>['lib/b.dart'],
          },
          index: <String, String>{
            'test/a_test.dart#a': 'test/a_test.dart',
            'test/b_test.dart#greet': 'test/b_test.dart',
          },
        );
        File(p.join(root, directory, 'helper.dart')).deleteSync();
        writeFile(
          root,
          'lib/b.dart',
          "String greet(String name) {\n  return 0 < name.length ? 'hello \$name' : 'hello';\n}\n",
        );
        final files = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          files.files.toList()..sort(),
          equals(<String>['test/a_test.dart', 'test/b_test.dart']),
        );
      });
    }

    test('removing an export also selects tests that checked the binding without calling it', () async {
      const baseApi = '''
int double(int n) {
  return n * 2;
}

int other(int n) {
  return n + 1;
}
''';
      const shapeTest = '''
import '../lib/api.dart' as api;
void main() {
  print(api.double.runtimeType);
}
''';
      const callTest = '''
import '../lib/api.dart';
void main() {
  double(2);
}
''';
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/api.dart': baseApi,
        'test/shape_test.dart': shapeTest,
        'test/call_test.dart': callTest,
      });
      final scopes = scopesFor(
        p.normalize(p.join(root, 'lib/api.dart')),
        baseApi,
      );
      final doubleHash =
          (scopes['double']! as Map<String, Object?>)['hash']! as String;
      final otherHash =
          (scopes['other']! as Map<String, Object?>)['hash']! as String;
      writeSnapshotAt(
        root,
        results: <MutantResult>[
          absResult(
            root: root,
            file: 'lib/api.dart',
            scopeId: 'double',
            scopeHash: doubleHash,
            status: MutantStatus.killed,
            killedBy: const <String>['test/call_test.dart#call'],
            coveredBy: const <String>['test/call_test.dart#call'],
            key: 'k-double',
          ),
          absResult(
            root: root,
            file: 'lib/api.dart',
            scopeId: 'other',
            scopeHash: otherHash,
            status: MutantStatus.killed,
            killedBy: const <String>['test/call_test.dart#call'],
            coveredBy: const <String>['test/call_test.dart#call'],
            key: 'k-other',
          ),
        ],
        tests: <TestInfo>[
          for (final id in <String>[
            'test/call_test.dart#call',
            'test/shape_test.dart#shape',
          ])
            TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
        ],
        scopes: <String, Object?>{'lib/api.dart': scopes},
        testFiles: <String, String>{
          'test/call_test.dart': 'hC',
          'test/shape_test.dart': 'hS',
        },
        deps: <String, List<String>>{
          'test/call_test.dart': <String>['lib/api.dart'],
          'test/shape_test.dart': <String>['lib/api.dart'],
        },
        index: <String, String>{
          'test/call_test.dart#call': 'test/call_test.dart',
          'test/shape_test.dart#shape': 'test/shape_test.dart',
        },
      );
      writeFile(
        root,
        'lib/api.dart',
        'int other(int n) {\n  return n + 1;\n}\n',
      );
      final expected = <String>['test/call_test.dart', 'test/shape_test.dart'];
      final files = await selectTestsSince(root: root, since: 'HEAD');
      expect(files.files.toList()..sort(), equals(expected));
      _validateSelectionSchema(files.toJson());

      final snapshotPath = p.join(root, '.mutator', 'snapshot.json');
      final legacy = jsonDecode(
        File(snapshotPath).readAsStringSync(),
      ) as Map<String, Object?>;
      legacy.remove('scopes');
      final legacyPath = p.join(root, '.mutator', 'legacy.json');
      File(legacyPath).writeAsStringSync('${jsonEncode(legacy)}\n');
      final legacyFiles = await selectTestsSince(
        root: root,
        since: 'HEAD',
        snapshotPath: legacyPath,
      );
      expect(legacyFiles.files.toList()..sort(), equals(expected));
    });

    test('a directory at a deleted test path is never read or selected', () async {
      const baseB =
          "String greet(String name) {\n  return name.length > 0 ? 'hello \$name' : 'hello';\n}\n";
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': 'int double(int n) {\n  return n * 2;\n}\n',
        'lib/b.dart': baseB,
        'test/a_test.dart': 'void main() {\n  double(2);\n}\n',
        'test/b_test.dart': "void main() {\n  greet('a');\n}\n",
      });
      final scopesB = scopesFor(p.normalize(p.join(root, 'lib/b.dart')), baseB);
      final greetHash =
          (scopesB['greet']! as Map<String, Object?>)['hash']! as String;
      writeSnapshotAt(
        root,
        results: <MutantResult>[
          absResult(
            root: root,
            file: 'lib/b.dart',
            scopeId: 'greet',
            scopeHash: greetHash,
            status: MutantStatus.killed,
            killedBy: const <String>['test/b_test.dart#greet'],
            coveredBy: const <String>['test/b_test.dart#greet'],
            key: 'k-b',
          ),
        ],
        tests: <TestInfo>[
          for (final id in <String>[
            'test/a_test.dart#a',
            'test/b_test.dart#greet',
          ])
            TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
        ],
        scopes: <String, Object?>{'lib/b.dart': scopesB},
        testFiles: <String, String>{
          'test/a_test.dart': 'hA',
          'test/b_test.dart': 'hB',
        },
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
          'test/b_test.dart': <String>['lib/b.dart'],
        },
        index: <String, String>{
          'test/a_test.dart#a': 'test/a_test.dart',
          'test/b_test.dart#greet': 'test/b_test.dart',
        },
      );
      final oldTest = p.join(root, 'test/a_test.dart');
      File(oldTest).deleteSync();
      Directory(oldTest).createSync(recursive: true);
      writeFile(
        root,
        'lib/b.dart',
        "String greet(String name) {\n  return 0 < name.length ? 'hello \$name' : 'hello';\n}\n",
      );
      final files = await selectTestsSince(root: root, since: 'HEAD');
      expect(files.files, equals(<String>['test/b_test.dart']));
    });

    test(
      'chooses a compatible snapshot among incompatible candidates',
      () async {
        const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': baseA,
          'test/a_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
        });
        final scopesA = scopesFor(
          p.normalize(p.join(root, 'lib/a.dart')),
          baseA,
        );
        final doubleHash =
            (scopesA['double']! as Map<String, Object?>)['hash']! as String;
        void writeAt(
          String path, {
          String? toolVersion,
          bool includeEnvFiles = true,
          String? envHash,
        }) {
          writeSnapshotAt(
            root,
            path: path,
            results: <MutantResult>[
              absResult(
                root: root,
                file: 'lib/a.dart',
                scopeId: 'double',
                scopeHash: doubleHash,
                status: MutantStatus.killed,
                killedBy: const <String>['test/a_test.dart#double'],
                coveredBy: const <String>['test/a_test.dart#double'],
                key: 'k-double',
              ),
            ],
            tests: <TestInfo>[
              TestInfo(
                id: 'test/a_test.dart#double',
                fingerprint: 'fp',
                durationMs: 1,
              ),
            ],
            scopes: <String, Object?>{'lib/a.dart': scopesA},
            testFiles: <String, String>{'test/a_test.dart': 'h'},
            deps: <String, List<String>>{
              'test/a_test.dart': <String>['lib/a.dart'],
            },
            index: <String, String>{
              'test/a_test.dart#double': 'test/a_test.dart',
            },
            toolVersion: toolVersion,
            includeEnvFiles: includeEnvFiles,
            envHash: envHash,
          );
        }

        final defaultPath = p.join(root, '.mutator', 'snapshot.json');
        final scopedPath = p.join(root, '.mutator', 'scopes', 'snapshot.json');
        writeAt(defaultPath);
        writeFile(
          root,
          'lib/a.dart',
          'int double(int n) {\n  return n + n;\n}\n',
        );

        writeAt(scopedPath, toolVersion: '0.0.18');
        var report = await selectTestsSince(root: root, since: 'HEAD');
        expect(report.basis, equals(SelectionBasis.snapshot));
        expect(report.files, equals(<String>['test/a_test.dart']));

        writeAt(scopedPath, includeEnvFiles: false);
        report = await selectTestsSince(root: root, since: 'HEAD');
        expect(report.files, equals(<String>['test/a_test.dart']));

        writeAt(scopedPath, envHash: 'stale');
        report = await selectTestsSince(root: root, since: 'HEAD');
        expect(report.files, equals(<String>['test/a_test.dart']));
      },
    );

    test(
      'a removed top-level declaration drops source narrowing to importers',
      () async {
        const baseApi = 'const int exported = 1;\nint other() => 2;\n';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/api.dart': baseApi,
          'test/use_test.dart':
              "import '../lib/api.dart';\nvoid main() {\n  other();\n}\n",
        });
        final scopes = scopesFor(
          p.normalize(p.join(root, 'lib/api.dart')),
          baseApi,
        );
        final otherHash =
            (scopes['other']! as Map<String, Object?>)['hash']! as String;
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/api.dart',
              scopeId: 'other',
              scopeHash: otherHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/use_test.dart#call'],
              coveredBy: const <String>['test/use_test.dart#call'],
              key: 'k-other',
            ),
          ],
          tests: <TestInfo>[
            TestInfo(
              id: 'test/use_test.dart#call',
              fingerprint: 'fp',
              durationMs: 1,
            ),
          ],
          scopes: <String, Object?>{'lib/api.dart': scopes},
          testFiles: <String, String>{'test/use_test.dart': 'h'},
          deps: <String, List<String>>{
            'test/use_test.dart': <String>['lib/api.dart'],
          },
          index: <String, String>{
            'test/use_test.dart#call': 'test/use_test.dart',
          },
        );
        writeFile(root, 'lib/api.dart', 'int other() => 2;\n');
        final report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.changedTests.any(
            (Picked row) =>
                row.file == 'test/use_test.dart' &&
                row.reason == 'imports lib/api.dart',
          ),
          isTrue,
        );
      },
    );

    test(
      'scope line selection respects inclusive bounds and changed lines',
      () async {
        const baseA = '''
int f(int x) {
  return x + 1;
}

int g(int y) {
  return y * 2;
}
''';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': baseA,
          'test/g_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  g(2);\n}\n",
        });
        final scopes = scopesFor(
          p.normalize(p.join(root, 'lib/a.dart')),
          baseA,
        );
        final gHash = (scopes['g']! as Map<String, Object?>)['hash']! as String;
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/a.dart',
              scopeId: 'g',
              scopeHash: gHash,
              status: MutantStatus.killed,
              killedBy: const <String>['test/g_test.dart#g'],
              coveredBy: const <String>['test/g_test.dart#g'],
              key: 'k-g',
            ),
          ],
          tests: <TestInfo>[
            TestInfo(
              id: 'test/g_test.dart#g',
              fingerprint: 'fp',
              durationMs: 1,
            ),
          ],
          scopes: <String, Object?>{'lib/a.dart': scopes},
          testFiles: <String, String>{'test/g_test.dart': 'h'},
          deps: <String, List<String>>{
            'test/g_test.dart': <String>['lib/a.dart'],
          },
          index: <String, String>{'test/g_test.dart#g': 'test/g_test.dart'},
        );
        writeFile(
          root,
          'lib/a.dart',
          baseA.replaceFirst('return x + 1;', 'return x + 2;'),
        );
        var report = await selectTestsSince(root: root, since: 'HEAD');
        expect(report.killers, isEmpty);

        writeFile(root, 'lib/a.dart', baseA);
        writeFile(
          root,
          'lib/a.dart',
          baseA.replaceFirst('int g(int y) {', 'int g(int y) { // start'),
        );
        report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.killers.map((Picked row) => row.test).toList(),
          equals(<String>['test/g_test.dart#g']),
        );

        writeFile(root, 'lib/a.dart', baseA);
        writeFile(
          root,
          'lib/a.dart',
          baseA.replaceFirst('return y * 2;\n}', 'return y * 2;\n} // end'),
        );
        report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.killers.map((Picked row) => row.test).toList(),
          equals(<String>['test/g_test.dart#g']),
        );
      },
    );

    test('comment-only edits revisit historical scopes but keep unrecorded unchanged scopes out', () async {
      const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': baseA,
        'test/a_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
      });
      final scopes = scopesFor(p.normalize(p.join(root, 'lib/a.dart')), baseA);
      final doubleHash =
          (scopes['double']! as Map<String, Object?>)['hash']! as String;
      writeSnapshotAt(
        root,
        results: <MutantResult>[
          absResult(
            root: root,
            file: 'lib/a.dart',
            scopeId: 'double',
            scopeHash: doubleHash,
            status: MutantStatus.killed,
            killedBy: const <String>['test/a_test.dart#double'],
            coveredBy: const <String>['test/a_test.dart#double'],
            key: 'k-double',
          ),
        ],
        tests: <TestInfo>[
          TestInfo(
            id: 'test/a_test.dart#double',
            fingerprint: 'fp',
            durationMs: 1,
          ),
        ],
        scopes: <String, Object?>{'lib/a.dart': scopes},
        testFiles: <String, String>{'test/a_test.dart': 'h'},
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{'test/a_test.dart#double': 'test/a_test.dart'},
      );
      writeFile(
        root,
        'lib/a.dart',
        'int double(int n) {\n  // note\n  return n * 2;\n}\n',
      );
      final report = await selectTestsSince(root: root, since: 'HEAD');
      expect(
        report.killers.map((Picked row) => row.test).toList(),
        equals(<String>['test/a_test.dart#double']),
      );

      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: <TestInfo>[
          TestInfo(
            id: 'test/a_test.dart#double',
            fingerprint: 'fp',
            durationMs: 1,
          ),
        ],
        scopes: <String, Object?>{'lib/a.dart': scopes},
        testFiles: <String, String>{'test/a_test.dart': 'h'},
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{'test/a_test.dart#double': 'test/a_test.dart'},
        sourceCoverage: <String, List<String>>{
          'lib/a.dart#double': <String>['test/a_test.dart#double'],
        },
      );
      final withoutHistory = await selectTestsSince(root: root, since: 'HEAD');
      expect(withoutHistory.covering, isEmpty);
      expect(withoutHistory.files, isEmpty);
    });

    test('missing nested or top-level scope ids do not always narrow changed sources', () async {
      const baseA = 'int run() {\n  return 1;\n}\n';
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': baseA,
        'test/other_test.dart':
            "import '../lib/a.dart';\nvoid main() {\n  run();\n}\n",
      });
      final info = TestInfo(
        id: 'test/other_test.dart#call',
        fingerprint: 'fp',
        durationMs: 1,
      );
      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: <TestInfo>[info],
        scopes: <String, Object?>{
          'lib/a.dart': <String, Object?>{
            'run>inner': <String, Object?>{'hash': 'old'},
          },
        },
        testFiles: <String, String>{'test/other_test.dart': 'h'},
        deps: <String, List<String>>{
          'test/other_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{
          'test/other_test.dart#call': 'test/other_test.dart',
        },
      );
      writeFile(root, 'lib/a.dart', 'int run() {\n  return 2;\n}\n');
      var report = await selectTestsSince(root: root, since: 'HEAD');
      expect(report.changedTests, isEmpty);

      writeSnapshotAt(
        root,
        results: const <MutantResult>[],
        tests: <TestInfo>[info],
        scopes: <String, Object?>{
          'lib/a.dart': <String, Object?>{
            '<top:old>': <String, Object?>{'hash': 'old'},
          },
        },
        testFiles: <String, String>{'test/other_test.dart': 'h'},
        deps: <String, List<String>>{
          'test/other_test.dart': <String>['lib/a.dart'],
        },
        index: <String, String>{
          'test/other_test.dart#call': 'test/other_test.dart',
        },
      );
      report = await selectTestsSince(root: root, since: 'HEAD');
      expect(report.changedTests, isEmpty);
    });

    test(
      'legacy snapshots without scopes retain missing nested-scope importers',
      () async {
        const baseA = 'int double(int n) {\n  return n * 2;\n}\n';
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': baseA,
          'test/use_test.dart':
              "import '../lib/a.dart';\nvoid main() {\n  double(2);\n}\n",
        });
        writeSnapshotAt(
          root,
          results: <MutantResult>[
            absResult(
              root: root,
              file: 'lib/a.dart',
              scopeId: 'missing>inner',
              scopeHash: 'old',
              status: MutantStatus.killed,
              killedBy: const <String>['test/use_test.dart#call'],
              coveredBy: const <String>['test/use_test.dart#call'],
              key: 'k-nested',
            ),
          ],
          tests: <TestInfo>[
            TestInfo(
              id: 'test/use_test.dart#call',
              fingerprint: 'fp',
              durationMs: 1,
            ),
          ],
          scopes: const <String, Object?>{},
          includeScopes: false,
          testFiles: <String, String>{'test/use_test.dart': 'h'},
          deps: <String, List<String>>{
            'test/use_test.dart': <String>['lib/a.dart'],
          },
          index: <String, String>{
            'test/use_test.dart#call': 'test/use_test.dart',
          },
        );
        writeFile(
          root,
          'lib/a.dart',
          'int double(int n) {\n  return n + n;\n}\n',
        );
        final report = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          report.changedTests.any(
            (Picked row) => row.file == 'test/use_test.dart',
          ),
          isTrue,
        );
      },
    );

    test(
      'warm selection uses transitive helper dependencies recorded by dry run',
      () async {
        const suite = 'test/load_test.dart';
        const helper = 'test/helper_b.dart';
        final root = makeRepo({
          'pubspec.yaml': 'name: fixture\nenvironment:\n  sdk: ^3.8.0\ndev_dependencies:\n  test: ^1.25.0\n',
          'lib/value.dart': 'const initialValue = 1;',
          'test/helper_a.dart': "export 'helper_b.dart';",
          helper: "import 'helper_a.dart'; import 'package:fixture/value.dart'; int value = initialValue;",
          suite: "import 'package:test/test.dart'; import 'helper_a.dart'; void main() => test('load', () => expect(value, 1));",
          '.gitignore': '.dart_tool/\n.mutator/\npubspec.lock\n',
        });
        final get = await Process.run(Platform.resolvedExecutable, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: root);
        expect(get.exitCode, 0, reason: get.stderr.toString());
        final session = await DartTestSession.create(
          root: root,
          sourceFiles: [],
        );
        addTearDown(session.close);
        final dry = await session.dryRun();
        expect(dry.failed, isEmpty, reason: dry.failures.toString());
        expect(
          dry.deps[suite],
          unorderedEquals(['lib/value.dart', 'test/helper_a.dart', helper]),
        );
        writeSnapshotAt(
          root,
          results: [],
          tests: dry.tests,
          scopes: {},
          testFiles: {suite: 'fp'},
          deps: dry.deps,
          index: {for (final t in dry.tests) t.id: suite},
        );
        writeFile(root, helper, 'int value = 2;');
        final result = await selectTestsSince(root: root, since: 'HEAD');
        expect(result.changedTests.map((r) => r.file), contains(suite));
      },
      skip: (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty,
      timeout: const Timeout(Duration(seconds: 90)),
    );

    test(
      'resolves imports between workspace members without pub get',
      () async {
        final root = makeRepo({
          'pubspec.yaml': 'name: root\nworkspace: [packages/a, packages/b]\n',
          'packages/a/pubspec.yaml': 'name: a\n',
          'packages/b/pubspec.yaml':
              'name: b\ndev_dependencies:\n  test: any\n',
          'packages/b/test/independent_test.dart':
              "import 'package:test/test.dart'; void main() {}",
          'packages/b/test/unresolved_test.dart':
              "import 'package:unknown/entry.dart'; void main() {}",
          'packages/a/lib/x.dart': 'int x = 1;',
          'packages/b/test/x_test.dart':
              "import 'package:a/x.dart'; void main() {}",
        });
        writeFile(root, 'packages/a/lib/x.dart', 'int x = 2;');
        final result = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          result.files,
          unorderedEquals([
            'packages/b/test/x_test.dart',
            'packages/b/test/unresolved_test.dart',
          ]),
        );
      },
    );

    test('resolves package imports with a multiline pubspec', () async {
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'description: fixture\nname: fixture\n',
        'lib/a.dart': 'int double(int n) {\n  return n * 2;\n}\n',
        'test/a_test.dart': "import 'dart:async';\nimport 'package:fixture/a.dart';\nvoid main() {\n  double(2);\n}\n",
      });
      writeFile(
        root,
        'lib/a.dart',
        'int double(int n) {\n  return n + n;\n}\n',
      );
      final report = await selectTestsSince(root: root, since: 'HEAD');
      expect(report.basis, equals(SelectionBasis.static));
      expect(report.files, equals(<String>['test/a_test.dart']));
    });

    test('opaque and unreadable imports select conservatively', () async {
      final root = makeRepo(<String, String>{
        'pubspec.yaml': 'name: fixture\n',
        'lib/a.dart': 'int double(int n) {\n  return n * 2;\n}\n',
        'lib/bad.dart': 'int bad() => 0;\n',
        'test/mirror_test.dart': "import 'dart:mirrors';\nvoid main() {}\n",
        'test/malformed_test.dart':
            "import '../lib/bad.dart';\nvoid main() {}\n",
      });
      File(p.join(root, 'lib', 'bad.dart'))
          .writeAsBytesSync(<int>[0xff, 0xfe, 0x80, 0x0a]);
      git(root, <String>['add', 'lib/bad.dart']);
      git(root, <String>['commit', '-q', '-m', 'broken bytes']);
      writeFile(
        root,
        'lib/a.dart',
        'int double(int n) {\n  return n + n;\n}\n',
      );
      final report = await selectTestsSince(root: root, since: 'HEAD');
      expect(
        report.files,
        containsAll(<String>[
          'test/malformed_test.dart',
          'test/mirror_test.dart',
        ]),
      );
    });

    test(
      'include and exclude decide which changed files are sources',
      () async {
        final root = makeRepo(<String, String>{
          'pubspec.yaml': 'name: fixture\n',
          'lib/a.dart': 'int a() => 1;\n',
          'lib/gen.dart': 'int generated() => 2;\n',
          'tools/tool.dart': 'int tool() => 3;\n',
          'test/x_test.dart': 'void main() {}\n',
          'test/y_test.dart': 'void main() {}\n',
        });
        writeSnapshotAt(
          root,
          results: const <MutantResult>[],
          tests: <TestInfo>[
            TestInfo(
              id: 'test/x_test.dart#x',
              fingerprint: 'fp',
              durationMs: 1,
            ),
            TestInfo(
              id: 'test/y_test.dart#y',
              fingerprint: 'fp',
              durationMs: 1,
            ),
          ],
          scopes: const <String, Object?>{},
          testFiles: <String, String>{
            'test/x_test.dart': 'hx',
            'test/y_test.dart': 'hy',
          },
          deps: <String, List<String>>{
            'test/x_test.dart': <String>['tools/tool.dart'],
            'test/y_test.dart': <String>['lib/gen.dart'],
          },
          index: const <String, String>{},
        );
        writeFile(root, 'tools/tool.dart', 'int tool() => 30;\n');
        final first = await selectTestsSince(root: root, since: 'HEAD');
        expect(
          first.changedTests.any(
            (Picked row) =>
                row.file == 'test/x_test.dart' &&
                row.reason == 'imports tools/tool.dart',
          ),
          isTrue,
        );

        git(root, <String>['checkout', '--', 'tools/tool.dart']);
        writeFile(root, 'lib/gen.dart', 'int generated() => 20;\n');
        final second = await selectTestsSince(
          root: root,
          since: 'HEAD',
          exclude: <String>['lib/gen.dart'],
          snapshotPath: p.join(root, '.mutator', 'snapshot.json'),
        );
        expect(
          second.changedTests.any(
            (Picked row) =>
                row.file == 'test/y_test.dart' &&
                row.reason == 'imports lib/gen.dart',
          ),
          isTrue,
        );
      },
    );

    test('rejects an unknown format and a missing --since', () {
      expect(
        () => parseSelectCli(<String>['--since', 'HEAD', '--format', 'vitest']),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError error) => error.message,
            'message',
            contains('--format must be one of files, json'),
          ),
        ),
      );
      expect(
        () => parseSelectCli(const <String>[]),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError error) => error.message,
            'message',
            contains('--since <ref> is required'),
          ),
        ),
      );
    });
  });

  group('kiri_check PBT invariants', () {
    property('selectTests.files is unique in strict rank order killers, detections, covering, changedTests', () {
      forAll(
        combine3(
          list(
            combine3(
              constantFrom(const <String>['m1', 'm2', 'm3']),
              constantFrom(const <String>[
                'test/a_test.dart',
                'test/b_test.dart',
              ]),
              constantFrom(const <String>['k1', 'k2', 'k3']),
            ),
            maxLength: 6,
          ),
          list(
            constantFrom(const <String>['t1#a', 't1#b', 't2#a', 't2#b']),
            maxLength: 4,
          ),
          list(
            constantFrom(const <String>[
              'test/a_test.dart',
              'test/b_test.dart',
              'test/c_test.dart',
              'test/d_test.dart',
            ]),
            maxLength: 4,
          ),
        ),
        ((List<(String, String, String)>, List<String>, List<String>) input) {
          final (rawResults, rawTests, rawChanged) = input;
          final tests = <TestInfo>[
            for (final id in rawTests.toSet())
              TestInfo(id: id, fingerprint: 'fp', durationMs: 1),
          ];
          final results = <MutantResult>[];
          var i = 0;
          for (final (String scopeId, String _, String key) in rawResults) {
            final killedBy = rawTests.isEmpty
                ? const <String>[]
                : <String>[rawTests[i % rawTests.length]];
            results.add(
              MutantResult(
                key: key,
                file: '$_unitRoot/lib/a.dart',
                scopeId: scopeId,
                scopeHash: 'old',
                status: i.isEven ? MutantStatus.killed : MutantStatus.survived,
                killedBy: killedBy,
                coveredBy: rawTests,
                matrix: true,
              ),
            );
            i++;
          }
          final changed = rawChanged.toSet().toList();
          final selection = selectTests(
            SelectionInput(
              root: _unitRoot,
              results: results,
              tests: tests,
              scopes: <String, Set<String>>{
                '$_unitRoot/lib/a.dart': <String>{'m1', 'm2', 'm3'},
              },
              changed: changed,
              sources: const <String>{'lib/a.dart'},
              testFiles: <String, String>{
                'test/a_test.dart': 'h',
                'test/b_test.dart': 'h',
              },
              deps: <String, List<String>>{
                'test/a_test.dart': <String>['lib/a.dart', 'test/helper.dart'],
                'test/b_test.dart': <String>['test/a_test.dart'],
              },
            ),
          );
          final files = selectionFiles(selection);
          expect(files.toSet().length, equals(files.length));
          final expected = <String>{};
          for (final row in selection.killers) {
            expected.add(row.file);
          }
          for (final row in selection.detections) {
            expected.add(row.file);
          }
          for (final row in selection.covering) {
            expected.add(row.file);
          }
          for (final row in selection.changedTests) {
            expected.add(row.file);
          }
          expect(files, equals(expected.toList()));
          final report = SelectionReport(
            since: 'HEAD',
            basis: SelectionBasis.snapshot,
            selection: selection,
          );
          expect(report.files, equals(files));
          _validateSelectionSchema(report.toJson());
        },
        maxExamples: 80,
      );
    });

    property('static selections always have empty killers and detections', () {
      forAll(
        combine3(
          list(
            combine2(
              constantFrom(const <String>[
                'test/a_test.dart',
                'test/b_test.dart',
              ]),
              constantFrom(const <String>['killed', 'covers', 'changed']),
            ),
            maxLength: 4,
          ),
          list(constantFrom(const <String>['a', 'b']), maxLength: 3),
          constantFrom(const <String>['HEAD', 'main', 'origin/main']),
        ),
        ((List<(String, String)>, List<String>, String) input) {
          final (rows, scopes, since) = input;
          final killers = <Picked>[];
          final covering = <Picked>[];
          final changedTests = <Picked>[];
          final detections = <TestFileDetection>[];
          for (final (file, kind) in rows) {
            if (kind == 'killed') {
              killers.add(
                Picked(
                  test: '$file#t',
                  file: file,
                  kills: 1,
                  covers: 1,
                  reason: 'killed 1 mutant',
                ),
              );
              detections.add(
                TestFileDetection(
                  source: 'lib/a.dart',
                  file: file,
                  scopeId: 'f',
                  kills: 1,
                  fullMatrixKills: 1,
                ),
              );
            } else if (kind == 'covers') {
              covering.add(
                Picked(
                  test: '$file#t',
                  file: file,
                  covers: 1,
                  reason: 'covers 1 mutant',
                ),
              );
            } else {
              changedTests.add(Picked(file: file, reason: 'changed'));
            }
          }
          final selection = Selection(
            killers: killers,
            covering: covering,
            changedTests: changedTests,
            detections: detections,
          );
          final report = SelectionReport(
            since: since,
            basis: SelectionBasis.static,
            selection: selection,
          );
          final json = report.toJson();
          expect(json['basis'], equals('static'));
          expect(json['killers'], isEmpty);
          expect(json['detections'], isEmpty);
          expect(report.killers, isEmpty);
          expect(report.detections, isEmpty);
          expect(
            SelectionReport(
              since: since,
              basis: SelectionBasis.static,
              selection: selection,
            ).toJson()['files'],
            isA<List<Object?>>(),
          );
          expect(scopes, isA<List<String>>());
          _validateSelectionSchema(json);
        },
        maxExamples: 60,
      );
    });
  });

  test('schema helper round-trips snapshot reports with every field', () {
    final selection = selectTests(_base());
    final report = SelectionReport(
      since: 'main',
      basis: SelectionBasis.snapshot,
      selection: selection,
    );
    final json = report.toJson();
    expect(
      json.keys.toSet(),
      equals(<String>{
        'schemaVersion',
        'basis',
        'since',
        'files',
        'killers',
        'covering',
        'changedTests',
        'detections',
      }),
    );
    _validateSelectionSchema(json);
  });
}

final class _TestShardJob implements ShardedJob {
  _TestShardJob(this.shards);

  @override
  final List<List<String>> shards;
}
