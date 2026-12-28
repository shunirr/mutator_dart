import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/classify.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

const String _hit = 'Error: $HIT_LIMIT_MESSAGE (1001)';

RunReport _run({
  List<RunTestReport> tests = const <RunTestReport>[],
  List<FileErrorReport> fileErrors = const <FileErrorReport>[],
  List<String> runErrors = const <String>[],
  Set<String> selected = const <String>{'a#x', 'a#y'},
}) => RunReport(
  tests: tests,
  fileErrors: fileErrors,
  runErrors: runErrors,
  selected: selected,
);

void main() {
  group('killingTests', () {
    MutantResult makeResult(
      MutantStatus status, {
      List<String> killedBy = const <String>['t1'],
      KillAttribution? attribution,
    }) => MutantResult(
      key: 'k',
      file: 'a.dart',
      scopeId: 'f',
      scopeHash: 'h',
      status: status,
      killedBy: killedBy,
      attribution: attribution,
      coveredBy: const <String>['t1', 't2'],
    );

    test('returns killedBy or attribution.tests only for Killed status', () {
      expect(
        killingTests(makeResult(MutantStatus.killed)),
        equals(<String>['t1']),
      );
      expect(
        killingTests(
          makeResult(
            MutantStatus.killed,
            killedBy: const <String>['t1', 'file.dart'],
            attribution: KillAttribution(
              tests: const <String>['t1'],
              files: const <String>[],
              loadErrors: const <String>['file.dart'],
            ),
          ),
        ),
        equals(<String>['t1']),
      );
      for (final status in MutantStatus.values) {
        if (status != MutantStatus.killed) {
          expect(killingTests(makeResult(status)), isEmpty);
        }
      }
    });
  });

  group('classifyRun', () {
    test('nothing failed: survived', () {
      final result = classifyRun(
        _run(
          tests: <RunTestReport>[
            RunTestReport(id: 'a#x', failed: false, messages: const <String>[]),
          ],
        ),
      );
      expect(
        result,
        equals(
          RunClassification(
            status: MutantStatus.survived,
            killedBy: const <String>[],
          ),
        ),
      );
      expect(
        result.toRunResult(42.5),
        equals(
          MutantRunResult(
            status: MutantStatus.survived,
            killedBy: const <String>[],
            durationMs: 42.5,
          ),
        ),
      );
    });

    test('a selected test failing kills, named once', () {
      final tests = <RunTestReport>[
        RunTestReport(
          id: 'a#x',
          failed: true,
          messages: const <String>['expected 1'],
        ),
        RunTestReport(
          id: 'a#x',
          failed: true,
          messages: const <String>['expected 1'],
        ),
        RunTestReport(id: 'a#y', failed: false, messages: const <String>[]),
      ];
      expect(
        classifyRun(_run(tests: tests)),
        equals(
          RunClassification(
            status: MutantStatus.killed,
            killedBy: const <String>['a#x'],
          ),
        ),
      );
    });

    test('a test that was not selected does not count', () {
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'b#z',
                failed: true,
                messages: const <String>['boom'],
              ),
            ],
          ),
        ),
        equals(
          RunClassification(
            status: MutantStatus.survived,
            killedBy: const <String>[],
          ),
        ),
      );
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'b#z',
                failed: true,
                messages: const <String>['boom'],
              ),
            ],
            selected: const <String>{},
          ),
        ),
        equals(
          RunClassification(
            status: MutantStatus.survived,
            killedBy: const <String>[],
          ),
        ),
      );
    });

    test(
      'failures stopped only by the hit limit are a timeout naming no test',
      () {
        final tests = <RunTestReport>[
          RunTestReport(
            id: 'a#x',
            failed: true,
            messages: const <String>[_hit],
          ),
          RunTestReport(
            id: 'a#y',
            failed: true,
            messages: const <String>[_hit, _hit],
          ),
        ];
        expect(
          classifyRun(_run(tests: tests)),
          equals(
            RunClassification(
              status: MutantStatus.timeout,
              timeoutCause: TimeoutCause.hitLimit,
              killedBy: const <String>[],
            ),
          ),
        );
        expect(
          classifyRun(
            _run(
              fileErrors: const <FileErrorReport>[
                FileErrorReport(file: 'a', message: _hit),
              ],
            ),
          ),
          equals(
            RunClassification(
              status: MutantStatus.timeout,
              timeoutCause: TimeoutCause.hitLimit,
              killedBy: const <String>[],
            ),
          ),
        );
      },
    );

    test('any other failure, or one without a message, makes it a kill', () {
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                failed: true,
                messages: const <String>[_hit],
              ),
              RunTestReport(
                id: 'a#y',
                failed: true,
                messages: const <String>['expected 1'],
              ),
            ],
          ),
        ),
        equals(
          RunClassification(
            status: MutantStatus.killed,
            killedBy: const <String>['a#x', 'a#y'],
          ),
        ),
      );
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                failed: true,
                messages: const <String>[_hit, 'afterEach broke'],
              ),
            ],
          ),
        ).status,
        equals(MutantStatus.killed),
      );
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                failed: true,
                messages: const <String>[],
              ),
            ],
          ),
        ).status,
        equals(MutantStatus.killed),
      );
      expect(
        classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                failed: true,
                messages: const <String>[_hit],
              ),
            ],
            fileErrors: const <FileErrorReport>[
              FileErrorReport(file: 'b', message: 'cannot load'),
            ],
          ),
        ),
        equals(
          RunClassification(
            status: MutantStatus.killed,
            killedBy: const <String>['a#x', 'b'],
            attribution: KillAttribution(
              tests: const <String>['a#x'],
              files: const <String>[],
              loadErrors: const <String>['b'],
            ),
          ),
        ),
      );
    });

    test(
      'fileOnly failures populate attribution.files and killedBy with fileOnly',
      () {
        final result = classifyRun(
          _run(
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                fileOnly: 'a.dart',
                failed: true,
                messages: const <String>['failed'],
              ),
              RunTestReport(
                id: 'a#y',
                failed: true,
                messages: const <String>['failed'],
              ),
            ],
          ),
        );
        expect(
          result,
          equals(
            RunClassification(
              status: MutantStatus.killed,
              killedBy: const <String>['a.dart', 'a#y'],
              attribution: KillAttribution(
                tests: const <String>['a#y'],
                files: const <String>['a.dart'],
                loadErrors: const <String>[],
              ),
            ),
          ),
        );
      },
    );

    test('test files that fail to load with no test failing are a runtime error naming the files and first error', () {
      const fileErrors = <FileErrorReport>[
        FileErrorReport(file: 'a', message: 'cannot load\n  at a.ts:1'),
        FileErrorReport(file: 'a', message: 'and more'),
        FileErrorReport(file: 'b', message: 'cannot load'),
      ];
      expect(
        classifyRun(_run(fileErrors: fileErrors)),
        equals(
          RunClassification(
            status: MutantStatus.runtimeError,
            killedBy: const <String>['a', 'b'],
            reason: 'error: a: cannot load',
          ),
        ),
      );
    });

    test('errors outside any test file are a runtime error only when nothing else failed', () {
      expect(
        classifyRun(
          _run(runErrors: const <String>['config broke', 'and more']),
        ),
        equals(
          RunClassification(
            status: MutantStatus.runtimeError,
            killedBy: const <String>[],
            reason: 'error: config broke',
          ),
        ),
      );
      expect(
        classifyRun(
          _run(
            runErrors: const <String>['unhandled'],
            tests: <RunTestReport>[
              RunTestReport(
                id: 'a#x',
                failed: true,
                messages: const <String>['expected 1'],
              ),
            ],
          ),
        ),
        equals(
          RunClassification(
            status: MutantStatus.killed,
            killedBy: const <String>['a#x'],
          ),
        ),
      );
      final hitTimeout = classifyRun(
        _run(
          runErrors: const <String>['unhandled'],
          tests: <RunTestReport>[
            RunTestReport(
              id: 'a#x',
              failed: true,
              messages: const <String>[_hit],
            ),
          ],
        ),
      );
      expect(hitTimeout.status, equals(MutantStatus.timeout));
      expect(hitTimeout.timeoutCause, equals(TimeoutCause.hitLimit));
      expect(hitTimeout.hashCode, isA<int>());
      expect(hitTimeout.toString(), contains('Timeout'));
    });
  });

  group('kiri_check PBT invariants', () {
    const idPool = <String>['a#1', 'a#2', 'b#1', 'b#2'];
    const msgPool = <String>['boom', _hit, 'assertion failed'];

    property(
      'classifyRun never blames unselected tests and deduplicates killedBy',
      () {
        forAll(
          combine3(
            list(
              combine4(
                constantFrom(idPool),
                boolean(),
                boolean(),
                list(constantFrom(msgPool), maxLength: 3),
              ),
              maxLength: 6,
            ),
            list(constantFrom(idPool), maxLength: 4),
            list(constantFrom(const <String>['f1', 'f2']), maxLength: 3),
          ),
          (tuple) {
            final selected = tuple.$2.toSet();
            final tests = <RunTestReport>[
              for (final t in tuple.$1)
                RunTestReport(
                  id: t.$1,
                  fileOnly: t.$2 ? 'f.dart' : null,
                  failed: t.$3,
                  messages: t.$4,
                ),
            ];
            final fileErrors = <FileErrorReport>[
              for (final f in tuple.$3)
                FileErrorReport(file: f, message: 'err'),
            ];
            final res = classifyRun(
              RunReport(
                tests: tests,
                fileErrors: fileErrors,
                runErrors: const <String>[],
                selected: selected,
              ),
            );
            expect(res.killedBy.toSet(), hasLength(res.killedBy.length));
            if (res.attribution != null) {
              expect(res.attribution!.tests.every(selected.contains), isTrue);
              expect(
                res.attribution!.tests.toSet(),
                hasLength(res.attribution!.tests.length),
              );
            }
            if (selected.isEmpty && fileErrors.isEmpty) {
              expect(res.status, equals(MutantStatus.survived));
            }
          },
          maxExamples: 100,
        );
      },
    );
  });
}
