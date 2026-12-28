import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/regex.dart';
import 'package:test/test.dart';

void main() {
  group('regexMutations (upstream mutators.test.ts parity)', () {
    test('anchors', () {
      expect(
        regexMutations(r'^abc$', ''),
        containsAll(<String>[r'abc$', r'^abc']),
      );
      expect(regexMutations(r'^abc$', ''), hasLength(2));
    });

    test('character class negation', () {
      expect(regexMutations('[abc]', ''), contains('[^abc]'));
      expect(regexMutations('[^abc]', ''), contains('[abc]'));
    });

    test('predefined classes', () {
      expect(
        regexMutations(r'\d\w\s', ''),
        containsAll(<String>[r'\D\w\s', r'\d\W\s', r'\d\w\S']),
      );
      expect(
        regexMutations(r'\D\W\S', ''),
        containsAll(<String>[r'\d\W\S', r'\D\w\S', r'\D\W\s']),
      );
    });

    test('quantifiers', () {
      expect(
        regexMutations('a*b?c+', ''),
        containsAll(<String>['ab?c+', 'a*bc+', 'a*b?c']),
      );
      expect(regexMutations('a{1,3}', ''), contains('a{1}'));
      expect(regexMutations('a{2,}', ''), contains('a{2}'));
      expect(regexMutations('a{2}', ''), isEmpty);
      expect(regexMutations('a+?', ''), equals(<String>['a']));
      expect(regexMutations('a{1,3}?', ''), equals(<String>['a{1}?']));
      expect(regexMutations('*a', ''), isEmpty);
      expect(regexMutations('a{bad}', ''), isEmpty);
    });

    test('escapes, groups, and classes are respected', () {
      expect(regexMutations(r'\^\$\+', ''), isEmpty);
      expect(regexMutations(r'[$^]', ''), equals(<String>[r'[^$^]']));
      expect(regexMutations(r'[\]^]', ''), equals(<String>[r'[^\]^]']));
      expect(regexMutations('(?:a)', ''), isEmpty);
      expect(regexMutations('(?<n>a)', ''), isEmpty);
      expect(regexMutations(r'\p{L}+', 'u'), equals(<String>[r'\p{L}']));
      expect(regexMutations(r'\u{1F600}', 'u'), isEmpty);
      expect(
        regexMutations(r'\k<x>(?<x>a)+', 'u'),
        equals(<String>[r'\k<x>(?<x>a)']),
      );
      expect(regexMutations('(?i:a)+', ''), equals(<String>['(?i:a)']));
      expect(regexMutations('(?<=a)b+', ''), equals(<String>['(?<=a)b']));
      expect(regexMutations('(?=a)b+', ''), equals(<String>['(?=a)b']));
      expect(regexMutations('(?!a)b+', ''), equals(<String>['(?!a)b']));
      expect(regexMutations('(?<!a)b+', ''), equals(<String>['(?<!a)b']));
    });

    test('alternation resets atom so leading quantifier is ignored', () {
      expect(regexMutations('a|*b', ''), isEmpty);
      expect(regexMutations('a|b+', ''), equals(<String>['a|b']));
    });

    test('never yields an invalid or unchanged pattern', () {
      expect(regexMutations(r'[\q{abc}]', 'v'), isNot(contains(r'[^\q{abc}]')));
      const cases = <(String, String)>[
        (r'^(a+)+$', ''),
        (r'[^]', ''),
        (r'\k<x>(?<x>a)*', ''),
        (r'[a-z]{1,2}\d*', 'gu'),
        (r'a|^b|c$', 'm'),
      ];
      for (final (pattern, flags) in cases) {
        final mutations = regexMutations(pattern, flags);
        expect(mutations.toSet(), hasLength(mutations.length));
        for (final m in mutations) {
          expect(m, isNot(equals(pattern)));
          expect(isValidRegExp(m, flags), isTrue);
        }
      }
    });

    test('unicode sets v-mode filters invalid Dart RegExp patterns', () {
      final result = regexMutations('[[a-z]--[m]]+', 'v');
      // Dart RegExp does not support JS v-mode set subtraction, so invalid variants are filtered out.
      expect(result, isEmpty);
      expect(regexMutations(r'[a[b]]+', 'v'), isEmpty);
    });

    test('isValidRegExp checks flags i, m, s, u', () {
      expect(isValidRegExp('^a', 'mi'), isTrue);
      expect(isValidRegExp(r'\p{L}', 'u'), isTrue);
      expect(isValidRegExp('(', ''), isFalse);
      expect(isValidRegExp('[a-z', ''), isFalse);
      expect(RegExp('a', multiLine: true).isMultiLine, isTrue);
      final iMutations = regexMutations('^A', 'i');
      expect(iMutations, equals(<String>['A']));
      final sMutations = regexMutations('^a.+', 's');
      expect(sMutations, containsAll(<String>['a.+', '^a.']));
    });

    test('deduplicates identical mutations', () {
      // Removing either `+` or `^` could differ, while `^^` removing 1st or 2nd `^` yields `^`.
      expect(regexMutations('^^', ''), equals(<String>['^']));
    });
  });

  group('singleMatch (upstream element-removal.test.ts RegexFlag parity)', () {
    test('anchored start or end without m flag is singleMatch', () {
      expect(singleMatch(r'\/+$', 'g'), isTrue);
      expect(singleMatch('^#', 'g'), isTrue);
      expect(singleMatch('^a', ''), isTrue);
    });

    test(
      'top-level alternative, m flag, or escaped dollar is not singleMatch',
      () {
        expect(singleMatch(r'^-+|-+$', 'g'), isFalse);
        expect(singleMatch('^a', 'gm'), isFalse);
        expect(singleMatch(r'a\$', 'g'), isFalse);
        expect(singleMatch(r'a\\$', 'g'), isTrue);
        expect(singleMatch(r'(a|b)$', 'g'), isTrue);
      },
    );

    test('end-anchored pattern matching empty or containing assertions is not singleMatch', () {
      expect(singleMatch(r'a*$', 'g'), isFalse);
      expect(singleMatch(r'(?<=a)$', 'g'), isFalse);
      expect(singleMatch(r'a*\b$', 'g'), isFalse);
      expect(singleMatch(r'a*\B$', 'g'), isFalse);
      expect(singleMatch(r'a*(?=$)$', 'g'), isFalse);
      expect(singleMatch(r'a*(?!x)$', 'g'), isFalse);
      expect(singleMatch(r'a*(?<!x)$', 'g'), isFalse);
      expect(singleMatch(r'a+$', 'g'), isTrue);
      // Inside character class, \b is a literal backspace, not an assertion.
      expect(singleMatch(r'a[\b]$', 'g'), isTrue);
      // Inside character class, | is literal, not a top-level alternative.
      expect(singleMatch(r'[a|b]$', 'g'), isTrue);
      // Inside character class, \] does not close the class early.
      expect(singleMatch(r'[\]|]$', 'g'), isTrue);
      // Start-anchored patterns match at index 0 only, empty or not.
      expect(singleMatch(r'^a*', 'g'), isTrue);
    });

    test('invalid regex returns false', () {
      expect(singleMatch(r'([a$', 'g'), isFalse);
    });
  });

  group('kiri_check PBT invariants', () {
    final tokenArb = constantFrom(<String>[
      'a',
      'b',
      '0',
      r'\d',
      r'\D',
      r'\w',
      r'\W',
      r'\s',
      r'\S',
      r'\.',
      '[abc]',
      '[^0-9]',
      '*',
      '+',
      '?',
      '+?',
      '{1,3}',
      '{2,}',
      '{2}',
      '^',
      r'$',
      '|',
      '(?:a)',
      '(a|b)',
    ]);
    final patternArb = list(
      tokenArb,
      minLength: 1,
      maxLength: 8,
    ).map((List<String> parts) => parts.join());
    final flagsArb = constantFrom(<String>['', 'i', 'm', 's', 'u', 'gi', 'mu']);

    property('regexMutations outputs valid RegExp, differs from input, and has no duplicates', () {
      forAll(combine2(patternArb, flagsArb), ((String, String) input) {
        final (pattern, flags) = input;
        final out = regexMutations(pattern, flags);
        expect(out.toSet().length, equals(out.length));
        for (final m in out) {
          expect(m, isNot(equals(pattern)));
          expect(isValidRegExp(m, flags), isTrue);
        }
      }, maxExamples: 250);
    });
  });
}
