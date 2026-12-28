import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/diff.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

String _d(List<String> lines) => '${lines.join('\n')}\n';

FileDiff _single(String text) {
  final files = parseUnifiedDiff(text);
  expect(files, hasLength(1));
  return files.first;
}

FileDiff _hunkFile(String header, List<String> body) =>
    _single(_d(<String>['--- a/f.ts', '+++ b/f.ts', header, ...body]));

Mutant _mutant(
  String file,
  Range range,
  Range scopeRange, {
  String key = 'k',
}) => Mutant(
  key: key,
  file: file,
  mutator: 'ArithmeticOperator',
  range: range,
  location: const Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  ),
  original: '+',
  replacement: '-',
  scope: Scope(
    id: 'fn',
    hash: 'h',
    range: scopeRange,
    location: const Location(
      start: Position(line: 1, column: 0),
      end: Position(line: 10, column: 1),
    ),
  ),
);

String _cQuoteGitPath(String path) {
  final bytes = utf8.encode(path);
  final out = StringBuffer('"');
  for (final byte in bytes) {
    switch (byte) {
      case 7:
        out.write(r'\a');
      case 8:
        out.write(r'\b');
      case 9:
        out.write(r'\t');
      case 10:
        out.write(r'\n');
      case 11:
        out.write(r'\v');
      case 12:
        out.write(r'\f');
      case 13:
        out.write(r'\r');
      case 34:
        out.write(r'\"');
      case 92:
        out.write(r'\\');
      default:
        if (byte < 0x20 || byte >= 0x7F) {
          out.write('\\${byte.toRadixString(8).padLeft(3, '0')}');
        } else {
          out.writeCharCode(byte);
        }
    }
  }
  out.write('"');
  return out.toString();
}

String _buildSyntheticUnifiedDiff(
  List<String> oldLines,
  List<String> newLines, {
  int context = 1,
}) {
  final m = oldLines.length;
  final n = newLines.length;
  final dp = List<List<int>>.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      if (oldLines[i] == newLines[j]) {
        dp[i][j] = dp[i + 1][j + 1] + 1;
      } else {
        dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
      }
    }
  }

  final ops = <({String kind, String text, int oldIdx, int newIdx})>[];
  var i = 0;
  var j = 0;
  while (i < m && j < n) {
    if (oldLines[i] == newLines[j]) {
      ops.add((kind: ' ', text: oldLines[i], oldIdx: i, newIdx: j));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      ops.add((kind: '-', text: oldLines[i], oldIdx: i, newIdx: j));
      i++;
    } else {
      ops.add((kind: '+', text: newLines[j], oldIdx: i, newIdx: j));
      j++;
    }
  }
  while (i < m) {
    ops.add((kind: '-', text: oldLines[i], oldIdx: i, newIdx: j));
    i++;
  }
  while (j < n) {
    ops.add((kind: '+', text: newLines[j], oldIdx: i, newIdx: j));
    j++;
  }

  final changeIndices = <int>[
    for (var k = 0; k < ops.length; k++)
      if (ops[k].kind != ' ') k,
  ];
  if (changeIndices.isEmpty) {
    return 'diff --git a/file.dart b/file.dart\n--- a/file.dart\n+++ b/file.dart\n';
  }

  final groups = <(int, int)>[];
  var start = (changeIndices.first - context).clamp(0, ops.length);
  var end = (changeIndices.first + context + 1).clamp(0, ops.length);
  for (var idx = 1; idx < changeIndices.length; idx++) {
    final c = changeIndices[idx];
    final nextStart = (c - context).clamp(0, ops.length);
    final nextEnd = (c + context + 1).clamp(0, ops.length);
    if (nextStart <= end) {
      end = nextEnd;
    } else {
      groups.add((start, end));
      start = nextStart;
      end = nextEnd;
    }
  }
  groups.add((start, end));

  final buf = StringBuffer()
    ..writeln('diff --git a/file.dart b/file.dart')
    ..writeln('--- a/file.dart')
    ..writeln('+++ b/file.dart');

  for (final (gStart, gEnd) in groups) {
    final slice = ops.sublist(gStart, gEnd);
    var oldCount = 0;
    var newCount = 0;
    for (final op in slice) {
      if (op.kind == ' ') {
        oldCount++;
        newCount++;
      } else if (op.kind == '-') {
        oldCount++;
      } else {
        newCount++;
      }
    }
    final first = slice.first;
    final oldStart = oldCount == 0 ? first.oldIdx : first.oldIdx + 1;
    final newStart = newCount == 0 ? first.newIdx : first.newIdx + 1;
    buf.writeln('@@ -$oldStart,$oldCount +$newStart,$newCount @@');
    for (final op in slice) {
      buf.writeln('${op.kind}${op.text}');
    }
  }

  return buf.toString();
}

void main() {
  group('Golden parity: diff_vectors.json', () {
    final raw = jsonDecode(
      File('test/fixtures/golden/diff_vectors.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final diffCases = (raw['diffCases']! as List<Object?>)
        .cast<Map<String, Object?>>();
    final lineRangeCases = (raw['lineRangeCases']! as List<Object?>)
        .cast<Map<String, Object?>>();

    test('all diffCases match parseUnifiedDiff and changedLines', () {
      expect(diffCases, isNotEmpty);
      for (final c in diffCases) {
        final name = c['name']! as String;
        final diff = c['diff']! as String;
        final expectedFiles = (c['expectedFiles']! as List<Object?>)
            .map((Object? e) => FileDiff.fromJson(e! as Map<String, Object?>))
            .toList();
        final expectedChanged = (c['expectedChangedLines']! as List<Object?>)
            .map(
              (Object? list) => (list! as List<Object?>)
                  .map((Object? n) => (n! as num).toInt())
                  .toList(),
            )
            .toList();

        final actualFiles = parseUnifiedDiff(diff);
        expect(actualFiles, equals(expectedFiles), reason: 'case: $name');
        expect(
          actualFiles.map(changedLines).toList(),
          equals(expectedChanged),
          reason: 'changedLines case: $name',
        );
      }
    });

    test('all lineRangeCases match lineRanges', () {
      expect(lineRangeCases, isNotEmpty);
      for (final c in lineRangeCases) {
        final name = c['name']! as String;
        final source = c['source']! as String;
        final lines = (c['lines']! as List<Object?>)
            .map((Object? n) => (n! as num).toInt())
            .toList();
        final expectedRanges = (c['expectedRanges']! as List<Object?>)
            .map((Object? e) => Range.fromJson(e! as Map<String, Object?>))
            .toList();

        expect(
          lineRanges(source, lines),
          equals(expectedRanges),
          reason: 'lineRange case: $name',
        );
      }
    });
  });

  // All 47 upstream packages/core/test/diff.test.ts scenarios.
  group('Upstream diff.test.ts parity: parseUnifiedDiff', () {
    test('1. parses a git diff with a/ b/ prefixes and hunk lines', () {
      final f = _single(
        _d(<String>[
          'diff --git a/src/x.ts b/src/x.ts',
          'index 83db48f..bf269f4 100644',
          '--- a/src/x.ts',
          '+++ b/src/x.ts',
          '@@ -1,3 +1,3 @@ function foo() {',
          ' a',
          '-b',
          '+B',
          ' c',
        ]),
      );
      expect(
        f,
        equals(
          FileDiff(
            oldPath: 'src/x.ts',
            newPath: 'src/x.ts',
            binary: false,
            hunks: <DiffHunk>[
              DiffHunk(
                oldStart: 1,
                oldLines: 3,
                newStart: 1,
                newLines: 3,
                lines: <String>[' a', '-b', '+B', ' c'],
              ),
            ],
          ),
        ),
      );
    });

    test('2. defaults omitted hunk counts to 1', () {
      final f = _hunkFile('@@ -5 +5 @@', <String>['-x', '+y']);
      expect(f.hunks[0].oldStart, equals(5));
      expect(f.hunks[0].oldLines, equals(1));
      expect(f.hunks[0].newStart, equals(5));
      expect(f.hunks[0].newLines, equals(1));
    });

    test('3. keeps hunk lines that look like file headers (--- / +++ inside a hunk)', () {
      final f = _hunkFile('@@ -1 +1 @@', <String>['--- old', '+++ new']);
      expect(f.hunks[0].lines, equals(<String>['--- old', '+++ new']));
    });

    test(r'4. drops "\ No newline at end of file" markers', () {
      final f = _hunkFile('@@ -1 +1 @@', <String>[
        '-a',
        r'\ No newline at end of file',
        '+b',
        r'\ No newline at end of file',
      ]);
      expect(f.hunks[0].lines, equals(<String>['-a', '+b']));
    });

    test(
      '5. treats a bare empty line inside a hunk as an empty context line',
      () {
        final f = _hunkFile('@@ -1,3 +1,3 @@', <String>[' a', '', '-b', '+c']);
        expect(f.hunks[0].lines, equals(<String>[' a', ' ', '-b', '+c']));
      },
    );

    test('6. parses multiple hunks and multiple files', () {
      final files = parseUnifiedDiff(
        _d(<String>[
          'diff --git a/a.ts b/a.ts',
          '--- a/a.ts',
          '+++ b/a.ts',
          '@@ -1 +1 @@',
          '-1',
          '+2',
          '@@ -10 +10,2 @@',
          ' x',
          '+y',
          'diff --git a/b.ts b/b.ts',
          '--- a/b.ts',
          '+++ b/b.ts',
          '@@ -3 +3 @@',
          '-p',
          '+q',
        ]),
      );
      expect(
        files.map((FileDiff f) => (f.newPath, f.hunks.length)).toList(),
        equals(<(String?, int)>[('a.ts', 2), ('b.ts', 1)]),
      );
    });

    test('7. handles new files (/dev/null old side)', () {
      final f = _single(
        _d(<String>[
          'diff --git a/n.ts b/n.ts',
          'new file mode 100644',
          'index 0000000..e69de29',
          '--- /dev/null',
          '+++ b/n.ts',
          '@@ -0,0 +1,2 @@',
          '+a',
          '+b',
        ]),
      );
      expect(f.oldPath, isNull);
      expect(f.newPath, equals('n.ts'));
    });

    test(
      '8. handles empty new files with no hunks (path from diff --git header)',
      () {
        final f = _single(
          _d(<String>[
            'diff --git a/empty.ts b/empty.ts',
            'new file mode 100644',
            'index 0000000..e69de29',
          ]),
        );
        expect(
          f,
          equals(
            FileDiff(
              oldPath: null,
              newPath: 'empty.ts',
              hunks: const <DiffHunk>[],
              binary: false,
            ),
          ),
        );
      },
    );

    test('9. handles deleted files (/dev/null new side)', () {
      final f = _single(
        _d(<String>[
          'diff --git a/gone.ts b/gone.ts',
          'deleted file mode 100644',
          '--- a/gone.ts',
          '+++ /dev/null',
          '@@ -1 +0,0 @@',
          '-x',
        ]),
      );
      expect(f.oldPath, equals('gone.ts'));
      expect(f.newPath, isNull);
    });

    test('10. handles pure renames without hunks', () {
      final f = _single(
        _d(<String>[
          'diff --git a/old/x.ts b/new/x.ts',
          'similarity index 100%',
          'rename from old/x.ts',
          'rename to new/x.ts',
        ]),
      );
      expect(
        f,
        equals(
          FileDiff(
            oldPath: 'old/x.ts',
            newPath: 'new/x.ts',
            hunks: const <DiffHunk>[],
            binary: false,
          ),
        ),
      );
    });

    test('11. handles renames with modifications', () {
      final f = _single(
        _d(<String>[
          'diff --git a/o.ts b/n.ts',
          'similarity index 90%',
          'rename from o.ts',
          'rename to n.ts',
          'index 1..2 100644',
          '--- a/o.ts',
          '+++ b/n.ts',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((
        f.oldPath,
        f.newPath,
        f.hunks.length,
      ), equals(('o.ts', 'n.ts', 1)));
    });

    test('12. marks binary files', () {
      final f = _single(
        _d(<String>[
          'diff --git a/img.png b/img.png',
          'index 1..2 100644',
          'Binary files a/img.png and b/img.png differ',
        ]),
      );
      expect(
        f,
        equals(
          FileDiff(
            oldPath: 'img.png',
            newPath: 'img.png',
            hunks: const <DiffHunk>[],
            binary: true,
          ),
        ),
      );
    });

    test('13. marks added binary files', () {
      final f = _single(
        _d(<String>[
          'diff --git a/img.png b/img.png',
          'new file mode 100644',
          'Binary files /dev/null and b/img.png differ',
        ]),
      );
      expect((f.oldPath, f.newPath, f.binary), equals((null, 'img.png', true)));
    });

    test(
      '14. supports --no-prefix output without stripping real directories',
      () {
        final f = _single(
          _d(<String>[
            'diff --git src/a.ts src/a.ts',
            '--- src/a.ts',
            '+++ src/a.ts',
            '@@ -1 +1 @@',
            '-a',
            '+b',
          ]),
        );
        expect((f.oldPath, f.newPath), equals(('src/a.ts', 'src/a.ts')));
      },
    );

    test('15. strips when both sides carry a mnemonic-looking segment', () {
      final f = _single(
        _d(<String>[
          'diff --git a/x.ts a/x.ts',
          '--- a/x.ts',
          '+++ a/x.ts',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect(f.newPath, equals('x.ts'));
    });

    test('16. keeps paths whose leading segment is not a mnemonic prefix on both sides', () {
      final f = _single(
        _d(<String>[
          'diff --git src/a.ts b/src/a.ts',
          '--- src/a.ts',
          '+++ b/src/a.ts',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((f.oldPath, f.newPath), equals(('src/a.ts', 'b/src/a.ts')));
    });

    test('17. strips mnemonic prefixes (i/ w/ c/ o/)', () {
      final f = _single(
        _d(<String>[
          'diff --git i/x.ts w/x.ts',
          '--- i/x.ts',
          '+++ w/x.ts',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((f.oldPath, f.newPath), equals(('x.ts', 'x.ts')));
    });

    test('18. parses plain unified diffs (no diff --git) with timestamps', () {
      final f = _single(
        _d(<String>[
          '--- a/x.ts\t2024-01-01 00:00:00',
          '+++ b/x.ts\t2024-01-02 00:00:00',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((f.oldPath, f.newPath), equals(('x.ts', 'x.ts')));
    });

    test('19. accepts CRLF input', () {
      final text = <String>[
        'diff --git a/x.ts b/x.ts',
        '--- a/x.ts',
        '+++ b/x.ts',
        '@@ -1,2 +1,2 @@',
        ' a',
        '-b',
        '+c',
        '',
      ].join('\r\n');
      final f = _single(text);
      expect(f.newPath, equals('x.ts'));
      expect(f.hunks[0].lines, equals(<String>[' a', '-b', '+c']));
    });

    test('20. handles paths with spaces (git appends a trailing tab)', () {
      final f = _single(
        _d(<String>[
          'diff --git a/my dir/x y.ts b/my dir/x y.ts',
          '--- a/my dir/x y.ts\t',
          '+++ b/my dir/x y.ts\t',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((
        f.oldPath,
        f.newPath,
      ), equals(('my dir/x y.ts', 'my dir/x y.ts')));
    });

    test('21. handles paths with spaces in a header-only diff', () {
      final f = _single(
        _d(<String>[
          'diff --git a/my dir/e f.ts b/my dir/e f.ts',
          'new file mode 100644',
          'index 0000000..e69de29',
        ]),
      );
      expect(f.newPath, equals('my dir/e f.ts'));
    });

    test('22. unquotes C-style quoted paths', () {
      final f = _single(
        _d(<String>[
          'diff --git "a/t\\tab.ts" "b/\\346\\227\\245.ts"',
          '--- "a/t\\tab.ts"',
          '+++ "b/\\346\\227\\245.ts"',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((f.oldPath, f.newPath), equals(('t\tab.ts', '日.ts')));
    });

    test('23. does not read the trailing newline as a context line of a truncated hunk', () {
      final f = _hunkFile('@@ -1,3 +1,3 @@', <String>[' a', '-b', '+c']);
      expect(f.hunks[0].lines, equals(<String>[' a', '-b', '+c']));
    });

    test('24. returns [] for empty input', () {
      expect(parseUnifiedDiff(''), isEmpty);
    });
  });

  group('Upstream diff.test.ts parity: changedLines', () {
    test('25. single-line insert at i -> [i]', () {
      expect(
        changedLines(_hunkFile('@@ -1,2 +1,3 @@', <String>[' a', '+X', ' b'])),
        equals(<int>[2]),
      );
    });

    test('26. single-line delete before new line i -> [i-1, i]', () {
      expect(
        changedLines(_hunkFile('@@ -1,3 +1,2 @@', <String>[' a', '-X', ' b'])),
        equals(<int>[1, 2]),
      );
    });

    test('27. delete at file start -> [1] (line 0 is dropped)', () {
      expect(
        changedLines(_hunkFile('@@ -1,2 +1,1 @@', <String>['-X', ' a'])),
        equals(<int>[1]),
      );
    });

    test('28. delete at file end -> [last] only (no following line)', () {
      expect(
        changedLines(_hunkFile('@@ -1,2 +1,1 @@', <String>[' a', '-X'])),
        equals(<int>[1]),
      );
    });

    test('29. replace at i -> [i-1, i, i+1]: afterDelete survives insert and marks next context', () {
      expect(
        changedLines(
          _hunkFile('@@ -1,3 +1,3 @@', <String>[' a', '-b', '+B', ' c']),
        ),
        equals(<int>[1, 2, 3]),
      );
    });

    test('30. multi-line replace marks line before, all inserts, and next context line', () {
      expect(
        changedLines(
          _hunkFile('@@ -1,4 +1,4 @@', <String>[
            ' a',
            '-b',
            '-c',
            '+B',
            '+C',
            ' d',
          ]),
        ),
        equals(<int>[1, 2, 3, 4]),
      );
    });

    test('31. insert followed by context does not mark the context line', () {
      expect(
        changedLines(
          _hunkFile('@@ -1,3 +1,4 @@', <String>[' a', '+X', ' b', ' c']),
        ),
        equals(<int>[2]),
      );
    });

    test('32. pure-delete hunk with zero new lines uses newStart as the line before', () {
      expect(
        changedLines(_hunkFile('@@ -3,1 +2,0 @@', <String>['-X'])),
        equals(<int>[2]),
      );
    });

    test('33. whole-file delete yields nothing', () {
      expect(
        changedLines(_hunkFile('@@ -1,2 +0,0 @@', <String>['-a', '-b'])),
        isEmpty,
      );
    });

    test('34. new file marks every line', () {
      expect(
        changedLines(_hunkFile('@@ -0,0 +1,3 @@', <String>['+a', '+b', '+c'])),
        equals(<int>[1, 2, 3]),
      );
    });

    test('35. merges multiple hunks into a sorted unique list', () {
      final f = _single(
        _d(<String>[
          '--- a/f',
          '+++ b/f',
          '@@ -10,2 +10,2 @@',
          '-x',
          '+y',
          ' z',
          '@@ -1,2 +1,2 @@',
          ' a',
          '-b',
          '+c',
        ]),
      );
      expect(changedLines(f), equals(<int>[1, 2, 9, 10, 11]));
    });

    test('36. is empty for renames and binaries', () {
      expect(
        changedLines(
          FileDiff(
            oldPath: 'a',
            newPath: 'b',
            hunks: const <DiffHunk>[],
            binary: false,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('Upstream diff.test.ts parity: lineRanges', () {
    const src = 'ab\ncde\n\nfg';

    test('37. counts supplementary characters as two UTF-16 units', () {
      expect(
        lineRanges('🌙\r\n月', <int>[2]),
        equals(const <Range>[Range(start: 4, end: 5)]),
      );
    });

    test('38. maps a single line to [start, end) excluding the newline', () {
      expect(
        lineRanges(src, <int>[2]),
        equals(const <Range>[Range(start: 3, end: 6)]),
      );
    });

    test('39. merges adjacent lines across the newline', () {
      expect(
        lineRanges(src, <int>[1, 2]),
        equals(const <Range>[Range(start: 0, end: 6)]),
      );
    });

    test('40. keeps non-adjacent lines separate and sorts/dedupes input', () {
      expect(
        lineRanges(src, <int>[4, 1, 1]),
        equals(const <Range>[
          Range(start: 0, end: 2),
          Range(start: 8, end: 10),
        ]),
      );
    });

    test('41. gives an empty line a zero-length range', () {
      expect(
        lineRanges(src, <int>[3]),
        equals(const <Range>[Range(start: 7, end: 7)]),
      );
    });

    test('42. excludes \\r of CRLF line endings', () {
      expect(
        lineRanges('ab\r\ncd\r\n', <int>[1, 2]),
        equals(const <Range>[Range(start: 0, end: 6)]),
      );
    });

    test('43. ignores out-of-range line numbers', () {
      expect(lineRanges(src, <int>[0, 99]), isEmpty);
    });
  });

  group('Upstream diff.test.ts parity: selectMutants', () {
    const fn = Range(start: 0, end: 100);
    final changed = <String, List<Range>>{
      'x.ts': const <Range>[Range(start: 10, end: 20)],
    };

    test('44. node mode keeps mutants intersecting a changed range', () {
      final inside = _mutant('x.ts', const Range(start: 15, end: 16), fn);
      final overlapping = _mutant('x.ts', const Range(start: 5, end: 11), fn);
      final touchingBefore = _mutant(
        'x.ts',
        const Range(start: 5, end: 10),
        fn,
      );
      final touchingAfter = _mutant(
        'x.ts',
        const Range(start: 20, end: 25),
        fn,
      );
      expect(
        selectMutants(
          <Mutant>[inside, overlapping, touchingBefore, touchingAfter],
          changed,
          SelectMode.node,
        ),
        equals(<Mutant>[inside, overlapping]),
      );
    });

    test('45. node mode ignores mutants of other files', () {
      expect(
        selectMutants(
          <Mutant>[_mutant('y.ts', const Range(start: 15, end: 16), fn)],
          changed,
          SelectMode.node,
        ),
        isEmpty,
      );
    });

    test(
      '46. zero-length changed range counts when within [start, end] of mutant',
      () {
        final point = <String, List<Range>>{
          'x.ts': const <Range>[Range(start: 10, end: 10)],
        };
        final atEnd = _mutant('x.ts', const Range(start: 5, end: 10), fn);
        final atStart = _mutant('x.ts', const Range(start: 10, end: 12), fn);
        final outside = _mutant('x.ts', const Range(start: 11, end: 12), fn);
        expect(
          selectMutants(
            <Mutant>[atEnd, atStart, outside],
            point,
            SelectMode.node,
          ),
          equals(<Mutant>[atEnd, atStart]),
        );
      },
    );

    test(
      '47. scope mode selects every mutant whose enclosing scope intersects',
      () {
        final sig = <String, List<Range>>{
          'x.ts': const <Range>[Range(start: 0, end: 5)],
        };
        final a = _mutant('x.ts', const Range(start: 50, end: 51), fn);
        final b = _mutant(
          'x.ts',
          const Range(start: 150, end: 151),
          const Range(start: 120, end: 200),
        );
        expect(selectMutants(<Mutant>[a, b], sig, SelectMode.node), isEmpty);
        expect(
          selectMutants(<Mutant>[a, b], sig, SelectMode.scope),
          equals(<Mutant>[a]),
        );
      },
    );
  });

  group('Dart contracts, edge cases & mutant coverage', () {
    test('DiffHunk equality, hashCode, JSON round-trip, and toString', () {
      final h1 = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final h2 = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final diffOldStart = DiffHunk(
        oldStart: 2,
        oldLines: 2,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final diffOldLines = DiffHunk(
        oldStart: 1,
        oldLines: 3,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final diffNewStart = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 4,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final diffNewLines = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 3,
        newLines: 5,
        lines: <String>[' a', '-b', '+c', '+d'],
      );
      final diffLinesLen = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c'],
      );
      final diffLinesContent = DiffHunk(
        oldStart: 1,
        oldLines: 2,
        newStart: 3,
        newLines: 4,
        lines: <String>[' a', '-b', '+c', '+e'],
      );

      expect(h1, equals(h1));
      expect(h1, equals(h2));
      expect(h1.hashCode, equals(h2.hashCode));
      expect(h1, isNot(equals(diffOldStart)));
      expect(h1, isNot(equals(diffOldLines)));
      expect(h1, isNot(equals(diffNewStart)));
      expect(h1, isNot(equals(diffNewLines)));
      expect(h1, isNot(equals(diffLinesLen)));
      expect(h1, isNot(equals(diffLinesContent)));
      expect(h1, isNot(equals('not-a-hunk')));
      expect(DiffHunk.fromJson(h1.toJson()), equals(h1));
      expect(h1.toString(), contains('@@ -1,2 +3,4 @@'));
      expect(() => h1.lines.add('x'), throwsUnsupportedError);
    });

    test('FileDiff equality, hashCode, JSON round-trip, and toString', () {
      final hunk = DiffHunk(
        oldStart: 1,
        oldLines: 1,
        newStart: 1,
        newLines: 1,
        lines: <String>['-a', '+b'],
      );
      final f1 = FileDiff(
        oldPath: 'a.dart',
        newPath: 'b.dart',
        hunks: <DiffHunk>[hunk],
        binary: false,
      );
      final f2 = FileDiff(
        oldPath: 'a.dart',
        newPath: 'b.dart',
        hunks: <DiffHunk>[hunk],
        binary: false,
      );
      final diffOld = FileDiff(
        oldPath: 'x.dart',
        newPath: 'b.dart',
        hunks: <DiffHunk>[hunk],
        binary: false,
      );
      final diffNew = FileDiff(
        oldPath: 'a.dart',
        newPath: 'y.dart',
        hunks: <DiffHunk>[hunk],
        binary: false,
      );
      final diffBin = FileDiff(
        oldPath: 'a.dart',
        newPath: 'b.dart',
        hunks: <DiffHunk>[hunk],
        binary: true,
      );
      final diffHunks = FileDiff(
        oldPath: 'a.dart',
        newPath: 'b.dart',
        hunks: const <DiffHunk>[],
        binary: false,
      );

      expect(f1, equals(f1));
      expect(f1, equals(f2));
      expect(f1.hashCode, equals(f2.hashCode));
      expect(f1, isNot(equals(diffOld)));
      expect(f1, isNot(equals(diffNew)));
      expect(f1, isNot(equals(diffBin)));
      expect(f1, isNot(equals(diffHunks)));
      expect(f1, isNot(equals('not-a-file-diff')));
      expect(FileDiff.fromJson(f1.toJson()), equals(f1));
      expect(f1.toString(), contains('oldPath: a.dart'));
      expect(() => f1.hunks.add(hunk), throwsUnsupportedError);
    });

    test('SelectMode JSON conversion and error handling', () {
      expect(SelectMode.fromJson('node'), equals(SelectMode.node));
      expect(SelectMode.fromJson('scope'), equals(SelectMode.scope));
      expect(SelectMode.node.toJson(), equals('node'));
      expect(SelectMode.scope.toJson(), equals('scope'));
      expect(() => SelectMode.fromJson('unknown'), throwsArgumentError);
    });

    test('unquoteGitPath handles all C escapes, octal boundaries, and malformed quotes', () {
      expect(unquoteGitPath('plain/path.dart'), equals('plain/path.dart'));
      expect(
        unquoteGitPath(r'"\a\b\t\n\v\f\r\"\\"'),
        equals('\x07\b\t\n\v\f\r"\\'),
      );
      // Octal triple at the exact end of string (index + 3 == body.length)
      expect(unquoteGitPath(r'"\346\227\245"'), equals('日'));
      // Unknown escape falls back to literal character; non-octal \089 and short \12 fall back
      expect(unquoteGitPath(r'"\x\089"'), equals('x089'));
      expect(unquoteGitPath(r'"\12"'), equals('12'));
      // Unclosed quote and trailing backslash
      expect(unquoteGitPath('"unclosed'), equals('unclosed'));
      expect(unquoteGitPath(r'"trail\'), equals('trail'));
      expect(unquoteGitPath('"'), equals(''));
    });

    test('git header edge cases: mixed quoting, unquoted space mismatch, binary patch, c/o prefixes', () {
      // Both quoted with spaces
      final bothQuoted = _single(
        _d(<String>[
          'diff --git "a/dir 1/f.dart" "b/dir 2/f.dart"',
          '--- "a/dir 1/f.dart"',
          '+++ "b/dir 2/f.dart"',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect((
        bothQuoted.oldPath,
        bothQuoted.newPath,
      ), equals(('dir 1/f.dart', 'dir 2/f.dart')));

      // First quoted, second unquoted
      final firstQuoted = _single(
        _d(<String>[
          'diff --git "a/dir 1/f.dart" b/f.dart',
          'new file mode 100644',
        ]),
      );
      expect((
        firstQuoted.oldPath,
        firstQuoted.newPath,
      ), equals((null, 'f.dart')));

      // First unquoted, second quoted
      final secondQuoted = _single(
        _d(<String>[
          'diff --git a/f.dart "b/dir 2/f.dart"',
          'deleted file mode 100644',
        ]),
      );
      expect((
        secondQuoted.oldPath,
        secondQuoted.newPath,
      ), equals(('f.dart', null)));

      // Unquoted spaces where sides differ and have no ---/+++ fallback
      final spaceMismatch = _single(
        _d(<String>[
          'diff --git a/dir one/a.dart b/dir two/b.dart',
          'new file mode 100644',
        ]),
      );
      expect((
        spaceMismatch.oldPath,
        spaceMismatch.newPath,
      ), equals((null, null)));

      // GIT binary patch without "Binary files ... differ"
      final binPatch = _single(
        _d(<String>[
          'diff --git c/a.bin o/a.bin',
          'GIT binary patch',
          'literal 0',
        ]),
      );
      expect(binPatch.binary, isTrue);
      expect((binPatch.oldPath, binPatch.newPath), equals(('a.bin', 'a.bin')));

      // Plain unified diff where one side is /dev/null and other has prefix
      final plainNew = _single(
        _d(<String>[
          '--- /dev/null',
          '+++ b/added.dart',
          '@@ -0,0 +1 @@',
          '+hi',
        ]),
      );
      expect((
        plainNew.oldPath,
        plainNew.newPath,
      ), equals((null, 'added.dart')));

      // Non-header noise before first diff is ignored
      final withPreamble = _single(
        _d(<String>[
          'commit abc123',
          'Author: test',
          '',
          'diff --git a/x.dart b/x.dart',
          '--- a/x.dart',
          '+++ b/x.dart',
          '@@ -1 +1 @@',
          '-a',
          '+b',
        ]),
      );
      expect(withPreamble.newPath, equals('x.dart'));

      // Rename whose real paths begin with mnemonic-looking dirs (a/, b/)
      final renameMnemonicDirs = _single(
        _d(<String>[
          'diff --git a/a/o.ts b/b/n.ts',
          'similarity index 100%',
          'rename from a/o.ts',
          'rename to b/n.ts',
        ]),
      );
      expect((
        renameMnemonicDirs.oldPath,
        renameMnemonicDirs.newPath,
      ), equals(('a/o.ts', 'b/n.ts')));

      // Partial rename headers fall back cleanly without crashing
      final partialFrom = _single(
        _d(<String>['diff --git a/o.ts b/n.ts', 'rename from o.ts']),
      );
      expect((
        partialFrom.oldPath,
        partialFrom.newPath,
      ), equals(('o.ts', 'n.ts')));
      final partialTo = _single(
        _d(<String>['diff --git a/o.ts b/n.ts', 'rename to n.ts']),
      );
      expect((partialTo.oldPath, partialTo.newPath), equals(('o.ts', 'n.ts')));
    });

    test('hunk boundary edge cases: blank line after complete hunk, asymmetric old/new completion', () {
      // Blank line between two hunks in the same file ensures oldLeft <= 0 && newLeft <= 0 breaks cleanly
      final twoHunksBlank = _single(
        _d(<String>[
          'diff --git a/x.dart b/x.dart',
          '--- a/x.dart',
          '+++ b/x.dart',
          '@@ -1,1 +1,1 @@',
          '-a',
          '+b',
          '',
          '@@ -5,1 +5,1 @@',
          '-c',
          '+d',
        ]),
      );
      expect(twoHunksBlank.hunks, hasLength(2));
      expect(twoHunksBlank.hunks[0].lines, equals(<String>['-a', '+b']));
      expect(twoHunksBlank.hunks[1].lines, equals(<String>['-c', '+d']));

      // oldLeft reaches 0 before newLeft reaches 0, and vice versa
      final asym = _single(
        _d(<String>[
          '--- a/x.dart',
          '+++ b/x.dart',
          '@@ -1,1 +1,3 @@',
          '-a',
          '+b',
          '+c',
          '+d',
          '@@ -10,3 +12,1 @@',
          '-x',
          '-y',
          '-z',
          '+w',
        ]),
      );
      expect(asym.hunks[0].lines, hasLength(4));
      expect(asym.hunks[1].lines, hasLength(4));

      // Truncated hunk without trailing newline hits end-of-lines cleanly
      final truncatedNoEol = _single(
        '--- a/f.ts\n+++ b/f.ts\n@@ -1,3 +1,3 @@\n a\n-b',
      );
      expect(truncatedNoEol.hunks[0].lines, equals(<String>[' a', '-b']));
    });

    test('lineRanges empty first CRLF line and selectMutants zero-length mutant target', () {
      // Empty first line with CRLF: starts = [0, 2], next == 2 checks next >= 2 boundary
      expect(
        lineRanges('\r\nab', <int>[1]),
        equals(const <Range>[Range(start: 0, end: 0)]),
      );
      // Last line ending at EOF without newline
      expect(
        lineRanges('a\nb', <int>[2]),
        equals(const <Range>[Range(start: 2, end: 3)]),
      );
      // Zero-length mutant target intersecting non-empty changed range
      final changed = <String, List<Range>>{
        'x.dart': const <Range>[Range(start: 10, end: 20)],
      };
      final atStart = _mutant(
        'x.dart',
        const Range(start: 10, end: 10),
        const Range(start: 0, end: 30),
      );
      final atEnd = _mutant(
        'x.dart',
        const Range(start: 20, end: 20),
        const Range(start: 0, end: 30),
      );
      final before = _mutant(
        'x.dart',
        const Range(start: 9, end: 9),
        const Range(start: 0, end: 30),
      );
      final after = _mutant(
        'x.dart',
        const Range(start: 21, end: 21),
        const Range(start: 0, end: 30),
      );
      expect(
        selectMutants(
          <Mutant>[atStart, atEnd, before, after],
          changed,
          SelectMode.node,
        ),
        equals(<Mutant>[atStart, atEnd]),
      );
    });
  });

  group('Formal postcondition assertions', () {
    test('hunk lineAccounting satisfies oldLeft == 0 && newLeft == 0 on all well-formed hunks', () {
      final raw = jsonDecode(
        File('test/fixtures/golden/diff_vectors.json').readAsStringSync(),
      ) as Map<String, Object?>;
      final diffCases = (raw['diffCases']! as List<Object?>)
          .cast<Map<String, Object?>>();

      for (final c in diffCases) {
        final name = c['name']! as String;
        if (name == 'truncated-hunk-trailing-newline') {
          final files = parseUnifiedDiff(c['diff']! as String);
          final acc = files.single.hunks.single.lineAccounting;
          expect(acc.oldLeft, equals(1));
          expect(acc.newLeft, equals(1));
          continue;
        }
        final files = parseUnifiedDiff(c['diff']! as String);
        for (final f in files) {
          for (final h in f.hunks) {
            final acc = h.lineAccounting;
            expect(acc.oldLeft, equals(0), reason: 'oldLeft in $name');
            expect(acc.newLeft, equals(0), reason: 'newLeft in $name');
          }
        }
      }
    });

    test('C-quoted UTF-8 unquoting preserves valid UTF-8 and handles malformed byte sequences safely', () {
      const samples = <String>[
        'simple.dart',
        'dir/with spaces/file.dart',
        '日本語/テスト.dart',
        'emoji/🌙_🚀_file.dart',
        'escapes/a\x07b\bc\td\ne\vf\fg\rh"i\\j.dart',
      ];
      for (final sample in samples) {
        final quoted = _cQuoteGitPath(sample);
        expect(unquoteGitPath(quoted), equals(sample));
        // Also when embedded in a diff --git header
        final f = _single(
          _d(<String>[
            'diff --git ${_cQuoteGitPath('a/$sample')} ${_cQuoteGitPath('b/$sample')}',
            '--- ${_cQuoteGitPath('a/$sample')}',
            '+++ ${_cQuoteGitPath('b/$sample')}',
            '@@ -1 +1 @@',
            '-a',
            '+b',
          ]),
        );
        expect(f.oldPath, equals(sample));
        expect(f.newPath, equals(sample));
      }

      // Invalid UTF-8 octal bytes (0xFF 0xFE) do not throw and replace cleanly
      final decoded = unquoteGitPath(r'"\377\376.dart"');
      expect(decoded, endsWith('.dart'));
      expect(decoded, contains('\uFFFD'));
    });
  });

  group('kiri_check PBT invariants', () {
    final lineTokenArb = constantFrom(const <String>[
      'a',
      'b',
      'c',
      'd',
      'x',
      'y',
      '',
      '🌙',
    ]);
    final lineListArb = list(lineTokenArb, maxLength: 16);
    final contextArb = constantFrom(const <int>[0, 1, 2]);

    property('synthetic unified diff (oldText, newText) -> sorted deduplicated changedLines in 1..newLineCount and zero hunk accounting remainder', () {
      forAll(combine3(lineListArb, lineListArb, contextArb), (
        (List<String>, List<String>, int) tuple,
      ) {
        final (oldLines, newLines, context) = tuple;
        final diffText = _buildSyntheticUnifiedDiff(
          oldLines,
          newLines,
          context: context,
        );
        final files = parseUnifiedDiff(diffText);
        expect(files, hasLength(1));
        final file = files.single;

        for (final hunk in file.hunks) {
          final acc = hunk.lineAccounting;
          expect(acc.oldLeft, equals(0));
          expect(acc.newLeft, equals(0));
        }

        final changed = changedLines(file);
        for (var i = 0; i < changed.length; i++) {
          expect(changed[i], greaterThanOrEqualTo(1));
          expect(changed[i], lessThanOrEqualTo(newLines.length));
          if (i > 0) {
            expect(changed[i], greaterThan(changed[i - 1]));
          }
        }
      }, maxExamples: 120);
    });

    final textLineArb = constantFrom(const <String>[
      'ab',
      'cde',
      '',
      '🌙',
      '月火',
      'xyz',
    ]);
    final lineEndingArb = constantFrom(const <String>['\n', '\r\n']);

    property('lineRanges produces merged non-overlapping sorted ranges bounded by source.length', () {
      forAll(
        combine3(
          list(textLineArb, minLength: 1, maxLength: 10),
          lineEndingArb,
          list(integer(min: -2, max: 14), maxLength: 12),
        ),
        ((List<String>, String, List<int>) tuple) {
          final (textLines, sep, rawLineNumbers) = tuple;
          final source = textLines.join(sep);
          final ranges = lineRanges(source, rawLineNumbers);

          for (var i = 0; i < ranges.length; i++) {
            final r = ranges[i];
            expect(r.start, greaterThanOrEqualTo(0));
            expect(r.end, greaterThanOrEqualTo(r.start));
            expect(r.end, lessThanOrEqualTo(source.length));
            if (i > 0) {
              // Non-adjacent lines: at least a separator separates previous end and next start
              expect(r.start, greaterThan(ranges[i - 1].end));
            }
            // Every range starts at 0 or right after '\n' and ends at source.length,
            // before '\n', or before '\r\n'.
            if (r.start > 0) {
              expect(source[r.start - 1], equals('\n'));
            }
            if (r.end < source.length) {
              expect(
                source[r.end] == '\n' ||
                    (source[r.end] == '\r' &&
                        r.end + 1 < source.length &&
                        source[r.end + 1] == '\n'),
                isTrue,
              );
            }
          }
        },
        maxExamples: 120,
      );
    });

    final rangePairArb =
        combine4(
          integer(min: 0, max: 80),
          integer(min: 0, max: 20),
          integer(min: 1, max: 20),
          integer(min: 0, max: 20),
        ).map(((int, int, int, int) t) {
          final scopeStart = t.$1;
          final nodeOffset = t.$2;
          final nodeLen = t.$3;
          final tailLen = t.$4;
          final nodeRange = Range(
            start: scopeStart + nodeOffset,
            end: scopeStart + nodeOffset + nodeLen,
          );
          final scopeRange = Range(
            start: scopeStart,
            end: nodeRange.end + tailLen,
          );
          return (nodeRange, scopeRange);
        });

    final changedRangesArb = list(
      combine2(
        integer(min: 0, max: 120),
        integer(min: 0, max: 25),
      ).map(((int, int) t) => Range(start: t.$1, end: t.$1 + t.$2)),
      maxLength: 5,
    );

    property('selectMutants(..., node) is a subset of selectMutants(..., scope) whenever node <= scope', () {
      forAll(combine2(list(rangePairArb, maxLength: 10), changedRangesArb), (
        (List<(Range, Range)>, List<Range>) tuple,
      ) {
        final (pairs, changedList) = tuple;
        final mutants = <Mutant>[
          for (var i = 0; i < pairs.length; i++)
            _mutant('a.dart', pairs[i].$1, pairs[i].$2, key: 'k$i'),
        ];
        final changed = <String, List<Range>>{'a.dart': changedList};

        final byNode = selectMutants(mutants, changed, SelectMode.node);
        final byScope = selectMutants(mutants, changed, SelectMode.scope);
        final scopeKeys = byScope.map((Mutant m) => m.key).toSet();

        for (final m in byNode) {
          expect(scopeKeys, contains(m.key));
        }
        // Preserves input order
        final indices = byScope.map(mutants.indexOf).toList();
        for (var i = 1; i < indices.length; i++) {
          expect(indices[i], greaterThan(indices[i - 1]));
        }
      }, maxExamples: 120);
    });

    final validCodePointArb = integer(
      min: 0,
      max: 0x10FFFF,
    ).filter((int cp) => cp < 0xD800 || cp > 0xDFFF);

    property('unquoteGitPath round-trips arbitrary C-quoted UTF-8 paths', () {
      forAll(list<int>(validCodePointArb, maxLength: 40), (
        List<int> codePoints,
      ) {
        final path = String.fromCharCodes(codePoints);
        final quoted = _cQuoteGitPath(path);
        expect(unquoteGitPath(quoted), equals(path));
      }, maxExamples: 120);
    });
  });
}
