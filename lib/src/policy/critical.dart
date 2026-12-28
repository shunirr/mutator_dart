// Critical regions: code (auth, permissions, money) where every mutant must be
// killed or accepted, whatever the global thresholds say. Marked by `critical`
// globs in the config or by `// mutator-critical` on the line before a
// declaration.

import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../core/types.dart';
import 'gate.dart';
import 'status.dart';

/// Critical mutants partitioned by verdict status.
@immutable
final class CriticalSummary {
  CriticalSummary({
    required List<ReportEntry> detected,
    required List<ReportEntry> undetected,
    required List<ReportEntry> accepted,
    required List<ReportEntry> notRun,
  }) : detected = List<ReportEntry>.unmodifiable(detected),
       undetected = List<ReportEntry>.unmodifiable(undetected),
       accepted = List<ReportEntry>.unmodifiable(accepted),
       notRun = List<ReportEntry>.unmodifiable(notRun);

  final List<ReportEntry> detected;
  final List<ReportEntry> undetected;
  final List<ReportEntry> accepted;
  final List<ReportEntry> notRun;
}

String _toPosix(String path) => path.replaceAll('\\', '/');

bool _isAbsoluteAnyStyle(String path) =>
    path.startsWith('/') || (path.length >= 2 && path[1] == ':');

String _relativePosix(String root, String file) {
  final posixFile = _toPosix(file);
  if (!_isAbsoluteAnyStyle(posixFile)) {
    return p.posix.normalize(posixFile);
  }
  final posixRoot = _toPosix(root);
  return p.posix.relative(posixFile, from: posixRoot);
}

/// Keys of mutants in files matching [globs] (relative to [root]) or marked
/// critical by a `// mutator-critical` comment.
List<String> criticalMutants(
  List<ReportEntry> entries,
  String root,
  List<String> globs,
) {
  final compiled = <Glob>[
    for (final pattern in globs) Glob(pattern, context: p.posix),
  ];
  final matched = <String, bool>{};
  bool inGlobs(String file) {
    final cached = matched[file];
    if (cached != null) {
      return cached;
    }
    final rel = _relativePosix(root, file);
    final hit = compiled.any((Glob g) => g.matches(rel));
    matched[file] = hit;
    return hit;
  }

  return <String>[
    for (final e in entries)
      if (e.mutant.critical || (compiled.isNotEmpty && inGlobs(e.mutant.file)))
        e.mutant.key,
  ];
}

/// The reported critical mutants split by verdict; returns `null` when none
/// are marked critical.
CriticalSummary? criticalSummary(Report report) {
  final criticalKeys = report.criticalMutants;
  if (criticalKeys == null || criticalKeys.isEmpty) {
    return null;
  }
  final keys = criticalKeys.toSet();
  final entries = reported(report)
      .where((ReportEntry e) => keys.contains(e.mutant.key))
      .toList();
  return CriticalSummary(
    detected: entries.where((ReportEntry e) => isDetected(e.status)).toList(),
    undetected: entries
        .where((ReportEntry e) => isUndetected(e.status))
        .toList(),
    accepted: entries.where((ReportEntry e) => e.accepted != null).toList(),
    notRun: entries
        .where((ReportEntry e) => e.status == MutantStatus.pending)
        .toList(),
  );
}
