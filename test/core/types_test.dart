import 'dart:convert';
import 'dart:io';

import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart' hide TestLocation;

void main() {
  final defaultRange = const Range(start: 10, end: 25);
  final defaultLocation = const Location(
    start: Position(line: 2, column: 4),
    end: Position(line: 2, column: 19),
  );
  final defaultScope = Scope(
    id: 'Calc.add',
    hash: 'abc123',
    range: const Range(start: 0, end: 40),
    location: const Location(
      start: Position(line: 1, column: 0),
      end: Position(line: 4, column: 1),
    ),
    refs: <String>['x', 'y'],
    declares: <String>['add'],
    pure: true,
    initializationHash: 'init99',
  );
  final defaultMutant = Mutant(
    key: 'k1',
    file: 'lib/src/calc.dart',
    mutator: 'ArithmeticOperator',
    range: defaultRange,
    location: defaultLocation,
    original: '+',
    replacement: '-',
    scope: defaultScope,
    weak: true,
    critical: true,
  );

  group('builtin mutator names', () {
    test('contains all 22 unique upstream built-in mutator names', () {
      expect(builtinMutatorNames, hasLength(22));
      expect(BUILTIN_MUTATOR_NAMES, same(builtinMutatorNames));
      expect(builtinMutatorNames.toSet(), hasLength(22));
      expect(builtinMutatorNames, contains('ArithmeticOperator'));
      expect(builtinMutatorNames, contains('MissingAwait'));
      expect(builtinMutatorNames, contains('FnValue'));
    });
  });

  group('Position, Range, Location', () {
    test('Position equality, hashCode, JSON round-trip, and toString', () {
      const a = Position(line: 3, column: 7);
      const b = Position(line: 3, column: 7);
      const diffLine = Position(line: 4, column: 7);
      const diffCol = Position(line: 3, column: 8);

      expect(a, equals(a));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(diffLine)));
      expect(a, isNot(equals(diffCol)));
      expect(a, isNot(equals('not-a-position')));
      expect(Position.fromJson(a.toJson()), equals(a));
      expect(a.toString(), contains('3'));
    });

    test('Range length, isEmpty, equality, hashCode, JSON round-trip', () {
      const r = Range(start: 5, end: 12);
      const sameR = Range(start: 5, end: 12);
      const empty = Range(start: 5, end: 5);
      const diffStart = Range(start: 4, end: 12);
      const diffEnd = Range(start: 5, end: 13);

      expect(r.length, equals(7));
      expect(r.isEmpty, isFalse);
      expect(empty.length, equals(0));
      expect(empty.isEmpty, isTrue);

      expect(r, equals(r));
      expect(r, equals(sameR));
      expect(r.hashCode, equals(sameR.hashCode));
      expect(r, isNot(equals(diffStart)));
      expect(r, isNot(equals(diffEnd)));
      expect(Range.fromJson(r.toJson()), equals(r));
      expect(r.toString(), contains('5'));
    });

    test('Location equality, hashCode, JSON round-trip', () {
      const a = Location(
        start: Position(line: 1, column: 0),
        end: Position(line: 2, column: 3),
      );
      const b = Location(
        start: Position(line: 1, column: 0),
        end: Position(line: 2, column: 3),
      );
      const diffStart = Location(
        start: Position(line: 1, column: 1),
        end: Position(line: 2, column: 3),
      );
      const diffEnd = Location(
        start: Position(line: 1, column: 0),
        end: Position(line: 2, column: 4),
      );

      expect(a, equals(a));
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(diffStart)));
      expect(a, isNot(equals(diffEnd)));
      expect(Location.fromJson(a.toJson()), equals(a));
      expect(a.toString(), contains('Position'));
    });
  });

  group('Scope and Mutant', () {
    test(
      'Scope immutability, equality across every field, and JSON round-trip',
      () {
        final refs = <String>['a', 'b'];
        final declares = <String>['foo'];
        final scope = Scope(
          id: 'foo',
          hash: 'h1',
          range: defaultRange,
          location: defaultLocation,
          refs: refs,
          declares: declares,
          pure: true,
          initializationHash: 'ih1',
        );
        refs.add('mutated');
        declares.add('mutated');
        expect(scope.refs, equals(<String>['a', 'b']));
        expect(scope.declares, equals(<String>['foo']));
        expect(() => scope.refs!.add('x'), throwsUnsupportedError);
        expect(() => scope.declares!.add('x'), throwsUnsupportedError);

        final roundTripped = Scope.fromJson(scope.toJson());
        expect(roundTripped, equals(scope));
        expect(roundTripped.hashCode, equals(scope.hashCode));
        expect(scope, equals(scope));

        // Minimal scope without optional fields
        final minimal = Scope(
          id: 'bar',
          hash: 'h2',
          range: defaultRange,
          location: defaultLocation,
        );
        final minimalJson = minimal.toJson();
        expect(minimalJson.containsKey('refs'), isFalse);
        expect(minimalJson.containsKey('declares'), isFalse);
        expect(minimalJson.containsKey('pure'), isFalse);
        expect(minimalJson.containsKey('initializationHash'), isFalse);
        expect(Scope.fromJson(minimalJson), equals(minimal));
        expect(Scope.fromJson(minimalJson).hashCode, equals(minimal.hashCode));

        // Field-by-field inequality
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'other',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h2',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: const Range(start: 0, end: 1),
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: const Location(
                  start: Position(line: 9, column: 0),
                  end: Position(line: 9, column: 1),
                ),
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'c'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: null,
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['bar'],
                pure: true,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: false,
                initializationHash: 'ih1',
              ),
            ),
          ),
        );
        expect(
          scope,
          isNot(
            equals(
              Scope(
                id: 'foo',
                hash: 'h1',
                range: defaultRange,
                location: defaultLocation,
                refs: <String>['a', 'b'],
                declares: <String>['foo'],
                pure: true,
                initializationHash: 'ih2',
              ),
            ),
          ),
        );
        expect(scope.toString(), contains('foo'));
      },
    );

    test('Mutant equality across every field and JSON round-trip', () {
      final full = Mutant(
        key: 'k1',
        file: 'lib/a.dart',
        mutator: 'ArithmeticOperator',
        range: defaultRange,
        location: defaultLocation,
        original: '+',
        replacement: '-',
        scope: defaultScope,
        ignored: 'disabled',
        weak: true,
        critical: true,
      );
      expect(full, equals(full));
      final roundTripped = Mutant.fromJson(full.toJson());
      expect(roundTripped, equals(full));
      expect(roundTripped.hashCode, equals(full.hashCode));
      expect(full.toJson()['critical'], isTrue);

      final plain = Mutant(
        key: 'k2',
        file: 'lib/a.dart',
        mutator: 'BooleanLiteral',
        range: defaultRange,
        location: defaultLocation,
        original: 'true',
        replacement: 'false',
        scope: defaultScope,
      );
      expect(plain.critical, isFalse);
      expect(plain.toJson().containsKey('critical'), isFalse);
      expect(plain.toJson().containsKey('ignored'), isFalse);
      expect(plain.toJson().containsKey('weak'), isFalse);
      expect(Mutant.fromJson(plain.toJson()), equals(plain));

      // Field-by-field inequality
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'kX',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/b.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'UnaryOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: const Range(start: 1, end: 2),
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: const Location(
                start: Position(line: 9, column: 0),
                end: Position(line: 9, column: 1),
              ),
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '*',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '/',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: Scope(
                id: 'other',
                hash: 'x',
                range: defaultRange,
                location: defaultLocation,
              ),
              ignored: 'disabled',
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: null,
              weak: true,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: false,
              critical: true,
            ),
          ),
        ),
      );
      expect(
        full,
        isNot(
          equals(
            Mutant(
              key: 'k1',
              file: 'lib/a.dart',
              mutator: 'ArithmeticOperator',
              range: defaultRange,
              location: defaultLocation,
              original: '+',
              replacement: '-',
              scope: defaultScope,
              ignored: 'disabled',
              weak: true,
              critical: false,
            ),
          ),
        ),
      );
      expect(full.toString(), contains('k1'));
    });
  });

  group(
    'SourceMapLike, SkipCategory, SkippedCandidate, Imports & InstrumentResult',
    () {
      test('SourceMapLike immutability, equality, and JSON round-trip', () {
        final map = SourceMapLike(
          version: 3,
          sources: <String>['a.dart'],
          names: <String>['add'],
          mappings: 'AAAA',
          sourcesContent: <String?>['int add() => 1;', null],
        );
        expect(() => map.sources.add('b.dart'), throwsUnsupportedError);
        expect(() => map.names.add('sub'), throwsUnsupportedError);
        expect(() => map.sourcesContent!.add('x'), throwsUnsupportedError);

        final rt = SourceMapLike.fromJson(map.toJson());
        expect(rt, equals(map));
        expect(rt.hashCode, equals(map.hashCode));
        expect(map, equals(map));

        final noContent = SourceMapLike(
          version: 3,
          sources: <String>['a.dart'],
          names: const <String>[],
          mappings: '',
        );
        expect(noContent.toJson().containsKey('sourcesContent'), isFalse);
        expect(SourceMapLike.fromJson(noContent.toJson()), equals(noContent));

        expect(
          map,
          isNot(
            equals(
              SourceMapLike(
                version: 2,
                sources: <String>['a.dart'],
                names: <String>['add'],
                mappings: 'AAAA',
                sourcesContent: <String?>['int add() => 1;', null],
              ),
            ),
          ),
        );
        expect(
          map,
          isNot(
            equals(
              SourceMapLike(
                version: 3,
                sources: <String>['b.dart'],
                names: <String>['add'],
                mappings: 'AAAA',
                sourcesContent: <String?>['int add() => 1;', null],
              ),
            ),
          ),
        );
        expect(
          map,
          isNot(
            equals(
              SourceMapLike(
                version: 3,
                sources: <String>['a.dart'],
                names: <String>['sub'],
                mappings: 'AAAA',
                sourcesContent: <String?>['int add() => 1;', null],
              ),
            ),
          ),
        );
        expect(
          map,
          isNot(
            equals(
              SourceMapLike(
                version: 3,
                sources: <String>['a.dart'],
                names: <String>['add'],
                mappings: 'BBBB',
                sourcesContent: <String?>['int add() => 1;', null],
              ),
            ),
          ),
        );
        expect(
          map,
          isNot(
            equals(
              SourceMapLike(
                version: 3,
                sources: <String>['a.dart'],
                names: <String>['add'],
                mappings: 'AAAA',
                sourcesContent: null,
              ),
            ),
          ),
        );
        expect(map.toString(), contains('3'));
      });

      test('SkipCategory JSON round-trip and invalid value', () {
        for (final category in SkipCategory.values) {
          expect(SkipCategory.fromJson(category.toJson()), equals(category));
        }
        expect(() => SkipCategory.fromJson('bogus'), throwsArgumentError);
      });

      test(
        'SkippedCandidate equality across every field and JSON round-trip',
        () {
          final candidate = SkippedCandidate(
            key: 'sk1',
            file: 'lib/a.dart',
            mutator: 'CallExpression',
            range: defaultRange,
            location: defaultLocation,
            original: 'foo();',
            replacement: ';',
            rule: 'redundant-call',
            category: SkipCategory.subsumed,
            heuristic: true,
            by: 'k1',
          );
          final rt = SkippedCandidate.fromJson(candidate.toJson());
          expect(rt, equals(candidate));
          expect(rt.hashCode, equals(candidate.hashCode));
          expect(candidate, equals(candidate));
          expect(candidate.toJson()['heuristic'], isTrue);

          final nonHeuristic = SkippedCandidate(
            key: 'sk2',
            file: 'lib/a.dart',
            mutator: 'EqualityOperator',
            range: defaultRange,
            location: defaultLocation,
            original: '<',
            replacement: '!=',
            rule: 'lower-bound',
            category: SkipCategory.equivalent,
          );
          expect(nonHeuristic.heuristic, isFalse);
          expect(nonHeuristic.toJson().containsKey('heuristic'), isFalse);
          expect(nonHeuristic.toJson().containsKey('by'), isFalse);
          expect(
            SkippedCandidate.fromJson(nonHeuristic.toJson()),
            equals(nonHeuristic),
          );

          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'skX',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/b.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'BlockStatement',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: const Range(start: 0, end: 1),
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: const Location(
                    start: Position(line: 9, column: 0),
                    end: Position(line: 9, column: 1),
                  ),
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'bar();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: '{}',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'solitary',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.noise,
                  heuristic: true,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: false,
                  by: 'k1',
                ),
              ),
            ),
          );
          expect(
            candidate,
            isNot(
              equals(
                SkippedCandidate(
                  key: 'sk1',
                  file: 'lib/a.dart',
                  mutator: 'CallExpression',
                  range: defaultRange,
                  location: defaultLocation,
                  original: 'foo();',
                  replacement: ';',
                  rule: 'redundant-call',
                  category: SkipCategory.subsumed,
                  heuristic: true,
                  by: 'k2',
                ),
              ),
            ),
          );
          expect(candidate.toString(), contains('redundant-call'));
        },
      );

      test('CallSite, ImportBinding, ImportScan, InstrumentResult', () {
        const call = CallSite(scope: 'a', callee: 'b');
        expect(call, equals(call));
        expect(CallSite.fromJson(call.toJson()), equals(call));
        expect(
          CallSite.fromJson(call.toJson()).hashCode,
          equals(call.hashCode),
        );
        expect(call, isNot(equals(const CallSite(scope: 'x', callee: 'b'))));
        expect(call, isNot(equals(const CallSite(scope: 'a', callee: 'x'))));
        expect(call.toString(), contains('b'));

        const imp = ImportBinding(
          local: 'p',
          imported: '*',
          source: 'package:path/path.dart',
        );
        expect(imp, equals(imp));
        expect(ImportBinding.fromJson(imp.toJson()), equals(imp));
        expect(
          ImportBinding.fromJson(imp.toJson()).hashCode,
          equals(imp.hashCode),
        );
        expect(
          imp,
          isNot(
            equals(
              const ImportBinding(
                local: 'q',
                imported: '*',
                source: 'package:path/path.dart',
              ),
            ),
          ),
        );
        expect(
          imp,
          isNot(
            equals(
              const ImportBinding(
                local: 'p',
                imported: 'join',
                source: 'package:path/path.dart',
              ),
            ),
          ),
        );
        expect(
          imp,
          isNot(
            equals(
              const ImportBinding(
                local: 'p',
                imported: '*',
                source: 'other.dart',
              ),
            ),
          ),
        );
        expect(imp.toString(), contains('package:path/path.dart'));

        final scan = ImportScan(
          imports: <ImportBinding>[imp],
          reexports: <ImportBinding>[
            const ImportBinding(local: 'x', imported: 'x', source: 'x.dart'),
          ],
          loads: <String>['package:path/path.dart'],
          opaqueLoads: true,
        );
        expect(scan, equals(scan));
        expect(ImportScan.fromJson(scan.toJson()), equals(scan));
        expect(
          ImportScan.fromJson(scan.toJson()).hashCode,
          equals(scan.hashCode),
        );
        expect(scan.toJson()['opaqueLoads'], isTrue);
        expect(
          scan,
          isNot(
            equals(
              ImportScan(
                imports: const <ImportBinding>[],
                reexports: scan.reexports,
                loads: scan.loads,
                opaqueLoads: true,
              ),
            ),
          ),
        );
        expect(
          scan,
          isNot(
            equals(
              ImportScan(
                imports: scan.imports,
                reexports: const <ImportBinding>[],
                loads: scan.loads,
                opaqueLoads: true,
              ),
            ),
          ),
        );
        expect(
          scan,
          isNot(
            equals(
              ImportScan(
                imports: scan.imports,
                reexports: scan.reexports,
                loads: const <String>[],
                opaqueLoads: true,
              ),
            ),
          ),
        );
        expect(
          scan,
          isNot(
            equals(
              ImportScan(
                imports: scan.imports,
                reexports: scan.reexports,
                loads: scan.loads,
                opaqueLoads: false,
              ),
            ),
          ),
        );
        final emptyScan = ImportScan(
          imports: const <ImportBinding>[],
          reexports: const <ImportBinding>[],
          loads: const <String>[],
        );
        expect(emptyScan.toJson().containsKey('opaqueLoads'), isFalse);
        expect(ImportScan.fromJson(emptyScan.toJson()), equals(emptyScan));
        expect(scan.toString(), contains('1'));

        final sm = SourceMapLike(
          version: 3,
          sources: <String>['a.dart'],
          names: const <String>[],
          mappings: '',
        );
        final sk = SkippedCandidate(
          key: 's',
          file: 'a.dart',
          mutator: 'CallExpression',
          range: defaultRange,
          location: defaultLocation,
          original: 'f();',
          replacement: ';',
          rule: 'redundant-call',
          category: SkipCategory.subsumed,
        );
        final ir1 = InstrumentResult(
          code: 'void main() {}',
          map: sm,
          mutants: <Mutant>[defaultMutant],
          skipped: <SkippedCandidate>[sk],
          scopes: <Scope>[defaultScope],
          calls: <CallSite>[call],
          imports: <ImportBinding>[imp],
          loads: <String>['a.dart'],
          reexports: <ImportBinding>[imp],
        );
        final ir2 = InstrumentResult(
          code: 'void main() {}',
          map: sm,
          mutants: <Mutant>[defaultMutant],
          skipped: <SkippedCandidate>[sk],
          scopes: <Scope>[defaultScope],
          calls: <CallSite>[call],
          imports: <ImportBinding>[imp],
          loads: <String>['a.dart'],
          reexports: <ImportBinding>[imp],
        );
        expect(ir1, equals(ir1));
        expect(ir1, equals(ir2));
        expect(ir1.hashCode, equals(ir2.hashCode));
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: 'other',
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: SourceMapLike(
                  version: 2,
                  sources: const <String>[],
                  names: const <String>[],
                  mappings: '',
                ),
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: const <Mutant>[],
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: const <SkippedCandidate>[],
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: const <Scope>[],
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: const <CallSite>[],
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: const <ImportBinding>[],
                loads: ir1.loads,
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: const <String>[],
                reexports: ir1.reexports,
              ),
            ),
          ),
        );
        expect(
          ir1,
          isNot(
            equals(
              InstrumentResult(
                code: ir1.code,
                map: sm,
                mutants: ir1.mutants,
                skipped: ir1.skipped,
                scopes: ir1.scopes,
                calls: ir1.calls,
                imports: ir1.imports,
                loads: ir1.loads,
                reexports: const <ImportBinding>[],
              ),
            ),
          ),
        );
        expect(ir1.toString(), contains('mutants: 1'));
      });

      test('AridOptions and InstrumentOptions', () {
        final disabled = AridOptions.disabled();
        final enabledDefault = AridOptions.enabled();
        final enabledCustom = AridOptions.enabled(
          callees: <String>['print', 'logger.*'],
        );

        expect(disabled.toJson(), isFalse);
        expect(AridOptions.fromJson(false), equals(disabled));
        expect(AridOptions.fromJson(true), equals(enabledDefault));
        expect(
          AridOptions.fromJson(enabledDefault.toJson()),
          equals(enabledDefault),
        );
        expect(
          AridOptions.fromJson(enabledCustom.toJson()),
          equals(enabledCustom),
        );
        expect(
          enabledCustom.hashCode,
          equals(AridOptions.fromJson(enabledCustom.toJson()).hashCode),
        );
        expect(disabled, equals(disabled));
        expect(disabled, isNot(equals(enabledDefault)));
        expect(enabledDefault, isNot(equals(enabledCustom)));
        expect(() => AridOptions.fromJson(42), throwsArgumentError);
        expect(enabledCustom.toString(), contains('true'));

        final opts = InstrumentOptions(
          ranges: <Range>[defaultRange],
          excludedMutators: <String>['StringLiteral'],
          weak: true,
          subsumeCoarse: false,
          minimalRelational: true,
          skipHangs: true,
          enabledMutators: <String>['ArrayElement'],
          arid: enabledCustom,
          identity: 'lib/a.dart',
        );
        final optsCopy = InstrumentOptions(
          ranges: <Range>[defaultRange],
          excludedMutators: <String>['StringLiteral'],
          weak: true,
          subsumeCoarse: false,
          minimalRelational: true,
          skipHangs: true,
          enabledMutators: <String>['ArrayElement'],
          arid: enabledCustom,
          identity: 'lib/a.dart',
        );
        expect(opts, equals(opts));
        expect(opts, equals(optsCopy));
        expect(opts.hashCode, equals(optsCopy.hashCode));
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: const <Range>[],
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: const <String>[],
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                mutators: const <MutatorDefinition>[],
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: false,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: true,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: false,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: false,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: const <String>[],
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                ignorers: const <MutantIgnorer>[],
                arid: opts.arid,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: disabled,
                identity: opts.identity,
              ),
            ),
          ),
        );
        expect(
          opts,
          isNot(
            equals(
              InstrumentOptions(
                ranges: opts.ranges,
                excludedMutators: opts.excludedMutators,
                weak: opts.weak,
                subsumeCoarse: opts.subsumeCoarse,
                minimalRelational: opts.minimalRelational,
                skipHangs: opts.skipHangs,
                enabledMutators: opts.enabledMutators,
                arid: opts.arid,
                identity: 'lib/b.dart',
              ),
            ),
          ),
        );
        expect(opts.toString(), contains('lib/a.dart'));
      });
    },
  );

  group('Results, Snapshots, Planning & Exhaustive Sealed Switches', () {
    test(
      'MutantStatus exhaustive switch (zero wildcards) and JSON round-trip',
      () {
        String describeStatus(MutantStatus status) => switch (status) {
          MutantStatus.killed => 'detected:killed',
          MutantStatus.survived => 'undetected:survived',
          MutantStatus.noCoverage => 'undetected:noCoverage',
          MutantStatus.timeout => 'detected:timeout',
          MutantStatus.runtimeError => 'detected:runtimeError',
          MutantStatus.ignored => 'excluded:ignored',
          MutantStatus.compileError => 'excluded:compileError',
          MutantStatus.pending => 'excluded:pending',
        };

        expect(MutantStatus.values, hasLength(8));
        for (final status in MutantStatus.values) {
          expect(MutantStatus.fromJson(status.toJson()), equals(status));
          expect(describeStatus(status), contains(status.name));
        }
        expect(
          () => MutantStatus.fromJson('InvalidStatus'),
          throwsArgumentError,
        );
      },
    );

    test('KillAttribution, MutantResult, TestInfo, RunSnapshot round-trip & equality', () {
      final attr = KillAttribution(
        tests: <String>['test/a_test.dart#adds'],
        files: <String>['test/b_test.dart'],
        loadErrors: <String>['test/c_test.dart'],
      );
      expect(attr, equals(attr));
      expect(KillAttribution.fromJson(attr.toJson()), equals(attr));
      expect(
        KillAttribution.fromJson(attr.toJson()).hashCode,
        equals(attr.hashCode),
      );
      expect(
        attr,
        isNot(
          equals(
            KillAttribution(
              tests: const <String>[],
              files: attr.files,
              loadErrors: attr.loadErrors,
            ),
          ),
        ),
      );
      expect(
        attr,
        isNot(
          equals(
            KillAttribution(
              tests: attr.tests,
              files: const <String>[],
              loadErrors: attr.loadErrors,
            ),
          ),
        ),
      );
      expect(
        attr,
        isNot(
          equals(
            KillAttribution(
              tests: attr.tests,
              files: attr.files,
              loadErrors: const <String>[],
            ),
          ),
        ),
      );
      expect(attr.toString(), contains('tests: 1'));

      final result = MutantResult(
        key: 'k1',
        file: 'lib/a.dart',
        scopeId: 'add',
        scopeHash: 'h1',
        status: MutantStatus.killed,
        killedBy: <String>['test/a_test.dart#adds'],
        attribution: attr,
        coveredBy: <String>['test/a_test.dart#adds', 'test/a_test.dart#subs'],
        durationMs: 12.5,
        reason: 'error: boom',
        matrix: true,
      );
      expect(result, equals(result));
      final resultRt = MutantResult.fromJson(result.toJson());
      expect(resultRt, equals(result));
      expect(resultRt.hashCode, equals(result.hashCode));
      expect(result.toJson()['matrix'], isTrue);
      expect(() => result.killedBy.add('x'), throwsUnsupportedError);
      expect(() => result.coveredBy.add('x'), throwsUnsupportedError);

      final minimalResult = MutantResult(
        key: 'k2',
        file: 'lib/a.dart',
        scopeId: 'add',
        scopeHash: 'h1',
        status: MutantStatus.survived,
        killedBy: const <String>[],
        coveredBy: const <String>[],
      );
      expect(minimalResult.toJson().containsKey('attribution'), isFalse);
      expect(minimalResult.toJson().containsKey('durationMs'), isFalse);
      expect(minimalResult.toJson().containsKey('reason'), isFalse);
      expect(minimalResult.toJson().containsKey('matrix'), isFalse);
      expect(
        MutantResult.fromJson(minimalResult.toJson()),
        equals(minimalResult),
      );

      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'kX',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/b.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'sub',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h2',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.survived,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: const <String>[],
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: null,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: const <String>[],
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 99.0,
              reason: 'error: boom',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'notInfected',
              matrix: true,
            ),
          ),
        ),
      );
      expect(
        result,
        isNot(
          equals(
            MutantResult(
              key: 'k1',
              file: 'lib/a.dart',
              scopeId: 'add',
              scopeHash: 'h1',
              status: MutantStatus.killed,
              killedBy: result.killedBy,
              attribution: attr,
              coveredBy: result.coveredBy,
              durationMs: 12.5,
              reason: 'error: boom',
              matrix: false,
            ),
          ),
        ),
      );
      expect(result.toString(), contains('Killed'));

      const testInfo = TestInfo(id: 't1', fingerprint: 'fp1', durationMs: 3.5);
      expect(testInfo, equals(testInfo));
      expect(TestInfo.fromJson(testInfo.toJson()), equals(testInfo));
      expect(
        TestInfo.fromJson(testInfo.toJson()).hashCode,
        equals(testInfo.hashCode),
      );
      expect(
        testInfo,
        isNot(
          equals(const TestInfo(id: 't2', fingerprint: 'fp1', durationMs: 3.5)),
        ),
      );
      expect(
        testInfo,
        isNot(
          equals(const TestInfo(id: 't1', fingerprint: 'fp2', durationMs: 3.5)),
        ),
      );
      expect(
        testInfo,
        isNot(
          equals(const TestInfo(id: 't1', fingerprint: 'fp1', durationMs: 4.5)),
        ),
      );
      expect(testInfo.toString(), contains('t1'));

      final snap = RunSnapshot(
        toolVersion: '0.1.0',
        envHash: 'env1',
        results: <MutantResult>[result],
        tests: <TestInfo>[testInfo],
      );
      expect(snap, equals(snap));
      expect(RunSnapshot.fromJson(snap.toJson()), equals(snap));
      expect(
        RunSnapshot.fromJson(snap.toJson()).hashCode,
        equals(snap.hashCode),
      );
      expect(
        snap,
        isNot(
          equals(
            RunSnapshot(
              toolVersion: '0.2.0',
              envHash: 'env1',
              results: snap.results,
              tests: snap.tests,
            ),
          ),
        ),
      );
      expect(
        snap,
        isNot(
          equals(
            RunSnapshot(
              toolVersion: '0.1.0',
              envHash: 'env2',
              results: snap.results,
              tests: snap.tests,
            ),
          ),
        ),
      );
      expect(
        snap,
        isNot(
          equals(
            RunSnapshot(
              toolVersion: '0.1.0',
              envHash: 'env1',
              results: const <MutantResult>[],
              tests: snap.tests,
            ),
          ),
        ),
      );
      expect(
        snap,
        isNot(
          equals(
            RunSnapshot(
              toolVersion: '0.1.0',
              envHash: 'env1',
              results: snap.results,
              tests: const <TestInfo>[],
            ),
          ),
        ),
      );
      expect(snap.toString(), contains('0.1.0'));
    });

    test('PlanOptions, InfectionData, AffectedChanges, PlanInput', () {
      const opts = PlanOptions(timeoutFactor: 1.5, timeoutMs: 5000);
      expect(opts, equals(opts));
      expect(PlanOptions.fromJson(opts.toJson()), equals(opts));
      expect(
        PlanOptions.fromJson(opts.toJson()).hashCode,
        equals(opts.hashCode),
      );
      expect(
        opts,
        isNot(equals(const PlanOptions(timeoutFactor: 2.0, timeoutMs: 5000))),
      );
      expect(
        opts,
        isNot(equals(const PlanOptions(timeoutFactor: 1.5, timeoutMs: 4000))),
      );
      expect(const PlanOptions().toJson(), isEmpty);
      expect(opts.toString(), contains('5000'));

      final inf1 = InfectionData(
        infected: <String, List<String>>{
          'k1': <String>['t1'],
        },
        observed: <String>{'t1', 't2'},
      );
      final inf2 = InfectionData(
        infected: <String, List<String>>{
          'k1': <String>['t1'],
        },
        observed: <String>{'t2', 't1'},
      );
      expect(inf1, equals(inf1));
      expect(inf1, equals(inf2));
      expect(inf1.hashCode, equals(inf2.hashCode));
      expect(
        inf1,
        isNot(
          equals(
            InfectionData(
              infected: <String, List<String>>{
                'k2': <String>['t1'],
              },
              observed: inf1.observed,
            ),
          ),
        ),
      );
      expect(
        inf1,
        isNot(
          equals(
            InfectionData(
              infected: <String, List<String>>{
                'k1': <String>['t2'],
              },
              observed: inf1.observed,
            ),
          ),
        ),
      );
      expect(
        inf1,
        isNot(
          equals(
            InfectionData(
              infected: const <String, List<String>>{},
              observed: inf1.observed,
            ),
          ),
        ),
      );
      expect(
        inf1,
        isNot(
          equals(
            InfectionData(infected: inf1.infected, observed: <String>{'t1'}),
          ),
        ),
      );
      expect(
        inf1,
        isNot(
          equals(
            InfectionData(
              infected: inf1.infected,
              observed: <String>{'t1', 't3'},
            ),
          ),
        ),
      );
      expect(inf1.toString(), contains('infected: 1'));

      final aff1 = AffectedChanges(
        tests: <String>{'t1'},
        scopes: <String>{'f#a'},
      );
      final aff2 = AffectedChanges(
        tests: <String>{'t1'},
        scopes: <String>{'f#a'},
      );
      expect(aff1, equals(aff1));
      expect(aff1, equals(aff2));
      expect(aff1.hashCode, equals(aff2.hashCode));
      expect(
        aff1,
        isNot(equals(AffectedChanges(tests: null, scopes: <String>{'f#a'}))),
      );
      expect(
        aff1,
        isNot(
          equals(
            AffectedChanges(tests: <String>{'t2'}, scopes: <String>{'f#a'}),
          ),
        ),
      );
      expect(
        aff1,
        isNot(equals(AffectedChanges(tests: <String>{'t1'}, scopes: null))),
      );
      expect(
        aff1,
        isNot(
          equals(
            AffectedChanges(tests: <String>{'t1'}, scopes: <String>{'f#b'}),
          ),
        ),
      );
      expect(AffectedChanges().hashCode, equals(AffectedChanges().hashCode));
      expect(aff1.toString(), contains('t1'));

      final input = PlanInput(
        mutants: <Mutant>[defaultMutant],
        tests: const <TestInfo>[
          TestInfo(id: 't1', fingerprint: 'f1', durationMs: 1.0),
        ],
        coverage: <String, List<String>>{
          'k1': <String>['t1'],
        },
        staticKeys: <String>{'k2'},
        staticTests: <String, List<String>>{
          'k2': <String>['t1'],
        },
        infection: inf1,
        previous: null,
        toolVersion: '0.1.0',
        envHash: 'e1',
        options: opts,
        affected: aff1,
        killMatrix: true,
      );
      expect(input.killMatrix, isTrue);
      expect(() => input.mutants.add(defaultMutant), throwsUnsupportedError);
      expect(() => input.coverage!['k1']!.add('t2'), throwsUnsupportedError);
      expect(() => input.staticKeys.add('k3'), throwsUnsupportedError);
      expect(input.toString(), contains('mutants: 1'));

      final inputNoCov = PlanInput(
        mutants: const <Mutant>[],
        tests: const <TestInfo>[],
        coverage: null,
        staticKeys: const <String>{},
        previous: null,
        toolVersion: '0.1.0',
        envHash: 'e1',
      );
      expect(inputNoCov.coverage, isNull);
      expect(inputNoCov.staticTests, isNull);
      expect(inputNoCov.killMatrix, isFalse);
    });

    test('Sealed PlanEntry exhaustive switch (zero wildcards) & equality', () {
      String classifyEntry(PlanEntry entry) => switch (entry) {
        IgnoredPlanEntry(:final reason) => 'ignored:$reason',
        ReusePlanEntry(:final result) => 'reuse:${result.status.wireName}',
        NoCoveragePlanEntry() => 'noCoverage',
        NotInfectedPlanEntry() => 'notInfected',
        RunPlanEntry(:final tests, :final isStatic) =>
          'run:${tests.length}:${isStatic ? 'static' : 'dynamic'}',
      };

      final res = MutantResult(
        key: defaultMutant.key,
        file: defaultMutant.file,
        scopeId: defaultMutant.scope.id,
        scopeHash: defaultMutant.scope.hash,
        status: MutantStatus.killed,
        killedBy: const <String>['t1'],
        coveredBy: const <String>['t1'],
      );
      final otherMutant = Mutant(
        key: 'kOther',
        file: defaultMutant.file,
        mutator: defaultMutant.mutator,
        range: defaultMutant.range,
        location: defaultMutant.location,
        original: defaultMutant.original,
        replacement: defaultMutant.replacement,
        scope: defaultMutant.scope,
      );

      final ignored = IgnoredPlanEntry(
        mutant: defaultMutant,
        reason: 'disabled',
      );
      final reuse = ReusePlanEntry(mutant: defaultMutant, result: res);
      final noCov = NoCoveragePlanEntry(mutant: defaultMutant);
      final notInf = NotInfectedPlanEntry(mutant: defaultMutant);
      final run = RunPlanEntry(
        mutant: defaultMutant,
        tests: <String>['t1', 't2'],
        isStatic: true,
        timeoutMs: 5010.0,
      );

      expect(classifyEntry(ignored), equals('ignored:disabled'));
      expect(classifyEntry(reuse), equals('reuse:Killed'));
      expect(classifyEntry(noCov), equals('noCoverage'));
      expect(classifyEntry(notInf), equals('notInfected'));
      expect(classifyEntry(run), equals('run:2:static'));
      expect(
        classifyEntry(
          RunPlanEntry(
            mutant: defaultMutant,
            tests: const <String>[],
            isStatic: false,
            timeoutMs: 100,
          ),
        ),
        equals('run:0:dynamic'),
      );

      expect(ignored, equals(ignored));
      expect(
        ignored,
        equals(IgnoredPlanEntry(mutant: defaultMutant, reason: 'disabled')),
      );
      expect(
        ignored.hashCode,
        equals(
          IgnoredPlanEntry(mutant: defaultMutant, reason: 'disabled').hashCode,
        ),
      );
      expect(
        ignored,
        isNot(
          equals(IgnoredPlanEntry(mutant: otherMutant, reason: 'disabled')),
        ),
      );
      expect(
        ignored,
        isNot(equals(IgnoredPlanEntry(mutant: defaultMutant, reason: 'other'))),
      );
      expect(ignored.toString(), contains('disabled'));

      expect(reuse, equals(reuse));
      expect(reuse, equals(ReusePlanEntry(mutant: defaultMutant, result: res)));
      expect(
        reuse.hashCode,
        equals(ReusePlanEntry(mutant: defaultMutant, result: res).hashCode),
      );
      expect(
        reuse,
        isNot(equals(ReusePlanEntry(mutant: otherMutant, result: res))),
      );
      expect(
        reuse,
        isNot(
          equals(
            ReusePlanEntry(
              mutant: defaultMutant,
              result: MutantResult(
                key: 'x',
                file: 'f',
                scopeId: 's',
                scopeHash: 'h',
                status: MutantStatus.survived,
                killedBy: const <String>[],
                coveredBy: const <String>[],
              ),
            ),
          ),
        ),
      );
      expect(reuse.toString(), contains('Killed'));

      expect(noCov, equals(noCov));
      expect(noCov, equals(NoCoveragePlanEntry(mutant: defaultMutant)));
      expect(
        noCov.hashCode,
        equals(NoCoveragePlanEntry(mutant: defaultMutant).hashCode),
      );
      expect(noCov, isNot(equals(NoCoveragePlanEntry(mutant: otherMutant))));
      expect(noCov, isNot(equals(notInf)));
      expect(noCov.toString(), contains('k1'));

      expect(notInf, equals(notInf));
      expect(notInf, equals(NotInfectedPlanEntry(mutant: defaultMutant)));
      expect(
        notInf.hashCode,
        equals(NotInfectedPlanEntry(mutant: defaultMutant).hashCode),
      );
      expect(notInf, isNot(equals(NotInfectedPlanEntry(mutant: otherMutant))));
      expect(notInf.toString(), contains('k1'));

      expect(run, equals(run));
      expect(
        run,
        equals(
          RunPlanEntry(
            mutant: defaultMutant,
            tests: <String>['t1', 't2'],
            isStatic: true,
            timeoutMs: 5010.0,
          ),
        ),
      );
      expect(
        run.hashCode,
        equals(
          RunPlanEntry(
            mutant: defaultMutant,
            tests: <String>['t1', 't2'],
            isStatic: true,
            timeoutMs: 5010.0,
          ).hashCode,
        ),
      );
      expect(
        run,
        isNot(
          equals(
            RunPlanEntry(
              mutant: otherMutant,
              tests: <String>['t1', 't2'],
              isStatic: true,
              timeoutMs: 5010.0,
            ),
          ),
        ),
      );
      expect(
        run,
        isNot(
          equals(
            RunPlanEntry(
              mutant: defaultMutant,
              tests: <String>['t1'],
              isStatic: true,
              timeoutMs: 5010.0,
            ),
          ),
        ),
      );
      expect(
        run,
        isNot(
          equals(
            RunPlanEntry(
              mutant: defaultMutant,
              tests: <String>['t1', 't2'],
              isStatic: false,
              timeoutMs: 5010.0,
            ),
          ),
        ),
      );
      expect(
        run,
        isNot(
          equals(
            RunPlanEntry(
              mutant: defaultMutant,
              tests: <String>['t1', 't2'],
              isStatic: true,
              timeoutMs: 6000.0,
            ),
          ),
        ),
      );
      expect(run.toString(), contains('tests: 2'));
    });

    test(
      'Plugin contracts: MutatorVisitContext, MutationSpec, MutatorPlugin',
      () {
        const ctx = MutatorVisitContext(
          source: 'int add(int a, int b) => a + b;',
          parent: null,
          key: 'body',
        );
        expect(ctx.text(const Range(start: 25, end: 30)), equals('a + b'));

        final spec = MutationSpec(
          replacement: 'a - b',
          range: const Range(start: 25, end: 30),
        );
        final specCopy = MutationSpec(
          replacement: 'a - b',
          range: const Range(start: 25, end: 30),
        );
        expect(identical(spec, specCopy), isFalse);
        expect(spec, equals(spec));
        expect(spec, equals(specCopy));
        expect(spec.hashCode, equals(specCopy.hashCode));
        expect(
          spec,
          isNot(
            equals(
              const MutationSpec(
                replacement: 'a * b',
                range: Range(start: 25, end: 30),
              ),
            ),
          ),
        );
        expect(spec, isNot(equals(const MutationSpec(replacement: 'a - b'))));
        expect(spec.toString(), contains('a - b'));

        final plugin = MutatorPlugin(
          name: 'custom',
          mutators: const <MutatorDefinition>[],
          ignorers: const <MutantIgnorer>[],
          aridCallees: <String>['metrics.*'],
        );
        expect(plugin.name, equals('custom'));
        expect(plugin.aridCallees, equals(<String>['metrics.*']));
        expect(() => plugin.aridCallees!.add('x'), throwsUnsupportedError);
      },
    );
  });

  group('Runner contracts', () {
    test('TestLocation, SpawnedCommand, DryRunResult, RunMutantOptions, MutantRunResult', () {
      expect(RECURSIVE_READ, equals('\u0000**'));

      const loc = TestLocation(
        moduleId: 'test/a_test.dart',
        taskId: '1',
        projectName: 'unit',
      );
      expect(TestLocation.fromJson(loc.toJson()), equals(loc));
      expect(
        loc.hashCode,
        equals(TestLocation.fromJson(loc.toJson()).hashCode),
      );

      final cmd = SpawnedCommand(
        argv: <String>['dart', '--version'],
        cwd: '/tmp',
      );
      expect(SpawnedCommand.fromJson(cmd.toJson()), equals(cmd));
      expect(
        cmd.hashCode,
        equals(SpawnedCommand.fromJson(cmd.toJson()).hashCode),
      );

      final empty = DryRunResult.empty();
      expect(empty.tests, isEmpty);
      expect(empty.coverage, isEmpty);
      expect(empty.staticKeys, isEmpty);

      const runOpts = RunMutantOptions(
        timeoutMs: 5000,
        stallMs: 10000,
        isStatic: true,
        hitLimit: 10000,
        earlyExit: true,
      );
      expect(
        runOpts,
        equals(
          const RunMutantOptions(
            timeoutMs: 5000,
            stallMs: 10000,
            isStatic: true,
            hitLimit: 10000,
            earlyExit: true,
          ),
        ),
      );

      final runRes = MutantRunResult(
        status: MutantStatus.timeout,
        killedBy: const <String>[],
        durationMs: 42.0,
        timeoutCause: TimeoutCause.hitLimit,
      );
      expect(MutantRunResult.fromJson(runRes.toJson()), equals(runRes));
      expect(
        () => MutantRunResult(
          status: MutantStatus.ignored,
          killedBy: const <String>[],
          durationMs: 0,
        ),
        throwsArgumentError,
      );

      final report = RunReport(
        tests: <RunTestReport>[
          RunTestReport(
            id: 'test/a_test.dart#t1',
            failed: true,
            messages: <String>['boom'],
          ),
        ],
        fileErrors: const <FileErrorReport>[
          FileErrorReport(file: 'test/b_test.dart', message: 'load error'),
        ],
        runErrors: const <String>[],
        selected: <String>{'test/a_test.dart#t1'},
      );
      expect(report.tests, hasLength(1));

      final portable = PortableFlags.fromInstrumentOptions(
        InstrumentOptions(
          arid: AridOptions.disabled(),
          excludedMutators: <String>['Regex'],
          weak: false,
          subsumeCoarse: true,
          minimalRelational: true,
          skipHangs: true,
          enabledMutators: <String>['ArrayElement'],
        ),
      );
      expect(PortableFlags.fromJson(portable.toJson()), equals(portable));

      expect(
        testFileOf('test/a_test.dart#group adds'),
        equals('test/a_test.dart'),
      );
      expect(testFileOf('no-hash'), equals(''));

      final dedup = numberDuplicates();
      expect(dedup('a'), equals('a'));
      expect(dedup('a'), equals('a#2'));
      expect(dedup('a'), equals('a#3'));
      expect(dedup('b'), equals('b'));

      const setupErr = RunnerSetupError('bad config');
      expect(setupErr.toString(), equals('RunnerSetupError: bad config'));
      expect(describeError(setupErr), equals('RunnerSetupError: bad config'));
    });
  });

  group('Golden fixtures sanity', () {
    test('upstream golden fixtures exist and parse cleanly', () {
      final planJson = jsonDecode(
        File('test/fixtures/golden/plan.json').readAsStringSync(),
      ) as List<Object?>;
      expect(planJson, hasLength(3));

      final cyrb53Json = jsonDecode(
        File('test/fixtures/golden/cyrb53_vectors.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(cyrb53Json['algorithm'], equals('cyrb53'));
      expect(
        (cyrb53Json['vectors']! as List<Object?>).length,
        greaterThanOrEqualTo(20),
      );

      final diffJson = jsonDecode(
        File('test/fixtures/golden/diff_vectors.json').readAsStringSync(),
      ) as Map<String, Object?>;
      expect(
        (diffJson['diffCases']! as List<Object?>).length,
        greaterThanOrEqualTo(30),
      );
      expect(
        (diffJson['lineRangeCases']! as List<Object?>).length,
        greaterThanOrEqualTo(7),
      );
    });
  });

  group('kiri_check PBT invariants', () {
    final posArb = combine2(
      integer(min: 1, max: 10000),
      integer(min: 0, max: 500),
    ).map((tuple) => Position(line: tuple.$1, column: tuple.$2));

    final rangeArb = combine2(
      integer(min: 0, max: 50000),
      integer(min: 0, max: 1000),
    ).map((tuple) => Range(start: tuple.$1, end: tuple.$1 + tuple.$2));

    final locationArb = combine2(
      posArb,
      posArb,
    ).map((tuple) => Location(start: tuple.$1, end: tuple.$2));

    final statusArb = constantFrom(MutantStatus.values);

    final mutantResultArb =
        combine8(
          string(minLength: 1, maxLength: 16),
          string(minLength: 1, maxLength: 24),
          string(minLength: 1, maxLength: 16),
          string(minLength: 1, maxLength: 16),
          statusArb,
          list(string(minLength: 1, maxLength: 16), maxLength: 4),
          list(string(minLength: 1, maxLength: 16), maxLength: 4),
          boolean(),
        ).map(
          (t) => MutantResult(
            key: t.$1,
            file: t.$2,
            scopeId: t.$3,
            scopeHash: t.$4,
            status: t.$5,
            killedBy: t.$6,
            coveredBy: t.$7,
            matrix: t.$8,
          ),
        );

    property('Range equality, hashCode, length, and JSON round-trip', () {
      forAll(rangeArb, (Range r) {
        final decoded = Range.fromJson(
          jsonDecode(jsonEncode(r.toJson())) as Map<String, Object?>,
        );
        expect(decoded, equals(r));
        expect(r, equals(decoded));
        expect(decoded.hashCode, equals(r.hashCode));
        expect(r.length, equals(r.end - r.start));
        expect(r.isEmpty, equals(r.length == 0));
      }, maxExamples: 100);
    });

    property('Location equality, hashCode, and JSON round-trip', () {
      forAll(locationArb, (Location loc) {
        final decoded = Location.fromJson(
          jsonDecode(jsonEncode(loc.toJson())) as Map<String, Object?>,
        );
        expect(decoded, equals(loc));
        expect(loc, equals(decoded));
        expect(decoded.hashCode, equals(loc.hashCode));
      }, maxExamples: 100);
    });

    property('MutantResult equality, hashCode, and JSON round-trip', () {
      forAll(mutantResultArb, (MutantResult result) {
        final decoded = MutantResult.fromJson(
          jsonDecode(jsonEncode(result.toJson())) as Map<String, Object?>,
        );
        expect(decoded, equals(result));
        expect(result, equals(decoded));
        expect(decoded.hashCode, equals(result.hashCode));
      }, maxExamples: 100);
    });
  });
}
