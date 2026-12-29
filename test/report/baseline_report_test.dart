import 'package:kiri_check/kiri_check.dart';
import 'package:mutator_dart/src/core/runner_contract.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/report/baseline_report.dart';
import 'package:test/test.dart' hide TestLocation;

DryRunResult dryRun({
  List<String> failed = const <String>[],
  Map<String, String>? failures,
}) => DryRunResult(
  tests: const <TestInfo>[],
  coverage: const <String, List<String>>{},
  staticKeys: const <String>{},
  failed: failed,
  failures: failures,
  hits: const <String, int>{},
  index: const <String, TestLocation>{},
  staticByFile: const <String, Set<String>>{},
  deps: const <String, List<String>>{},
);

void main() {
  group('formatBaselineFailure', () {
    test('lists each failure with its first error message and a hint', () {
      final text = formatBaselineFailure(
        dryRun(
          failed: const <String>['test/a_test.dart#adds', 'test/b_test.dart'],
          failures: const <String, String>{
            'test/a_test.dart#adds': 'AssertionError: expected 3 to be 4\n    at test/a_test.dart:3:20',
            'test/b_test.dart': 'Error: boom on import',
          },
        ),
      );
      expect(text, contains('tests fail without mutants (2):'));
      expect(
        text,
        contains(
          '  test/a_test.dart#adds\n    AssertionError: expected 3 to be 4\n    at test/a_test.dart:3:20',
        ),
      );
      expect(text, contains('  test/b_test.dart\n    Error: boom on import'));
      expect(text, contains('hint: '));
      expect(text, contains('--max-workers 1'));
      expect(text, endsWith(baselineHint));
      expect(BASELINE_HINT, equals(baselineHint));
    });

    test('keeps ids without a message and does not repeat a message equal to its id', () {
      final text = formatBaselineFailure(
        dryRun(
          failed: const <String>['x', 'Error: unhandled'],
          failures: const <String, String>{
            'Error: unhandled': 'Error: unhandled',
          },
        ),
      );
      expect(text, contains('  x\n'));
      expect(RegExp('Error: unhandled').allMatches(text), hasLength(1));
      expect(text, contains('  Error: unhandled\n'));
    });

    test('does not repeat a message that ends with the id or an id ending with the message', () {
      final endsWithId = formatBaselineFailureFrom(
        const <String>['boom'],
        const <String, String>{'boom': 'Error: boom\nCaused by: bad config'},
      );
      expect(endsWithId, contains('  boom\n    Caused by: bad config'));
      expect(RegExp('Error: boom').allMatches(endsWithId), isEmpty);

      final idEndsWithFirst = formatBaselineFailureFrom(
        const <String>['suite: boom'],
        const <String, String>{'suite: boom': 'boom\nCaused by: bad config'},
      );
      expect(
        idEndsWithFirst,
        contains('  suite: boom\n    Caused by: bad config'),
      );
      expect(
        RegExp(r'^\s+boom$', multiLine: true).hasMatch(idEndsWithFirst),
        isFalse,
      );
    });

    test('shows the worker startup error once, followed by its cause', () {
      const id =
          'Failed to start cloudflare-pool worker for /app/test/worker_test.dart';
      final text = formatBaselineFailure(
        dryRun(
          failed: const <String>[id],
          failures: const <String, String>{
            id: 'Error: $id\nCaused by: TypeError: invalid /app/wrangler.jsonc',
          },
        ),
        root: '/app',
      );
      expect(
        text,
        contains(
          'worker for test/worker_test.dart\n    Caused by: TypeError: invalid wrangler.jsonc',
        ),
      );
      expect(RegExp('Failed to start').allMatches(text), hasLength(1));
      expect(text, isNot(contains('/app/')));
    });

    test(
      'leaves a root name inside a longer path alone in heading and cause',
      () {
        const id = 'failed /backup/work/app/config.json';
        final text = formatBaselineFailure(
          dryRun(
            failed: const <String>[id],
            failures: const <String, String>{
              id: 'Error: $id\nCaused by: invalid /backup/work/app/other.json',
            },
          ),
          root: '/work/app',
        );
        expect(
          text,
          contains(
            'failed /backup/work/app/config.json\n    Caused by: invalid /backup/work/app/other.json',
          ),
        );
      },
    );

    test('bounds the number of failures and the size of each message', () {
      final failed = List<String>.generate(30, (int i) => 't#$i');
      final long =
          'Error: ${'x' * 2000}\n${List<String>.generate(20, (int i) => '    at frame$i').join('\n')}';
      final text = formatBaselineFailure(
        dryRun(
          failed: failed,
          failures: <String, String>{for (final id in failed) id: long},
        ),
      );
      expect(text, contains('... and 20 more'));
      expect(text, isNot(contains('t#10\n')));
      expect(text, isNot(contains('frame5')));
      expect(text.length, lessThan(10000));
    });

    test('keeps exact failure and line boundaries', () {
      final ten = List<String>.generate(10, (int i) => 't#$i');
      final tenText = formatBaselineFailure(dryRun(failed: ten));
      expect(tenText, isNot(contains('... and')));
      final elevenText = formatBaselineFailure(
        dryRun(failed: <String>[...ten, 't#10']),
      );
      expect(elevenText, contains('... and 1 more'));
      expect(elevenText, isNot(contains('  t#10')));

      final fourLines = formatBaselineFailure(
        dryRun(
          failed: const <String>['id'],
          failures: const <String, String>{'id': 'one\ntwo\nthree\nfour'},
        ),
      );
      expect(fourLines, contains('    one\n    two\n    three\n    four'));
      final fiveLines = formatBaselineFailure(
        dryRun(
          failed: const <String>['id'],
          failures: const <String, String>{'id': 'one\ntwo\nthree\nfour\nfive'},
        ),
      );
      expect(fiveLines, isNot(contains('five')));
    });

    test('bounds each line at 300 characters with trailing ellipsis', () {
      final exact = 'y' * 300;
      final exactText = formatBaselineFailure(
        dryRun(
          failed: const <String>['id'],
          failures: <String, String>{'id': exact},
        ),
      );
      expect(exactText, contains('    $exact\n'));
      final over = 'z' * 301;
      final overText = formatBaselineFailure(
        dryRun(
          failed: const <String>['id'],
          failures: <String, String>{'id': over},
        ),
      );
      expect(overText, contains('    ${'z' * 300}...\n'));
      expect(overText, isNot(contains('z' * 301)));
    });

    test('strips ANSI colors and skips blank lines and empty messages', () {
      final text = formatBaselineFailure(
        dryRun(
          failed: const <String>['a', 'empty', 'blank'],
          failures: const <String, String>{
            'a':
                '\u001b[31mError: red\u001b[39m\n\n   \n\u001b[1mblue\u001b[0m',
            'empty': '',
            'blank': '\n   \n',
          },
        ),
      );
      expect(text, contains('    Error: red'));
      expect(text, contains('    blue'));
      expect(text, isNot(contains('\u001b')));
      expect(text, contains('  empty\n'));
      expect(text, contains('  blank\n'));
    });

    test('handles an empty failure list and missing failures map', () {
      final empty = formatBaselineFailure(dryRun());
      expect(empty, startsWith('tests fail without mutants (0):\n'));
      expect(empty, endsWith(baselineHint));
      final noMap = formatBaselineFailure(dryRun(failed: const <String>['a']));
      expect(noMap, contains('  a\n'));
      expect(noMap, isNot(contains('\n    ')));
    });

    test('portablePaths receives root for both ids and messages', () {
      final text = formatBaselineFailure(
        dryRun(
          failed: const <String>['test/my_test.dart'],
          failures: const <String, String>{
            'test/my_test.dart': 'Error: failed at /work/app/lib/a.dart:3:7',
          },
        ),
        root: '/work/app',
      );
      expect(
        text,
        contains('  test/my_test.dart\n    Error: failed at lib/a.dart:3:7'),
      );
    });
  });

  group('portablePaths', () {
    const windowsRoot = r'C:\work\app';

    test('writes a Windows path under the root relative to it with /', () {
      expect(
        portablePaths(
          r'test\a_test.dart: boot failed in C:\work\app\src\boot.dart',
          windowsRoot,
          separator: r'\',
        ),
        equals('test\\a_test.dart: boot failed in src/boot.dart'),
      );
    });

    test('stops at the line number, bracket, or quote and leaves other backslashes alone', () {
      const message =
          r"at f (C:\work\app\src\a.ts:3:7) read 'C:\work\app\data\x.json' not D:\other\y.ts or \n";
      expect(
        portablePaths(message, windowsRoot, separator: r'\'),
        equals(
          r"at f (src/a.ts:3:7) read 'data/x.json' not D:\other\y.ts or \n",
        ),
      );
    });

    test('takes the root with / as Vite writes it on Windows', () {
      expect(
        portablePaths(
          'boot failed in C:/work/app/src/boot.ts',
          windowsRoot,
          separator: r'\',
        ),
        equals('boot failed in src/boot.ts'),
      );
    });

    test('a quoted path runs to its closing quote, spaces included', () {
      expect(
        portablePaths(
          r'boot failed in "C:\work\app\src\my folder\boot.ts" at x\y',
          windowsRoot,
          separator: r'\',
        ),
        equals('boot failed in "src/my folder/boot.ts" at x\\y'),
      );
      expect(
        portablePaths(
          r'boot failed in `C:\work\app\src\my folder\boot.ts`',
          windowsRoot,
          separator: r'\',
        ),
        equals('boot failed in `src/my folder/boot.ts`'),
      );
    });

    test('leaves the root alone inside a longer path', () {
      expect(
        portablePaths(
          'boot failed in /backup/work/app/src/boot.ts, not /work/app/src/boot.ts',
          '/work/app',
          separator: '/',
        ),
        equals('boot failed in /backup/work/app/src/boot.ts, not src/boot.ts'),
      );
    });

    test('on POSIX only drops the root', () {
      expect(
        portablePaths(
          'boot failed in /work/app/src/boot.ts and /work/application/x.ts',
          '/work/app',
          separator: '/',
        ),
        equals('boot failed in src/boot.ts and /work/application/x.ts'),
      );
    });

    test(
      'uses the platform separator by default and ignores a missing root',
      () {
        expect(
          portablePaths('boot failed in /work/app/src/boot.ts', '/work/app'),
          equals('boot failed in src/boot.ts'),
        );
        expect(portablePaths('unchanged', null), equals('unchanged'));
        expect(portablePaths('unchanged', ''), equals('unchanged'));
      },
    );

    property('PBT: strips root prefixes with both separators without corrupting unrelated backslashes', () {
      final segmentArb = constantFrom(const <String>[
        'src',
        'lib',
        'a.dart',
        'x',
      ]);
      forAll(
        combine2(
          list(segmentArb, minLength: 1, maxLength: 4),
          list(segmentArb, minLength: 1, maxLength: 4),
        ),
        (tuple) {
          final (rootSegments, pathSegments) = tuple;
          final rootPosix = '/${rootSegments.join('/')}';
          final restPosix = pathSegments.join('/');
          final posixMessage = 'at $rootPosix/$restPosix done';
          expect(
            portablePaths(posixMessage, rootPosix, separator: '/'),
            equals('at $restPosix done'),
          );
          final rootWin = rootSegments.join('\\');
          final restWin = pathSegments.join('\\');
          final winMessage = 'at C:\\$rootWin\\$restWin done';
          expect(
            portablePaths(winMessage, 'C:\\$rootWin', separator: '\\'),
            equals('at ${pathSegments.join('/')} done'),
          );
          expect(
            portablePaths(winMessage, 'C:\\$rootWin', separator: '\\'),
            isNot(contains('C:\\')),
          );
          final unrelated = r'D:\elsewhere\file.dart';
          expect(
            portablePaths(
              '$unrelated $winMessage',
              'C:\\$rootWin',
              separator: '\\',
            ),
            equals('$unrelated at ${pathSegments.join('/')} done'),
          );
        },
        maxExamples: 80,
      );
    });
  });
}
