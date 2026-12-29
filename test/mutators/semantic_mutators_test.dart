import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

List<String> replacements(
  String source,
  String name, {
  bool skipHangs = false,
}) =>
    collectCandidates(
      parseString(content: source).unit,
      source,
      skipHangs: skipHangs,
      includeOptIn: true,
    ).where((candidate) => candidate.mutator == name).map((candidate) {
      final range = candidate.range;
      return source.replaceRange(range.start, range.end, candidate.replacement);
    }).toList();

List<String> functionValues(String source) =>
    collectCandidates(parseString(content: source).unit, source)
        .where((candidate) => candidate.mutator == 'FnValue')
        .map((candidate) => candidate.replacement)
        .toList();

void main() {
  group('MethodExpression', () {
    test('covers the complete Dart standard library rule table', () {
      const expected = <String, String>{
        'text.substring(1)': 'text',
        'text.trim()': 'text',
        'text.trimLeft()': 'text',
        'text.trimRight()': 'text',
        'text.toLowerCase()': 'toUpperCase',
        'text.toUpperCase()': 'toLowerCase',
        'text.startsWith("x")': 'endsWith',
        'text.endsWith("x")': 'startsWith',
        'values.where(test)': 'values',
        'values.map(test)': 'values',
        'values.skip(1)': 'values',
        'values.take(1)': 'values',
        'values.toList()': 'values',
        'values.toSet()': 'values',
        'values.any(test)': 'every',
        'values.every(test)': 'any',
        'values.firstWhere(test)': 'lastWhere',
        'values.lastWhere(test)': 'firstWhere',
        'mapping.containsKey(key)': 'containsValue',
        'mapping.containsValue(key)': 'containsKey',
        'number.abs()': 'number',
        'number.ceil()': 'number',
        'number.floor()': 'number',
        'number.round()': 'number',
        'number.truncate()': 'number',
        'date.isBefore(other)': 'isAfter',
        'date.isAfter(other)': 'isBefore',
        'date.add(delta)': 'date',
        'date.subtract(delta)': 'date',
      };
      for (final entry in expected.entries) {
        final source = 'var result = ${entry.key};';
        final found = collectCandidates(
          parseString(content: source).unit,
          source,
        ).where((candidate) => candidate.mutator == 'MethodExpression');
        expect(found, hasLength(1), reason: entry.key);
        expect(found.single.replacement, entry.value, reason: entry.key);
      }
    });

    test('removes a Dart standard library method or swaps its counterpart', () {
      expect(replacements('var s = text.trim();', 'MethodExpression'), <String>[
        'var s = text;',
      ]);
      expect(
        replacements('var b = text.startsWith("x");', 'MethodExpression'),
        <String>['var b = text.endsWith("x");'],
      );
      expect(
        replacements('var b = values.any(test);', 'MethodExpression'),
        <String>['var b = values.every(test);'],
      );
      expect(
        replacements('var b = mapping.containsKey(key);', 'MethodExpression'),
        <String>['var b = mapping.containsValue(key);'],
      );
    });

    test('leaves unrelated methods alone', () {
      expect(
        replacements('var x = item.serialize();', 'MethodExpression'),
        isEmpty,
      );
      expect(
        replacements('var x = receiver..trim();', 'MethodExpression'),
        isEmpty,
      );
    });

    test('uses resolved receiver types for standard library guards', () async {
      const source = '''
void exercise(
  String text,
  int number,
  Iterable<int> values,
  Map<String, int> mapping,
  List<int> list,
  Object object,
  dynamic dynamicValue,
) {
  text.trim();
  text.abs();
  number.abs();
  number.trim();
  values.any((item) => item > 0);
  values.trim();
  list.any((item) => item > 0);
  mapping.containsKey('x');
  mapping.abs();
  object.trim();
  dynamicValue.trim();
}
''';
      final directory = Directory.systemTemp.createTempSync('mutator_types_');
      final filePath = p.join(directory.path, 'sample.dart');
      File(filePath).writeAsStringSync(source);
      final collection = AnalysisContextCollection(
        includedPaths: <String>[directory.path],
      );
      try {
        final result = await collection
            .contextFor(filePath)
            .currentSession
            .getResolvedUnit(filePath);
        expect(result, isA<ResolvedUnitResult>());
        final resolved = result as ResolvedUnitResult;
        final candidates = collectCandidates(
          resolved.unit,
          source,
          resolvedUnit: resolved,
        ).where((candidate) => candidate.mutator == 'MethodExpression');
        expect(
          candidates.map((candidate) => candidate.replacement).toList(),
          <String>[
            'text',
            'number',
            'every',
            'every',
            'containsValue',
            'object',
            'dynamicValue',
          ],
        );
      } finally {
        await collection.dispose();
        directory.deleteSync(recursive: true);
      }
    });
  });

  group('OptionalChaining', () {
    test(
      'removes null-aware property, index, cascade, and spread operators',
      () {
        expect(
          replacements('var x = value?.name;', 'OptionalChaining'),
          <String>['var x = value.name;'],
        );
        expect(
          replacements('var x = value?[index];', 'OptionalChaining'),
          <String>['var x = value[index];'],
        );
        expect(
          replacements('var x = value?..clear();', 'OptionalChaining'),
          <String>['var x = value..clear();'],
        );
        expect(
          replacements('var x = [...?values];', 'OptionalChaining'),
          <String>['var x = [...values];'],
        );
      },
    );

    test('spaces integer literals before an ordinary property dot', () {
      expect(replacements('var x = 1?.isEven;', 'OptionalChaining'), <String>[
        'var x = 1 .isEven;',
      ]);
    });
  });

  group('MissingAwait', () {
    test('removes await when the value is consumed locally', () {
      expect(
        replacements(
          'Future<void> f() async { await work(); }',
          'MissingAwait',
        ),
        <String>['Future<void> f() async { work(); }'],
      );
    });

    test('marks unguarded returned awaits equivalent and keeps try returns', () {
      const unguarded = 'Future<int> f() async => await work();';
      final skipped = collectCandidates(
        parseString(content: unguarded).unit,
        unguarded,
      ).singleWhere((candidate) => candidate.mutator == 'MissingAwait');
      expect(skipped.skip?.rule, 'awaited-by-caller');
      expect(skipped.skip?.heuristic, isTrue);

      const guarded =
          'Future<int> f() async { try { return await work(); } catch (_) { return 0; } }';
      final kept = collectCandidates(
        parseString(content: guarded).unit,
        guarded,
      ).singleWhere((candidate) => candidate.mutator == 'MissingAwait');
      expect(kept.skip, isNull);

      const caught =
          'Future<int> f() async { try { work(); } catch (_) { return await retry(); } finally { close(); } }';
      final guardedCatch = collectCandidates(
        parseString(content: caught).unit,
        caught,
      ).singleWhere((candidate) => candidate.mutator == 'MissingAwait');
      expect(guardedCatch.skip, isNull);

      const unguardedCatch =
          'Future<int> f() async { try { work(); } catch (_) { return await retry(); } }';
      final returnedCatch = collectCandidates(
        parseString(content: unguardedCatch).unit,
        unguardedCatch,
      ).singleWhere((candidate) => candidate.mutator == 'MissingAwait');
      expect(returnedCatch.skip?.rule, 'awaited-by-caller');

      const nested = '''
Future<int> f() async {
  try {
    final callback = () async => await work();
    return await work();
  } catch (_) {
    return 0;
  }
}
''';
      final nestedAwaits = collectCandidates(
        parseString(content: nested).unit,
        nested,
      ).where((candidate) => candidate.mutator == 'MissingAwait');
      expect(nestedAwaits.map((candidate) => candidate.skip?.rule), <String?>[
        'awaited-by-caller',
        null,
      ]);
    });
  });

  group('FnValue', () {
    test('uses declared return types for functions and methods', () {
      const source =
          'int count() => 9; class C { bool ready() { return true; } }';
      expect(
        replacements(source, 'FnValue'),
        containsAll(<String>[
          'int count() => 0; class C { bool ready() { return true; } }',
          'int count() => 1; class C { bool ready() { return true; } }',
          'int count() => -1; class C { bool ready() { return true; } }',
          'int count() => 9; class C { bool ready() { return false; } }',
        ]),
      );
    });

    test('uses the inner value for async Future return annotations', () {
      const source = 'Future<String> value() async => "actual";';
      expect(
        replacements(source, 'FnValue'),
        containsAll(<String>[
          'Future<String> value() async => "";',
          'Future<String> value() async => "xyzzy";',
        ]),
      );
    });

    test(
      'covers scalar, collection, nullable, and future return annotations',
      () {
        const cases = <String, List<String>>{
          'bool f() => true;': <String>['false'],
          'int f() => 2;': <String>['0', '1', '-1'],
          'double f() => 2.0;': <String>['0.0', '1.0', '-1.0'],
          'String f() => "x";': <String>['""', '"xyzzy"'],
          'BigInt f() => BigInt.zero;': <String>['BigInt.one'],
          'List<int> f() => [];': <String>['<int>[]'],
          'Iterable<String> f() => [];': <String>['<String>[]'],
          'Set<int> f() => <int>{1};': <String>['<int>{}'],
          'Map<String, int> f() => {};': <String>['<String, int>{}'],
          'Map<String> f() => {"x": 1};': <String>['{}'],
          'DateTime f() => DateTime.now();': <String>[
            'DateTime.fromMillisecondsSinceEpoch(0)',
          ],
          'int? f() => 2;': <String>['0', '1', '-1', 'null'],
          'Object f() => Object();': <String>['null', '0', '""'],
          'Future<int> f() => Future.value(2);': <String>[
            'Future.value(0)',
            'Future.value(1)',
            'Future.value(-1)',
          ],
          'Future<int> f() async => 2;': <String>['0', '1', '-1'],
          'FutureOr<int> f() => 2;': <String>['0', '1', '-1'],
        };
        for (final entry in cases.entries) {
          expect(functionValues(entry.key), entry.value, reason: entry.key);
        }
        expect(functionValues('void f() { print("x"); }'), isEmpty);
        expect(functionValues('int get value => 1;'), <String>['0', '-1']);
        expect(
          functionValues('Iterable<int> generate() sync* { yield 1; }'),
          isEmpty,
        );
        expect(functionValues('Future f() => Future.value();'), isEmpty);
        expect(functionValues('Custom f() => Custom();'), isEmpty);
        expect(functionValues('f() => 1;'), isEmpty);
      },
    );

    test('skips duplicate values already returned by a block', () {
      const source = 'int value() { return 0; }';
      expect(replacements(source, 'FnValue'), isNot(contains(source)));
    });

    test('recognizes helper step functions and skips nonpositive values', () {
      const source = '''
int step() => 1;
void work() {
  for (var i = 0; i < bound; i += step()) { total += i; }
}
''';
      final candidates = collectCandidates(
        parseString(content: source).unit,
        source,
        skipHangs: true,
      ).where((candidate) => candidate.mutator == 'FnValue');
      expect(candidates.map((candidate) => candidate.replacement), <String>[
        '0',
        '-1',
      ]);
      expect(candidates.map((candidate) => candidate.skip?.rule), <String?>[
        'loop-step',
        'loop-step',
      ]);
      expect(
        candidates.every((candidate) => candidate.skip!.heuristic),
        isTrue,
      );
      final normal = collectCandidates(
        parseString(content: source).unit,
        source,
      ).where((candidate) => candidate.mutator == 'FnValue');
      expect(normal.every((candidate) => candidate.skip == null), isTrue);
    });

    test('omits null return for Future<void> async and types empty Set', () {
      const futureVoid =
          'Future<void> work(int n) async { if (n > 0) return; }';
      expect(functionValues(futureVoid), isEmpty);

      const untypedSet = 'Set f() => {1, 2};';
      expect(functionValues(untypedSet), <String>['<dynamic>{}']);
    });
  });

  group('OptionalChaining cascades', () {
    test(
      'rewrites ?.. cascade operator to .. rather than single-dot access',
      () {
        const source = 'void f(String? a) { a?..trim(); }';
        expect(
          replacements(source, 'OptionalChaining'),
          equals(const <String>['void f(String? a) { a..trim(); }']),
        );
      },
    );
  });
}
