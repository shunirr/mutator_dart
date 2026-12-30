import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/cli_harness.dart';

void main() {
  test(
    'overlapping runs own separate worker entrypoints',
    () async {
      final root = Directory.systemTemp.createTempSync('parallel_runner_');
      addTearDown(() => root.deleteSync(recursive: true));
      await writeProject(root.path, full: false);
      await pubGet(root.path);
      File(p.join(root.path, 'test', 'calc_test.dart')).writeAsStringSync(r"""
import 'dart:io';
import 'package:test/test.dart';
void main() {
  test('synchronize overlapping test runs', () async {
    final marker = Platform.environment['RUN_MARKER']!;
    File(marker).createSync();
    for (var i = 0; i < 600 && !File('release').existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(File('release').existsSync(), isTrue);
  });
}
""");
      final futures = [
        for (final marker in ['one', 'two'])
          Process.run(
            dartExe(),
            [p.absolute('tool/run_tests.dart'), '--workers', '1'],
            workingDirectory: root.path,
            environment: {'RUN_MARKER': marker},
          ),
      ];
      try {
        for (var i = 0; i < 600; i++) {
          if ([
            'one',
            'two',
          ].every((marker) => File(p.join(root.path, marker)).existsSync())) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(
          Directory(p.join(root.path, '.dart_tool', 'test_runner'))
              .listSync()
              .whereType<Directory>(),
          hasLength(2),
        );
      } finally {
        File(p.join(root.path, 'release')).createSync();
        for (final result in await Future.wait(futures)) {
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}\n${result.stderr}',
          );
        }
      }
      expect(
        Directory(p.join(root.path, '.dart_tool', 'test_runner')).listSync(),
        isEmpty,
      );
    },
    skip: mutationSwitching,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
