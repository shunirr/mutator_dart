import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/status.dart';
import 'package:test/test.dart';

void main() {
  const allStatuses = MutantStatus.values;

  group('status classification and score', () {
    test(
      'a mutant is detected when a test failed, timed out or crashed on it',
      () {
        expect(
          allStatuses.where(isDetected).toList(),
          equals(const <MutantStatus>[
            MutantStatus.killed,
            MutantStatus.timeout,
            MutantStatus.runtimeError,
          ]),
        );
      },
    );

    test('a mutant is undetected when it survived or no test reached it', () {
      expect(
        allStatuses.where(isUndetected).toList(),
        equals(const <MutantStatus>[
          MutantStatus.survived,
          MutantStatus.noCoverage,
        ]),
      );
    });

    test('the score is detected over detected and undetected; other statuses do not count', () {
      expect(
        score(const <MutantStatus>[
          MutantStatus.killed,
          MutantStatus.timeout,
          MutantStatus.survived,
          MutantStatus.noCoverage,
          MutantStatus.ignored,
          MutantStatus.compileError,
          MutantStatus.pending,
        ]),
        equals(0.5),
      );
      expect(
        score(const <MutantStatus>[
          MutantStatus.runtimeError,
          MutantStatus.survived,
          MutantStatus.survived,
        ]),
        closeTo(1 / 3, 1e-12),
      );
      expect(
        score(const <MutantStatus>[MutantStatus.ignored, MutantStatus.pending]),
        equals(1.0),
      );
      expect(score(const <MutantStatus>[]), equals(1.0));
    });

    test(
      'hasScore is true only when at least one detected or undetected exists',
      () {
        expect(hasScore(const <MutantStatus>[]), isFalse);
        expect(
          hasScore(const <MutantStatus>[
            MutantStatus.ignored,
            MutantStatus.compileError,
            MutantStatus.pending,
          ]),
          isFalse,
        );
        expect(hasScore(const <MutantStatus>[MutantStatus.killed]), isTrue);
        expect(hasScore(const <MutantStatus>[MutantStatus.timeout]), isTrue);
        expect(
          hasScore(const <MutantStatus>[MutantStatus.runtimeError]),
          isTrue,
        );
        expect(hasScore(const <MutantStatus>[MutantStatus.survived]), isTrue);
        expect(hasScore(const <MutantStatus>[MutantStatus.noCoverage]), isTrue);
        expect(
          hasScore(const <MutantStatus>[
            MutantStatus.ignored,
            MutantStatus.survived,
          ]),
          isTrue,
        );
      },
    );
  });

  group('kiri_check PBT invariants', () {
    final statusListArb = list(
      constantFrom(MutantStatus.values),
      maxLength: 30,
    );
    final ignoredLikeArb = list(
      constantFrom(const <MutantStatus>[
        MutantStatus.ignored,
        MutantStatus.compileError,
        MutantStatus.pending,
      ]),
      maxLength: 10,
    );

    property('score is in [0.0, 1.0] and Ignored/CompileError/Pending never alter score', () {
      forAll(combine2(statusListArb, ignoredLikeArb), (
        (List<MutantStatus>, List<MutantStatus>) pair,
      ) {
        final base = pair.$1;
        final extra = pair.$2;
        final s1 = score(base);
        final s2 = score(<MutantStatus>[...extra, ...base, ...extra]);
        expect(s1, greaterThanOrEqualTo(0.0));
        expect(s1, lessThanOrEqualTo(1.0));
        expect(s2, equals(s1));
      }, maxExamples: 150);
    });
  });
}
