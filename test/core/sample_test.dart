import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/sample.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

Mutant _mutant(
  String key, {
  String file = 'a.ts',
  int line = 1,
  String mutator = 'ArithmeticOperator',
  String? ignored,
}) {
  final loc = Location(
    start: Position(line: line, column: 0),
    end: Position(line: line, column: 1),
  );
  return Mutant(
    key: key,
    file: file,
    mutator: mutator,
    range: const Range(start: 0, end: 1),
    location: loc,
    original: '+',
    replacement: '-',
    scope: Scope(
      id: 'f',
      hash: 'h',
      range: const Range(start: 0, end: 10),
      location: loc,
    ),
    ignored: ignored,
  );
}

void main() {
  group('selectPerLine', () {
    test('keeps the most productive mutator of each line', () {
      final mutants = <Mutant>[
        _mutant('s', mutator: 'StringLiteral'),
        _mutant('c', mutator: 'ConditionalExpression'),
        _mutant('e', mutator: 'EqualityOperator'),
        _mutant('b', mutator: 'BlockStatement', line: 2),
        _mutant('a', mutator: 'ArithmeticOperator', line: 2),
      ];
      expect(selectPerLine(mutants, 1), equals(<String>{'e', 'a'}));
      expect(selectPerLine(mutants, 2), equals(<String>{'e', 'c', 'a', 'b'}));
    });

    test('groups by file and line', () {
      final mutants = <Mutant>[
        _mutant('x', file: 'a.ts'),
        _mutant('y', file: 'b.ts'),
        _mutant('z', file: 'a.ts', line: 3),
      ];
      expect(selectPerLine(mutants, 1), equals(<String>{'x', 'y', 'z'}));
    });

    test(
      'never selects ignored mutants and lets the next one take the slot',
      () {
        final mutants = <Mutant>[
          _mutant('e', mutator: 'EqualityOperator', ignored: 'disabled'),
          _mutant('s', mutator: 'StringLiteral'),
        ];
        expect(selectPerLine(mutants, 1), equals(<String>{'s'}));
      },
    );

    test('ranks custom mutators after built-ins, by name', () {
      final mutants = <Mutant>[
        _mutant('z', mutator: 'Zeta'),
        _mutant('a', mutator: 'Alpha'),
        _mutant('f', mutator: 'FnValue'),
      ];
      expect(selectPerLine(mutants, 1), equals(<String>{'f'}));
      expect(
        selectPerLine(mutants.where((Mutant m) => m.key != 'f').toList(), 1),
        equals(<String>{'a'}),
      );
    });

    test('breaks ties deterministically with exact upstream cyrb53 parity', () {
      final keys = List<String>.generate(20, (int i) => 'k$i');
      final forward = selectPerLine(keys.map(_mutant).toList(), 3);
      final backward = selectPerLine(keys.reversed.map(_mutant).toList(), 3);
      expect(forward, hasLength(3));
      expect(backward, equals(forward));
      // Exact upstream parity for k0..k19: ['k9', 'k18', 'k16'].
      expect(forward, equals(<String>{'k9', 'k18', 'k16'}));
    });

    test('ranks every built-in mutator', () {
      expect(MUTATOR_PRODUCTIVITY, same(mutatorProductivity));
      expect(
        <String>[...MUTATOR_PRODUCTIVITY]..sort(),
        equals(<String>[...BUILTIN_MUTATOR_NAMES]..sort()),
      );
    });

    test('rejects a non-positive count', () {
      expect(() => selectPerLine(<Mutant>[_mutant('a')], 0), throwsRangeError);
      expect(() => selectPerLine(<Mutant>[_mutant('a')], -1), throwsRangeError);
    });
  });

  group('orderByCost', () {
    test('orders cheapest first with a stable key tie-break', () {
      final items = <({String key, num cost})>[
        (key: 'b', cost: 5),
        (key: 'c', cost: 1),
        (key: 'a', cost: 5),
      ];
      final ordered = orderByCost(items, (i) => i.cost, (i) => i.key);
      expect(
        ordered.map((i) => i.key).toList(),
        equals(<String>['c', 'a', 'b']),
      );
      expect(items.map((i) => i.key).toList(), equals(<String>['b', 'c', 'a']));
    });
  });

  group('estimatedCost', () {
    test(
      'sums the durations of the selected tests (unknown tests count as 0)',
      () {
        const durations = <String, num>{'t1': 10, 't2': 25};
        expect(
          estimatedCost(<String>['t1', 't2', 'tx'], durations),
          equals(35.0),
        );
        expect(estimatedCost(const <String>[], durations), equals(0.0));
      },
    );
  });

  group('kiri_check PBT invariants', () {
    final mutantArb =
        combine5(
          string(minLength: 1, maxLength: 10),
          constantFrom(const <String>['a.dart', 'b.dart']),
          integer(min: 1, max: 5),
          constantFrom(<String>[...builtinMutatorNames, 'CustomA', 'CustomB']),
          boolean(),
        ).map(
          (t) => _mutant(
            t.$1,
            file: t.$2,
            line: t.$3,
            mutator: t.$4,
            ignored: t.$5 ? 'disabled' : null,
          ),
        );

    property('selectPerLine keeps <= n per (file, line), never selects ignored, and is permutation-invariant', () {
      forAll(
        combine2(
          list(mutantArb, minLength: 0, maxLength: 25),
          integer(min: 1, max: 5),
        ),
        (tuple) {
          // Deduplicate keys so permutations are well-defined.
          final unique = <Mutant>[];
          final seen = <String>{};
          for (final m in tuple.$1) {
            if (seen.add(m.key)) {
              unique.add(m);
            }
          }
          final n = tuple.$2;
          final selected = selectPerLine(unique, n);
          final reversed = selectPerLine(unique.reversed.toList(), n);
          expect(selected, equals(reversed));

          final byKey = <String, Mutant>{for (final m in unique) m.key: m};
          final counts = <String, int>{};
          for (final k in selected) {
            final m = byKey[k]!;
            expect(m.ignored, isNull);
            final groupKey = '${m.file}\u0000${m.location.start.line}';
            counts[groupKey] = (counts[groupKey] ?? 0) + 1;
            expect(counts[groupKey]!, lessThanOrEqualTo(n));
          }
        },
        maxExamples: 100,
      );
    });

    property(
      'orderByCost produces non-decreasing costs and preserves elements',
      () {
        forAll(
          list(
            combine2(
              string(minLength: 1, maxLength: 8),
              integer(min: 0, max: 50),
            ),
            maxLength: 20,
          ),
          (items) {
            final ordered = orderByCost(items, (i) => i.$2, (i) => i.$1);
            expect(ordered, hasLength(items.length));
            for (var i = 1; i < ordered.length; i++) {
              expect(ordered[i - 1].$2, lessThanOrEqualTo(ordered[i].$2));
              if (ordered[i - 1].$2 == ordered[i].$2) {
                expect(
                  ordered[i - 1].$1.compareTo(ordered[i].$1),
                  lessThanOrEqualTo(0),
                );
              }
            }
          },
          maxExamples: 100,
        );
      },
    );
  });
}
