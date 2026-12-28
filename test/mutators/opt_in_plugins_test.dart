import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/core/plugin.dart';
import 'package:mutator_dart/src/mutators/opt_in_plugins.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

List<Candidate> candidates(String source, MutatorPlugin plugin) =>
    collectCandidates(
      parseString(content: source).unit,
      source,
      includeOptIn: true,
      customMutators: plugin.mutators ?? const <MutatorDefinition>[],
    );

void main() {
  group('nullishMutations', () {
    test('keeps all option-object defaults disabled', () {
      const options = NullishMutationOptions();
      expect(options.logicalOr, isFalse);
      expect(options.alwaysFallback, isFalse);
      expect(options.skipFalsyDefaults, isFalse);
      const configured = NullishMutationOptions(
        logicalOr: true,
        alwaysFallback: true,
        skipFalsyDefaults: true,
      );
      expect(configured.logicalOr, isTrue);
      expect(configured.alwaysFallback, isTrue);
      expect(configured.skipFalsyDefaults, isTrue);
    });

    test('supports logical-or conversion and explicit fallback', () {
      final plugin = nullishMutations(logicalOr: true, alwaysFallback: true);
      const source = 'var value = primary ?? fallback;';
      final found = candidates(source, plugin);
      expect(
        found.where((item) => item.mutator == 'NullishToOr').single.replacement,
        '(primary || fallback)',
      );
      expect(
        found
            .where((item) => item.mutator == 'AlwaysFallback')
            .single
            .replacement,
        '(fallback)',
      );
      expect(plugin.name, 'nullish');
    });

    test('optionally preserves falsy defaults', () {
      final plugin = nullishMutations(logicalOr: true, skipFalsyDefaults: true);
      for (final fallback in <String>['0', '0.0', 'false', "''", '(0)']) {
        expect(
          candidates(
            'var x = value ?? $fallback;',
            plugin,
          ).where((candidate) => candidate.mutator == 'NullishToOr'),
          isEmpty,
          reason: fallback,
        );
      }
      for (final fallback in <String>['2', '1.0', 'true', "'x'", 'unknown']) {
        expect(
          candidates(
            'var x = value ?? $fallback;',
            plugin,
          ).where((candidate) => candidate.mutator == 'NullishToOr'),
          hasLength(1),
          reason: fallback,
        );
      }
      expect(
        candidates(
          'var x = value ?? (false);',
          plugin,
        ).where((candidate) => candidate.mutator == 'NullishToOr'),
        isEmpty,
      );
    });

    test(
      'supports each option independently and ignores non-nullish nodes',
      () {
        expect(nullishMutations().mutators, isEmpty);
        final plugin = nullishMutations(alwaysFallback: true);
        expect(
          candidates(
            'var x = left + right;',
            plugin,
          ).where((candidate) => candidate.mutator == 'AlwaysFallback'),
          isEmpty,
        );
        expect(
          candidates('var x = left ?? right;', plugin)
              .singleWhere((candidate) => candidate.mutator == 'AlwaysFallback')
              .replacement,
          '(right)',
        );
      },
    );
  });

  group('numericMutations', () {
    test('swaps numeric rounding methods', () {
      final plugin = numericMutations(rounding: true);
      const alternatives = <String, List<String>>{
        'floor': <String>['ceil', 'round', 'truncate'],
        'ceil': <String>['floor', 'round', 'truncate'],
        'round': <String>['floor', 'ceil', 'truncate'],
        'truncate': <String>['floor', 'ceil', 'round'],
      };
      for (final entry in alternatives.entries) {
        final found = candidates('var x = number.${entry.key}();', plugin)
            .where((item) => item.mutator == 'MathRounding')
            .map((item) => item.replacement)
            .toList();
        expect(found, entry.value, reason: entry.key);
      }
      expect(
        candidates(
          'var x = number.abs();',
          plugin,
        ).where((item) => item.mutator == 'MathRounding'),
        isEmpty,
      );
      expect(numericMutations().mutators, isEmpty);
    });

    test('replaces only configured finite numeric constants', () {
      final plugin = numericMutations(
        constants: <NumericConstantRule>[
          NumericConstantRule(from: -2, to: <num>[-1, 0, -2]),
        ],
      );
      final found = candidates(
        'var x = -2;',
        plugin,
      ).where((item) => item.mutator == 'NumericConstant').toList();
      expect(found.map((item) => item.replacement), <String>['-1', '0']);
      final zero = candidates(
        'var x = 0.0;',
        numericMutations(
          constants: <NumericConstantRule>[
            NumericConstantRule(from: 0.0, to: <num>[1]),
          ],
        ),
      ).where((item) => item.mutator == 'NumericConstant');
      expect(zero.map((item) => item.replacement), <String>['1']);
      final negativeDouble = candidates(
        'var x = -2.0;',
        numericMutations(
          constants: <NumericConstantRule>[
            NumericConstantRule(from: -2.0, to: <num>[0.0]),
          ],
        ),
      ).where((item) => item.mutator == 'NumericConstant');
      expect(negativeDouble.map((item) => item.replacement), <String>['0.0']);
      final negativeZero = candidates(
        'var x = -0.0;',
        numericMutations(
          constants: <NumericConstantRule>[
            NumericConstantRule(from: -0.0, to: <num>[2.0]),
          ],
        ),
      ).where((item) => item.mutator == 'NumericConstant');
      expect(negativeZero.map((item) => item.replacement), <String>['2.0']);
      expect(
        () => numericMutations(
          constants: <NumericConstantRule>[
            NumericConstantRule(from: double.infinity, to: <num>[1]),
          ],
        ),
        throwsArgumentError,
      );
    });
  });
}
