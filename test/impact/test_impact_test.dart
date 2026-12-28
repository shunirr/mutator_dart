import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/classify.dart' show killingTests;
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/impact/since.dart';
import 'package:mutator_dart/src/impact/test_impact.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:test/test.dart';

const String _root = '/project';

Mutant _mutant({
  String key = 'm1',
  String file = '$_root/lib/a.dart',
  String scopeId = 'double',
  String scopeHash = 'old',
}) => Mutant(
  key: key,
  file: file,
  mutator: 'ArithmeticOperator',
  range: const Range(start: 0, end: 1),
  location: const Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  ),
  original: '+',
  replacement: '-',
  scope: Scope(
    id: scopeId,
    hash: scopeHash,
    range: const Range(start: 0, end: 20),
    location: const Location(
      start: Position(line: 1, column: 0),
      end: Position(line: 2, column: 0),
    ),
  ),
);

MutantResult _result(
  Mutant mutant, {
  MutantStatus status = MutantStatus.killed,
  List<String>? killedBy,
  List<String>? coveredBy,
  KillAttribution? attribution,
  bool matrix = false,
}) => MutantResult(
  key: mutant.key,
  file: mutant.file,
  scopeId: mutant.scope.id,
  scopeHash: mutant.scope.hash,
  status: status,
  killedBy: killedBy ?? <String>['test/a_test.dart#old'],
  attribution: attribution,
  coveredBy: coveredBy ?? const <String>['test/a_test.dart#old'],
  matrix: matrix,
);

ReportEntry _entry(
  Mutant mutant, {
  MutantStatus status = MutantStatus.survived,
  ReportFocus? focus,
}) => ReportEntry(
  mutant: mutant,
  status: status,
  source: ReportSource.run,
  killedBy: const <String>[],
  coveredBy: const <String>[],
  focus: focus,
);

TestInfo _test(String id, [String fingerprint = 'same']) =>
    TestInfo(id: id, fingerprint: fingerprint, durationMs: 1);

void main() {
  final mutant = _mutant();
  final before = _result(mutant);

  group('compareTests', () {
    test(
      'includes added, edited and removed tests, leaving unchanged alone',
      () {
        final changes = compareTests(
          <TestInfo>[_test('same'), _test('edit'), _test('removed')],
          <TestInfo>[_test('same'), _test('edit', 'new'), _test('added')],
        );
        expect(changes.added, equals(<String>['added']));
        expect(changes.changed, equals(<String>['edit']));
        expect(changes.removed, equals(<String>['removed']));
        expect(
          changes.toJson(),
          equals(<String, Object?>{
            'added': <String>['added'],
            'changed': <String>['edit'],
            'removed': <String>['removed'],
          }),
        );
      },
    );

    test('changedTestIds is the union used to select mutation work', () {
      expect(
        changedTestIds(
          <TestInfo>[_test('same'), _test('edit'), _test('removed')],
          <TestInfo>[_test('same'), _test('edit', 'new'), _test('added')],
        ),
        equals(<String>{'added', 'edit', 'removed'}),
      );
    });
  });

  group('testChangeSelection', () {
    final mutants = <Mutant>[_mutant(key: 'm1'), _mutant(key: 'm2')];

    test(
      'a new test without reached mutants falls back to its observed imports',
      () {
        final reasons = testChangeSelection(
          root: _root,
          mutants: mutants,
          changed: <String>{'test/new_test.dart#new'},
          previous: const <MutantResult>[],
          coverage: const <String, List<String>>{},
          deps: <String, List<String>>{
            'test/new_test.dart': <String>['lib/a.dart'],
          },
        );
        expect(
          reasons.map((SelectionReason r) => r.key).toList(),
          equals(<String>['m1', 'm2']),
        );
        expect(
          reasons.every(
            (SelectionReason r) =>
                r.tests.single == 'test/new_test.dart#new' &&
                r.reason == 'changedTest',
          ),
          isTrue,
        );
      },
    );

    test('coverage of a removed mutant does not suppress import fallback', () {
      final removed = MutantResult(
        key: 'no-longer-exists',
        file: '$_root/lib/a.dart',
        scopeId: 'double',
        scopeHash: 'old',
        status: MutantStatus.killed,
        killedBy: const <String>['test/a_test.dart#old'],
        coveredBy: const <String>['test/a_test.dart#old'],
      );
      final reasons = testChangeSelection(
        root: _root,
        mutants: mutants,
        changed: <String>{'test/a_test.dart#old'},
        previous: <MutantResult>[removed],
        coverage: const <String, List<String>>{},
        deps: <String, List<String>>{
          'test/a_test.dart': <String>['lib/a.dart'],
        },
      );
      expect(
        reasons.map((SelectionReason r) => r.key).toList(),
        equals(<String>['m1', 'm2']),
      );
    });

    test('a deleted test keeps its former coverage in the selected work', () {
      final reasons = testChangeSelection(
        root: _root,
        mutants: mutants,
        changed: <String>{'test/a_test.dart#old'},
        previous: <MutantResult>[before],
        coverage: const <String, List<String>>{},
        deps: const <String, List<String>>{},
      );
      expect(reasons, hasLength(1));
      expect(reasons.single.key, equals('m1'));
      expect(reasons.single.reason, equals('changedTest'));
      expect(reasons.single.tests, equals(<String>['test/a_test.dart#old']));
    });

    test(
      'coverage and prior selection contribute changed tests, alive only',
      () {
        final reasons = testChangeSelection(
          root: _root,
          mutants: <Mutant>[_mutant(key: 'm1')],
          changed: <String>{'test/a_test.dart#old', 'test/b_test.dart#new'},
          previous: <MutantResult>[
            _result(
              _mutant(key: 'm1'),
              coveredBy: const <String>['test/a_test.dart#old'],
            ),
          ],
          coverage: <String, List<String>>{
            'm1': <String>[
              'test/a_test.dart#old',
              'test/unrelated_test.dart#x',
            ],
          },
          deps: <String, List<String>>{
            'test/b_test.dart': <String>['lib/a.dart'],
          },
          prior: const <SelectionReason>[
            SelectionReason(
              key: 'm2',
              reason: 'changedTest',
              tests: <String>['test/b_test.dart#new'],
            ),
            SelectionReason(
              key: 'gone',
              reason: 'changedTest',
              tests: <String>['test/b_test.dart#new'],
            ),
          ],
        );
        expect(reasons, hasLength(1));
        expect(reasons.single.key, equals('m1'));
        expect(
          reasons.single.tests,
          equals(<String>['test/a_test.dart#old', 'test/b_test.dart#new']),
        );
      },
    );

    test(
      'a changed test that reached a mutant does not fall back to imports',
      () {
        final reasons = testChangeSelection(
          root: _root,
          mutants: mutants,
          changed: <String>{'test/new_test.dart#new'},
          previous: const <MutantResult>[],
          coverage: <String, List<String>>{
            'm1': <String>['test/new_test.dart#new'],
          },
          deps: <String, List<String>>{
            'test/new_test.dart': <String>['lib/a.dart'],
          },
        );
        expect(reasons, hasLength(1));
        expect(reasons.single.key, equals('m1'));
        expect(
          reasons.single.tests,
          equals(<String>['test/new_test.dart#new']),
        );
      },
    );
  });

  group('reviewTestChanges', () {
    test(
      'keeps review targets present in the diff and merges prior changes',
      () {
        final beforeTests = <TestInfo>[
          _test('test/a_test.dart#edit'),
          _test('test/a_test.dart#removed'),
          _test('test/a_test.dart#unchanged'),
          _test('test/a_test.dart#prior-changed'),
          _test('test/other_test.dart#removed-elsewhere'),
        ];
        final afterTests = <TestInfo>[
          _test('test/a_test.dart#edit', 'new'),
          _test('test/a_test.dart#unchanged'),
          _test('test/a_test.dart#added'),
          _test('test/a_test.dart#prior-changed'),
          _test('test/b_test.dart#outside-diff', 'new'),
        ];
        final prior = TestChanges(
          added: const <String>[
            'test/a_test.dart#added',
            'test/a_test.dart#prior-removed',
            'test/a_test.dart#edit',
          ],
          changed: const <String>[
            'test/a_test.dart#prior-changed',
            'test/a_test.dart#added',
            'test/a_test.dart#edit',
          ],
          removed: const <String>[
            'test/a_test.dart#old-prior',
            'test/a_test.dart#removed',
            'test/a_test.dart#unchanged',
          ],
        );
        final diff = <String>{'test/a_test.dart'};
        final changes = reviewTestChanges(beforeTests, afterTests, diff, prior);
        expect(
          changes.added,
          equals(<String>['test/a_test.dart#added', 'test/a_test.dart#edit']),
        );
        expect(
          changes.changed,
          equals(<String>['test/a_test.dart#prior-changed']),
        );
        expect(
          changes.removed,
          equals(<String>[
            'test/a_test.dart#old-prior',
            'test/a_test.dart#removed',
          ]),
        );
      },
    );

    test('without prior changes reports only current diff changes', () {
      final changes = reviewTestChanges(
        <TestInfo>[
          _test('test/a_test.dart#old'),
          _test('test/a_test.dart#same'),
        ],
        <TestInfo>[
          _test('test/a_test.dart#new'),
          _test('test/a_test.dart#same'),
        ],
        <String>{'test/a_test.dart'},
      );
      expect(changes.added, equals(<String>['test/a_test.dart#new']));
      expect(changes.changed, isEmpty);
      expect(changes.removed, equals(<String>['test/a_test.dart#old']));
    });
  });

  group('reviewDetections', () {
    final entry = _entry(mutant);

    test('detects a regression for unchanged code and saves history', () {
      final review = reviewDetections(
        <MutantResult>[before],
        <ReportEntry>[entry],
      );
      expect(review.regressions, hasLength(1));
      final regression = review.regressions.single;
      expect(regression.key, equals(mutant.key));
      expect(regression.status, equals(MutantStatus.survived));
      expect(
        regression.previousKillers,
        equals(<String>['test/a_test.dart#old']),
      );
      expect(regression.previousFiles, isNull);
      expect(
        regression.toJson(),
        equals(<String, Object?>{
          'key': mutant.key,
          'status': 'Survived',
          'previousKillers': <String>['test/a_test.dart#old'],
        }),
      );
      expect(review.history.regressions, hasLength(1));
      final saved = review.history.regressions.single;
      expect(saved.status, equals(MutantStatus.survived));
      expect(saved.scopeHash, equals('old'));
      expect(saved.previousKillers, equals(<String>['test/a_test.dart#old']));
      expect(saved.toJson()['status'], equals('Survived'));
      expect(saved.toJson().containsKey('previousFiles'), isFalse);
      expect(
        PriorDetection(
          key: 'pending',
          previousKillers: const <String>[],
          scopeHash: 'h',
        ).toJson().containsKey('previousFiles'),
        isFalse,
      );
      expect(
        PriorDetection(
          key: 'with-files',
          previousKillers: const <String>[],
          previousFiles: const <String>['file.dart'],
          scopeHash: 'h',
        ).toJson()['previousFiles'],
        equals(<String>['file.dart']),
      );
      expect(review.history.pendingRechecks, isEmpty);
    });

    test('NoCoverage is also a regression and other statuses are ignored', () {
      final noCoverage = reviewDetections(
        <MutantResult>[before],
        <ReportEntry>[_entry(mutant, status: MutantStatus.noCoverage)],
      );
      expect(
        noCoverage.regressions.single.status,
        equals(MutantStatus.noCoverage),
      );
      final ignored = reviewDetections(
        <MutantResult>[before],
        <ReportEntry>[
          _entry(mutant, status: MutantStatus.killed),
          _entry(mutant, status: MutantStatus.ignored),
          _entry(mutant, status: MutantStatus.compileError),
        ],
      );
      expect(ignored.regressions, isEmpty);
      expect(ignored.history.regressions, isEmpty);
      expect(ignored.history.pendingRechecks, isEmpty);
    });

    test(
      'pending results and changed functions do not establish a regression',
      () {
        expect(
          reviewDetections(
            <MutantResult>[before],
            <ReportEntry>[entry],
          ).regressions,
          hasLength(1),
        );
        final pendingPlain = reviewDetections(
          <MutantResult>[before],
          <ReportEntry>[_entry(mutant, status: MutantStatus.pending)],
        );
        expect(pendingPlain.regressions, isEmpty);
        expect(pendingPlain.history.pendingRechecks, isEmpty);

        final focusedPending = reviewDetections(
          <MutantResult>[before],
          <ReportEntry>[
            _entry(
              mutant,
              status: MutantStatus.pending,
              focus: ReportFocus.recheck,
            ),
          ],
        );
        expect(focusedPending.regressions, isEmpty);
        expect(focusedPending.history.pendingRechecks, hasLength(1));
        expect(
          focusedPending.history.pendingRechecks.single.key,
          equals(mutant.key),
        );

        final changedScope = _mutant(scopeHash: 'changed');
        expect(
          reviewDetections(
            <MutantResult>[before],
            <ReportEntry>[_entry(changedScope)],
          ).regressions,
          isEmpty,
        );
        expect(
          reviewDetections(const <MutantResult>[], <ReportEntry>[
            _entry(changedScope),
          ]).regressions,
          isEmpty,
        );
      },
    );

    test('replaced runs keep pending detections for recheck', () {
      final replaced = reviewDetections(
        <MutantResult>[before],
        <ReportEntry>[_entry(mutant, status: MutantStatus.pending)],
        const <PriorDetection>[],
        true,
      );
      expect(replaced.regressions, isEmpty);
      expect(replaced.history.pendingRechecks, hasLength(1));
      expect(replaced.history.pendingRechecks.single.scopeHash, equals('old'));
    });

    test(
      'history entries supply prior detections when no old result matches',
      () {
        final history = <PriorDetection>[
          PriorDetection(
            key: mutant.key,
            previousKillers: const <String>['test/a_test.dart#old'],
            scopeHash: 'old',
            status: MutantStatus.survived,
          ),
        ];
        final review = reviewDetections(const <MutantResult>[], <ReportEntry>[
          entry,
        ], history);
        expect(review.regressions, hasLength(1));
        expect(
          review.regressions.single.previousKillers,
          equals(<String>['test/a_test.dart#old']),
        );

        final mismatched = reviewDetections(
          const <MutantResult>[],
          <ReportEntry>[_entry(_mutant(scopeHash: 'changed'))],
          history,
        );
        expect(mismatched.regressions, isEmpty);

        final pendingHistory = reviewDetections(
          const <MutantResult>[],
          <ReportEntry>[
            _entry(
              mutant,
              status: MutantStatus.pending,
              focus: ReportFocus.diff,
            ),
          ],
          history,
        );
        expect(pendingHistory.regressions, isEmpty);
        expect(pendingHistory.history.pendingRechecks, hasLength(1));
        expect(
          pendingHistory.history.pendingRechecks.single.scopeHash,
          equals('old'),
        );
      },
    );

    test(
      'old result with a different file or non-killed status is ignored',
      () {
        final otherFile = _result(_mutant(file: '$_root/lib/b.dart'));
        expect(
          reviewDetections(
            <MutantResult>[otherFile],
            <ReportEntry>[entry],
          ).regressions,
          isEmpty,
        );
        final survivedBefore = _result(mutant, status: MutantStatus.survived);
        expect(
          reviewDetections(
            <MutantResult>[survivedBefore],
            <ReportEntry>[entry],
          ).regressions,
          isEmpty,
        );
      },
    );

    test(
      'a file-only regression stays visible and survives history replay',
      () {
        const file = 'test/a_test.dart#old';
        final old = _result(
          mutant,
          killedBy: <String>[file, 'broken.dart'],
          attribution: KillAttribution(
            tests: const <String>[],
            files: const <String>[file],
            loadErrors: const <String>['broken.dart'],
          ),
        );
        final first = reviewDetections(
          <MutantResult>[old],
          <ReportEntry>[entry],
        );
        expect(first.regressions, hasLength(1));
        expect(first.regressions.single.previousKillers, isEmpty);
        expect(first.regressions.single.previousFiles, equals(<String>[file]));
        expect(
          first.regressions.single.toJson(),
          equals(<String, Object?>{
            'key': mutant.key,
            'status': 'Survived',
            'previousKillers': <String>[],
            'previousFiles': <String>[file],
          }),
        );

        final replayed = reviewDetections(const <MutantResult>[], <ReportEntry>[
          entry,
        ], first.history.regressions);
        expect(replayed.regressions, hasLength(1));
        expect(replayed.regressions.single.previousKillers, isEmpty);
        expect(
          replayed.regressions.single.previousFiles,
          equals(<String>[file]),
        );

        final focus = sinceFocus(
          const <String>{},
          const <MutantResult>[],
          <TestInfo>[_test(file)],
          first.history.regressions,
        );
        expect(focus[mutant.key], equals('recheck'));

        final pendingReplay = reviewDetections(
          const <MutantResult>[],
          <ReportEntry>[
            _entry(
              mutant,
              status: MutantStatus.pending,
              focus: ReportFocus.diff,
            ),
          ],
          first.history.regressions,
        );
        expect(
          pendingReplay.history.pendingRechecks.single.previousFiles,
          equals(<String>[file]),
        );
      },
    );

    test('killingTests reads attributed test names for old results', () {
      final attributed = _result(
        mutant,
        killedBy: const <String>['file.dart'],
        attribution: KillAttribution(
          tests: const <String>['test/a_test.dart#named'],
          files: const <String>[],
          loadErrors: const <String>[],
        ),
      );
      expect(
        killingTests(attributed),
        equals(<String>['test/a_test.dart#named']),
      );
      final review = reviewDetections(
        <MutantResult>[attributed],
        <ReportEntry>[entry],
      );
      expect(
        review.regressions.single.previousKillers,
        equals(<String>['test/a_test.dart#named']),
      );
    });
  });

  group('kiri_check PBT invariants', () {
    property(
      'reviewDetections never emits a false regression when scopeHash changes',
      () {
        forAll(
          combine3(
            string(minLength: 1, maxLength: 16),
            boolean(),
            constantFrom(const <MutantStatus>[
              MutantStatus.survived,
              MutantStatus.noCoverage,
              MutantStatus.pending,
            ]),
          ),
          ((String, bool, MutantStatus) input) {
            final (oldHash, hasFocus, status) = input;
            final oldMutant = _mutant(scopeHash: oldHash);
            final edited = _mutant(scopeHash: '${oldHash}_edited');
            final old = _result(oldMutant);
            final review = reviewDetections(
              <MutantResult>[old],
              <ReportEntry>[
                _entry(
                  edited,
                  status: status,
                  focus: hasFocus ? ReportFocus.recheck : null,
                ),
              ],
            );
            expect(review.regressions, isEmpty);
            expect(review.history.regressions, isEmpty);
            expect(review.history.pendingRechecks, isEmpty);
          },
          maxExamples: 80,
        );
      },
    );

    property('compareTests partitions added, changed and removed test IDs', () {
      forAll(
        combine2(
          list(
            combine2(
              constantFrom(const <String>['a#1', 'a#2', 'b#1']),
              constantFrom(const <String>['f1', 'f2']),
            ),
            maxLength: 5,
          ),
          list(
            combine2(
              constantFrom(const <String>['a#1', 'a#2', 'b#1']),
              constantFrom(const <String>['f1', 'f2']),
            ),
            maxLength: 5,
          ),
        ),
        ((List<(String, String)>, List<(String, String)>) input) {
          final (rawBefore, rawAfter) = input;
          List<TestInfo> convert(List<(String, String)> rows) {
            final seen = <String>{};
            return <TestInfo>[
              for (final (String id, String fp) in rows)
                if (seen.add(id)) _test(id, fp),
            ];
          }

          final beforeTests = convert(rawBefore);
          final afterTests = convert(rawAfter);
          final changes = compareTests(beforeTests, afterTests);
          final changed = changedTestIds(beforeTests, afterTests);
          final ids = <String>{
            ...changes.added,
            ...changes.changed,
            ...changes.removed,
          };
          expect(ids, equals(changed));
          for (final id in changes.added) {
            expect(beforeTests.any((TestInfo t) => t.id == id), isFalse);
            expect(afterTests.any((TestInfo t) => t.id == id), isTrue);
          }
          for (final id in changes.removed) {
            expect(afterTests.any((TestInfo t) => t.id == id), isFalse);
          }
          for (final id in changes.changed) {
            expect(changes.added.contains(id), isFalse);
          }
          expect(
            ids.intersection(changes.added.toSet()),
            hasLength(changes.added.length),
          );
        },
        maxExamples: 60,
      );
    });
  });
}
