import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../../tool/bootstrap_mutate.dart'
    show createShadowWorkspace, runBootstrap;
import '../support/cli_harness.dart';

void main() {
  late Directory dir;
  late File target;
  const relative = 'bin/nested/calc.dart';
  const source = 'int product(int a, int b) => a * b + b;\n';
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('bootstrap_fixture_');
    addTearDown(() => dir.deleteSync(recursive: true));
    await writeProject(dir.path, full: false);
    target = File(p.join(dir.path, relative))
      ..createSync(recursive: true)
      ..writeAsStringSync(source);
  });

  final output = StringBuffer();
  final errors = StringBuffer();
  Future<int> run(List<String> args) {
    output.clear();
    errors.clear();
    return runBootstrap(
      ['--target', relative, '--test', 'test/product_test.dart', ...args],
      dir.path,
      output,
      errors,
    );
  }

  test(
    'concurrent shadows leave bin target intact if a worker stops',
    () async {
      await pubGet(dir.path);
      Directory shadow() {
        final directory = createShadowWorkspace(dir.path, [relative]);
        addTearDown(() {
          if (directory.existsSync()) directory.deleteSync(recursive: true);
        });
        return directory;
      }

      final first = shadow();
      final second = shadow();
      final copies = [
        File(p.join(first.path, relative)),
        File(p.join(second.path, relative)),
      ];
      await Future.wait([
        copies[0].writeAsString('first'),
        copies[1].writeAsString('second'),
      ]);
      expect(target.readAsStringSync(), source);
      first.deleteSync(recursive: true);
      expect(copies[1].readAsStringSync(), 'second');
      expect(target.readAsStringSync(), source);
    },
  );

  test(
    'rejects non-finite thresholds and escaped targets before baseline',
    () async {
      for (final threshold in ['NaN', 'Infinity']) {
        final result = await run(['--min-score', threshold]);
        expect(result, 1);
        expect(errors.toString(), contains('--min-score'));
        expect(output.toString(), isNot(contains('baseline')));
      }
      final escaped = await run(['--target', '../outside.dart']);
      expect(escaped, 1);
      expect(errors.toString(), contains('inside the project'));
    },
    skip: mutationSwitching,
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test(
    'multiplication mutant returning double is a compile error',
    () async {
      File(p.join(dir.path, 'test/product_test.dart')).writeAsStringSync("""
import 'package:test/test.dart';
import '../bin/nested/calc.dart';
void main() => test('product', () => expect(product(2, 3), 9));
""");
      await pubGet(dir.path);
      final result = await run([
        '--verbose',
        '--min-score',
        '0',
        '--timeout',
        '90',
      ]);
      expect(result, 0, reason: '${output.toString()}\n${errors.toString()}');
      expect(output.toString(), contains('compileError=1'));
      expect(output.toString(), contains('killed=1'));
      expect(target.readAsStringSync(), source);
    },
    skip: mutationSwitching,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
