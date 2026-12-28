// Installs the Agent Skills shipped with mutator_dart into a project.

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../policy/config.dart';

/// Default directory Claude Code reads project-level skills from.
const String defaultSkillDir = '.claude/skills';

/// Whether an installed skill copy was written or already current.
enum InitSkillStatus {
  written('written'),
  unchanged('unchanged');

  const InitSkillStatus(this.wireName);

  final String wireName;
}

/// Outcome of installing one shipped skill.
final class InitSkillResult {
  const InitSkillResult({
    required this.skill,
    required this.path,
    required this.status,
  });

  final String skill;
  final String path;
  final InitSkillStatus status;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InitSkillResult &&
          other.skill == skill &&
          other.path == path &&
          other.status == status;

  @override
  int get hashCode => Object.hash(skill, path, status);

  @override
  String toString() =>
      'InitSkillResult(skill: $skill, path: $path, status: ${status.wireName})';
}

/// Filters [entries] to skill names and returns them in deterministic order.
List<String> skillNames(
  Iterable<String> entries,
  bool Function(String name) isSkill,
) => entries.where(isSkill).toList()..sort();

/// Resolves the package's `skills/` directory.
/// Whether [uri] points to a local file path.
bool isFileScheme(Uri uri) => uri.scheme == 'file';

Future<String> shippedSkillsRoot({String? sourceRoot}) async {
  if (sourceRoot != null) {
    return p.normalize(sourceRoot);
  }
  try {
    final resolved = await Isolate.resolvePackageUri(
      Uri.parse('package:mutator_dart/mutator_dart.dart'),
    );
    if (resolved != null && isFileScheme(resolved)) {
      final libDir = p.dirname(resolved.toFilePath());
      final candidate = p.join(p.dirname(libDir), 'skills');
      if (Directory(candidate).existsSync()) {
        return candidate;
      }
    }
  } on Object {
    // Fall through to the working-directory probe below.
  }
  final local = p.join(Directory.current.path, 'skills');
  if (Directory(local).existsSync()) {
    return local;
  }
  throw StateError('shipped skills directory was not found');
}

List<String> _filesUnder(String dir) {
  final out = <String>[];
  for (final entity in Directory(
    dir,
  ).listSync(recursive: true, followLinks: false)) {
    if (entity is File) {
      out.add(p.relative(entity.path, from: dir));
    }
  }
  out.sort();
  return out;
}

Future<List<String>> shippedSkills({String? sourceRoot}) async {
  final root = await shippedSkillsRoot(sourceRoot: sourceRoot);
  final names = skillNames(
    Directory(root)
        .listSync()
        .map((FileSystemEntity entity) => p.basename(entity.path)),
    (String name) => File(p.join(root, name, 'SKILL.md')).existsSync(),
  );
  return names;
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

String _shownPath(String path) {
  if (p.isAbsolute(path)) {
    return p.normalize(path);
  }
  return p.posix.normalize(path.replaceAll('\\', '/'));
}

final class _PlannedFile {
  const _PlannedFile({required this.target, required this.content});

  final String target;
  final List<int> content;
}

final class _SkillPlan {
  _SkillPlan({
    required this.skill,
    required this.path,
    required this.files,
    required this.stale,
  });

  final String skill;
  final String path;
  final List<_PlannedFile> files;
  final List<_PlannedFile> stale;
}

/// Copies every shipped skill with all of its files to `<dir>/<skill>/`.
///
/// Identical copies are left alone. A modified target aborts the whole copy
/// before anything is written unless [force] is true.
Future<List<InitSkillResult>> initSkills(
  String dir, {
  bool force = false,
  String? sourceRoot,
}) async {
  final root = await shippedSkillsRoot(sourceRoot: sourceRoot);
  final names = await shippedSkills(sourceRoot: root);
  final plan = <_SkillPlan>[];
  for (final skill in names) {
    final skillDir = p.join(root, skill);
    final files = <_PlannedFile>[
      for (final file in _filesUnder(skillDir))
        _PlannedFile(
          target: p.join(dir, skill, file),
          content: File(p.join(skillDir, file)).readAsBytesSync(),
        ),
    ];
    final stale = <_PlannedFile>[
      for (final file in files)
        if (!File(file.target).existsSync() ||
            !_bytesEqual(File(file.target).readAsBytesSync(), file.content))
          file,
    ];
    plan.add(
      _SkillPlan(
        skill: skill,
        path: p.join(dir, skill),
        files: files,
        stale: stale,
      ),
    );
  }
  if (!force) {
    for (final skill in plan) {
      for (final file in skill.stale) {
        if (File(file.target).existsSync()) {
          throw ConfigError(
            'init-skill: ${_shownPath(file.target)} differs from the shipped '
            'skill; rerun with --force to overwrite it',
          );
        }
      }
    }
  }
  return <InitSkillResult>[
    for (final skill in plan)
      () {
        for (final file in skill.stale) {
          File(file.target).parent.createSync(recursive: true);
          File(file.target).writeAsBytesSync(file.content);
        }
        return InitSkillResult(
          skill: skill.skill,
          path: skill.path,
          status: skill.stale.isEmpty
              ? InitSkillStatus.unchanged
              : InitSkillStatus.written,
        );
      }(),
  ];
}
