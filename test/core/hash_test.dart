import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/hash.dart';
import 'package:test/test.dart';

void main() {
  group('cyrb53 golden vectors', () {
    test(
      'matches 100% of upstream test/fixtures/golden/cyrb53_vectors.json',
      () {
        final raw = jsonDecode(
          File('test/fixtures/golden/cyrb53_vectors.json').readAsStringSync(),
        ) as Map<String, Object?>;
        expect(raw['algorithm'], equals('cyrb53'));
        final vectors = (raw['vectors']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(vectors, isNotEmpty);

        for (final vector in vectors) {
          final name = vector['name']! as String;
          final input = vector['input']! as String;
          final seed = (vector['seed']! as num).toInt();
          final expected = vector['expected']! as String;

          expect(
            cyrb53(input, seed: seed),
            equals(expected),
            reason: 'cyrb53 mismatch for vector "$name"',
          );
          expect(
            hash(input, seed: seed),
            equals(expected),
            reason: 'hash alias mismatch for vector "$name"',
          );
        }
      },
    );

    test('default seed is 0 and 32-bit seed wrapping matches JS ToInt32', () {
      expect(cyrb53('hello'), equals(cyrb53('hello', seed: 0)));
      expect(cyrb53('', seed: -1), equals(cyrb53('', seed: 0xFFFFFFFF)));
      expect(
        cyrb53('mutator-dart', seed: -1),
        equals(cyrb53('mutator-dart', seed: 4294967295)),
      );
      expect(
        cyrb53('mutator-dart', seed: 0x100000042),
        equals(cyrb53('mutator-dart', seed: 0x42)),
      );
    });

    test('distinct inputs and seeds produce expected hash properties', () {
      expect(cyrb53('a'), isNot(equals(cyrb53('b'))));
      expect(cyrb53('abc', seed: 0), isNot(equals(cyrb53('abc', seed: 1))));
      expect(cyrb53('😀'), isNot(equals(cyrb53('\uD83D'))));
    });
  });

  group('SHA-256 helpers', () {
    test('sha256Hex matches standard NIST test vectors', () {
      expect(
        sha256Hex(''),
        equals(
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        ),
      );
      expect(
        sha256Hex('abc'),
        equals(
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        ),
      );
      expect(
        sha256Hex('hello world'),
        equals(
          'b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9',
        ),
      );
      expect(
        sha256Hex('😀'),
        equals(
          'f0443a342c5ef54783a111b51ba56c938e474c32324d90c3a60c9c8e3a37e2d9',
        ),
      );
      expect(
        sha256Hex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
        equals(
          '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
        ),
      );
    });

    test('sha256BytesHex digests raw byte sequences', () {
      expect(sha256BytesHex(const <int>[]), equals(sha256Hex('')));
      expect(sha256BytesHex(utf8.encode('abc')), equals(sha256Hex('abc')));
      expect(
        sha256BytesHex(<int>[0x00, 0xff, 0x10]),
        equals(
          '2da45f2cd1f9c8e69a67abf7a6b26c282533d0a7686787a9533265418680d4d2',
        ),
      );
    });
  });

  group('kiri_check PBT invariants', () {
    final base36Pattern = RegExp(r'^[0-9a-z]{1,11}$');
    final hex64Pattern = RegExp(r'^[0-9a-f]{64}$');

    property('cyrb53 is deterministic and base-36 <= 11 chars', () {
      forAll(
        combine2(string(maxLength: 200), integer(min: -100000, max: 100000)),
        ((String, int) pair) {
          final (input, seed) = pair;
          final h1 = cyrb53(input, seed: seed);
          final h2 = cyrb53(input, seed: seed);
          expect(h1, equals(h2));
          expect(base36Pattern.hasMatch(h1), isTrue);
        },
        maxExamples: 200,
      );
    });

    property(
      'sha256Hex matches UTF-8 bytes and emits 64 lowercase hex chars',
      () {
        forAll(string(maxLength: 200), (String input) {
          final digest = sha256Hex(input);
          expect(hex64Pattern.hasMatch(digest), isTrue);
          expect(digest, equals(sha256BytesHex(utf8.encode(input))));
        }, maxExamples: 200);
      },
    );
  });
}
