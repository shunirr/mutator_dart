import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/typecheck/diagnostic_diff.dart';
import 'package:mutator_dart/src/typecheck/equivalence.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const String _fixtureSource = '''
import 'dart:async';

class Value {
  const Value(this.name);
  final String name;
}

class Box {
  Box(this.value, this.maybe);
  final Value value;
  final Value? maybe;
  int run() => value.name.length;
}

class MutableBox {
  int count = 0;
  void inc() {
    count++;
  }
}

int testEquiv(
  Box box,
  Box? nullableBox,
  List<int> xs,
  List<int>? maybeXs,
  Map<String, int> map,
  int Function() fn,
  int Function()? optFn,
  dynamic dynVal,
  Object? objMaybe,
  int nonNullInt,
  int? nullableInt,
  FutureOr<String> futureStr,
  FutureOr<String?> futureMaybeStr,
) {
  final a1 = box?.value;
  final a2 = box?.value?.name;
  final a3 = box?.run();
  final a4 = fn?.call();
  final a5 = 1?.isEven;
  final a6 = xs?[0];
  final a7 = map?['k'];
  final a8 = (nonNullInt +
    1)?.isEven;

  final m1 = nullableBox?.value;
  final m2 = nullableBox?.maybe?.name;
  final m3 = maybeXs?[0];
  final m4 = optFn?.call();
  final m5 = dynVal?.length;
  final m6 = objMaybe?.hashCode;

  final c1 = (MutableBox()?..count = 1?..inc());
  final c2 = (MutableBox()?..inc());
  MutableBox? maybeMut;
  final c3 = (maybeMut?..count = 1);
  final c4 = (maybeMut?..inc());
  final l1 = ([1, 2]?..[0] = 9);
  List<int>? maybeList;
  final l2 = (maybeList?..[0] = 9);

  final q1 = nonNullInt ?? 42;
  final q2 = nullableInt ?? 42;
  final q3 = nullableInt ?? nonNullInt ?? 99;
  final q4 = nonNullInt ?? (nullableInt ?? 7);

  var promoted = 0;
  if (nullableInt != null) {
    promoted = nullableInt?.abs() ?? 0;
  }

  final f1 = futureStr?.length;
  final f2 = futureMaybeStr?.length;

  return (a1?.name.length ?? 0) +
      (a2?.length ?? 0) +
      (a3 ?? 0) +
      (a4 ?? 0) +
      ((a5 ?? false) ? 1 : 0) +
      (a6 ?? 0) +
      (a7 ?? 0) +
      ((a8 ?? false) ? 1 : 0) +
      (m1?.name.length ?? 0) +
      (m2?.length ?? 0) +
      (m3 ?? 0) +
      (m4 ?? 0) +
      (m5 is int ? m5 : 0) +
      (m6 ?? 0) +
      c1.count +
      c2.count +
      (c3?.count ?? 0) +
      (c4?.count ?? 0) +
      l1.length +
      (l2?.length ?? 0) +
      q1 +
      q2 +
      q3 +
      q4 +
      promoted +
      (f1 ?? 0) +
      (f2 ?? 0);
}

int genericUnbounded<T>(T x) => x?.hashCode ?? 0;
int genericBounded<T extends Object>(T x) => x?.hashCode ?? 0;
''';

void main() {
  late Directory tempDir;
  late String filePath;
  late String boundaryFilePath;
  late String invalidFilePath;
  late AnalysisContextCollection collection;
  late ResolvedUnitResult resolvedUnit;
  late ResolvedUnitResult boundaryUnit;
  late ResolvedUnitResult invalidUnit;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('mutator_equiv_test_');
    File(p.join(tempDir.path, 'pubspec.yaml')).writeAsStringSync(
      'name: equiv_fixture\nenvironment:\n  sdk: ">=3.8.0 <4.0.0"\n',
    );
    Directory(p.join(tempDir.path, '.dart_tool')).createSync();
    File(p.join(tempDir.path, '.dart_tool', 'package_config.json'))
        .writeAsStringSync(
          jsonEncode(<String, Object?>{
            'configVersion': 2,
            'packages': <Map<String, Object?>>[
              <String, Object?>{
                'name': 'equiv_fixture',
                'rootUri': '../',
                'packageUri': 'lib/',
                'languageVersion': '3.8',
              },
            ],
          }),
        );
    final libDir = Directory(p.join(tempDir.path, 'lib'))..createSync();
    filePath = p.normalize(p.join(libDir.path, 'sample.dart'));
    File(filePath).writeAsStringSync(_fixtureSource);

    boundaryFilePath = p.normalize(p.join(libDir.path, 'boundary.dart'));
    File(boundaryFilePath).writeAsStringSync('var f = (int a) => a ?? 1');

    invalidFilePath = p.normalize(p.join(libDir.path, 'invalid.dart'));
    File(invalidFilePath)
        .writeAsStringSync('int broken() => unknownVar?.length ?? 0;');

    collection = AnalysisContextCollection(
      includedPaths: <String>[p.normalize(tempDir.path)],
    );
    final context = collection.contextFor(filePath);
    final unitResult = await context.currentSession.getResolvedUnit(filePath);
    final boundaryResult = await context.currentSession.getResolvedUnit(
      boundaryFilePath,
    );
    final invalidResult = await context.currentSession.getResolvedUnit(
      invalidFilePath,
    );
    if (unitResult is! ResolvedUnitResult ||
        boundaryResult is! ResolvedUnitResult ||
        invalidResult is! ResolvedUnitResult) {
      throw StateError('Failed to resolve fixtures');
    }
    resolvedUnit = unitResult;
    boundaryUnit = boundaryResult;
    invalidUnit = invalidResult;
  });

  tearDownAll(() async {
    await collection.dispose();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  TypecheckMutant replaceInNeedle(
    String key,
    String needle,
    String original,
    String replacement,
  ) {
    final needleStart = _fixtureSource.indexOf(needle);
    expect(needleStart, isNonNegative, reason: 'Needle not found: $needle');
    final rel = needle.indexOf(original);
    expect(rel, isNonNegative, reason: 'Original "$original" not in "$needle"');
    final start = needleStart + rel;
    return TypecheckMutant(
      key: key,
      file: filePath,
      range: Range(start: start, end: start + original.length),
      replacement: replacement,
    );
  }

  TypecheckMutant replaceWhole(String key, String expr, String replacement) {
    final start = _fixtureSource.indexOf(expr);
    expect(start, isNonNegative, reason: 'Expr not found: $expr');
    return TypecheckMutant(
      key: key,
      file: filePath,
      range: Range(start: start, end: start + expr.length),
      replacement: replacement,
    );
  }

  group('provenEquivalent', () {
    test('returns empty map when mutants is empty', () {
      expect(
        provenEquivalent(const <TypecheckMutant>[], resolvedUnit),
        isEmpty,
      );
    });

    test('ignores out-of-bounds and inverted ranges safely', () {
      final result = provenEquivalent(<TypecheckMutant>[
        TypecheckMutant(
          key: 'neg',
          file: filePath,
          range: const Range(start: -1, end: 2),
          replacement: '.',
        ),
        TypecheckMutant(
          key: 'past-end',
          file: filePath,
          range: Range(start: 0, end: _fixtureSource.length + 1),
          replacement: '.',
        ),
        TypecheckMutant(
          key: 'inverted',
          file: filePath,
          range: const Range(start: 10, end: 5),
          replacement: '.',
        ),
      ], resolvedUnit);
      expect(result, isEmpty);
    });

    test('proves ?., ?[], ?.. on non-nullable targets and rejects nullable', () {
      final mutants = <TypecheckMutant>[
        replaceInNeedle('a1', 'box?.value;', '?.', '.'),
        // box?.value has type Value? because ?. makes result nullable in Dart.
        replaceInNeedle('a2-second', 'box?.value?.name;', '?.name', '.name'),
        replaceInNeedle('a3', 'box?.run();', '?.', '.'),
        replaceInNeedle('a4', 'fn?.call();', '?.', '.'),
        replaceInNeedle('a5-space', '1?.isEven;', '?.', ' .'),
        replaceInNeedle('a6-bracket', 'xs?[0];', '?[', '['),
        replaceInNeedle('a6-q', 'xs?[0];', '?', ''),
        replaceInNeedle('a7', "map?['k'];", '?[', '['),
        replaceInNeedle('a8-multiline', '1)?.isEven;', '?.', '.'),
        replaceInNeedle('c1-cascade', 'MutableBox()?..count = 1', '?..', '..'),
        replaceInNeedle('c2-q-only', 'MutableBox()?..inc()', '?', ''),
        replaceInNeedle('l1-cascade-idx', '[1, 2]?..[0]', '?..', '..'),
        // Non-equivalent nullable / dynamic / Object? receivers:
        replaceInNeedle('m1', 'nullableBox?.value;', '?.', '.'),
        replaceInNeedle('m2', 'nullableBox?.maybe?.name;', '?.name', '.name'),
        replaceInNeedle('m3', 'maybeXs?[0];', '?[', '['),
        replaceInNeedle('m4', 'optFn?.call();', '?.', '.'),
        replaceInNeedle('m5', 'dynVal?.length;', '?.', '.'),
        replaceInNeedle('m6', 'objMaybe?.hashCode;', '?.', '.'),
        replaceInNeedle('c3', 'maybeMut?..count = 1', '?..', '..'),
        replaceInNeedle('c4', 'maybeMut?..inc()', '?..', '..'),
        replaceInNeedle('l2', 'maybeList?..[0]', '?..', '..'),
        // Wrong replacement token on non-nullable receiver must not match:
        replaceInNeedle('bad-repl', 'box?.value;', '?.', '!.'),
        replaceInNeedle('bad-q-bang', 'xs?[0];', '?', '!'),
        replaceInNeedle('bad-empty-qdot', 'box?.value;', '?.', ''),
      ];

      final equiv = provenEquivalent(mutants, resolvedUnit);
      expect(
        equiv,
        equals(<String, String>{
          'a1': 'equivalent: box is never nullish',
          'a3': 'equivalent: box is never nullish',
          'a4': 'equivalent: fn is never nullish',
          'a5-space': 'equivalent: 1 is never nullish',
          'a6-bracket': 'equivalent: xs is never nullish',
          'a6-q': 'equivalent: xs is never nullish',
          'a7': 'equivalent: map is never nullish',
          'a8-multiline': 'equivalent: (nonNullInt + 1) is never nullish',
          'c1-cascade': 'equivalent: MutableBox() is never nullish',
          'c2-q-only': 'equivalent: MutableBox() is never nullish',
          'l1-cascade-idx': 'equivalent: [1, 2] is never nullish',
        }),
      );
    });

    test('handles generics, FutureOr, and flow-promoted locals soundly', () {
      final unbounded = replaceInNeedle(
        'unbounded',
        'x?.hashCode ?? 0;\nint genericBounded',
        '?.',
        '.',
      );
      final bounded = replaceInNeedle(
        'bounded',
        'Object>(T x) => x?.hashCode',
        '?.',
        '.',
      );
      final promoted = replaceInNeedle(
        'promoted',
        'nullableInt?.abs()',
        '?.',
        '.',
      );
      final futureNonNull = replaceInNeedle(
        'future-str',
        'futureStr?.length',
        '?.',
        '.',
      );
      final futureMaybe = replaceInNeedle(
        'future-maybe',
        'futureMaybeStr?.length',
        '?.',
        '.',
      );

      final equiv = provenEquivalent(<TypecheckMutant>[
        unbounded,
        bounded,
        promoted,
        futureNonNull,
        futureMaybe,
      ], resolvedUnit);
      expect(
        equiv,
        equals(<String, String>{
          'bounded': 'equivalent: x is never nullish',
          'promoted': 'equivalent: nullableInt is never nullish',
          'future-str': 'equivalent: futureStr is never nullish',
        }),
      );
    });

    test(
      'proves ?? fallback removal when LHS is non-nullable, handles nesting',
      () {
        final q3Full = 'nullableInt ?? nonNullInt ?? 99';
        final q3Inner = 'nullableInt ?? nonNullInt';
        final q4Full = 'nonNullInt ?? (nullableInt ?? 7)';
        final q4Inner = 'nullableInt ?? 7';

        final mutants = <TypecheckMutant>[
          replaceWhole('q1-bare', 'nonNullInt ?? 42', 'nonNullInt'),
          replaceWhole('q1-paren', 'nonNullInt ?? 42', '(nonNullInt)'),
          // Deleting trailing ` ?? 42` or `?? 42` slice directly:
          replaceInNeedle('q1-trail', 'nonNullInt ?? 42;', ' ?? 42', ''),
          replaceInNeedle('q1-op-trail', 'nonNullInt ?? 42;', '?? 42', ''),
          // Deleting part of LHS or only RHS is NOT equivalent matching:
          replaceInNeedle('q1-cut-lhs', 'nonNullInt ?? 42;', 'Int ?? 42', ''),
          replaceInNeedle('q1-del-rhs', 'nonNullInt ?? 42;', '42', ''),
          // Changing ?? to fallback or logical operator is NOT equivalent:
          replaceWhole('q1-rhs', 'nonNullInt ?? 42', '42'),
          replaceInNeedle('q1-rhs-edit', 'nonNullInt ?? 42;', '42', '0'),
          // Nullable LHS is NOT equivalent:
          replaceWhole('q2-nullable', 'nullableInt ?? 42', 'nullableInt'),
          // Chained left-associative (nullableInt ?? nonNullInt) ?? 99:
          // Inner `nullableInt ?? nonNullInt` -> `nullableInt` is NOT equivalent (nullableInt is int?).
          replaceWhole('q3-inner', q3Inner, 'nullableInt'),
          // Outer `(nullableInt ?? nonNullInt) ?? 99` -> `nullableInt ?? nonNullInt` IS equivalent
          // because `nullableInt ?? nonNullInt` has static type `int`!
          replaceWhole('q3-outer', q3Full, q3Inner),
          // Right-nested nonNullInt ?? (nullableInt ?? 7):
          replaceWhole('q4-outer', q4Full, 'nonNullInt'),
          replaceInNeedle(
            'q4-trail',
            'nonNullInt ?? (nullableInt ?? 7)',
            ' ?? (nullableInt ?? 7)',
            '',
          ),
          replaceWhole('q4-inner', q4Inner, 'nullableInt'),
        ];

        final equiv = provenEquivalent(mutants, resolvedUnit);
        expect(
          equiv,
          equals(<String, String>{
            'q1-bare': 'equivalent: nonNullInt is never nullish',
            'q1-paren': 'equivalent: nonNullInt is never nullish',
            'q1-trail': 'equivalent: nonNullInt is never nullish',
            'q1-op-trail': 'equivalent: nonNullInt is never nullish',
            'q3-outer':
                'equivalent: nullableInt ?? nonNullInt is never nullish',
            'q4-outer': 'equivalent: nonNullInt is never nullish',
            'q4-trail': 'equivalent: nonNullInt is never nullish',
          }),
        );
      },
    );

    test('handles InvalidType and range boundary at end == source.length', () {
      // Unresolved identifier yields InvalidType -> must NOT be proven equivalent.
      final invalidSrc = invalidUnit.content;
      final qDotOffset = invalidSrc.indexOf('?.');
      expect(
        provenEquivalent(<TypecheckMutant>[
          TypecheckMutant(
            key: 'invalid-target',
            file: invalidFilePath,
            range: Range(start: qDotOffset, end: qDotOffset + 2),
            replacement: '.',
          ),
        ], invalidUnit),
        isEmpty,
      );

      // Expression ending right at source.length (`end == source.length`).
      final bSrc = boundaryUnit.content;
      final coalesceStart = bSrc.indexOf('a ?? 1');
      expect(
        provenEquivalent(<TypecheckMutant>[
          TypecheckMutant(
            key: 'at-eof',
            file: boundaryFilePath,
            range: Range(start: coalesceStart, end: bSrc.length),
            replacement: 'a',
          ),
        ], boundaryUnit),
        equals(<String, String>{'at-eof': 'equivalent: a is never nullish'}),
      );
    });
  });

  group('kiri_check PBT', () {
    property('arbitrary ranges/replacements never throw and only emit valid equivalence messages', () {
      final replArb = constantFrom(const <String>[
        '.',
        '..',
        '[',
        '',
        '?.',
        'nonNullInt',
        '(nonNullInt)',
        '42',
        '&&',
      ]);
      forAll(
        combine3(
          integer(min: -5, max: _fixtureSource.length + 5),
          integer(min: 0, max: 30),
          replArb,
        ),
        (tuple) {
          final mutant = TypecheckMutant(
            key: 'pbt',
            file: filePath,
            range: Range(start: tuple.$1, end: tuple.$1 + tuple.$2),
            replacement: tuple.$3,
          );
          final result = provenEquivalent(<TypecheckMutant>[
            mutant,
          ], resolvedUnit);
          for (final value in result.values) {
            expect(value, startsWith('equivalent: '));
            expect(value, endsWith(' is never nullish'));
          }
        },
        maxExamples: 60,
      );
    });
  });
}
