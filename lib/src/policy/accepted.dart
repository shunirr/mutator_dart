// Accepted survivors: mutants judged equivalent (or not worth a test),
// recorded by key in mutator.accepted.json instead of disable comments in the
// source. Keys do not depend on position, so an entry survives edits that
// move the code.

import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../core/types.dart';
import 'config.dart';
import 'gate.dart';
import 'status.dart';

/// Default filename storing accepted mutant justifications.
const String acceptedFileName = 'mutator.accepted.json';

/// Alias matching upstream `ACCEPTED_FILE` identifier.
// ignore: constant_identifier_names
const String ACCEPTED_FILE = acceptedFileName;

final RegExp _whereFilePattern = RegExp(r'^(.+?):\d+:\d+(?: |$)');

/// Result of applying accepted-mutant entries to report entries.
@immutable
final class AcceptanceResult {
  AcceptanceResult({
    required List<ReportEntry> entries,
    required List<String> killed,
    required List<String> stale,
    required List<String> compileError,
  }) : entries = List<ReportEntry>.unmodifiable(entries),
       killed = List<String>.unmodifiable(killed),
       stale = List<String>.unmodifiable(stale),
       compileError = List<String>.unmodifiable(compileError);

  final List<ReportEntry> entries;
  final List<String> killed;
  final List<String> stale;
  final List<String> compileError;
}

final class _AcceptedEntry {
  const _AcceptedEntry({required this.reason, this.where});

  final String reason;
  final String? where;
}

List<(String, _AcceptedEntry)> _readEntries(String file) {
  final f = File(file);
  if (!f.existsSync()) {
    return const <(String, _AcceptedEntry)>[];
  }
  final Object? data;
  try {
    data = jsonDecode(f.readAsStringSync());
  } on FormatException catch (error) {
    throw ConfigError('$file: ${error.message}');
  }
  if (data is! Map<Object?, Object?>) {
    throw ConfigError('$file: expected an object keyed by mutant key');
  }
  final entries = <(String, _AcceptedEntry)>[];
  for (final entry in data.entries) {
    final key = entry.key as String;
    final value = entry.value;
    if (value is! Map<Object?, Object?> || value['reason'] is! String) {
      throw ConfigError('$file: $key: expected { "reason": string }');
    }
    final where = value['where'];
    entries.add((
      key,
      _AcceptedEntry(
        reason: value['reason']! as String,
        where: where is String ? where : null,
      ),
    ));
  }
  return entries;
}

/// Mutant key -> reason; empty map when [file] does not exist.
Map<String, String> readAccepted(String file) => <String, String>{
  for (final (String key, _AcceptedEntry entry) in _readEntries(file))
    key: entry.reason,
};

String _posix(String file) => file.replaceAll('\\', '/');

/// Mutant key -> source file (relative to the root, `/`-separated) from the
/// `where` field recorded by `mutator accept`. Entries without `where` or
/// without a `file:line:col` prefix are omitted.
Map<String, String> readAcceptedFiles(String file) {
  final out = <String, String>{};
  for (final (String key, _AcceptedEntry entry) in _readEntries(file)) {
    final where = entry.where;
    if (where == null) {
      continue;
    }
    final match = _whereFilePattern.firstMatch(where);
    if (match != null) {
      out[key] = _posix(match.group(1)!);
    }
  }
  return out;
}

/// Returns whether a run can tell that an accepted entry's mutant is gone.
/// Entries for files outside [mutated] remain unjudged while those files exist.
bool Function(String key) staleJudge({
  required Map<String, String> fileOf,
  required Iterable<String> mutated,
  required bool Function(String file) exists,
}) {
  final inRun = <String>{for (final file in mutated) _posix(file)};
  return (String key) {
    final file = fileOf[key];
    if (file == null) {
      return true;
    }
    final source = _posix(file);
    return inRun.contains(source) || !exists(source);
  };
}

/// Adds or replaces entries for [keys] in [file], preserving other keys and
/// sorting keys lexicographically.
void acceptMutants(
  String file,
  List<String> keys,
  String reason, [
  Map<String, String> where = const <String, String>{},
]) {
  final existing = <String, Map<String, Object?>>{};
  for (final (String key, _AcceptedEntry entry) in _readEntries(file)) {
    existing[key] = <String, Object?>{
      'reason': entry.reason,
      if (entry.where != null) 'where': entry.where,
    };
  }
  for (final key in keys) {
    final at = where[key];
    existing[key] = <String, Object?>{
      'reason': reason,
      if (at != null && at.isNotEmpty) 'where': at,
    };
  }
  final sortedKeys = existing.keys.toList()..sort();
  final sorted = <String, Object?>{
    for (final key in sortedKeys) key: existing[key],
  };
  final encoded = const JsonEncoder.withIndent('  ').convert(sorted);
  File(file).writeAsStringSync('$encoded\n');
}

/// Marks accepted undetected mutants as `Ignored` with their accepted reason,
/// and classifies accepted entries that are now killed, fail typecheck, or are
/// stale among judged entries.
AcceptanceResult applyAcceptance(
  List<ReportEntry> entries,
  Map<String, String> accepted, [
  bool Function(String key)? judged,
]) {
  final canJudge = judged ?? (_) => true;
  final killed = <String>[];
  final compileError = <String>[];
  final out = <ReportEntry>[];

  for (final e in entries) {
    final reason = accepted[e.mutant.key];
    if (reason == null) {
      out.add(e);
      continue;
    }
    if (isUndetected(e.status)) {
      out.add(e.copyWith(status: MutantStatus.ignored, accepted: reason));
      continue;
    }
    if (e.status == MutantStatus.killed ||
        e.status == MutantStatus.timeout ||
        e.status == MutantStatus.runtimeError) {
      killed.add(e.mutant.key);
    } else if (e.status == MutantStatus.compileError) {
      compileError.add(e.mutant.key);
    }
    out.add(e);
  }

  final present = <String>{for (final e in entries) e.mutant.key};
  final stale = <String>[
    for (final key in accepted.keys)
      if (!present.contains(key) && canJudge(key)) key,
  ];
  return AcceptanceResult(
    entries: out,
    killed: killed,
    stale: stale,
    compileError: compileError,
  );
}
