// Portable POSIX path normalization for test IDs, mutant keys, and snapshots.

import 'package:path/path.dart' as p;

final RegExp _windowsRootPattern = RegExp(r'^[A-Za-z]:[\\/]');

/// Replaces all Windows backslashes with POSIX forward slashes.
String toPosixPath(String path) => path.replaceAll('\\', '/');

// mutator-critical
/// Stable POSIX relative key from [root] to [file] for test IDs, mutant
/// identities, snapshots, and reports.
///
/// Mirrors Node's `path.relative(root, file).split(sep).join('/')` (including
/// returning `''` when [root] and [file] resolve to the same directory).
String relativePath(String root, String file) {
  final String rel;
  if (_windowsRootPattern.hasMatch(root) &&
      _windowsRootPattern.hasMatch(file)) {
    rel = p.windows.relative(file, from: root).replaceAll('\\', '/');
  } else {
    rel = p.posix.relative(toPosixPath(file), from: toPosixPath(root));
  }
  return rel == '.' ? '' : rel;
}

// mutator-critical
/// Canonical POSIX key for a path supplied relative to the project root.
String normalizeRelativePath(String path) =>
    p.posix.normalize(toPosixPath(path));
