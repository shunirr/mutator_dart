import 'dart:math' as math;

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/span_editor.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:source_maps/source_maps.dart';
import 'package:test/test.dart';

void main() {
  group('SpanEditor basic insertions and boundary ordering', () {
    test('no-op and empty-string insertions keep hasEdits false', () {
      final editor = SpanEditor('hello');
      expect(editor.hasEdits, isFalse);
      expect(editor.overwrittenRanges, isEmpty);
      expect(editor.toString(), equals('hello'));

      editor
        ..appendRight(0, '')
        ..prependRight(2, '')
        ..prependLeft(5, '')
        ..appendLeft(3, '');
      expect(editor.hasEdits, isFalse);
      expect(editor.toString(), equals('hello'));
    });

    test('boundary left/right ordering matches MagicString', () {
      final editor = SpanEditor('abcdef')
        ..appendRight(3, '[ar1]')
        ..appendRight(3, '[ar2]')
        ..prependRight(3, '[pr1]')
        ..prependRight(3, '[pr2]')
        ..prependLeft(3, '[pl1]')
        ..prependLeft(3, '[pl2]')
        ..appendLeft(3, '[al1]')
        ..appendLeft(3, '[al2]');

      expect(editor.hasEdits, isTrue);
      // Left group: pl2, pl1, al1, al2; Right group: pr2, pr1, ar1, ar2.
      expect(
        editor.toString(),
        equals('abc[pl2][pl1][al1][al2][pr2][pr1][ar1][ar2]def'),
      );
    });

    test('nested appendRight/prependLeft wrappers and prependRight header', () {
      // Mirrors emitPlacement + headerInsertion ordering: outer first, inner second.
      const source = 'a + b * c';
      final editor = SpanEditor(source)
        // Outer wrap [0, 9)
        ..appendRight(0, 'OUTER(')
        ..prependLeft(9, ')')
        // Inner wrap [4, 9) sharing end=9
        ..appendRight(4, 'INNER(')
        ..prependLeft(9, ')')
        // Innermost wrap [0, 1) sharing start=0
        ..appendRight(0, 'LEAF(')
        ..prependLeft(1, ')')
        // Runtime header prepended at 0
        ..prependRight(0, '/*HDR*/\n');

      expect(
        editor.toString(),
        equals('/*HDR*/\nOUTER(LEAF(a) + INNER(b * c))'),
      );
    });
  });

  group('SpanEditor overwrites, validation, and mapOffset', () {
    test(
      'supports disjoint, adjacent, out-of-order, full, and empty overwrites',
      () {
        final editor = SpanEditor('abcdef')
          ..overwrite(4, 6, 'EF')
          ..overwrite(2, 4, '')
          ..overwrite(0, 2, 'AB');

        expect(editor.hasEdits, isTrue);
        expect(editor.toString(), equals('ABEF'));
        expect(
          editor.overwrittenRanges,
          equals(const <Range>[
            Range(start: 0, end: 2),
            Range(start: 2, end: 4),
            Range(start: 4, end: 6),
          ]),
        );

        final full = SpanEditor('abc')..overwrite(0, 3, 'XYZ!');
        expect(full.toString(), equals('XYZ!'));
      },
    );

    test(
      'allows boundary insertions at exact overwrite endpoints and outside',
      () {
        final editor = SpanEditor('012345')
          ..appendRight(0, '(')
          ..overwrite(1, 4, 'X')
          ..prependLeft(1, '<')
          ..appendRight(1, '[')
          ..prependLeft(4, ']')
          ..appendRight(4, '>')
          ..prependLeft(5, ')');

        expect(editor.toString(), equals('(0<[X]>4)5'));

        expect(editor.mapOffset(0), equals((before: 0, after: 1)));
        expect(editor.mapOffset(1), equals((before: 2, after: 4)));
        expect(editor.mapOffset(4), equals((before: 5, after: 7)));
        expect(editor.mapOffset(5), equals((before: 8, after: 9)));
        expect(editor.mapOffset(6), equals((before: 10, after: 10)));
      },
    );

    test('rejects invalid ranges, overlaps, and interior insertions', () {
      final editor = SpanEditor('abcdef')..overwrite(1, 4, 'X');

      // Out-of-bounds insertions
      expect(() => editor.appendRight(-1, 'x'), throwsRangeError);
      expect(() => editor.appendRight(7, 'x'), throwsRangeError);
      expect(() => editor.prependRight(7, 'x'), throwsRangeError);
      expect(() => editor.prependLeft(-1, 'x'), throwsRangeError);
      expect(() => editor.appendLeft(7, 'x'), throwsRangeError);

      // Interior insertions strictly inside (1, 4)
      expect(() => editor.appendRight(2, 'x'), throwsStateError);
      expect(() => editor.prependLeft(3, 'x'), throwsStateError);
      expect(() => editor.mapOffset(2), throwsStateError);
      expect(() => editor.mapOffset(3), throwsStateError);

      // Out-of-bounds overwrites
      expect(() => editor.overwrite(-1, 1, 'x'), throwsRangeError);
      expect(() => editor.overwrite(0, 7, 'x'), throwsRangeError);

      // Empty or inverted overwrites
      expect(() => editor.overwrite(2, 2, 'x'), throwsArgumentError);
      expect(() => editor.overwrite(4, 2, 'x'), throwsArgumentError);

      // Overlapping overwrites
      expect(() => editor.overwrite(0, 2, 'x'), throwsStateError);
      expect(() => editor.overwrite(3, 5, 'x'), throwsStateError);
      expect(() => editor.overwrite(0, 6, 'x'), throwsStateError);
      expect(() => editor.overwrite(2, 3, 'x'), throwsStateError);

      // Overwrite enclosing an existing boundary insertion
      final withInsertion = SpanEditor('abcdef')..appendRight(3, '!');
      expect(() => withInsertion.overwrite(1, 5, 'X'), throwsStateError);
      expect(() => withInsertion.overwrite(0, 3, 'X'), returnsNormally);
      expect(() => withInsertion.overwrite(3, 6, 'Y'), returnsNormally);
      expect(withInsertion.toString(), equals('X!Y'));
    });

    test('handles UTF-16 surrogate pairs accurately', () {
      const source = 'a😀b';
      expect(source.length, equals(4));
      final editor = SpanEditor(source)
        ..appendRight(1, '[')
        ..prependLeft(3, ']');
      expect(editor.toString(), equals('a[😀]b'));
      expect(editor.mapOffset(3), equals((before: 4, after: 5)));
      expect(editor.mapOffset(4), equals((before: 6, after: 6)));
    });
  });

  group('SpanEditor generateSourceMap', () {
    test('produces valid V3 source maps for hires=true and hires=false', () {
      const source = 'int f() {\n  return 1 + 2;\n}\n';
      final editor = SpanEditor(source)
        ..prependRight(0, '/*header*/\n')
        ..overwrite(19, 24, '1 - 2')
        ..appendRight(12, '/*tag*/');

      // Default options: hires=true and includeContent=true
      final mapDefault = editor.generateSourceMap(
        source: 'lib/f.dart',
        file: 'lib/f.mut.dart',
      );
      expect(mapDefault.version, equals(3));
      expect(mapDefault.sources, equals(<String>['lib/f.dart']));
      expect(mapDefault.sourcesContent, equals(<String?>[source]));
      expect(mapDefault.mappings, isNotEmpty);

      final parsedHi = parseJson(mapDefault.toJson()) as SingleMapping;
      // Line 2 in generated (`  /*tag*/return 1 - 2;`), col 9 is `r` of `return`,
      // col 11 is `t` of `return` (hires maps every character).
      final entry = parsedHi.spanFor(2, 9);
      expect(entry, isNotNull);
      expect(entry!.sourceUrl.toString(), equals('lib/f.dart'));
      expect(entry.start.line, equals(1));
      expect(entry.start.column, equals(2));
      final charEntry = parsedHi.spanFor(2, 11);
      expect(charEntry, isNotNull);
      expect(charEntry!.start.line, equals(1));
      expect(charEntry.start.column, equals(4));

      final mapLow = editor.generateSourceMap(
        source: 'lib/f.dart',
        file: 'lib/f.mut.dart',
        hires: false,
        includeContent: false,
      );
      expect(mapLow.sourcesContent, isNull);
      final parsedLow = parseJson(mapLow.toJson()) as SingleMapping;
      final lowEntry = parsedLow.spanFor(2, 9);
      expect(lowEntry, isNotNull);
      expect(lowEntry!.start.line, equals(1));
      expect(lowEntry.start.column, equals(2));

      // Multi-line unedited source with hires=false emits one mapping per line.
      final multiLow = SpanEditor('line0\nline1\nline2')
          .generateSourceMap(source: 'm.dart', hires: false);
      final parsedMultiLow = parseJson(multiLow.toJson()) as SingleMapping;
      expect(parsedMultiLow.lines[0].entries, hasLength(1));
      expect(parsedMultiLow.lines[1].entries, hasLength(1));
      expect(parsedMultiLow.lines[2].entries, hasLength(1));
      expect(parsedMultiLow.spanFor(1, 0)!.start.line, equals(1));
      expect(parsedMultiLow.spanFor(1, 0)!.start.column, equals(0));
      expect(parsedMultiLow.spanFor(1, 3)!.start.column, equals(0));
      expect(parsedMultiLow.spanFor(2, 0)!.start.line, equals(2));
      expect(parsedMultiLow.spanFor(2, 0)!.start.column, equals(0));
    });

    test('handles empty source and insertion-only edits without error', () {
      final empty = SpanEditor('');
      final emptyMap = empty.generateSourceMap(source: 'empty.dart');
      expect(emptyMap.sources, equals(<String>['empty.dart']));
      expect(emptyMap.sourcesContent, equals(<String?>['']));

      final inserted = SpanEditor('')..appendRight(0, 'void main() {}');
      final insertedMap = inserted.generateSourceMap(
        source: 'gen.dart',
        includeContent: false,
      );
      expect(insertedMap.sources, equals(<String>['gen.dart']));
      expect(insertedMap.sourcesContent, isNull);

      final deletedAll = SpanEditor('abc')..overwrite(0, 3, '');
      final deletedMap = deletedAll.generateSourceMap(source: 'del.dart');
      expect(deletedMap.sources, equals(<String>['del.dart']));
      expect(deletedAll.toString(), equals(''));
    });
  });

  group('kiri_check PBT invariants', () {
    test('non-overlapping edits commute and produce identical output/maps', () {
      final rng = math.Random(42);
      for (var trial = 0; trial < 100; trial++) {
        final len = 20 + rng.nextInt(40);
        final source = List<String>.generate(
          len,
          (int i) => String.fromCharCode(97 + (i % 26)),
        ).join();

        // Generate sorted disjoint slots for overwrites and boundary inserts.
        final points = <int>{0, len};
        while (points.length < 8) {
          points.add(rng.nextInt(len + 1));
        }
        final sorted = points.toList()..sort();

        final ops = <void Function(SpanEditor)>[];
        for (var i = 0; i + 1 < sorted.length; i += 2) {
          final start = sorted[i];
          final end = sorted[i + 1];
          if (start < end && rng.nextBool()) {
            final repl = 'R${i}_${rng.nextInt(100)}';
            ops.add((SpanEditor e) => e.overwrite(start, end, repl));
          } else {
            final text = 'I$i';
            ops.add((SpanEditor e) => e.appendRight(start, text));
          }
        }

        final forward = SpanEditor(source);
        for (final op in ops) {
          op(forward);
        }

        final shuffled = List<void Function(SpanEditor)>.of(ops)..shuffle(rng);
        final permuted = SpanEditor(source);
        for (final op in shuffled) {
          op(permuted);
        }

        expect(permuted.toString(), equals(forward.toString()));
        expect(permuted.overwrittenRanges, equals(forward.overwrittenRanges));
        for (final p in sorted) {
          expect(permuted.mapOffset(p), equals(forward.mapOffset(p)));
        }
      }
    });

    property('nested appendRight/prependLeft wraps preserve inner substring and length formula', () {
      forAll(
        combine4(
          string(minLength: 4, maxLength: 30),
          integer(min: 0, max: 100),
          integer(min: 0, max: 100),
          list(
            combine2(
              string(minLength: 1, maxLength: 6),
              string(minLength: 1, maxLength: 6),
            ),
            minLength: 1,
            maxLength: 5,
          ),
        ),
        ((String, int, int, List<(String, String)>) data) {
          final (source, rawA, rawB, wrappers) = data;
          final a = rawA % (source.length + 1);
          final b = rawB % (source.length + 1);
          final start = math.min(a, b);
          final end = math.max(a, b);
          final inner = source.substring(start, end);

          final editor = SpanEditor(source);
          var insertedLen = 0;
          for (final (pre, suf) in wrappers) {
            editor
              ..appendRight(start, pre)
              ..prependLeft(end, suf);
            insertedLen += pre.length + suf.length;
          }

          final out = editor.toString();
          expect(out.length, equals(source.length + insertedLen));

          final expectedPrefix = wrappers.map((w) => w.$1).join();
          final expectedSuffix = wrappers.reversed.map((w) => w.$2).join();
          final wrappedInner = '$expectedPrefix$inner$expectedSuffix';

          final mappedStart = editor.mapOffset(start);
          final mappedEnd = editor.mapOffset(end);
          if (start == end) {
            expect(
              out.substring(mappedStart.before, mappedStart.after),
              equals('$expectedSuffix$expectedPrefix'),
            );
          } else {
            expect(
              out.substring(mappedStart.after, mappedEnd.before),
              equals(inner),
            );
            expect(
              out.substring(mappedStart.before, mappedEnd.after),
              equals(wrappedInner),
            );
          }
        },
        maxExamples: 150,
      );
    });
  });
}
