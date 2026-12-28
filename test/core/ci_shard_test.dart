import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/ci_shard.dart';
import 'package:test/test.dart';

void main() {
  group('CI shard assignment', () {
    test(
      'parses one-based INDEX/COUNT and rejects invalid or unsafe integers',
      () {
        expect(parseShard('2/4'), equals(const Shard(index: 2, total: 4)));
        expect(parseShard('1/1'), equals(const Shard(index: 1, total: 1)));
        expect(
          parseShard('1/$maxSafeShardInt'),
          equals(const Shard(index: 1, total: maxSafeShardInt)),
        );

        for (final value in const <String>[
          '0/4',
          '5/4',
          '1/0',
          '1.5/4',
          '1',
          '1/2/3',
          '-1/4',
          '1/Infinity',
          '1/9007199254740992',
          '1/99999999999999999999',
          '01/4',
          '1/2\n',
          '',
        ]) {
          expect(() => parseShard(value), throwsRangeError, reason: value);
        }
      },
    );

    test('validateShard validates bounds and returns shard', () {
      const valid = Shard(index: 3, total: 5);
      expect(validateShard(valid), equals(valid));
      expect(valid.hashCode, equals(const Shard(index: 3, total: 5).hashCode));
      expect(valid.toString(), equals('Shard(index: 3, total: 5)'));

      expect(
        () => validateShard(const Shard(index: 0, total: 2)),
        throwsRangeError,
      );
      expect(
        () => validateShard(const Shard(index: 3, total: 2)),
        throwsRangeError,
      );
      expect(
        () => validateShard(const Shard(index: 1, total: maxSafeShardInt + 1)),
        throwsRangeError,
      );
    });

    test('shardName formats canonical shard names', () {
      expect(
        shardName(const Shard(index: 2, total: 4)),
        equals('shard-2-of-4'),
      );
    });

    test('matches upstream cyrb53 shard ownership for concrete keys', () {
      // Verified against upstream cyrb53 + Number.parseInt(..., 36) % 7 + 1.
      expect(ownsMutant('mutant-0', const Shard(index: 2, total: 7)), isTrue);
      expect(ownsMutant('mutant-1', const Shard(index: 2, total: 7)), isTrue);
      expect(ownsMutant('mutant-2', const Shard(index: 4, total: 7)), isTrue);
      expect(ownsMutant('a', const Shard(index: 1, total: 7)), isTrue);
      expect(ownsMutant('b', const Shard(index: 5, total: 7)), isTrue);
    });

    test(
      'every key belongs to exactly one shard, independently of input order',
      () {
        final keys = List<String>.generate(1000, (int i) => 'mutant-$i');
        final parts = List<List<String>>.generate(
          7,
          (int i) => keys
              .where(
                (String key) => ownsMutant(key, Shard(index: i + 1, total: 7)),
              )
              .toList(),
        );
        final flat = parts.expand((List<String> p) => p).toList();
        expect(<String>[...flat]..sort(), equals(<String>[...keys]..sort()));
        expect(flat.toSet(), hasLength(keys.length));
        expect(parts.every((List<String> p) => p.length > 100), isTrue);
        expect(
          keys.reversed
              .where(
                (String key) =>
                    ownsMutant(key, const Shard(index: 2, total: 7)),
              )
              .toList()
              .reversed
              .toList(),
          equals(parts[1]),
        );
      },
    );
  });

  group('kiri_check PBT invariants', () {
    property('ownsMutant partitions arbitrary key sets for total in 1..64', () {
      forAll(
        combine2(
          list(string(minLength: 1, maxLength: 24), maxLength: 40),
          integer(min: 1, max: 64),
        ),
        (tuple) {
          final keys = tuple.$1.toSet();
          final total = tuple.$2;

          final seen = <String>{};
          for (var index = 1; index <= total; index++) {
            final shard = Shard(index: index, total: total);
            final owned = keys
                .where((String k) => ownsMutant(k, shard))
                .toSet();
            // Disjoint from all previously seen shards.
            expect(seen.intersection(owned), isEmpty);
            seen.addAll(owned);
          }
          // Union equals K.
          expect(seen, equals(keys));
        },
        maxExamples: 100,
      );
    });

    property('parseShard and shardName round-trip valid bounds', () {
      forAll(integer(min: 1, max: 64), (int total) {
        for (var index = 1; index <= total; index++) {
          final parsed = parseShard('$index/$total');
          expect(parsed.index, equals(index));
          expect(parsed.total, equals(total));
          expect(shardName(parsed), equals('shard-$index-of-$total'));
        }
      }, maxExamples: 50);
    });
  });
}
