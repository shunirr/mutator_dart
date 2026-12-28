import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:mutator_dart/src/report/simplify_report.dart';
import 'package:test/test.dart';

late int _nextKey;

ReportEntry makeEntry(
  String mutator,
  String original,
  String replacement, {
  MutantStatus status = MutantStatus.survived,
  int line = 2,
  int column = 2,
  String file = '/p/src/a.dart',
  String scopeId = 'normalize',
  int scopeStart = 1,
  int scopeEnd = 10,
  int rangeStart = 0,
  String? key,
  ReportFocus? focus,
  String? reason,
  String? accepted,
  List<String> coveredBy = const <String>['a_test.dart#x'],
}) => ReportEntry(
  mutant: Mutant(
    key: key ?? 'k${_nextKey++}',
    file: file,
    mutator: mutator,
    range: Range(start: rangeStart, end: rangeStart + 1),
    location: Location(
      start: Position(line: line, column: column),
      end: Position(line: line, column: column + 1),
    ),
    original: original,
    replacement: replacement,
    scope: Scope(
      id: scopeId,
      hash: 'h',
      range: const Range(start: 0, end: 1),
      location: Location(
        start: Position(line: scopeStart, column: 0),
        end: Position(line: scopeEnd, column: 1),
      ),
    ),
  ),
  status: status,
  source: ReportSource.run,
  killedBy: const <String>[],
  coveredBy: coveredBy,
  focus: focus,
  reason: reason,
  accepted: accepted,
);

Report makeReport(
  List<ReportEntry> entries, {
  ReportScope scope = ReportScope.all,
  List<String>? childProcessMutants,
}) => Report(
  entries: entries,
  executed: entries.length,
  dryRunFiles: const <String>[],
  score: 0,
  scope: scope,
  durationMs: 1,
  notRun: const NotRunCounts(sampled: 0, budget: 0),
  childProcessMutants: childProcessMutants,
);

void main() {
  setUp(() {
    _nextKey = 0;
  });

  group('removalKind', () {
    test('recognizes statement, block, condition, optional chain and method call removals', () {
      Mutant m(String mutator, String original, String replacement) =>
          makeEntry(mutator, original, replacement).mutant;
      expect(
        removalKind(m('CallExpression', 'cache.clear();', ';')),
        equals(RemovalKind.statement),
      );
      expect(
        removalKind(m('BlockStatement', '{ return x; }', '{}')),
        equals(RemovalKind.block),
      );
      expect(
        removalKind(m('ConditionalExpression', 'x == null', 'false')),
        equals(RemovalKind.condition),
      );
      expect(
        removalKind(m('ConditionalExpression', 'x == null', 'true')),
        equals(RemovalKind.condition),
      );
      expect(
        removalKind(m('OptionalChaining', '?.', '.')),
        equals(RemovalKind.optionalChain),
      );
      expect(
        removalKind(m('OptionalChaining', '?.', '')),
        equals(RemovalKind.optionalChain),
      );
      expect(
        removalKind(m('MethodExpression', 's.trim()', 's')),
        equals(RemovalKind.methodCall),
      );
    });

    test(
      'leaves out value-changing mutants and incomplete method call matches',
      () {
        Mutant m(String mutator, String original, String replacement) =>
            makeEntry(mutator, original, replacement).mutant;
        expect(
          removalKind(m('MethodExpression', 'endsWith', 'startsWith')),
          isNull,
        );
        expect(removalKind(m('MethodExpression', 'ab', 'ab')), isNull);
        expect(removalKind(m('MethodExpression', 'ab', 'x')), isNull);
        expect(removalKind(m('MethodExpression', 's.trim()', '')), isNull);
        expect(removalKind(m('ConditionalExpression', 'x', 'maybe')), isNull);
        expect(removalKind(m('EqualityOperator', 'a < b', 'a <= b')), isNull);
        expect(removalKind(m('ArrowFunction', 'x + 1', 'undefined')), isNull);
        expect(
          removalKind(m('FnValue', '{ return x; }', '{ return 0; }')),
          isNull,
        );
        expect(removalKind(m('StringLiteral', '"a"', '""')), isNull);
      },
    );
  });

  group('isSimplifyCandidate', () {
    test(
      'requires survived, observable removal, and not in a child process',
      () {
        final survived = makeEntry('CallExpression', 'f();', ';');
        final noCoverage = makeEntry(
          'CallExpression',
          'f();',
          ';',
          status: MutantStatus.noCoverage,
        );
        final notRemoval = makeEntry('EqualityOperator', 'a < b', 'a <= b');
        expect(isSimplifyCandidate(survived, const <String>{}), isTrue);
        expect(
          isSimplifyCandidate(survived, <String>{survived.mutant.key}),
          isFalse,
        );
        expect(isSimplifyCandidate(noCoverage, const <String>{}), isFalse);
        expect(isSimplifyCandidate(notRemoval, const <String>{}), isFalse);
      },
    );
  });

  group('simplifyCandidates', () {
    test('keeps covered survivors of removals grouped by enclosing function in source order', () {
      final guard = makeEntry(
        'ConditionalExpression',
        'x == null',
        'false',
        line: 3,
      );
      final call = makeEntry('CallExpression', 'log(x);', ';', line: 2);
      final other = makeEntry(
        'BlockStatement',
        '{ y++; }',
        '{}',
        line: 12,
        scopeId: 'other',
      );
      final groups = simplifyCandidates(
        makeReport(<ReportEntry>[
          guard,
          call,
          other,
          makeEntry(
            'BlockStatement',
            '{ a(); }',
            '{}',
            status: MutantStatus.noCoverage,
          ),
          makeEntry(
            'BlockStatement',
            '{ a(); }',
            '{}',
            status: MutantStatus.killed,
          ),
          makeEntry(
            'BlockStatement',
            '{ a(); }',
            '{}',
            status: MutantStatus.ignored,
            accepted: 'needed for perf',
          ),
          makeEntry(
            'BlockStatement',
            '{ a(); }',
            '{}',
            status: MutantStatus.ignored,
            reason: 'equivalent: x',
          ),
          makeEntry('EqualityOperator', 'a < b', 'a <= b'),
        ]),
        '/p',
      );
      expect(
        groups.map((SimplifyGroup g) => g.toJson()).toList(),
        equals(<Map<String, Object?>>[
          <String, Object?>{
            'file': 'src/a.dart',
            'scope': 'normalize',
            'startLine': 1,
            'endLine': 10,
            'candidates': <Map<String, Object?>>[
              <String, Object?>{
                'key': call.mutant.key,
                'kind': 'statement',
                'line': 2,
                'column': 3,
                'mutator': 'CallExpression',
                'original': 'log(x);',
                'replacement': ';',
              },
              <String, Object?>{
                'key': guard.mutant.key,
                'kind': 'condition',
                'line': 3,
                'column': 3,
                'mutator': 'ConditionalExpression',
                'original': 'x == null',
                'replacement': 'false',
              },
            ],
          },
          <String, Object?>{
            'file': 'src/a.dart',
            'scope': 'other',
            'startLine': 1,
            'endLine': 10,
            'candidates': <Map<String, Object?>>[
              <String, Object?>{
                'key': other.mutant.key,
                'kind': 'block',
                'line': 12,
                'column': 3,
                'mutator': 'BlockStatement',
                'original': '{ y++; }',
                'replacement': '{}',
              },
            ],
          },
        ]),
      );
    });

    test('ordering is deterministic and handles range/line/key tie-breaks', () {
      final b = makeEntry(
        'CallExpression',
        'b();',
        ';',
        file: '/p/src/z.dart',
        rangeStart: 2,
        line: 2,
        key: 'b',
      );
      final a = makeEntry(
        'CallExpression',
        'a();',
        ';',
        file: '/p/src/a.dart',
        rangeStart: 4,
        line: 2,
        key: 'a',
      );
      final earlierRange = makeEntry(
        'CallExpression',
        'c();',
        ';',
        file: '/p/src/a.dart',
        rangeStart: 1,
        line: 9,
        key: 'c',
      );
      final keyA = makeEntry(
        'CallExpression',
        'd();',
        ';',
        file: '/p/src/a.dart',
        rangeStart: 1,
        line: 9,
        key: 'a-key',
      );
      final lineEarlier = makeEntry(
        'CallExpression',
        'e();',
        ';',
        file: '/p/src/a.dart',
        rangeStart: 1,
        line: 3,
        key: 'z-key',
      );
      final groups = simplifyCandidates(
        makeReport(<ReportEntry>[b, a, earlierRange, keyA, lineEarlier]),
        '/p',
      );
      expect(groups, hasLength(2));
      final aCandidates = groups
          .firstWhere((SimplifyGroup g) => g.file == 'src/a.dart')
          .candidates;
      expect(
        aCandidates.map((SimplifyCandidate c) => c.key).toList(),
        equals(<String>['z-key', 'a-key', 'c', 'a']),
      );
      expect(groups[1].file, equals('src/z.dart'));
    });

    test(
      'marks survivors no test infects and leaves out child-process mutants',
      () {
        final notInfected = makeEntry(
          'ConditionalExpression',
          'x == null',
          'false',
          reason: 'notInfected',
        );
        final spawned = makeEntry('CallExpression', 'run();', ';');
        final groups = simplifyCandidates(
          makeReport(
            <ReportEntry>[notInfected, spawned],
            childProcessMutants: <String>[spawned.mutant.key],
          ),
          '/p',
        );
        expect(groups, hasLength(1));
        expect(
          groups.single.candidates.single.toJson(),
          equals(<String, Object?>{
            'key': notInfected.mutant.key,
            'kind': 'condition',
            'line': 2,
            'column': 3,
            'mutator': 'ConditionalExpression',
            'original': 'x == null',
            'replacement': 'false',
            'notInfected': true,
          }),
        );
        final noChild = simplifyCandidates(
          makeReport(<ReportEntry>[notInfected]),
          '/p',
        );
        expect(noChild.single.candidates, hasLength(1));
      },
    );

    test('with --since only reported mutants are included', () {
      final inDiff = makeEntry(
        'CallExpression',
        'a();',
        ';',
        focus: ReportFocus.diff,
      );
      final context = makeEntry('CallExpression', 'b();', ';');
      final recheck = makeEntry(
        'CallExpression',
        'c();',
        ';',
        focus: ReportFocus.recheck,
      );
      final groups = simplifyCandidates(
        makeReport(<ReportEntry>[
          inDiff,
          context,
          recheck,
        ], scope: ReportScope.diff),
        '/p',
      );
      expect(
        groups
            .expand((SimplifyGroup g) => g.candidates)
            .map((SimplifyCandidate c) => c.key)
            .toList(),
        equals(<String>[inDiff.mutant.key, recheck.mutant.key]),
      );
    });

    test('reads optional-chain source lines safely and caches them', () {
      final reads = <String>[];
      List<String>? read(String file) {
        reads.add(file);
        return <String>['first', '  return user?.name;', 'third'];
      }

      final line1 = makeEntry(
        'OptionalChaining',
        '?.',
        '.',
        line: 1,
        file: '/p/src/lines.dart',
      );
      final line2 = makeEntry(
        'OptionalChaining',
        '?.',
        '.',
        line: 2,
        file: '/p/src/lines.dart',
      );
      final lineZero = makeEntry(
        'OptionalChaining',
        '?.',
        '.',
        line: 0,
        file: '/p/src/lines.dart',
      );
      final lineTooBig = makeEntry(
        'OptionalChaining',
        '?.',
        '.',
        line: 4,
        file: '/p/src/lines.dart',
      );
      final statement = makeEntry(
        'CallExpression',
        'f();',
        ';',
        line: 2,
        file: '/p/src/lines.dart',
      );
      final groups = simplifyCandidates(
        makeReport(<ReportEntry>[
          line2,
          line1,
          lineZero,
          lineTooBig,
          statement,
        ]),
        '/p',
        readLines: read,
      );
      expect(reads, equals(<String>['/p/src/lines.dart']));
      final byKey = <String, SimplifyCandidate>{
        for (final c in groups.expand((SimplifyGroup g) => g.candidates))
          c.key: c,
      };
      expect(byKey[line1.mutant.key]!.code, equals('first'));
      expect(byKey[line2.mutant.key]!.code, equals('return user?.name;'));
      expect(
        byKey[line2.mutant.key]!.toJson()['code'],
        equals('return user?.name;'),
      );
      expect(byKey[lineZero.mutant.key]!.code, isNull);
      expect(byKey[lineTooBig.mutant.key]!.code, isNull);
      expect(byKey[statement.mutant.key]!.code, isNull);
    });

    test('candidates default to notInfected false', () {
      const candidate = SimplifyCandidate(
        key: 'k',
        kind: RemovalKind.statement,
        line: 1,
        column: 1,
        mutator: 'CallExpression',
        original: 'f();',
        replacement: ';',
      );
      expect(candidate.notInfected, isFalse);
      expect(candidate.toJson().containsKey('notInfected'), isFalse);
    });

    test('missing files yield no optional-chain source line', () {
      final optional = makeEntry(
        'OptionalChaining',
        '?.',
        '.',
        file: '/does/not/exist.dart',
      );
      final groups = simplifyCandidates(
        makeReport(<ReportEntry>[optional]),
        '/',
      );
      expect(groups.single.candidates.single.code, isNull);
    });
  });

  group('formatSimplify', () {
    test('frames candidates as possibly unnecessary code per function with removed code', () {
      final text = formatSimplify(
        simplifyCandidates(
          makeReport(<ReportEntry>[
            makeEntry('ConditionalExpression', 'x == null', 'false', line: 3),
            makeEntry('CallExpression', 'cache.clear();', ';', line: 4),
            makeEntry(
              'OptionalChaining',
              '?.',
              '.',
              line: 5,
              reason: 'notInfected',
            ),
            makeEntry(
              'BlockStatement',
              '{\n    return   fallback;\n  }',
              '{}',
              line: 2,
              file: '/p/src/b.dart',
              scopeId: 'Cache.get',
            ),
            makeEntry('MethodExpression', 'name.trim()', 'name', line: 6),
          ]),
          '/p',
        ),
      );
      expect(
        text,
        equals(
          <String>[
            'may be unnecessary - no test observes the removal of this code (5 candidates in 2 functions):',
            'each is also listed as a test gap in the summary; remove the code, or add a test that needs it.',
            '',
            'src/a.dart  normalize (lines 1-10)',
            '  3:3  condition always false  x == null',
            '  4:3  statement removed       cache.clear();',
            '  5:3  ?. replaced by .        ?.  (no test reaches it with a value it changes)',
            '  6:3  call dropped            .trim()',
            '',
            'src/b.dart  Cache.get (lines 1-10)',
            '  2:3  block emptied           { return fallback; }',
          ].join('\n'),
        ),
      );
    });

    test(
      'shows the source line for an optional chain and labels all kinds',
      () {
        final groups = simplifyCandidates(
          makeReport(<ReportEntry>[
            makeEntry('OptionalChaining', '?.', '.', line: 2),
          ]),
          '/p',
          readLines: (String file) => <String>[
            'function f(user) {',
            '  return user?.name;',
            '}',
          ],
        );
        expect(groups[0].candidates[0].code, equals('return user?.name;'));
        expect(
          formatSimplify(groups),
          contains('  2:3  ?. replaced by .        return user?.name;'),
        );

        final labels = formatSimplify(
          simplifyCandidates(
            makeReport(<ReportEntry>[
              makeEntry('ConditionalExpression', 'x', 'true', line: 1),
              makeEntry('OptionalChaining', '?.', '', line: 2, column: 8),
            ]),
            '/p',
            readLines: (String file) => <String>['', '  x?.y'],
          ),
        );
        expect(labels, contains('condition always true'));
        expect(labels, contains('?. removed'));
        expect(labels, contains('  2:9  ?. removed'));
        expect(labels, contains('x?.y'));
      },
    );

    test('pads coordinates to the widest candidate in the function', () {
      final text = formatSimplify(
        simplifyCandidates(
          makeReport(<ReportEntry>[
            makeEntry(
              'ConditionalExpression',
              'x',
              'false',
              line: 2,
              column: 2,
            ),
            makeEntry(
              'ConditionalExpression',
              'y',
              'false',
              line: 10,
              column: 9,
            ),
          ]),
          '/p',
        ),
      );
      expect(text, contains('  2:3    condition always false  x'));
      expect(text, contains('  10:10  condition always false  y'));
    });

    test('truncates long removed text to 80 characters', () {
      final long = 'x' * 100;
      final text = formatSimplify(
        simplifyCandidates(
          makeReport(<ReportEntry>[makeEntry('CallExpression', long, ';')]),
          '/p',
        ),
      );
      expect(text, contains('${'x' * 79}…'));
      expect(text, isNot(contains('x' * 81)));
    });

    test('uses singular plural labels and reports no candidates', () {
      final single = formatSimplify(
        simplifyCandidates(
          makeReport(<ReportEntry>[makeEntry('CallExpression', 'a();', ';')]),
          '/p',
        ),
      );
      expect(
        single,
        startsWith(
          'may be unnecessary - no test observes the removal of this code (1 candidate in 1 function):',
        ),
      );
      expect(
        formatSimplify(const <SimplifyGroup>[]),
        equals(
          'may be unnecessary - no candidates: every removal is observed by a test, or not covered',
        ),
      );
      expect(
        formatSimplify(<SimplifyGroup>[
          SimplifyGroup(
            file: 'src/a.dart',
            scope: 'f',
            startLine: 1,
            endLine: 2,
            candidates: <SimplifyCandidate>[],
          ),
        ]),
        equals(
          'may be unnecessary - no candidates: every removal is observed by a test, or not covered',
        ),
      );
    });
  });
}
