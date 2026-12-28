import 'dart:convert';
import 'dart:io';

import 'package:mutator_dart/src/cli/init_skill.dart';
import 'package:mutator_dart/src/policy/config.dart' hide fail;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Directory _tempDir() {
  final dir = Directory.systemTemp.createTempSync('mutator_init_skill_');
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

Directory _fakeShipped(Map<String, Map<String, Object?>> skills) {
  final root = _tempDir();
  for (final entry in skills.entries) {
    final dir = Directory(p.join(root.path, entry.key))
      ..createSync(recursive: true);
    for (final file in entry.value.entries) {
      final path = p.join(dir.path, file.key);
      File(path).parent.createSync(recursive: true);
      final content = file.value;
      if (content is String) {
        File(path).writeAsStringSync(content);
      } else if (content is List<int>) {
        File(path).writeAsBytesSync(content);
      }
    }
  }
  return root;
}

void main() {
  group('skill metadata', () {
    test('default directory and status wire names', () {
      expect(defaultSkillDir, p.join('.claude', 'skills'));
      expect(InitSkillStatus.written.wireName, 'written');
      expect(InitSkillStatus.unchanged.wireName, 'unchanged');
    });

    test('InitSkillResult equality, hashCode and toString', () {
      const a = InitSkillResult(
        skill: 'alpha',
        path: '/tmp/alpha',
        status: InitSkillStatus.written,
      );
      const b = InitSkillResult(
        skill: 'alpha',
        path: '/tmp/alpha',
        status: InitSkillStatus.written,
      );
      const c = InitSkillResult(
        skill: 'alpha',
        path: '/tmp/alpha',
        status: InitSkillStatus.unchanged,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
      expect(a.toString(), contains('alpha'));
      expect(a.toString(), contains('written'));
    });

    test('skillNames keeps matching names and sorts them', () {
      final names = skillNames(const <String>[
        'zeta',
        'notes.md',
        'alpha',
        'mid',
      ], (String name) => !name.endsWith('.md'));
      expect(names, equals(const <String>['alpha', 'mid', 'zeta']));
      expect(skillNames(const <String>[], (_) => true), isEmpty);
    });
  });

  group('path helpers', () {
    test('isFileScheme accepts only file URIs', () {
      expect(isFileScheme(Uri.file('/tmp/skills')), isTrue);
      expect(isFileScheme(Uri.parse('https://example.com/a')), isFalse);
      expect(isFileScheme(Uri.parse('package:mutator_dart/a.dart')), isFalse);
    });
  });

  group('shipped skills', () {
    test(
      'the repository ships both agent skills with valid frontmatter',
      () async {
        final skills = await shippedSkills();
        expect(skills, equals(const <String>['mutation-test-loop', 'mutator']));
        final root = await shippedSkillsRoot();
        expect(Directory(root).existsSync(), isTrue);
        for (final skill in skills) {
          final text = File(p.join(root, skill, 'SKILL.md')).readAsStringSync();
          expect(text, startsWith('---\n'));
          expect(text, contains('name: $skill'));
          expect(text.split('\n').length, lessThanOrEqualTo(500));
        }
      },
    );

    test('shippedSkillsRoot honors an explicit source root', () async {
      final root = _fakeShipped(<String, Map<String, Object?>>{
        'alpha': <String, Object?>{'SKILL.md': '---\nname: alpha\n---\n'},
      });
      expect(await shippedSkillsRoot(sourceRoot: root.path), root.path);
    });

    test('shippedSkills filters directories without SKILL.md', () async {
      final root = _fakeShipped(<String, Map<String, Object?>>{
        'zeta': <String, Object?>{'SKILL.md': 'z'},
        'notes': <String, Object?>{'readme.md': 'not a skill'},
        'alpha': <String, Object?>{'SKILL.md': 'a'},
      });
      expect(
        await shippedSkills(sourceRoot: root.path),
        equals(const <String>['alpha', 'zeta']),
      );
    });
  });

  group('initSkills', () {
    test('copies every skill with all nested files', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'zeta': <String, Object?>{
          'SKILL.md': 'zeta skill',
          'references/config.md': 'config',
        },
        'alpha': <String, Object?>{'SKILL.md': 'alpha skill'},
      });
      final target = _tempDir();
      final dir = p.join(target.path, 'agents', 'skills');
      final results = await initSkills(dir, sourceRoot: shipped.path);
      expect(
        results,
        equals(<InitSkillResult>[
          InitSkillResult(
            skill: 'alpha',
            path: p.join(dir, 'alpha'),
            status: InitSkillStatus.written,
          ),
          InitSkillResult(
            skill: 'zeta',
            path: p.join(dir, 'zeta'),
            status: InitSkillStatus.written,
          ),
        ]),
      );
      expect(
        File(p.join(dir, 'alpha', 'SKILL.md')).readAsStringSync(),
        'alpha skill',
      );
      expect(
        File(p.join(dir, 'zeta', 'references', 'config.md')).readAsStringSync(),
        'config',
      );

      final second = await initSkills(dir, sourceRoot: shipped.path);
      expect(
        second.map((InitSkillResult result) => result.status),
        equals(<InitSkillStatus>[
          InitSkillStatus.unchanged,
          InitSkillStatus.unchanged,
        ]),
      );
    });

    test(
      'preserves binary bytes and detects same-length differences',
      () async {
        final shipped = _fakeShipped(<String, Map<String, Object?>>{
          'bin': <String, Object?>{
            'SKILL.md': '---\nname: bin\n---\n',
            'data/file.bin': <int>[0, 1, 2, 255],
          },
        });
        final target = _tempDir();
        await initSkills(target.path, sourceRoot: shipped.path);
        final copied = File(p.join(target.path, 'bin', 'data', 'file.bin'));
        expect(copied.readAsBytesSync(), equals(<int>[0, 1, 2, 255]));

        copied.writeAsBytesSync(<int>[0, 1, 3, 255]);
        await expectLater(
          initSkills(target.path, sourceRoot: shipped.path),
          throwsA(isA<ConfigError>()),
        );
        expect(copied.readAsBytesSync(), equals(<int>[0, 1, 3, 255]));
        await initSkills(target.path, sourceRoot: shipped.path, force: true);
        expect(copied.readAsBytesSync(), equals(<int>[0, 1, 2, 255]));

        copied.writeAsBytesSync(<int>[0, 1, 2]);
        await expectLater(
          initSkills(target.path, sourceRoot: shipped.path),
          throwsA(isA<ConfigError>()),
        );
      },
    );

    test('refuses modified copies atomically unless forced', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'beta': <String, Object?>{'SKILL.md': 'beta v1'},
        'alpha': <String, Object?>{'SKILL.md': 'alpha v1'},
      });
      final target = _tempDir();
      final edited = File(p.join(target.path, 'beta', 'SKILL.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('my edits\n');
      final expectedMessage =
          'init-skill: ${p.normalize(edited.path)} differs from the shipped '
          'skill; rerun with --force to overwrite it';
      await expectLater(
        initSkills(target.path, sourceRoot: shipped.path),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError error) => error.message,
            'message',
            equals(expectedMessage),
          ),
        ),
      );
      expect(edited.readAsStringSync(), 'my edits\n');
      expect(Directory(p.join(target.path, 'alpha')).existsSync(), isFalse);

      final forced = await initSkills(
        target.path,
        sourceRoot: shipped.path,
        force: true,
      );
      expect(
        forced.map((InitSkillResult result) => result.status),
        equals(<InitSkillStatus>[
          InitSkillStatus.written,
          InitSkillStatus.written,
        ]),
      );
      expect(edited.readAsStringSync(), 'beta v1');
      expect(
        File(p.join(target.path, 'alpha', 'SKILL.md')).readAsStringSync(),
        'alpha v1',
      );
    });

    test('force still reports unchanged when nothing differs', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'alpha': <String, Object?>{'SKILL.md': 'same'},
      });
      final target = _tempDir();
      await initSkills(target.path, sourceRoot: shipped.path);
      final results = await initSkills(
        target.path,
        sourceRoot: shipped.path,
        force: true,
      );
      expect(results.single.status, InitSkillStatus.unchanged);
    });

    test('relative target paths are shown as normalized POSIX paths', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'alpha': <String, Object?>{'SKILL.md': 'v1'},
      });
      final target = _tempDir();
      final relativeDir = p.relative(target.path, from: Directory.current.path);
      await initSkills(relativeDir, sourceRoot: shipped.path);
      final targetFile = File(p.join(relativeDir, 'alpha', 'SKILL.md'))
        ..writeAsStringSync('edited');
      final shown = p.posix.normalize(
        p.join(relativeDir, 'alpha', 'SKILL.md').replaceAll('\\', '/'),
      );
      await expectLater(
        initSkills(relativeDir, sourceRoot: shipped.path),
        throwsA(
          isA<ConfigError>().having(
            (ConfigError error) => error.message,
            'message',
            equals(
              'init-skill: $shown differs from the shipped skill; rerun with '
              '--force to overwrite it',
            ),
          ),
        ),
      );
      expect(targetFile.existsSync(), isTrue);
    });

    test('writes nothing when a conflict exists in any skill', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'alpha': <String, Object?>{'SKILL.md': 'fresh'},
        'zeta': <String, Object?>{
          'SKILL.md': 'zeta',
          'nested/extra.md': 'extra',
        },
      });
      final target = _tempDir();
      final conflict = File(p.join(target.path, 'zeta', 'SKILL.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('custom');
      await expectLater(
        initSkills(target.path, sourceRoot: shipped.path),
        throwsA(isA<ConfigError>()),
      );
      expect(conflict.readAsStringSync(), 'custom');
      expect(Directory(p.join(target.path, 'alpha')).existsSync(), isFalse);
    });

    test(
      'symlinks inside a shipped skill are not traversed or copied',
      () async {
        final shipped = _fakeShipped(<String, Map<String, Object?>>{
          'alpha': <String, Object?>{'SKILL.md': 'alpha'},
        });
        final outside = _tempDir();
        final external = File(p.join(outside.path, 'secret.md'))
          ..writeAsStringSync('external');
        Link(p.join(shipped.path, 'alpha', 'linked.md'))
            .createSync(external.path);
        final target = _tempDir();
        await initSkills(target.path, sourceRoot: shipped.path);
        expect(
          File(p.join(target.path, 'alpha', 'SKILL.md')).existsSync(),
          isTrue,
        );
        expect(
          File(p.join(target.path, 'alpha', 'linked.md')).existsSync(),
          isFalse,
        );
      },
    );

    test('error message is JSON-safe and mentions force', () async {
      final shipped = _fakeShipped(<String, Map<String, Object?>>{
        'a': <String, Object?>{'SKILL.md': 'x'},
      });
      final target = _tempDir();
      File(p.join(target.path, 'a', 'SKILL.md'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('y');
      try {
        await initSkills(target.path, sourceRoot: shipped.path);
        fail('expected ConfigError');
      } on ConfigError catch (error) {
        expect(error.message, contains('--force'));
        expect(jsonEncode(error.message), isNotEmpty);
      }
    });
  });
}
