import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/paths.dart';
import 'package:mutator_dart/src/core/text.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

void main() {
  group('lineStarts, position, and offsetAt', () {
    test('lineStarts handles empty, LF, CRLF, and trailing newline', () {
      expect(lineStarts(''), equals(<int>[0]));
      expect(lineStarts('abc'), equals(<int>[0]));
      expect(lineStarts('a\nb\nc'), equals(<int>[0, 2, 4]));
      expect(lineStarts('a\r\nb\r\n'), equals(<int>[0, 3, 6]));
      expect(lineStarts('\n\n'), equals(<int>[0, 1, 2]));
    });

    test('position maps offsets to 1-based line and 0-based column', () {
      final starts = lineStarts('ab\r\ncd\nef');
      expect(starts, equals(<int>[0, 4, 7]));

      expect(position(starts, 0), equals(const Position(line: 1, column: 0)));
      expect(position(starts, 2), equals(const Position(line: 1, column: 2)));
      expect(position(starts, 3), equals(const Position(line: 1, column: 3)));
      expect(position(starts, 4), equals(const Position(line: 2, column: 0)));
      expect(position(starts, 6), equals(const Position(line: 2, column: 2)));
      expect(position(starts, 7), equals(const Position(line: 3, column: 0)));
      expect(position(starts, 9), equals(const Position(line: 3, column: 2)));
    });

    test('offsetAt converts valid positions and validates bounds', () {
      final starts = lineStarts('ab\ncd\nef');
      expect(offsetAt(starts, const Position(line: 1, column: 0)), equals(0));
      expect(offsetAt(starts, const Position(line: 1, column: 2)), equals(2));
      expect(offsetAt(starts, const Position(line: 2, column: 1)), equals(4));
      expect(offsetAt(starts, const Position(line: 3, column: 2)), equals(8));

      expect(() => position(const <int>[], 0), throwsArgumentError);
      expect(
        () => offsetAt(const <int>[], const Position(line: 1, column: 0)),
        throwsArgumentError,
      );
      expect(
        () => offsetAt(starts, const Position(line: 0, column: 0)),
        throwsA(
          isA<RangeError>().having(
            (RangeError e) => e.name,
            'name',
            'pos.line',
          ),
        ),
      );
      expect(
        () => offsetAt(starts, const Position(line: 4, column: 0)),
        throwsA(
          isA<RangeError>().having(
            (RangeError e) => e.name,
            'name',
            'pos.line',
          ),
        ),
      );
      expect(
        () => offsetAt(starts, const Position(line: 1, column: -1)),
        throwsA(
          isA<RangeError>().having(
            (RangeError e) => e.name,
            'name',
            'pos.column',
          ),
        ),
      );
    });

    test('locationOf, sliceRange, containsOffset, containsRange', () {
      const source = 'int add(int a, int b) {\n  return a + b;\n}\n';
      final starts = lineStarts(source);
      const range = Range(start: 26, end: 38);

      expect(sliceRange(source, range), equals('return a + b'));
      expect(
        locationOf(starts, range),
        equals(
          const Location(
            start: Position(line: 2, column: 2),
            end: Position(line: 2, column: 14),
          ),
        ),
      );

      expect(containsOffset(range, 25), isFalse);
      expect(containsOffset(range, 26), isTrue);
      expect(containsOffset(range, 37), isTrue);
      expect(containsOffset(range, 38), isFalse);
      expect(containsOffset(const Range(start: 5, end: 5), 5), isFalse);

      expect(containsRange(range, const Range(start: 26, end: 38)), isTrue);
      expect(containsRange(range, const Range(start: 27, end: 37)), isTrue);
      expect(containsRange(range, const Range(start: 25, end: 37)), isFalse);
      expect(containsRange(range, const Range(start: 27, end: 39)), isFalse);
    });
  });

  group('intersects and mergeRanges', () {
    test('intersects handles non-empty, edge-touching, and empty points', () {
      const r = Range(start: 5, end: 10);

      // Non-empty vs non-empty
      expect(intersects(r, const Range(start: 0, end: 5)), isFalse);
      expect(intersects(r, const Range(start: 10, end: 15)), isFalse);
      expect(intersects(r, const Range(start: 4, end: 6)), isTrue);
      expect(intersects(r, const Range(start: 9, end: 12)), isTrue);
      expect(intersects(r, const Range(start: 6, end: 8)), isTrue);

      // Empty point vs non-empty (symmetric, inclusive of edges)
      expect(intersects(const Range(start: 4, end: 4), r), isFalse);
      expect(intersects(const Range(start: 5, end: 5), r), isTrue);
      expect(intersects(const Range(start: 7, end: 7), r), isTrue);
      expect(intersects(const Range(start: 10, end: 10), r), isTrue);
      expect(intersects(const Range(start: 11, end: 11), r), isFalse);

      expect(intersects(r, const Range(start: 4, end: 4)), isFalse);
      expect(intersects(r, const Range(start: 5, end: 5)), isTrue);
      expect(intersects(r, const Range(start: 7, end: 7)), isTrue);
      expect(intersects(r, const Range(start: 10, end: 10)), isTrue);
      expect(intersects(r, const Range(start: 11, end: 11)), isFalse);

      // Empty vs empty
      expect(
        intersects(
          const Range(start: 5, end: 5),
          const Range(start: 5, end: 5),
        ),
        isTrue,
      );
      expect(
        intersects(
          const Range(start: 5, end: 5),
          const Range(start: 6, end: 6),
        ),
        isFalse,
      );
    });

    test('mergeRanges sorts and coalesces overlapping/adjacent ranges', () {
      expect(mergeRanges(const <Range>[]), isEmpty);
      expect(
        mergeRanges(const <Range>[
          Range(start: 10, end: 12),
          Range(start: 0, end: 3),
          Range(start: 3, end: 5),
          Range(start: 1, end: 4),
          Range(start: 7, end: 9),
          Range(start: 7, end: 8),
        ]),
        equals(const <Range>[
          Range(start: 0, end: 5),
          Range(start: 7, end: 9),
          Range(start: 10, end: 12),
        ]),
      );
    });
  });

  group('paths helpers', () {
    test('toPosixPath converts backslashes to forward slashes', () {
      expect(
        toPosixPath(r'lib\src\core\hash.dart'),
        equals('lib/src/core/hash.dart'),
      );
      expect(
        toPosixPath('lib/src/core/hash.dart'),
        equals('lib/src/core/hash.dart'),
      );
    });

    test('relativePath produces stable POSIX relative keys', () {
      expect(relativePath('/repo', '/repo'), equals(''));
      expect(relativePath('/repo/', '/repo'), equals(''));
      expect(
        relativePath('/repo', '/repo/lib/src/a.dart'),
        equals('lib/src/a.dart'),
      );
      expect(
        relativePath('/repo/sub', '/repo/lib/a.dart'),
        equals('../lib/a.dart'),
      );
      expect(
        relativePath(r'C:\repo', r'C:\repo\lib\src\a.dart'),
        equals('lib/src/a.dart'),
      );
      expect(relativePath(r'C:\repo', r'C:\repo'), equals(''));
      // Mixed root + relative path falls back to POSIX relative rather than Windows branch.
      expect(
        relativePath(r'C:\repo', 'lib/a.dart'),
        equals('../../lib/a.dart'),
      );
      expect(
        relativePath('lib/sub', r'C:\repo\a.dart'),
        equals('../../C:/repo/a.dart'),
      );
    });

    test(
      'normalizeRelativePath canonicalizes POSIX and backslash segments',
      () {
        expect(
          normalizeRelativePath('lib/src/a.dart'),
          equals('lib/src/a.dart'),
        );
        expect(
          normalizeRelativePath('./lib/src/../core/./a.dart'),
          equals('lib/core/a.dart'),
        );
        expect(
          normalizeRelativePath(r'lib\src\..\core\a.dart'),
          equals('lib/core/a.dart'),
        );
        expect(normalizeRelativePath('.'), equals('.'));
      },
    );
  });

  group('kiri_check PBT invariants', () {
    final textChunkArb = constantFrom(const <String>[
      '',
      'a',
      'hello',
      '\n',
      '\r\n',
      '😀',
      ' ',
      'x + y',
    ]);
    final sourceArb = list(
      textChunkArb,
      maxLength: 30,
    ).map((parts) => parts.join());
    final rangeArb = combine2(
      integer(min: 0, max: 100),
      integer(min: 0, max: 50),
    ).map((t) => Range(start: t.$1, end: t.$1 + t.$2));

    property(
      'position(lineStarts(s), offset) round-trips for every offset',
      () {
        forAll(sourceArb, (String source) {
          final starts = lineStarts(source);
          expect(starts.first, equals(0));
          expect(starts.length, equals('\n'.allMatches(source).length + 1));

          for (var offset = 0; offset <= source.length; offset++) {
            final pos = position(starts, offset);
            expect(pos.line, greaterThanOrEqualTo(1));
            expect(pos.line, lessThanOrEqualTo(starts.length));
            expect(pos.column, greaterThanOrEqualTo(0));
            expect(offsetAt(starts, pos), equals(offset));
          }
        }, maxExamples: 150);
      },
    );

    property('intersects is symmetric and satisfies the empty-point law', () {
      forAll(combine3(rangeArb, rangeArb, integer(min: 0, max: 150)), (
        (Range, Range, int) tuple,
      ) {
        final (a, b, pointOffset) = tuple;
        expect(intersects(a, b), equals(intersects(b, a)));

        final point = Range(start: pointOffset, end: pointOffset);
        final expected = a.start <= pointOffset && pointOffset <= a.end;
        expect(intersects(point, a), equals(expected));
        expect(intersects(a, point), equals(expected));
      }, maxExamples: 250);
    });

    property('mergeRanges emits strictly separated sorted ranges covering same offsets', () {
      forAll(list(rangeArb, maxLength: 20), (List<Range> ranges) {
        final merged = mergeRanges(ranges);
        for (var i = 1; i < merged.length; i++) {
          expect(merged[i - 1].end, lessThan(merged[i].start));
        }

        final nonEmptyInputOffsets = <int>{
          for (final r in ranges)
            for (var x = r.start; x < r.end; x++) x,
        };
        final mergedNonEmptyOffsets = <int>{
          for (final r in merged)
            if (!r.isEmpty)
              for (var x = r.start; x < r.end; x++) x,
        };
        expect(mergedNonEmptyOffsets, equals(nonEmptyInputOffsets));
      }, maxExamples: 150);
    });
  });
}
