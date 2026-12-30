import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/kill_matrix.dart';
import 'package:test/test.dart';

void main() {
  MatrixRow killed(
    String key,
    List<String> killedBy, [
    List<String>? coveredBy,
  ]) => MatrixRow(
    key: key,
    status: MutantStatus.killed,
    killedBy: killedBy,
    coveredBy: coveredBy ?? killedBy,
    matrix: true,
  );

  MatrixRow survived(String key, List<String> coveredBy, {String? reason}) =>
      MatrixRow(
        key: key,
        status: MutantStatus.survived,
        killedBy: const <String>[],
        coveredBy: coveredBy,
        reason: reason,
      );

  group('hasFullMatrix', () {
    test(
      'a survivor ran every covering test: its (empty) kill set is complete',
      () {
        expect(hasFullMatrix(survived('m', const <String>['t#a'])), isTrue);
        expect(
          hasFullMatrix(
            survived('m', const <String>['t#a'], reason: 'notInfected'),
          ),
          isTrue,
        );
      },
    );

    test('an unattributed kill leaves covering tests incomplete', () {
      final row = killed('m', [], ['t#a']);
      final analysis = analyzeKillMatrix([row], ['t#a']);
      expect(hasFullMatrix(row), isFalse);
      expect(analysis.noKills, isEmpty);
      expect(
        analysis.observations!.single.status,
        TestObservationStatus.incomplete,
      );
    });

    test('a kill is complete only when recorded as a matrix', () {
      expect(hasFullMatrix(killed('m', const <String>['t#a'])), isTrue);
      expect(
        hasFullMatrix(
          MatrixRow(
            key: 'm',
            status: MutantStatus.killed,
            killedBy: const <String>['t#a'],
            coveredBy: const <String>['t#a'],
          ),
        ),
        isFalse,
      );
      expect(
        hasFullMatrix(
          MatrixRow(
            key: 'm',
            status: MutantStatus.killed,
            killedBy: const <String>['t#a'],
            coveredBy: const <String>['t#a'],
            matrix: true,
            attribution: KillAttribution(
              tests: const <String>['t#a'],
              files: const <String>[],
              loadErrors: const <String>[],
            ),
          ),
        ),
        isFalse,
      );
    });

    test('a kill attributed to a whole test file (a module error) cannot be split by test', () {
      expect(
        hasFullMatrix(killed('m', const <String>['t#a', 'test/t_test.dart'])),
        isFalse,
      );
    });

    test('timeouts, runtime errors and mutants not run have no matrix', () {
      for (final status in const <MutantStatus>[
        MutantStatus.timeout,
        MutantStatus.runtimeError,
        MutantStatus.pending,
        MutantStatus.noCoverage,
        MutantStatus.compileError,
        MutantStatus.ignored,
      ]) {
        expect(
          hasFullMatrix(
            MatrixRow(
              key: 'm',
              status: status,
              killedBy: const <String>[],
              coveredBy: const <String>['t#a'],
              matrix: true,
            ),
          ),
          isFalse,
        );
      }
    });
  });

  group('analyzeKillMatrix', () {
    test(
      'a covering test that kills nothing detects nothing mutation can observe',
      () {
        final analysis = analyzeKillMatrix(<MatrixRow>[
          killed(
            'm1',
            const <String>['t#strong'],
            const <String>['t#strong', 't#weak'],
          ),
          survived('m2', const <String>['t#weak']),
        ]);
        expect(analysis.noKills, equals(const <String>['t#weak']));
        expect(analysis.tests, equals(2));
      },
    );

    test('a test whose kills are a strict subset of another test is subsumed by it', () {
      final analysis = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#big', 't#small']),
        killed('m2', const <String>['t#big']),
        killed('m3', const <String>['t#big', 't#other']),
      ]);
      expect(
        analysis.subsumed,
        equals(<SubsumedTest>[
          SubsumedTest(test: 't#other', kills: 1, by: const <String>['t#big']),
          SubsumedTest(test: 't#small', kills: 1, by: const <String>['t#big']),
        ]),
      );
      expect(analysis.duplicates, isEmpty);
    });

    test('subsumers are listed largest first', () {
      final analysis = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#z_big', 't#a_mid', 't#c']),
        killed('m2', const <String>['t#z_big', 't#a_mid']),
        killed('m3', const <String>['t#z_big']),
      ]);
      expect(
        analysis.subsumed,
        equals(<SubsumedTest>[
          SubsumedTest(
            test: 't#a_mid',
            kills: 2,
            by: const <String>['t#z_big'],
          ),
          SubsumedTest(
            test: 't#c',
            kills: 1,
            by: const <String>['t#z_big', 't#a_mid'],
          ),
        ]),
      );
    });

    test('tests with identical kill sets are grouped as duplicates, not subsumed by each other', () {
      final analysis = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#x', 't#y', 't#z']),
        killed('m2', const <String>['t#x', 't#y']),
        killed('m3', const <String>['t#z']),
      ]);
      expect(
        analysis.duplicates,
        equals(<DuplicateTestGroup>[
          DuplicateTestGroup(tests: const <String>['t#x', 't#y'], kills: 2),
        ]),
      );
      expect(analysis.subsumed, isEmpty);
    });

    test('a duplicate group can itself be subsumed', () {
      final analysis = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#all', 't#x', 't#y']),
        killed('m2', const <String>['t#all']),
      ]);
      expect(
        analysis.duplicates,
        equals(<DuplicateTestGroup>[
          DuplicateTestGroup(tests: const <String>['t#x', 't#y'], kills: 1),
        ]),
      );
      expect(
        analysis.subsumed.map((SubsumedTest s) => s.test).toList(),
        equals(const <String>['t#x', 't#y']),
      );
    });

    test('only mutants with a full matrix count; timeouts and partial kills are excluded and counted', () {
      final analysis = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#a']),
        MatrixRow(
          key: 'm2',
          status: MutantStatus.timeout,
          killedBy: const <String>[],
          coveredBy: const <String>['t#b'],
        ),
        MatrixRow(
          key: 'm3',
          status: MutantStatus.killed,
          killedBy: const <String>['t#b'],
          coveredBy: const <String>['t#b', 't#a'],
        ),
        MatrixRow(
          key: 'm4',
          status: MutantStatus.pending,
          killedBy: const <String>[],
          coveredBy: const <String>['t#c'],
        ),
        MatrixRow(
          key: 'm5',
          status: MutantStatus.noCoverage,
          killedBy: const <String>[],
          coveredBy: const <String>[],
        ),
      ]);
      expect(analysis.tests, equals(1));
      expect(analysis.noKills, isEmpty);
      expect(
        analysis.mutants,
        equals(const MatrixMutantCounts(full: 1, timeout: 1, incomplete: 2)),
      );
    });

    test('no full matrix: nothing to report', () {
      final analysis = analyzeKillMatrix(const <MatrixRow>[]);
      expect(
        analysis,
        equals(
          KillMatrixAnalysis(
            mutants: const MatrixMutantCounts(
              full: 0,
              timeout: 0,
              incomplete: 0,
            ),
            tests: 0,
            noKills: const <String>[],
            subsumed: const <SubsumedTest>[],
            duplicates: const <DuplicateTestGroup>[],
          ),
        ),
      );
      expect(analysis.observations, isNull);
    });

    test('CompileError, Ignored, and NoCoverage with coveredBy do not count as incomplete', () {
      final analysis = analyzeKillMatrix(
        <MatrixRow>[
          MatrixRow(
            key: 'ce',
            status: MutantStatus.compileError,
            killedBy: const <String>[],
            coveredBy: const <String>['t#a'],
          ),
          MatrixRow(
            key: 'ig',
            status: MutantStatus.ignored,
            killedBy: const <String>[],
            coveredBy: const <String>['t#a'],
          ),
          MatrixRow(
            key: 'nc',
            status: MutantStatus.noCoverage,
            killedBy: const <String>[],
            coveredBy: const <String>['t#a'],
          ),
        ],
        const <String>['t#a'],
      );
      expect(
        analysis.mutants,
        equals(const MatrixMutantCounts(full: 0, timeout: 0, incomplete: 0)),
      );
      expect(
        analysis.observations,
        equals(const <TestObservation>[
          TestObservation(
            test: 't#a',
            status: TestObservationStatus.notReached,
            kills: 0,
            measured: 0,
            incomplete: 0,
          ),
        ]),
      );
    });

    test('KillMatrixAnalysis equality and hashCode across fields', () {
      final a1 = analyzeKillMatrix(
        <MatrixRow>[
          killed('m1', const <String>['t#a']),
        ],
        const <String>['t#a'],
      );
      final a2 = analyzeKillMatrix(
        <MatrixRow>[
          killed('m1', const <String>['t#a']),
        ],
        const <String>['t#a'],
      );
      final noObs = analyzeKillMatrix(<MatrixRow>[
        killed('m1', const <String>['t#a']),
      ]);
      final diffTests = analyzeKillMatrix(
        <MatrixRow>[
          killed('m1', const <String>['t#a']),
        ],
        const <String>['t#a', 't#b'],
      );
      final diffMutants = analyzeKillMatrix(
        <MatrixRow>[
          killed('m1', const <String>['t#a']),
          survived('m2', const <String>['t#a']),
        ],
        const <String>['t#a'],
      );
      final diffNoKills = analyzeKillMatrix(
        <MatrixRow>[
          killed('m1', const <String>['t#a'], const <String>['t#a', 't#b']),
        ],
        const <String>['t#a', 't#b'],
      );

      expect(a1, equals(a1));
      expect(a1, equals(a2));
      expect(a1.hashCode, equals(a2.hashCode));
      expect(noObs.hashCode, isNot(equals(a1.hashCode)));
      expect(a1, isNot(equals(noObs)));
      expect(noObs, isNot(equals(a1)));
      expect(a1, isNot(equals(diffTests)));
      expect(a1, isNot(equals(diffMutants)));
      expect(diffTests, isNot(equals(diffNoKills)));
      expect(a1, isNot(equals('other')));
    });

    test('includes every collected test and separates no reach from incomplete measurement', () {
      final analysis = analyzeKillMatrix(
        <MatrixRow>[
          killed(
            'm1',
            const <String>['t#strong'],
            const <String>['t#strong', 't#weak'],
          ),
          survived('m2', const <String>['t#partial']),
          MatrixRow(
            key: 'm3',
            status: MutantStatus.pending,
            killedBy: const <String>[],
            coveredBy: const <String>['t#partial'],
          ),
        ],
        const <String>['t#strong', 't#weak', 't#partial', 't#outside'],
      );
      expect(analysis.tests, equals(4));
      expect(analysis.noKills, equals(const <String>['t#weak']));
      expect(
        analysis.observations,
        equals(const <TestObservation>[
          TestObservation(
            test: 't#outside',
            status: TestObservationStatus.notReached,
            kills: 0,
            measured: 0,
            incomplete: 0,
          ),
          TestObservation(
            test: 't#partial',
            status: TestObservationStatus.incomplete,
            kills: 0,
            measured: 1,
            incomplete: 1,
          ),
          TestObservation(
            test: 't#strong',
            status: TestObservationStatus.detected,
            kills: 1,
            measured: 1,
            incomplete: 0,
          ),
          TestObservation(
            test: 't#weak',
            status: TestObservationStatus.noKills,
            kills: 0,
            measured: 1,
            incomplete: 0,
          ),
        ]),
      );
    });

    test('an early-exit run does not prove that its other covering tests kill nothing', () {
      final analysis = analyzeKillMatrix(
        <MatrixRow>[
          survived('m1', const <String>['t#weak']),
          MatrixRow(
            key: 'm2',
            status: MutantStatus.killed,
            killedBy: const <String>['t#strong'],
            coveredBy: const <String>['t#strong', 't#weak'],
          ),
        ],
        const <String>['t#strong', 't#weak'],
      );
      expect(analysis.noKills, isEmpty);
      expect(
        analysis.observations!
            .firstWhere((TestObservation o) => o.test == 't#weak')
            .status,
        equals(TestObservationStatus.incomplete),
      );
      expect(
        analysis.observations!
            .firstWhere((TestObservation o) => o.test == 't#strong')
            .status,
        equals(TestObservationStatus.detected),
      );
    });
  });

  group('kiri_check PBT order-theoretic laws', () {
    const testUniverse = <String>[
      'test/a_test.dart#t1',
      'test/a_test.dart#t2',
      'test/b_test.dart#t3',
      'test/b_test.dart#t4',
      'test/c_test.dart#t5',
      'test/c_test.dart#t6',
    ];
    final testSubsetArb = list(
      constantFrom(testUniverse),
      maxLength: 5,
    ).map((List<String> items) => items.toSet().toList());

    final rowStatusArb = constantFrom(const <MutantStatus>[
      MutantStatus.killed,
      MutantStatus.survived,
      MutantStatus.timeout,
      MutantStatus.runtimeError,
      MutantStatus.pending,
      MutantStatus.noCoverage,
      MutantStatus.compileError,
      MutantStatus.ignored,
    ]);

    final rowSpecArb = combine4(
      rowStatusArb,
      boolean(),
      testSubsetArb,
      testSubsetArb,
    );

    final scenarioArb = list(rowSpecArb, maxLength: 14);

    property('subsumption irreflexive/asymmetric, duplicate equivalence, disjoint noKills, incomplete safety', () {
      forAll(scenarioArb, (
        List<(MutantStatus, bool, List<String>, List<String>)> specs,
      ) {
        final rows = <MatrixRow>[];
        for (var i = 0; i < specs.length; i++) {
          final (status, matrix, extraCovered, killers) = specs[i];
          final effectiveKillers = status == MutantStatus.killed
              ? killers
              : const <String>[];
          final covered = status == MutantStatus.noCoverage
              ? const <String>[]
              : <String>{...extraCovered, ...effectiveKillers}.toList();
          rows.add(
            MatrixRow(
              key: 'm$i',
              status: status,
              killedBy: effectiveKillers,
              coveredBy: covered,
              matrix: matrix,
            ),
          );
        }

        final analysis = analyzeKillMatrix(rows, testUniverse);
        final obsByTest = <String, TestObservation>{
          for (final o in analysis.observations!) o.test: o,
        };

        // Incomplete tests are never claimed as noKills, subsumed, or duplicates.
        final incompleteTests = <String>{
          for (final o in analysis.observations!)
            if (o.incomplete > 0) o.test,
        };

        final noKillsSet = analysis.noKills.toSet();
        expect(noKillsSet.intersection(incompleteTests), isEmpty);

        // Subsumption: irreflexive, asymmetric, and disjoint from noKills & incomplete.
        final byMap = <String, Set<String>>{};
        for (final s in analysis.subsumed) {
          expect(noKillsSet.contains(s.test), isFalse);
          expect(incompleteTests.contains(s.test), isFalse);
          expect(s.by.contains(s.test), isFalse); // irreflexive
          for (final b in s.by) {
            expect(noKillsSet.contains(b), isFalse);
            expect(incompleteTests.contains(b), isFalse);
          }
          byMap[s.test] = s.by.toSet();
        }
        for (final a in byMap.entries) {
          for (final b in a.value) {
            // Asymmetric: if b subsumes a, a cannot subsume b.
            expect(byMap[b]?.contains(a.key) ?? false, isFalse);
          }
        }

        // Compute exact full-matrix kill sets for complete tests.
        final fullKills = <String, Set<String>>{};
        for (final r in rows) {
          if (!hasFullMatrix(r)) {
            continue;
          }
          for (final k in r.killedBy) {
            if (!incompleteTests.contains(k)) {
              fullKills.putIfAbsent(k, () => <String>{}).add(r.key);
            }
          }
        }

        // Duplicate groups share identical non-empty kill sets and are disjoint from noKills/incomplete.
        for (final group in analysis.duplicates) {
          expect(group.tests.length, greaterThanOrEqualTo(2));
          expect(group.kills, greaterThan(0));
          final firstKills = fullKills[group.tests.first]!;
          expect(firstKills.length, equals(group.kills));
          for (final t in group.tests) {
            expect(noKillsSet.contains(t), isFalse);
            expect(incompleteTests.contains(t), isFalse);
            expect(fullKills[t], equals(firstKills));
            expect(
              obsByTest[t]!.status,
              equals(TestObservationStatus.detected),
            );
          }
        }
      }, maxExamples: 150);
    });
  });
}
