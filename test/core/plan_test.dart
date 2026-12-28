import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/plan.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

const Location _loc = Location(
  start: Position(line: 1, column: 0),
  end: Position(line: 1, column: 1),
);

Mutant _mutant(
  String key, {
  String file = 'a.ts',
  String scope = 'f',
  String hash = 'h1',
  String? ignored,
  bool? weak,
}) => Mutant(
  key: key,
  file: file,
  mutator: 'ArithmeticOperator',
  range: const Range(start: 0, end: 1),
  location: _loc,
  original: '+',
  replacement: '-',
  scope: Scope(
    id: scope,
    hash: hash,
    range: const Range(start: 0, end: 10),
    location: _loc,
  ),
  ignored: ignored,
  weak: weak,
);

TestInfo _test(
  String id, [
  double durationMs = 10,
  String fingerprint = 'fp',
]) => TestInfo(id: id, fingerprint: fingerprint, durationMs: durationMs);

MutantResult _result(
  Mutant m,
  MutantStatus status, [
  List<String> coveredBy = const <String>[],
  List<String> killedBy = const <String>[],
  KillAttribution? attribution,
  bool matrix = false,
]) => MutantResult(
  key: m.key,
  file: m.file,
  scopeId: m.scope.id,
  scopeHash: m.scope.hash,
  status: status,
  killedBy: killedBy,
  attribution: attribution,
  coveredBy: coveredBy,
  matrix: matrix,
);

RunSnapshot _snapshot(
  List<MutantResult> results,
  List<TestInfo> tests, {
  String toolVersion = 'v1',
  String envHash = 'e1',
}) => RunSnapshot(
  toolVersion: toolVersion,
  envHash: envHash,
  results: results,
  tests: tests,
);

PlanInput _input({
  required List<Mutant> mutants,
  required List<TestInfo> tests,
  Map<String, List<String>>? coverage,
  Set<String> staticKeys = const <String>{},
  Map<String, List<String>>? staticTests,
  InfectionData? infection,
  RunSnapshot? previous,
  String toolVersion = 'v1',
  String envHash = 'e1',
  PlanOptions? options,
  ScopeRelation? related,
  AffectedChanges? affected,
  bool killMatrix = false,
}) => PlanInput(
  mutants: mutants,
  tests: tests,
  coverage: coverage,
  staticKeys: staticKeys,
  staticTests: staticTests,
  infection: infection,
  previous: previous,
  toolVersion: toolVersion,
  envHash: envHash,
  options: options,
  related: related,
  affected: affected,
  killMatrix: killMatrix,
);

PlanEntry _only(List<PlanEntry> entries) {
  expect(entries, hasLength(1));
  return entries.single;
}

List<String> _runTests(PlanEntry entry) {
  expect(entry, isA<RunPlanEntry>());
  return (entry as RunPlanEntry).tests;
}

Mutant _mutantFromGolden(Map<String, Object?> json) {
  final scopeJson = json['scope']! as Map<String, Object?>;
  return Mutant(
    key: json['key']! as String,
    file: json['file']! as String,
    mutator: 'ArithmeticOperator',
    range: const Range(start: 0, end: 1),
    location: _loc,
    original: '+',
    replacement: '-',
    scope: Scope(
      id: scopeJson['id']! as String,
      hash: scopeJson['hash']! as String,
      range: const Range(start: 0, end: 10),
      location: _loc,
    ),
  );
}

void main() {
  group('golden plan.json parity', () {
    test('matches all vectors in test/fixtures/golden/plan.json', () {
      final raw = File('test/fixtures/golden/plan.json').readAsStringSync();
      final vectors = (jsonDecode(raw) as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(vectors, hasLength(3));

      for (final vector in vectors) {
        final name = vector['name']! as String;
        final rawInput = vector['input']! as Map<String, Object?>;
        final rawMutants = (rawInput['mutants']! as List<Object?>)
            .cast<Map<String, Object?>>();
        final rawTests = (rawInput['tests']! as List<Object?>)
            .cast<Map<String, Object?>>();
        final rawCoverage = rawInput['coverage'] as Map<String, Object?>?;
        final rawPrevious = rawInput['previous'] as Map<String, Object?>?;

        final mutants = rawMutants.map(_mutantFromGolden).toList();
        final tests = rawTests.map(TestInfo.fromJson).toList();
        final coverage = rawCoverage?.map(
          (String k, Object? v) => MapEntry<String, List<String>>(
            k,
            (v! as List<Object?>).cast<String>(),
          ),
        );
        final staticKeys = (rawInput['staticKeys']! as List<Object?>)
            .cast<String>()
            .toSet();
        final previous = rawPrevious == null
            ? null
            : RunSnapshot.fromJson(rawPrevious);

        final entries = plan(
          PlanInput(
            mutants: mutants,
            tests: tests,
            coverage: coverage,
            staticKeys: staticKeys,
            previous: previous,
            toolVersion: rawInput['toolVersion']! as String,
            envHash: rawInput['envHash']! as String,
          ),
        );

        final expectedList = (vector['expected']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(entries, hasLength(expectedList.length), reason: name);

        for (var i = 0; i < entries.length; i++) {
          final entry = entries[i];
          final exp = expectedList[i];
          final kind = exp['kind']! as String;
          switch (kind) {
            case 'run':
              expect(entry, isA<RunPlanEntry>(), reason: '$name[$i]');
              final runEntry = entry as RunPlanEntry;
              expect(
                runEntry.tests,
                equals((exp['tests']! as List<Object?>).cast<String>()),
                reason: '$name[$i]',
              );
              expect(
                runEntry.isStatic,
                equals(exp['isStatic']! as bool),
                reason: '$name[$i]',
              );
              expect(
                runEntry.timeoutMs,
                equals((exp['timeoutMs']! as num).toDouble()),
                reason: '$name[$i]',
              );
            case 'noCoverage':
              expect(entry, isA<NoCoveragePlanEntry>(), reason: '$name[$i]');
            case 'reuse':
              expect(entry, isA<ReusePlanEntry>(), reason: '$name[$i]');
              final reuseEntry = entry as ReusePlanEntry;
              final prevIdx = (exp['previousIndex']! as num).toInt();
              final prevResult = previous!.results[prevIdx];
              final dropMatrix = (exp['dropMatrix'] as bool?) ?? false;
              expect(reuseEntry.result.key, equals(prevResult.key));
              expect(
                reuseEntry.result.matrix,
                equals(dropMatrix ? false : prevResult.matrix),
                reason: '$name[$i]',
              );
            default:
              fail('Unexpected expected kind: $kind');
          }
        }
      }
    });
  });

  group('toResult', () {
    test('copies identity from the mutant', () {
      final m = _mutant('k', file: 'x.ts', scope: 's', hash: 'hh');
      expect(
        toResult(
          m,
          MutantStatus.killed,
          <String>['t1'],
          <String>['t1', 't2'],
          12,
        ),
        equals(
          MutantResult(
            key: 'k',
            file: 'x.ts',
            scopeId: 's',
            scopeHash: 'hh',
            status: MutantStatus.killed,
            killedBy: <String>['t1'],
            coveredBy: <String>['t1', 't2'],
            durationMs: 12,
          ),
        ),
      );
    });

    test('omits durationMs when not given', () {
      final r = toResult(
        _mutant('k'),
        MutantStatus.survived,
        const <String>[],
        const <String>[],
      );
      expect(r.durationMs, isNull);
      expect(r.toJson().containsKey('durationMs'), isFalse);
    });
  });

  group('reusableAggregates', () {
    test('reuses matching stamps for uniform sites', () {
      final out = reusableAggregates(<AggregateSite>[
        const AggregateSite(
          file: 'a',
          scopeId: 'f',
          stamp: 's1',
          previous: 's1',
        ),
        const AggregateSite(
          file: 'b',
          scopeId: 'g',
          stamp: 's1',
          previous: 's2',
        ),
        const AggregateSite(file: 'c', scopeId: 'h', stamp: 's1'),
      ]);
      expect(out, equals(<bool>[true, false, false]));
    });

    test('keeps last stamp per scope for mixed stamps', () {
      final out = reusableAggregates(<AggregateSite>[
        const AggregateSite(
          file: 'a',
          scopeId: 'f',
          stamp: 's1',
          previous: 's1',
        ),
        const AggregateSite(
          file: 'a',
          scopeId: 'f',
          stamp: 's2',
          previous: 's2',
        ),
        const AggregateSite(
          file: 'b',
          scopeId: 'g',
          stamp: 's3',
          previous: 's3',
        ),
      ]);
      expect(out, equals(<bool>[false, true, true]));
    });
  });

  group('plan basics', () {
    test('returns one entry per mutant in order', () {
      final ms = <Mutant>[
        _mutant('a'),
        _mutant('b', ignored: 'disabled'),
        _mutant('c'),
      ];
      final out = plan(_input(mutants: ms, tests: <TestInfo>[_test('t')]));
      expect(
        out.map((PlanEntry e) => e.mutant.key).toList(),
        equals(<String>['a', 'b', 'c']),
      );
    });

    test('marks ignored mutants', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a', ignored: 'disabled comment')],
            tests: <TestInfo>[_test('t')],
          ),
        ),
      );
      expect(
        e,
        equals(
          IgnoredPlanEntry(
            mutant: _mutant('a', ignored: 'disabled comment'),
            reason: 'disabled comment',
          ),
        ),
      );
    });

    test('without previous or coverage, runs all current tests', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t2', 5), _test('t1', 5)],
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t1', 't2']));
    });

    test('uses current coverage when available', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1'), _test('t2')],
            coverage: <String, List<String>>{
              'a': <String>['t2'],
            },
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t2']));
    });

    test('is noCoverage when coverage has no tests for the key', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1')],
            coverage: const <String, List<String>>{},
          ),
        ),
      );
      expect(e, isA<NoCoveragePlanEntry>());
    });

    test('is noCoverage when there are no tests at all', () {
      final e = _only(
        plan(
          _input(mutants: <Mutant>[_mutant('a')], tests: const <TestInfo>[]),
        ),
      );
      expect(e, isA<NoCoveragePlanEntry>());
    });

    test('static mutants run all current tests', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1'), _test('t2')],
            coverage: const <String, List<String>>{},
            staticKeys: const <String>{'a'},
          ),
        ),
      );
      expect(e, isA<RunPlanEntry>());
      final run = e as RunPlanEntry;
      expect(run.isStatic, isTrue);
      expect(run.tests, equals(<String>['t1', 't2']));
    });

    test('non-static mutants are flagged isStatic false', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1')],
          ),
        ),
      );
      expect((e as RunPlanEntry).isStatic, isFalse);
    });
  });

  group('plan timeout', () {
    test('defaults to sum * 1.5 + 5000', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1', 100), _test('t2', 33)],
          ),
        ),
      );
      expect((e as RunPlanEntry).timeoutMs, equals((133 * 1.5).round() + 5000));
    });

    test('honours options', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1', 100)],
            options: const PlanOptions(timeoutFactor: 2, timeoutMs: 10),
          ),
        ),
      );
      expect((e as RunPlanEntry).timeoutMs, equals(210));
    });

    test('only counts the selected tests', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1', 100), _test('t2', 1000)],
            coverage: <String, List<String>>{
              'a': <String>['t1'],
            },
            options: const PlanOptions(timeoutFactor: 1, timeoutMs: 0),
          ),
        ),
      );
      expect((e as RunPlanEntry).timeoutMs, equals(100));
    });
  });

  group('plan ordering', () {
    test(
      'breaks duration ties by UTF-16 code unit, including non-BMP test IDs',
      () {
        final tests = <TestInfo>[_test('\uE000', 0.5), _test('😀', 0.5)];
        final e = _only(
          plan(_input(mutants: <Mutant>[_mutant('a')], tests: tests)),
        );
        expect(_runTests(e), equals(<String>['😀', '\uE000']));
        expect((e as RunPlanEntry).timeoutMs, equals(5002));
      },
    );

    test('sorts by duration ascending, ties by id', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[
              _test('c', 5),
              _test('b', 5),
              _test('a', 1),
              _test('z', 50),
            ],
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['a', 'b', 'c', 'z']));
    });

    test('puts tests with unknown duration last', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[_mutant('a')],
            tests: <TestInfo>[_test('t1', 50)],
            coverage: <String, List<String>>{
              'a': <String>['ghost', 't1'],
            },
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t1', 'ghost']));
    });

    test('keeps prior killers in recorded order even when a faster one also killed a sibling', () {
      final a = _mutant('a');
      final b = _mutant('b');
      final tests = <TestInfo>[
        _test('fast', 1),
        _test('slow', 50),
        _test('other', 2),
      ];
      final previous = _snapshot(<MutantResult>[
        _result(
          a,
          MutantStatus.killed,
          <String>['fast', 'slow'],
          <String>['slow', 'fast'],
        ),
        _result(
          b,
          MutantStatus.killed,
          <String>['fast', 'other'],
          <String>['fast', 'other'],
        ),
      ], tests);
      final coverage = <String, List<String>>{
        'a': <String>['other', 'fast', 'slow', 'fast'],
      };
      final changed = _mutant('a', hash: 'h2');
      final e = plan(
        _input(
          mutants: <Mutant>[changed, b],
          tests: tests,
          previous: previous,
          coverage: coverage,
        ),
      ).first;
      expect(_runTests(e), equals(<String>['slow', 'fast', 'other']));
      expect((e as RunPlanEntry).timeoutMs, equals(5080));
      expect(coverage['a'], equals(<String>['other', 'fast', 'slow', 'fast']));
    });

    test(
      'previous killers first, then sibling killers by count, then the rest',
      () {
        final a = _mutant('a');
        final s1 = _mutant('s1');
        final s2 = _mutant('s2');
        final other = _mutant('o', scope: 'g');
        final tests = <String>[
          'fast',
          'killer',
          'sib1',
          'sib2',
          'far',
        ].map((String id) => _test(id, id == 'fast' ? 1 : 100)).toList();
        final previous = _snapshot(
          <MutantResult>[
            _result(
              a,
              MutantStatus.killed,
              <String>['killer'],
              <String>['killer'],
            ),
            _result(
              s1,
              MutantStatus.killed,
              <String>['sib1', 'sib2'],
              <String>['sib1', 'sib2'],
            ),
            _result(
              s2,
              MutantStatus.killed,
              <String>['sib2'],
              <String>['sib2'],
            ),
            _result(
              other,
              MutantStatus.killed,
              <String>['far'],
              <String>['far'],
            ),
          ],
          tests
              .map(
                (TestInfo t) =>
                    t.id == 'killer' ? _test(t.id, t.durationMs, 'old') : t,
              )
              .toList(),
        );
        final coverage = <String, List<String>>{
          'a': <String>['far', 'sib1', 'fast', 'sib2', 'killer'],
        };
        final e = plan(
          _input(
            mutants: <Mutant>[a, s1, s2, other],
            tests: tests,
            previous: previous,
            coverage: coverage,
          ),
        ).first;
        expect(
          _runTests(e),
          equals(<String>['killer', 'sib2', 'sib1', 'fast', 'far']),
        );
      },
    );
  });

  group('plan cache validity', () {
    final a = _mutant('a');
    final tests = <TestInfo>[_test('t1')];
    RunSnapshot prev({String toolVersion = 'v1', String envHash = 'e1'}) =>
        _snapshot(
          <MutantResult>[
            _result(a, MutantStatus.survived, <String>['t1']),
          ],
          tests,
          toolVersion: toolVersion,
          envHash: envHash,
        );

    test('reuses with matching tool and env', () {
      expect(
        _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: prev())),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test('ignores previous on tool version change', () {
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: prev(toolVersion: 'v0'),
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('ignores previous on env change', () {
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: prev(envHash: 'e0'),
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('does not reuse when the scope hash changed', () {
      final changed = _mutant('a', hash: 'h2');
      expect(
        _only(
          plan(
            _input(mutants: <Mutant>[changed], tests: tests, previous: prev()),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('does not reuse when the file differs', () {
      final moved = _mutant('a', file: 'b.ts');
      expect(
        _only(
          plan(
            _input(mutants: <Mutant>[moved], tests: tests, previous: prev()),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('never reuses Ignored or CompileError results', () {
      for (final status in const <MutantStatus>[
        MutantStatus.ignored,
        MutantStatus.compileError,
      ]) {
        final previous = _snapshot(<MutantResult>[
          _result(a, status, <String>['t1']),
        ], tests);
        expect(
          _only(
            plan(
              _input(mutants: <Mutant>[a], tests: tests, previous: previous),
            ),
          ),
          isA<RunPlanEntry>(),
        );
      }
    });

    test('reuse returns the previous result', () {
      final r = _result(a, MutantStatus.survived, <String>['t1']);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: _snapshot(<MutantResult>[r], tests),
          ),
        ),
      );
      expect(e, equals(ReusePlanEntry(mutant: a, result: r)));
    });
  });

  group('plan reuse: Killed', () {
    final a = _mutant('a');

    test('does not reuse the verdict of a file that shares its name with an unchanged test', () {
      const id = 'a.test.ts#other.test.ts';
      final tests = <TestInfo>[_test(id), _test('k1')];
      final previous = _snapshot(<MutantResult>[
        _result(
          a,
          MutantStatus.killed,
          <String>['k1'],
          <String>[id],
          KillAttribution(
            tests: const <String>[],
            files: const <String>[id],
            loadErrors: const <String>[],
          ),
        ),
      ], tests);
      expect(
        _runTests(
          _only(
            plan(
              _input(mutants: <Mutant>[a], tests: tests, previous: previous),
            ),
          ),
        ),
        equals(<String>['k1']),
      );
    });

    test('reuses when a killer still exists unchanged', () {
      final tests = <TestInfo>[_test('k1'), _test('k2', 10, 'new')];
      final previous = _snapshot(
        <MutantResult>[
          _result(
            a,
            MutantStatus.killed,
            <String>['k1', 'k2'],
            <String>['k1', 'k2'],
          ),
        ],
        <TestInfo>[_test('k1'), _test('k2')],
      );
      expect(
        _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: previous)),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test('runs (killer first) when the only killer changed', () {
      final tests = <TestInfo>[_test('fast', 1), _test('k1', 100, 'new')];
      final previous = _snapshot(
        <MutantResult>[
          _result(
            a,
            MutantStatus.killed,
            <String>['fast', 'k1'],
            <String>['k1'],
          ),
        ],
        <TestInfo>[_test('fast', 1), _test('k1', 100)],
      );
      expect(
        _runTests(
          _only(
            plan(
              _input(mutants: <Mutant>[a], tests: tests, previous: previous),
            ),
          ),
        ),
        equals(<String>['k1', 'fast']),
      );
    });

    test('runs when the killer was removed', () {
      final previous = _snapshot(
        <MutantResult>[
          _result(a, MutantStatus.killed, <String>['k1', 't2'], <String>['k1']),
        ],
        <TestInfo>[_test('k1'), _test('t2')],
      );
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: <TestInfo>[_test('t2')],
            previous: previous,
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t2']));
    });

    test('runs when the killer is affected by a changed scope it covers', () {
      final b = _mutant('b', scope: 'g', hash: 'g1');
      final previous = _snapshot(
        <MutantResult>[
          _result(a, MutantStatus.killed, <String>['k1'], <String>['k1']),
          _result(b, MutantStatus.survived, <String>['k1']),
        ],
        <TestInfo>[_test('k1')],
      );
      final bNow = _mutant('b', scope: 'g', hash: 'g2');
      final entries = plan(
        _input(
          mutants: <Mutant>[a, bNow],
          tests: <TestInfo>[_test('k1')],
          previous: previous,
        ),
      );
      expect(entries.first, isA<RunPlanEntry>());
    });

    test('runs when the killer covered a scope that no longer exists', () {
      final gone = _mutant('gone', scope: 'deleted');
      final previous = _snapshot(
        <MutantResult>[
          _result(a, MutantStatus.killed, <String>['k1'], <String>['k1']),
          _result(gone, MutantStatus.survived, <String>['k1']),
        ],
        <TestInfo>[_test('k1')],
      );
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: <TestInfo>[_test('k1')],
              previous: previous,
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });
  });

  group('plan reuse: Survived', () {
    final a = _mutant('a');
    final tests = <TestInfo>[_test('t1'), _test('t2')];

    test('reuses when covering tests are unaffected', () {
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
      ], tests);
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: previous,
              coverage: <String, List<String>>{
                'a': <String>['t1'],
              },
            ),
          ),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test('runs when a covering test changed', () {
      final previous = _snapshot(
        <MutantResult>[
          _result(a, MutantStatus.survived, <String>['t1']),
        ],
        <TestInfo>[_test('t1', 10, 'old'), _test('t2')],
      );
      expect(
        _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: previous)),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('runs when a covering test was removed', () {
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1', 't2']),
      ], tests);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: <TestInfo>[_test('t2')],
            previous: previous,
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t2']));
    });

    test('runs when a covering test is marked affected', () {
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
      ], tests);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            coverage: <String, List<String>>{
              'a': <String>['t1'],
            },
            affected: AffectedChanges(tests: const <String>{'t1'}),
          ),
        ),
      );
      expect(e, isA<RunPlanEntry>());
    });

    test('runs when a test that covered an impacted scope covers it', () {
      final user = _mutant('u', scope: 'user');
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
        _result(user, MutantStatus.survived, <String>['t1']),
      ], tests);
      final entries = plan(
        _input(
          mutants: <Mutant>[a, user],
          tests: tests,
          previous: previous,
          coverage: <String, List<String>>{
            'a': <String>['t1'],
            'u': <String>['t1'],
          },
          affected: AffectedChanges(scopes: const <String>{'a.ts#user'}),
        ),
      );
      expect(entries, everyElement(isA<RunPlanEntry>()));

      final untouched = plan(
        _input(
          mutants: <Mutant>[a, user],
          tests: tests,
          previous: previous,
          coverage: <String, List<String>>{
            'a': <String>['t1'],
            'u': <String>['t1'],
          },
          affected: AffectedChanges(scopes: const <String>{'a.ts#other'}),
        ),
      );
      expect(untouched, everyElement(isA<ReusePlanEntry>()));
    });

    test('runs when a new test now covers it', () {
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
      ], tests);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            coverage: <String, List<String>>{
              'a': <String>['t1', 't2'],
            },
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t1', 't2']));
    });

    test('runs when a covering test depends on a changed scope', () {
      final b = _mutant('b', scope: 'g', hash: 'g1');
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
        _result(b, MutantStatus.survived, <String>['t1']),
      ], tests);
      final bNow = _mutant('b', scope: 'g', hash: 'g2');
      final entries = plan(
        _input(mutants: <Mutant>[a, bNow], tests: tests, previous: previous),
      );
      expect(entries.first, isA<RunPlanEntry>());
    });

    test('is not affected by an unrelated test change', () {
      final previous = _snapshot(
        <MutantResult>[
          _result(a, MutantStatus.survived, <String>['t1']),
        ],
        <TestInfo>[_test('t1'), _test('t2', 10, 'old')],
      );
      expect(
        _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: previous)),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test(
      'falls back to previous coveredBy that still exist when no coverage',
      () {
        final previous = _snapshot(
          <MutantResult>[
            _result(a, MutantStatus.survived, <String>['t1', 'gone']),
          ],
          <TestInfo>[...tests, _test('gone')],
        );
        final e = _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: previous)),
        );
        expect(_runTests(e), equals(<String>['t1']));
      },
    );
  });

  group('plan reuse: NoCoverage', () {
    final a = _mutant('a');
    final tests = <TestInfo>[_test('t1')];
    final previous = _snapshot(<MutantResult>[
      _result(a, MutantStatus.noCoverage),
    ], tests);

    test('reuses when coverage is unavailable', () {
      expect(
        _only(
          plan(_input(mutants: <Mutant>[a], tests: tests, previous: previous)),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test('reuses when coverage is still empty', () {
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: previous,
              coverage: const <String, List<String>>{},
            ),
          ),
        ),
        isA<ReusePlanEntry>(),
      );
    });

    test('runs when coverage now has tests', () {
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            coverage: <String, List<String>>{
              'a': <String>['t1'],
            },
          ),
        ),
      );
      expect(_runTests(e), equals(<String>['t1']));
    });
  });

  group('plan reuse: Timeout / RuntimeError', () {
    final a = _mutant('a');
    final tests = <TestInfo>[_test('t1')];

    for (final status in const <MutantStatus>[
      MutantStatus.timeout,
      MutantStatus.runtimeError,
    ]) {
      test('${status.wireName}: reuses when covering tests are unaffected', () {
        final previous = _snapshot(<MutantResult>[
          _result(a, status, <String>['t1']),
        ], tests);
        expect(
          _only(
            plan(
              _input(mutants: <Mutant>[a], tests: tests, previous: previous),
            ),
          ),
          isA<ReusePlanEntry>(),
        );
      });

      test('${status.wireName}: runs when a covering test changed', () {
        final previous = _snapshot(
          <MutantResult>[
            _result(a, status, <String>['t1']),
          ],
          <TestInfo>[_test('t1', 10, 'old')],
        );
        expect(
          _only(
            plan(
              _input(mutants: <Mutant>[a], tests: tests, previous: previous),
            ),
          ),
          isA<RunPlanEntry>(),
        );
      });
    }
  });

  group('plan reuse: static mutants', () {
    final a = _mutant('a');

    test('reuses a static Survived when nothing is affected', () {
      final tests = <TestInfo>[_test('t1')];
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived),
      ], tests);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            staticKeys: const <String>{'a'},
          ),
        ),
      );
      expect(e, isA<ReusePlanEntry>());
    });

    test('re-runs a static Survived when any test is affected', () {
      final previous = _snapshot(
        <MutantResult>[_result(a, MutantStatus.survived)],
        <TestInfo>[_test('t1', 10, 'old')],
      );
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: <TestInfo>[_test('t1')],
            previous: previous,
            staticKeys: const <String>{'a'},
          ),
        ),
      );
      expect(e, isA<RunPlanEntry>());
      final run = e as RunPlanEntry;
      expect(run.isStatic, isTrue);
      expect(run.tests, equals(<String>['t1']));
    });
  });

  group('mergeCoverage', () {
    final a = _mutant('a');

    test(
      'keeps previous coverage for tests not recollected and adds recollected',
      () {
        final previous = _snapshot(<MutantResult>[
          _result(a, MutantStatus.survived, <String>['t1', 't2']),
        ], const <TestInfo>[]);
        final merged = mergeCoverage(
          previous,
          <String, List<String>>{
            'a': <String>['t2', 't3'],
          },
          <String>['t2', 't3'],
          <Mutant>[a],
        );
        expect(merged['a'], equals(<String>['t1', 't2', 't3']));
      },
    );

    test(
      'drops previous coverage of a recollected test that no longer hits',
      () {
        final previous = _snapshot(<MutantResult>[
          _result(a, MutantStatus.survived, <String>['t1', 't2']),
        ], const <TestInfo>[]);
        final merged = mergeCoverage(
          previous,
          const <String, List<String>>{},
          <String>['t2'],
          <Mutant>[a],
        );
        expect(merged['a'], equals(<String>['t1']));
      },
    );

    test('ignores previous coverage when the scope hash changed', () {
      final previous = _snapshot(<MutantResult>[
        _result(a, MutantStatus.survived, <String>['t1']),
      ], const <TestInfo>[]);
      final merged = mergeCoverage(
        previous,
        <String, List<String>>{
          'a': <String>['t2'],
        },
        <String>['t2'],
        <Mutant>[_mutant('a', hash: 'h2')],
      );
      expect(merged['a'], equals(<String>['t2']));
    });

    test('works without previous and skips ignored mutants', () {
      final merged = mergeCoverage(
        null,
        <String, List<String>>{
          'a': <String>['t1'],
        },
        <String>['t1'],
        <Mutant>[a, _mutant('i', ignored: 'x')],
      );
      expect(
        merged,
        equals(<String, List<String>>{
          'a': <String>['t1'],
        }),
      );
    });

    test('includes covered-by-nobody mutants with an empty list', () {
      final merged = mergeCoverage(
        null,
        const <String, List<String>>{},
        const <String>[],
        <Mutant>[a],
      );
      expect(merged['a'], equals(const <String>[]));
    });
  });

  group('Pending results', () {
    test('is never reused, but its coverage still selects tests', () {
      final m = _mutant('k1');
      final t1 = _test('t1');
      final previous = _snapshot(
        <MutantResult>[
          _result(m, MutantStatus.pending, <String>['t1']),
        ],
        <TestInfo>[t1],
      );
      expect(
        _runTests(
          _only(
            plan(
              _input(
                mutants: <Mutant>[m],
                tests: <TestInfo>[t1],
                previous: previous,
              ),
            ),
          ),
        ),
        equals(<String>['t1']),
      );
    });
  });

  group('related (experimental call graph)', () {
    test('a changed scope only invalidates survivors of related scopes', () {
      final changedFn = _mutant('c1', scope: 'changed', hash: 'new');
      final caller = _mutant('k1', scope: 'caller');
      final bystander = _mutant('k2', scope: 'bystander');
      final t = _test('t');
      final previous = _snapshot(
        <MutantResult>[
          _result(
            _mutant('c1', scope: 'changed', hash: 'old'),
            MutantStatus.killed,
            <String>['t'],
            <String>['t'],
          ),
          _result(caller, MutantStatus.survived, <String>['t']),
          _result(bystander, MutantStatus.survived, <String>['t']),
        ],
        <TestInfo>[t],
      );
      bool related(String a, String b) =>
          a == 'a.ts#caller' && b == 'a.ts#changed';
      final coverage = <String, List<String>>{
        'c1': <String>['t'],
        'k1': <String>['t'],
        'k2': <String>['t'],
      };
      final entries = plan(
        _input(
          mutants: <Mutant>[changedFn, caller, bystander],
          tests: <TestInfo>[t],
          previous: previous,
          coverage: coverage,
          related: related,
        ),
      );
      expect(entries[0], isA<RunPlanEntry>());
      expect(entries[1], isA<RunPlanEntry>());
      expect(entries[2], isA<ReusePlanEntry>());

      final sound = plan(
        _input(
          mutants: <Mutant>[changedFn, caller, bystander],
          tests: <TestInfo>[t],
          previous: previous,
          coverage: coverage,
        ),
      );
      expect(sound, everyElement(isA<RunPlanEntry>()));
    });
  });

  group('staticTests', () {
    test('a static mutant runs only the tests of files that loaded it', () {
      final m = _mutant('s1');
      final t1 = _test('a#x', 5);
      final t2 = _test('b#y', 50);
      final entry = _only(
        plan(
          _input(
            mutants: <Mutant>[m],
            tests: <TestInfo>[t1, t2],
            staticKeys: const <String>{'s1'},
            staticTests: <String, List<String>>{
              's1': <String>['a#x'],
            },
          ),
        ),
      );
      expect(entry, isA<RunPlanEntry>());
      final run = entry as RunPlanEntry;
      expect(run.isStatic, isTrue);
      expect(run.tests, equals(<String>['a#x']));
    });

    test('a mutant reached while one file loads and by tests of another file runs both', () {
      final m = _mutant('s1');
      final t1 = _test('a#x', 5);
      final t2 = _test('b#y', 50);
      final t3 = _test('b#z', 50);
      final entry = _only(
        plan(
          _input(
            mutants: <Mutant>[m],
            tests: <TestInfo>[t1, t2, t3],
            coverage: <String, List<String>>{
              's1': <String>['b#y'],
            },
            staticKeys: const <String>{'s1'},
            staticTests: <String, List<String>>{
              's1': <String>['a#x'],
            },
          ),
        ),
      );
      expect(entry, isA<RunPlanEntry>());
      final run = entry as RunPlanEntry;
      expect(run.isStatic, isTrue);
      expect(<String>[...run.tests]..sort(), equals(<String>['a#x', 'b#y']));
    });

    test('falls back to all tests when unknown', () {
      final m = _mutant('s1');
      final t1 = _test('a#x');
      final t2 = _test('b#y');
      expect(
        _runTests(
          _only(
            plan(
              _input(
                mutants: <Mutant>[m],
                tests: <TestInfo>[t1, t2],
                staticKeys: const <String>{'s1'},
              ),
            ),
          ),
        ),
        equals(<String>['a#x', 'b#y']),
      );
    });
  });

  group('weak mutation (infection)', () {
    Mutant weak(String key) => _mutant(key, weak: true);

    test('runs only the covering tests that infect the mutant', () {
      final m = weak('k1');
      final t1 = _test('t1');
      final t2 = _test('t2');
      final entry = _only(
        plan(
          _input(
            mutants: <Mutant>[m],
            tests: <TestInfo>[t1, t2],
            coverage: <String, List<String>>{
              'k1': <String>['t1', 't2'],
            },
            infection: InfectionData(
              infected: <String, List<String>>{
                'k1': <String>['t2'],
              },
              observed: const <String>{'t1', 't2'},
            ),
          ),
        ),
      );
      expect(_runTests(entry), equals(<String>['t2']));
    });

    test('a covered mutant no test infects is decided notInfected', () {
      final m = weak('k1');
      final t1 = _test('t1');
      final entry = _only(
        plan(
          _input(
            mutants: <Mutant>[m],
            tests: <TestInfo>[t1],
            coverage: <String, List<String>>{
              'k1': <String>['t1'],
            },
            infection: InfectionData(
              infected: const <String, List<String>>{},
              observed: const <String>{'t1'},
            ),
          ),
        ),
      );
      expect(entry, isA<NotInfectedPlanEntry>());
    });

    test('tests whose infection was not observed (coverage reused from a snapshot) are kept', () {
      final m = weak('k1');
      final t1 = _test('t1');
      final t2 = _test('t2');
      final entry = _only(
        plan(
          _input(
            mutants: <Mutant>[m],
            tests: <TestInfo>[t1, t2],
            coverage: <String, List<String>>{
              'k1': <String>['t1', 't2'],
            },
            infection: InfectionData(
              infected: const <String, List<String>>{},
              observed: const <String>{'t1'},
            ),
          ),
        ),
      );
      expect(_runTests(entry), equals(<String>['t2']));
    });

    test('non-weak and static mutants are unaffected', () {
      final m1 = _mutant('k1');
      final m2 = weak('k2');
      final t1 = _test('t1');
      final entries = plan(
        _input(
          mutants: <Mutant>[m1, m2],
          tests: <TestInfo>[t1],
          coverage: <String, List<String>>{
            'k1': <String>['t1'],
          },
          staticKeys: const <String>{'k2'},
          infection: InfectionData(
            infected: const <String, List<String>>{},
            observed: const <String>{'t1'},
          ),
        ),
      );
      expect(entries, everyElement(isA<RunPlanEntry>()));
    });
  });

  group('kill matrix', () {
    final a = _mutant('a');
    MutantResult matrix(MutantResult r) => MutantResult(
      key: r.key,
      file: r.file,
      scopeId: r.scopeId,
      scopeHash: r.scopeHash,
      status: r.status,
      killedBy: r.killedBy,
      attribution: r.attribution,
      coveredBy: r.coveredBy,
      durationMs: r.durationMs,
      reason: r.reason,
      matrix: true,
    );

    test('a named kill alongside a shard error can satisfy an ordinary run but needs a fresh matrix', () {
      final tests = <TestInfo>[_test('a#k'), _test('b#t')];
      final attribution = KillAttribution(
        tests: const <String>['a#k'],
        files: const <String>[],
        loadErrors: const <String>[],
      );
      final previous = _snapshot(<MutantResult>[
        matrix(
          _result(
            a,
            MutantStatus.killed,
            <String>['a#k', 'b#t'],
            <String>['a#k'],
            attribution,
          ),
        ),
      ], tests);
      final coverage = <String, List<String>>{
        'a': <String>['a#k', 'b#t'],
      };
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: previous,
              coverage: coverage,
            ),
          ),
        ),
        isA<ReusePlanEntry>(),
      );
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: tests,
              previous: previous,
              coverage: coverage,
              killMatrix: true,
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test(
      're-runs a kill recorded with early exit: its killedBy may be incomplete',
      () {
        final tests = <TestInfo>[_test('k1'), _test('t2')];
        final previous = _snapshot(<MutantResult>[
          _result(a, MutantStatus.killed, <String>['k1', 't2'], <String>['k1']),
        ], tests);
        final coverage = <String, List<String>>{
          'a': <String>['k1', 't2'],
        };
        expect(
          _only(
            plan(
              _input(
                mutants: <Mutant>[a],
                tests: tests,
                previous: previous,
                coverage: coverage,
              ),
            ),
          ),
          isA<ReusePlanEntry>(),
        );
        expect(
          _only(
            plan(
              _input(
                mutants: <Mutant>[a],
                tests: tests,
                previous: previous,
                coverage: coverage,
                killMatrix: true,
              ),
            ),
          ),
          isA<RunPlanEntry>(),
        );
      },
    );

    test('reuses a full matrix while every covering test is unaffected', () {
      final tests = <TestInfo>[_test('k1'), _test('t2')];
      final previous = _snapshot(<MutantResult>[
        matrix(
          _result(a, MutantStatus.killed, <String>['k1', 't2'], <String>['k1']),
        ),
      ], tests);
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            coverage: <String, List<String>>{
              'a': <String>['k1', 't2'],
            },
            killMatrix: true,
          ),
        ),
      );
      expect(e, isA<ReusePlanEntry>());
      expect((e as ReusePlanEntry).result.matrix, isTrue);
    });

    test('re-runs a full matrix when a covering test that did not kill changed or is new', () {
      final previous = _snapshot(
        <MutantResult>[
          matrix(
            _result(
              a,
              MutantStatus.killed,
              <String>['k1', 't2'],
              <String>['k1'],
            ),
          ),
        ],
        <TestInfo>[_test('k1'), _test('t2')],
      );
      final changed = <TestInfo>[_test('k1'), _test('t2', 10, 'new')];
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: changed,
              previous: previous,
              coverage: <String, List<String>>{
                'a': <String>['k1', 't2'],
              },
              killMatrix: true,
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
      final added = <TestInfo>[_test('k1'), _test('t2'), _test('t3')];
      expect(
        _only(
          plan(
            _input(
              mutants: <Mutant>[a],
              tests: added,
              previous: previous,
              coverage: <String, List<String>>{
                'a': <String>['k1', 't2', 't3'],
              },
              killMatrix: true,
            ),
          ),
        ),
        isA<RunPlanEntry>(),
      );
    });

    test('a normal run reuses the verdict of a stale matrix but no longer marks it complete', () {
      final previous = _snapshot(
        <MutantResult>[
          matrix(
            _result(
              a,
              MutantStatus.killed,
              <String>['k1', 't2'],
              <String>['k1'],
            ),
          ),
        ],
        <TestInfo>[_test('k1'), _test('t2')],
      );
      final tests = <TestInfo>[_test('k1'), _test('t2', 10, 'new')];
      final e = _only(
        plan(
          _input(
            mutants: <Mutant>[a],
            tests: tests,
            previous: previous,
            coverage: <String, List<String>>{
              'a': <String>['k1', 't2'],
            },
          ),
        ),
      );
      expect(e, isA<ReusePlanEntry>());
      expect((e as ReusePlanEntry).result.matrix, isFalse);
    });

    test('survivors, timeouts and runtime errors are reused as usual', () {
      final tests = <TestInfo>[_test('t1')];
      for (final status in const <MutantStatus>[
        MutantStatus.survived,
        MutantStatus.timeout,
        MutantStatus.runtimeError,
      ]) {
        final previous = _snapshot(<MutantResult>[
          _result(a, status, <String>['t1']),
        ], tests);
        expect(
          _only(
            plan(
              _input(
                mutants: <Mutant>[a],
                tests: tests,
                previous: previous,
                coverage: <String, List<String>>{
                  'a': <String>['t1'],
                },
                killMatrix: true,
              ),
            ),
          ),
          isA<ReusePlanEntry>(),
        );
      }
    });
  });

  group('kiri_check PBT invariants', () {
    final nonEmptyId = string(minLength: 1, maxLength: 12);

    final mutantArb =
        combine4(
          nonEmptyId,
          constantFrom(const <String>['a.dart', 'b.dart']),
          constantFrom(const <String>['s1', 's2', 's3']),
          boolean(),
        ).map(
          (tuple) => _mutant(
            tuple.$1,
            file: tuple.$2,
            scope: tuple.$3,
            hash: 'h_${tuple.$3}',
            ignored: tuple.$4 ? 'disabled' : null,
          ),
        );

    final testInfoArb = combine3(
      nonEmptyId,
      integer(min: 0, max: 500),
      nonEmptyId,
    ).map((tuple) => _test(tuple.$1, tuple.$2.toDouble(), tuple.$3));

    property('totality and exact mutant order preserved', () {
      forAll(
        combine4(
          list(mutantArb, minLength: 0, maxLength: 15),
          list(testInfoArb, minLength: 0, maxLength: 10),
          boolean(),
          boolean(),
        ),
        (tuple) {
          final rawMutants = tuple.$1;
          final dedupedMutants = <Mutant>[];
          final seenKeys = <String>{};
          for (final m in rawMutants) {
            if (seenKeys.add(m.key)) {
              dedupedMutants.add(m);
            }
          }
          final tests = tuple.$2;
          final withCov = tuple.$3;
          final killMatrix = tuple.$4;

          final cov = withCov
              ? <String, List<String>>{
                  for (final m in dedupedMutants)
                    m.key: <String>[for (final t in tests) t.id],
                }
              : null;

          final entries = plan(
            _input(
              mutants: dedupedMutants,
              tests: tests,
              coverage: cov,
              killMatrix: killMatrix,
            ),
          );

          expect(entries, hasLength(dedupedMutants.length));
          for (var i = 0; i < dedupedMutants.length; i++) {
            expect(entries[i].mutant.key, equals(dedupedMutants[i].key));
            expect(entries[i].mutant, equals(dedupedMutants[i]));
          }
        },
        maxExamples: 100,
      );
    });

    property('soundness: mismatched toolVersion/envHash yields 0 Reuse; changing scopeHash or test fingerprint never produces Reuse', () {
      forAll(
        combine3(
          list(
            constantFrom(const <String>['k1', 'k2', 'k3', 'k4']),
            minLength: 1,
            maxLength: 4,
          ),
          constantFrom(const <MutantStatus>[
            MutantStatus.killed,
            MutantStatus.survived,
            MutantStatus.timeout,
            MutantStatus.runtimeError,
            MutantStatus.noCoverage,
          ]),
          boolean(),
        ),
        (tuple) {
          final keys = tuple.$1.toSet().toList();
          final status = tuple.$2;
          final mismatchEnv = tuple.$3;
          final tests = <TestInfo>[
            _test('t1', 10, 'fp1'),
            _test('t2', 20, 'fp2'),
          ];
          final mutants = <Mutant>[
            for (final k in keys) _mutant(k, hash: 'h_$k'),
          ];
          final results = <MutantResult>[
            for (final m in mutants)
              _result(
                m,
                status,
                status == MutantStatus.noCoverage
                    ? const <String>[]
                    : <String>['t1'],
                status == MutantStatus.killed
                    ? <String>['t1']
                    : const <String>[],
              ),
          ];
          final previous = _snapshot(results, tests);

          // 1. ToolVersion or envHash mismatch yields zero Reuse.
          final mismatched = plan(
            _input(
              mutants: mutants,
              tests: tests,
              previous: previous,
              toolVersion: mismatchEnv ? 'v1' : 'v2',
              envHash: mismatchEnv ? 'e2' : 'e1',
            ),
          );
          expect(
            mismatched.whereType<ReusePlanEntry>(),
            isEmpty,
            reason: 'mismatched toolVersion/envHash must never reuse',
          );

          // 2. Mutating scopeHash never produces Reuse.
          final changedScopeMutants = <Mutant>[
            for (final m in mutants) _mutant(m.key, hash: '${m.scope.hash}_x'),
          ];
          final scopeChangedPlan = plan(
            _input(
              mutants: changedScopeMutants,
              tests: tests,
              previous: previous,
            ),
          );
          expect(
            scopeChangedPlan.whereType<ReusePlanEntry>(),
            isEmpty,
            reason: 'changed scopeHash must never reuse',
          );

          // 3. Invalidating the covering/killing test fingerprint never reuses.
          final invalidatedTests = <TestInfo>[
            _test('t1', 10, 'fp1_changed'),
            _test('t2', 20, 'fp2'),
          ];
          if (status != MutantStatus.noCoverage) {
            final testChangedPlan = plan(
              _input(
                mutants: mutants,
                tests: invalidatedTests,
                previous: previous,
              ),
            );
            expect(
              testChangedPlan.whereType<ReusePlanEntry>(),
              isEmpty,
              reason: 'invalidated test fingerprint must never reuse',
            );
          }
        },
        maxExamples: 100,
      );
    });

    property('RunPlanEntry.tests has zero duplicates and strict UTF-16 tie-break ordering', () {
      const pool = <String>['a', 'b', '😀', '\uE000', '🚀', 'z'];
      forAll(
        combine3(
          list(constantFrom(pool), minLength: 1, maxLength: 10),
          list(constantFrom(pool), minLength: 1, maxLength: 10),
          boolean(),
        ),
        (tuple) {
          final testIds = tuple.$1;
          final covIds = tuple.$2;
          final equalDurations = tuple.$3;

          final tests = <TestInfo>[
            for (var i = 0; i < testIds.length; i++)
              _test(
                testIds[i],
                equalDurations ? 5.0 : (i % 3).toDouble(),
                'fp',
              ),
          ];
          final m = _mutant('m1');
          final entries = plan(
            _input(
              mutants: <Mutant>[m],
              tests: tests,
              coverage: <String, List<String>>{'m1': covIds},
            ),
          );
          final entry = entries.single;
          if (entry is RunPlanEntry) {
            expect(entry.tests.toSet(), hasLength(entry.tests.length));
            final durationById = <String, double>{
              for (final t in tests) t.id: t.durationMs,
            };
            for (var i = 1; i < entry.tests.length; i++) {
              final prevId = entry.tests[i - 1];
              final currId = entry.tests[i];
              final prevDur = durationById[prevId] ?? double.infinity;
              final currDur = durationById[currId] ?? double.infinity;
              expect(prevDur, lessThanOrEqualTo(currDur));
              if (prevDur == currDur) {
                expect(prevId.compareTo(currId), lessThan(0));
              }
            }
            if (equalDurations && entry.tests.every(durationById.containsKey)) {
              final sorted = <String>[...entry.tests]
                ..sort((String a, String b) => a.compareTo(b));
              expect(entry.tests, equals(sorted));
            }
          }
        },
        maxExamples: 100,
      );
    });

    property('mergeCoverage preserves freshly recollected coverage and drops recollectedTests', () {
      const testPool = <String>['t1', 't2', 't3', 't4', 't5'];
      forAll(
        combine4(
          list(constantFrom(testPool), maxLength: 5),
          list(constantFrom(testPool), maxLength: 5),
          list(constantFrom(testPool), maxLength: 4),
          boolean(),
        ),
        (tuple) {
          final prevCov = tuple.$1;
          final freshCov = tuple.$2;
          final recollectedTests = tuple.$3.toSet().toList();
          final scopeChanged = tuple.$4;

          final prevM = _mutant('m1', hash: 'h1');
          final currM = _mutant('m1', hash: scopeChanged ? 'h2' : 'h1');
          final ignoredM = _mutant('ign', ignored: 'disabled');

          final previous = _snapshot(<MutantResult>[
            _result(prevM, MutantStatus.survived, prevCov),
          ], const <TestInfo>[]);

          final merged = mergeCoverage(
            previous,
            <String, List<String>>{'m1': freshCov},
            recollectedTests,
            <Mutant>[currM, ignoredM],
          );

          expect(merged.containsKey('ign'), isFalse);
          final result = merged['m1']!;
          // Zero duplicates
          expect(result.toSet(), hasLength(result.length));
          // All fresh coverage preserved
          for (final t in freshCov) {
            expect(result, contains(t));
          }
          // Any test in recollectedTests that wasn't freshly collected is dropped
          for (final t in recollectedTests) {
            if (!freshCov.contains(t)) {
              expect(result, isNot(contains(t)));
            }
          }
          // If scope changed, old coverage not in freshCov must not remain
          if (scopeChanged) {
            expect(result.toSet(), equals(freshCov.toSet()));
          }
        },
        maxExamples: 100,
      );
    });
  });
}
