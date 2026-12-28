import 'dart:math' as math;

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/typecheck/diagnostic_diff.dart';
import 'package:test/test.dart';

void main() {
  group('TypecheckMutant', () {
    test('value semantics, equality, hashCode, toString, and fromMutant', () {
      const range = Range(start: 3, end: 8);
      const a = TypecheckMutant(
        key: 'k1',
        file: '/pkg/lib/a.dart',
        range: range,
        replacement: 'false',
      );
      const b = TypecheckMutant(
        key: 'k1',
        file: '/pkg/lib/a.dart',
        range: Range(start: 3, end: 8),
        replacement: 'false',
      );

      expect(a, equals(a));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals('not-a-mutant')));
      expect(
        a,
        isNot(
          equals(
            const TypecheckMutant(
              key: 'k2',
              file: '/pkg/lib/a.dart',
              range: range,
              replacement: 'false',
            ),
          ),
        ),
      );
      expect(
        a,
        isNot(
          equals(
            const TypecheckMutant(
              key: 'k1',
              file: '/pkg/lib/b.dart',
              range: range,
              replacement: 'false',
            ),
          ),
        ),
      );
      expect(
        a,
        isNot(
          equals(
            const TypecheckMutant(
              key: 'k1',
              file: '/pkg/lib/a.dart',
              range: Range(start: 4, end: 8),
              replacement: 'false',
            ),
          ),
        ),
      );
      expect(
        a,
        isNot(
          equals(
            const TypecheckMutant(
              key: 'k1',
              file: '/pkg/lib/a.dart',
              range: range,
              replacement: 'true',
            ),
          ),
        ),
      );
      expect(a.toString(), contains('k1'));
      expect(a.toString(), contains('/pkg/lib/a.dart'));

      final fullMutant = Mutant(
        key: 'k9',
        file: 'lib/a.dart',
        mutator: 'BooleanLiteral',
        range: range,
        location: const Location(
          start: Position(line: 1, column: 3),
          end: Position(line: 1, column: 8),
        ),
        original: 'true',
        replacement: 'false',
        scope: Scope(
          id: 'fn',
          hash: 'h1',
          range: const Range(start: 0, end: 20),
          location: const Location(
            start: Position(line: 1, column: 0),
            end: Position(line: 1, column: 20),
          ),
        ),
      );
      final adaptedDefault = TypecheckMutant.fromMutant(fullMutant);
      expect(adaptedDefault.key, equals('k9'));
      expect(adaptedDefault.file, equals('lib/a.dart'));
      expect(adaptedDefault.range, equals(range));
      expect(adaptedDefault.replacement, equals('false'));

      final adaptedAbs = TypecheckMutant.fromMutant(
        fullMutant,
        file: '/abs/lib/a.dart',
      );
      expect(adaptedAbs.file, equals('/abs/lib/a.dart'));
    });
  });

  group('applyTypecheckMutant', () {
    test('replaces exact span in source', () {
      const source = 'int f() => 1 + 2;';
      const mutant = TypecheckMutant(
        key: 'm1',
        file: 'a.dart',
        range: Range(start: 13, end: 14),
        replacement: '-',
      );
      expect(applyTypecheckMutant(source, mutant), equals('int f() => 1 - 2;'));
    });

    test('supports empty insertion and deletion spans', () {
      const source = 'for (;;) {}';
      const insert = TypecheckMutant(
        key: 'ins',
        file: 'a.dart',
        range: Range(start: 6, end: 6),
        replacement: 'false',
      );
      expect(applyTypecheckMutant(source, insert), equals('for (;false;) {}'));

      const delete = TypecheckMutant(
        key: 'del',
        file: 'a.dart',
        range: Range(start: 4, end: 8),
        replacement: '',
      );
      expect(
        applyTypecheckMutant(
          'a?.b',
          const TypecheckMutant(
            key: 'd2',
            file: 'a.dart',
            range: Range(start: 1, end: 2),
            replacement: '',
          ),
        ),
        equals('a.b'),
      );
      expect(applyTypecheckMutant('0123456789', delete), equals('012389'));
    });
  });

  group('firstNewError', () {
    test('returns null when baseline accounts for every diagnostic', () {
      expect(firstNewError(const <String>[], const <String>[]), isNull);
      expect(firstNewError(const <String>['e1'], const <String>[]), isNull);
      expect(
        firstNewError(const <String>['e1', 'e2'], const <String>['e2', 'e1']),
        isNull,
      );
      expect(
        firstNewError(
          const <String>['e1', 'e1', 'e2'],
          const <String>['e2', 'e1'],
        ),
        isNull,
      );
    });

    test('returns first unmatched diagnostic using multiset difference', () {
      expect(
        firstNewError(const <String>[], const <String>['e1', 'e2']),
        equals('e1'),
      );
      expect(
        firstNewError(const <String>['e1'], const <String>['e1', 'e2', 'e3']),
        equals('e2'),
      );
      expect(
        firstNewError(const <String>['e1'], const <String>['e1', 'e1']),
        equals('e1'),
      );
      expect(
        firstNewError(
          const <String>['e1', 'e1', 'e2'],
          const <String>['e1', 'e2', 'e1', 'e1'],
        ),
        equals('e1'),
      );
    });
  });

  group('checkEach and checkEachAsync', () {
    test('caches baseline, switches overlays per file, and restores', () {
      final files = <String, String>{'/pkg/a.dart': 'a0', '/pkg/b.dart': 'b0'};
      final overlays = <String, String?>{
        '/pkg/a.dart': null,
        '/pkg/b.dart': null,
      };
      final calls = <String>[];
      var baselineReads = 0;

      List<String> diagnose(String file, String? text) {
        calls.add('$file:${text ?? '<restore>'}');
        if (text == null) {
          if (overlays[file] == null) {
            baselineReads++;
          }
          overlays[file] = null;
          return file == '/pkg/a.dart'
              ? <String>['pre_existing']
              : const <String>[];
        }
        overlays[file] = text;
        final base = file == '/pkg/a.dart'
            ? <String>['pre_existing']
            : const <String>[];
        if (text.contains('ERR')) {
          return <String>[...base, 'new_error'];
        }
        return base;
      }

      final mutants = <TypecheckMutant>[
        const TypecheckMutant(
          key: 'm1',
          file: '/pkg/./a.dart',
          range: Range(start: 1, end: 2),
          replacement: '1',
        ),
        const TypecheckMutant(
          key: 'm2',
          file: '/pkg/a.dart',
          range: Range(start: 1, end: 2),
          replacement: 'ERR',
        ),
        const TypecheckMutant(
          key: 'm3',
          file: '/pkg/b.dart',
          range: Range(start: 1, end: 2),
          replacement: 'ERR',
        ),
        const TypecheckMutant(
          key: 'm4',
          file: '/pkg/a.dart',
          range: Range(start: 1, end: 2),
          replacement: '2',
        ),
      ];

      String canonical(String f) => f.replaceAll('/./', '/');

      final result = checkEach(
        mutants,
        (String f) => files[f]!,
        diagnose,
        canonicalize: canonical,
      );

      expect(
        result,
        equals(<String, String>{'m2': 'new_error', 'm3': 'new_error'}),
      );
      expect(baselineReads, equals(2));
      expect(overlays['/pkg/a.dart'], isNull);
      expect(overlays['/pkg/b.dart'], isNull);
      // Returning to a.dart after b.dart must restore b.dart before overlaying a.dart.
      expect(
        calls,
        equals(<String>[
          '/pkg/a.dart:<restore>',
          '/pkg/a.dart:a1',
          '/pkg/a.dart:aERR',
          '/pkg/a.dart:<restore>',
          '/pkg/b.dart:<restore>',
          '/pkg/b.dart:bERR',
          '/pkg/b.dart:<restore>',
          '/pkg/a.dart:a2',
          '/pkg/a.dart:<restore>',
        ]),
      );
    });

    test('checkEach restores active overlay when diagnose or read throws', () {
      final overlays = <String, String?>{};
      final mutants = <TypecheckMutant>[
        const TypecheckMutant(
          key: 'm1',
          file: '/pkg/a.dart',
          range: Range(start: 0, end: 1),
          replacement: 'x',
        ),
        const TypecheckMutant(
          key: 'm2',
          file: '/pkg/a.dart',
          range: Range(start: 0, end: 1),
          replacement: 'BOOM',
        ),
      ];

      expect(
        () => checkEach(mutants, (String _) => 'abc', (
          String file,
          String? text,
        ) {
          overlays[file] = text;
          if (text == 'BOOMbc') {
            throw StateError('analyzer crash');
          }
          return const <String>[];
        }),
        throwsStateError,
      );
      expect(overlays['/pkg/a.dart'], isNull);
    });

    test(
      'checkEachAsync mirrors sync semantics and restores on throw',
      () async {
        final files = <String, String>{
          '/pkg/a.dart': 'ok',
          '/pkg/b.dart': 'ok',
        };
        final overlays = <String, String?>{};
        final calls = <String>[];

        Future<List<String>> diagnose(String file, String? text) async {
          await Future<void>.delayed(Duration.zero);
          calls.add('$file:${text ?? '<restore>'}');
          overlays[file] = text;
          if (text == 'bad') {
            return <String>['err'];
          }
          return const <String>[];
        }

        final result = await checkEachAsync(
          const <TypecheckMutant>[
            TypecheckMutant(
              key: 'a1',
              file: '/pkg/./a.dart',
              range: Range(start: 0, end: 2),
              replacement: 'bad',
            ),
            TypecheckMutant(
              key: 'b1',
              file: '/pkg/b.dart',
              range: Range(start: 0, end: 2),
              replacement: 'good',
            ),
            TypecheckMutant(
              key: 'a2',
              file: '/pkg/a.dart',
              range: Range(start: 0, end: 2),
              replacement: 'ok2',
            ),
          ],
          (String f) => files[f]!,
          diagnose,
          canonicalize: (String f) => f.replaceAll('/./', '/'),
        );

        expect(result, equals(<String, String>{'a1': 'err'}));
        expect(overlays['/pkg/a.dart'], isNull);
        expect(overlays['/pkg/b.dart'], isNull);
        expect(calls.last, equals('/pkg/a.dart:<restore>'));

        await expectLater(
          checkEachAsync(
            const <TypecheckMutant>[
              TypecheckMutant(
                key: 'a1',
                file: '/pkg/a.dart',
                range: Range(start: 0, end: 2),
                replacement: 'boom',
              ),
            ],
            (String f) => files[f]!,
            (String file, String? text) async {
              overlays[file] = text;
              if (text != null) {
                throw StateError('async failure');
              }
              return const <String>[];
            },
          ),
          throwsStateError,
        );
        expect(overlays['/pkg/a.dart'], isNull);
      },
    );
  });

  group('kiri_check PBT', () {
    final diagArb = constantFrom(const <String>[
      'type_error_a',
      'type_error_b',
      'syntax_error',
      'undefined_name',
      'return_of_invalid_type',
    ]);
    final multisetArb = list(diagArb, maxLength: 12);

    property('firstNewError(A, A) is always null even under permutation', () {
      forAll(combine2(multisetArb, integer(min: 0, max: 10000)), (tuple) {
        final baseline = tuple.$1;
        final shuffled = List<String>.of(baseline)
          ..shuffle(math.Random(tuple.$2));
        expect(firstNewError(baseline, shuffled), isNull);
      }, maxExamples: 150);
    });

    property('firstNewError(A, A + {e}) returns e even when e already appears k times in A', () {
      forAll(combine3(multisetArb, diagArb, integer(min: 0, max: 10000)), (
        tuple,
      ) {
        final baseline = tuple.$1;
        final extra = tuple.$2;
        final current = List<String>.of(baseline)
          ..shuffle(math.Random(tuple.$3))
          ..add(extra);
        expect(firstNewError(baseline, current), equals(extra));
      }, maxExamples: 150);
    });

    property('checkEach and checkEachAsync overlay isolation invariant', () {
      final fileNameArb = constantFrom(const <String>[
        '/pkg/a.dart',
        '/pkg/b.dart',
        '/pkg/c.dart',
      ]);
      final mutantSpecArb = combine3(
        fileNameArb,
        integer(min: 0, max: 5),
        boolean(),
      );
      forAll(
        combine2(list(mutantSpecArb, maxLength: 15), integer(min: -1, max: 14)),
        (tuple) async {
          final specs = tuple.$1;
          final crashAt = tuple.$2;
          final originals = <String, String>{
            '/pkg/a.dart': 'aaaaaa',
            '/pkg/b.dart': 'bbbbbb',
            '/pkg/c.dart': 'cccccc',
          };
          final mutants = <TypecheckMutant>[
            for (var i = 0; i < specs.length; i++)
              TypecheckMutant(
                key: 'm$i',
                file: specs[i].$1,
                range: Range(start: specs[i].$2, end: specs[i].$2 + 1),
                replacement: specs[i].$3 ? 'E' : 'O',
              ),
          ];

          final activeOverlays = <String, String>{};
          var threwSync = false;
          try {
            var seen = 0;
            checkEach(mutants, (String f) => originals[f]!, (
              String f,
              String? text,
            ) {
              if (text == null) {
                activeOverlays.remove(f);
                return const <String>[];
              }
              // Only one file may be overlaid at a time, and never stacked.
              expect(activeOverlays.keys.where((String k) => k != f), isEmpty);
              expect(text.length, equals(originals[f]!.length));
              activeOverlays[f] = text;
              if (crashAt >= 0 && seen == crashAt) {
                throw StateError('injected');
              }
              seen++;
              return text.contains('E') ? <String>['err'] : const <String>[];
            });
          } on StateError {
            threwSync = true;
          }
          expect(activeOverlays, isEmpty);
          expect(threwSync, equals(crashAt >= 0 && crashAt < mutants.length));

          var threwAsync = false;
          try {
            var seen = 0;
            await checkEachAsync(mutants, (String f) => originals[f]!, (
              String f,
              String? text,
            ) async {
              if (text == null) {
                activeOverlays.remove(f);
                return const <String>[];
              }
              expect(activeOverlays.keys.where((String k) => k != f), isEmpty);
              activeOverlays[f] = text;
              if (crashAt >= 0 && seen == crashAt) {
                throw StateError('injected');
              }
              seen++;
              return text.contains('E') ? <String>['err'] : const <String>[];
            });
          } on StateError {
            threwAsync = true;
          }
          expect(activeOverlays, isEmpty);
          expect(threwAsync, equals(crashAt >= 0 && crashAt < mutants.length));
        },
        maxExamples: 60,
      );
    });
  });
}
