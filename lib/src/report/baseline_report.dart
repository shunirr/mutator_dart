// Bounded, portable baseline failure formatting.

import 'dart:io';

import '../core/runner_contract.dart';

/// At most this many failures are listed; the rest are counted.
const int maxBaselineFailures = 10;

/// Lines and characters kept of each failure's message.
const int maxBaselineLines = 4;
const int maxBaselineLineChars = 300;

final RegExp _ansi = RegExp('\u001b\\[[0-9;]*m');

/// Hint appended to baseline failures.
const String baselineHint =
    'hint: if the tests pass on their own, timing-sensitive tests (async waits such as Testing Library findBy*/waitFor) '
    'can time out under instrumentation and parallel load: try --concurrency 1, or point --config at a mutator-only test config '
    'that raises testTimeout and the async util timeouts (set NODE_DEBUG=mutator for more detail).';

/// Alias matching upstream `BASELINE_HINT`.
// ignore: constant_identifier_names
const String BASELINE_HINT = baselineHint;

/// In reports and caches, a path under the root is written relative to it
/// with `/` on every platform. Other backslashes in the message stay.
String portablePaths(String message, String? root, {String? separator}) {
  if (root == null || root.isEmpty) {
    return message;
  }
  final sep = separator ?? Platform.pathSeparator;
  final prefixes = sep == '/'
      ? <String>['$root/']
      : <String>['$root$sep', '${root.replaceAll(sep, '/')}/'];
  final prefix = '(?:${prefixes.map(RegExp.escape).join('|')})';
  // A quoted path ends at its quote. Any other path starts at a word boundary
  // and ends at a space, quote, bracket or `:`.
  final quoted = "(['\"`])$prefix((?:(?!\\1)[^\\n])*)\\1";
  final bare = "(?<![\\w.\\-/\\\\])$prefix([^\\s'\"`()<>\\[\\]:,]*)";
  final pattern = RegExp('$quoted|$bare');
  return message.replaceAllMapped(pattern, (Match match) {
    final quote = match.group(1);
    final inQuotes = match.group(2);
    final rest = match.group(3);
    if (quote != null) {
      return '$quote${inQuotes!.replaceAll(sep, '/')}$quote';
    }
    return rest!.replaceAll(sep, '/');
  });
}

/// The first lines of a runner's error message, without colors, each line
/// cut to a bounded length.
List<String> _excerpt(String message, String id, String? root) {
  final lines = portablePaths(message, root)
      .replaceAll(_ansi, '')
      .split('\n')
      .map((String line) => line.trimRight())
      .where((String line) => line.trim().isNotEmpty)
      .toList();
  final first = lines.isEmpty ? null : lines.first.trim();
  if (first != null &&
      (first == id || first.endsWith(': $id') || id.endsWith(': $first'))) {
    lines.removeAt(0);
  }
  return lines.take(maxBaselineLines).map((String line) {
    final trimmed = line.trim();
    return trimmed.length > maxBaselineLineChars
        ? '${trimmed.substring(0, maxBaselineLineChars)}...'
        : trimmed;
  }).toList();
}

/// The baseline error: each failing test or module with its first error,
/// bounded, and a hint. Paths under [root] are shown relative.
String formatBaselineFailureFrom(
  List<String> failed,
  Map<String, String>? failures, {
  String? root,
}) {
  final out = <String>['tests fail without mutants (${failed.length}):'];
  for (final id in failed.take(maxBaselineFailures)) {
    final label = portablePaths(id, root);
    out.add('  $label');
    final message = failures?[id];
    if (message != null && message.isNotEmpty) {
      for (final line in _excerpt(message, label, root)) {
        out.add('    $line');
      }
    }
  }
  if (failed.length > maxBaselineFailures) {
    out.add('  ... and ${failed.length - maxBaselineFailures} more');
  }
  out.add(baselineHint);
  return out.join('\n');
}

/// Formats failing baseline tests from a dry run.
String formatBaselineFailure(DryRunResult dry, {String? root}) =>
    formatBaselineFailureFrom(dry.failed, dry.failures, root: root);
