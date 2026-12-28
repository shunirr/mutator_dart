import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/policy/accepted.dart';
import 'package:mutator_dart/src/policy/config.dart';
import 'package:mutator_dart/src/policy/gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const location = Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 1),
  );

  ReportEntry entry(String key, MutantStatus status) => ReportEntry(
    mutant: Mutant(
      key: key,
      file: 'lib/a.dart',
      mutator: 'ArithmeticOperator',
      range: const Range(start: 0, end: 1),
      location: location,
      original: '+',
      replacement: '-',
      scope: Scope(
        id: 's',
        hash: 'h',
        range: const Range(start: 0, end: 1),
        location: location,
      ),
    ),
    status: status,
    source: ReportSource.run,
    killedBy: const <String>[],
    coveredBy: const <String>[],
  );

  group('applyAcceptance', () {
    const accepted = <String, String>{
      's': 'equivalent: never nullish',
      'n': 'unreachable guard',
      'k': 'thought equivalent',
      't': 'timed out',
      're': 'crashed',
      'p': 'out of the diff',
      'gone': 'removed code',
    };
    final entries = <ReportEntry>[
      entry('s', MutantStatus.survived),
      entry('n', MutantStatus.noCoverage),
      entry('k', MutantStatus.killed),
      entry('t', MutantStatus.timeout),
      entry('re', MutantStatus.runtimeError),
      entry('p', MutantStatus.pending),
      entry('other', MutantStatus.survived),
    ];
    final result = applyAcceptance(entries, accepted);

    test('accepted undetected mutants become Ignored with their reason', () {
      expect(
        result.entries
            .map((ReportEntry e) => (e.mutant.key, e.status, e.accepted))
            .toList(),
        equals(<(String, MutantStatus, String?)>[
          ('s', MutantStatus.ignored, 'equivalent: never nullish'),
          ('n', MutantStatus.ignored, 'unreachable guard'),
          ('k', MutantStatus.killed, null),
          ('t', MutantStatus.timeout, null),
          ('re', MutantStatus.runtimeError, null),
          ('p', MutantStatus.pending, null),
          ('other', MutantStatus.survived, null),
        ]),
      );
    });

    test('lists accepted mutants that are detected now, and entries whose mutant no longer exists', () {
      expect(result.killed, equals(const <String>['k', 't', 're']));
      expect(result.stale, equals(const <String>['gone']));
    });

    test('does not change the given entries', () {
      expect(entries.first.status, equals(MutantStatus.survived));
    });

    test('an entry the run cannot judge is not stale', () {
      expect(
        applyAcceptance(entries, accepted, (String key) => key != 'gone').stale,
        isEmpty,
      );
    });

    test('lists accepted mutants that no longer type-check, not pending or absent ones', () {
      final run = <ReportEntry>[
        entry('ce', MutantStatus.compileError),
        entry('p', MutantStatus.pending),
        entry('s', MutantStatus.survived),
      ];
      final out = applyAcceptance(run, const <String, String>{
        'ce': 'old',
        'p': 'old',
        's': 'old',
        'gone': 'old',
      });
      expect(out.compileError, equals(const <String>['ce']));
      expect(out.stale, equals(const <String>['gone']));
      expect(
        out.entries.map((ReportEntry e) => e.status).toList(),
        equals(const <MutantStatus>[
          MutantStatus.compileError,
          MutantStatus.pending,
          MutantStatus.ignored,
        ]),
      );
    });
  });

  group('staleJudge', () {
    final judge = staleJudge(
      fileOf: const <String, String>{
        'a': 'lib/a.dart',
        'b': 'lib/b.dart',
        'd': 'lib/deleted.dart',
        'w': r'lib\a.dart',
      },
      mutated: const <String>['lib/a.dart'],
      exists: (String file) => file != 'lib/deleted.dart',
    );

    test('judges an entry whose file is among the files of the run', () {
      expect(judge('a'), isTrue);
    });

    test('leaves an entry of a file outside the run unjudged', () {
      expect(judge('b'), isFalse);
    });

    test('judges an entry whose file no longer exists', () {
      expect(judge('d'), isTrue);
    });

    test('judges an entry with no recorded file, as nothing says it is outside the run', () {
      expect(judge('unknown'), isTrue);
    });

    test(
      'compares paths regardless of the separator they were recorded with',
      () {
        expect(judge('w'), isTrue);
        expect(
          staleJudge(
            fileOf: const <String, String>{'a': 'lib/a.dart'},
            mutated: const <String>[r'lib\a.dart'],
            exists: (_) => true,
          )('a'),
          isTrue,
        );
      },
    );
  });

  group('accepted file', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('mutator-acc-');
    });

    tearDown(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });

    test('a missing file accepts nothing', () {
      expect(readAccepted(p.join(tmp.path, acceptedFileName)), isEmpty);
    });

    test('acceptMutants adds entries, keeps the others and sorts by key', () {
      final file = p.join(tmp.path, acceptedFileName);
      File(file).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'b': <String, Object?>{'reason': 'old'},
          'd': <String, Object?>{
            'reason': 'old with where',
            'where': 'lib/d.dart:1:0 x -> y',
          },
        }),
      );
      acceptMutants(
        file,
        const <String>['c', 'a'],
        'equivalent',
        const <String, String>{'a': 'lib/a.dart:3:1 a?.b -> a.b', 'c': ''},
      );

      final parsed =
          jsonDecode(File(file).readAsStringSync()) as Map<String, Object?>;
      expect(
        parsed,
        equals(<String, Object?>{
          'a': <String, Object?>{
            'reason': 'equivalent',
            'where': 'lib/a.dart:3:1 a?.b -> a.b',
          },
          'b': <String, Object?>{'reason': 'old'},
          'c': <String, Object?>{'reason': 'equivalent'},
          'd': <String, Object?>{
            'reason': 'old with where',
            'where': 'lib/d.dart:1:0 x -> y',
          },
        }),
      );
      expect(parsed.keys.toList(), equals(const <String>['a', 'b', 'c', 'd']));
      expect(
        readAccepted(file),
        equals(const <String, String>{
          'a': 'equivalent',
          'b': 'old',
          'c': 'equivalent',
          'd': 'old with where',
        }),
      );
    });

    test('readAcceptedFiles gives the file of each entry that records where its mutant is', () {
      final file = p.join(tmp.path, acceptedFileName);
      File(file).writeAsStringSync(
        jsonEncode(<String, Object?>{
          'a': <String, Object?>{
            'reason': 'r',
            'where': 'lib/a.dart:3:1 a?.b -> a.b',
          },
          'b': <String, Object?>{
            'reason': 'r',
            'where': r'app\logs.dart:425:27 x >= 1 -> x > 1',
          },
          'c': <String, Object?>{'reason': 'r'},
          'd': <String, Object?>{
            'reason': 'r',
            'where': 'a note without a position',
          },
        }),
      );
      expect(
        readAcceptedFiles(file),
        equals(const <String, String>{'a': 'lib/a.dart', 'b': 'app/logs.dart'}),
      );
      expect(readAcceptedFiles(p.join(tmp.path, 'missing.json')), isEmpty);
    });

    test('invalid files throw ConfigError naming the file', () {
      final invalidReason = p.join(tmp.path, acceptedFileName);
      File(invalidReason).writeAsStringSync(
        jsonEncode(<String, Object?>{'a': 'no reason object'}),
      );
      expect(
        () => readAccepted(invalidReason),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('$acceptedFileName: a: expected { "reason": string }'),
          ),
        ),
      );

      final invalidJson = p.join(tmp.path, 'bad.json');
      File(invalidJson).writeAsStringSync('{');
      expect(
        () => readAccepted(invalidJson),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('bad.json:'),
          ),
        ),
      );

      final notObject = p.join(tmp.path, 'array.json');
      File(notObject).writeAsStringSync('[]');
      expect(
        () => readAccepted(notObject),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError e) => e.message,
            'message',
            contains('expected an object keyed by mutant key'),
          ),
        ),
      );
    });
  });
}
