// Durable per-mutant verdicts allow interrupted runs to resume safely.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/hash.dart';
import '../core/runner_contract.dart';
import 'tally.dart';

/// Hashes resume inputs, retaining the existing namespace for built-in runners.
String checkpointInputs(List<Object?> inputs, {String? externalStamp}) =>
    hash(jsonEncode([...inputs, ?externalStamp]));

/// Stores completed mutant jobs until their snapshot has been published.
abstract interface class CheckpointStore {
  List<Job> restore(List<Job> jobs, Tally tally, {required bool killMatrix});

  void save(Job job, MutantRunResult outcome);

  void finish();

  void close();
}

/// SQLite checkpoint with independently committed verdicts and concurrent-writer waits.
final class SqliteCheckpoint implements CheckpointStore {
  SqliteCheckpoint(String path, this.inputs) {
    if (path != ':memory:') {
      Directory(p.dirname(p.absolute(path))).createSync(recursive: true);
    }
    _db = sqlite3.open(path);
    try {
      _db.execute('''
      PRAGMA busy_timeout = 5000;
      CREATE TABLE IF NOT EXISTS verdicts (
        inputs TEXT NOT NULL,
        job TEXT NOT NULL,
        outcome TEXT NOT NULL,
        PRIMARY KEY (inputs, job)
      ) WITHOUT ROWID;
    ''');
    } on Object {
      _db.close();
      rethrow;
    }
  }

  final String inputs;
  late final Database _db;
  final Set<String> _promoted = <String>{};
  bool _closed = false;

  @override
  List<Job> restore(List<Job> jobs, Tally tally, {required bool killMatrix}) {
    _ensureOpen();
    final rows = _db.select(
      'SELECT job, outcome FROM verdicts WHERE inputs = ?',
      <Object?>[inputs],
    );
    final outcomes = <String, String>{
      for (final row in rows) row['job']! as String: row['outcome']! as String,
    };
    if (outcomes.isEmpty) {
      return jobs;
    }
    final remaining = <Job>[];
    for (final job in jobs) {
      final id = _jobHash(job);
      final saved = outcomes[id];
      if (saved == null) {
        remaining.add(job);
        continue;
      }
      final MutantRunResult outcome;
      try {
        final decoded = jsonDecode(saved);
        if (decoded is! Map<String, Object?>) {
          remaining.add(job);
          continue;
        }
        outcome = MutantRunResult.fromJson(decoded);
      } on Object {
        remaining.add(job);
        continue;
      }
      if (killMatrix && outcome.attribution != null) {
        remaining.add(job);
        continue;
      }
      final held = tally.report[job.index]!;
      final entry = held.copyWith(
        status: outcome.status,
        killedBy: failuresOf(outcome, killMatrix: killMatrix).killedBy,
        attribution: outcome.attribution,
        matrix: failuresOf(outcome, killMatrix: killMatrix).matrix,
        source: 'reuse',
        reason: outcome.reason,
      );
      tally.settle(
        job.index,
        entry,
        resultOf(entry, durationMs: outcome.durationMs),
      );
      _promoted.add(id);
    }
    return remaining;
  }

  @override
  void save(Job job, MutantRunResult outcome) {
    _ensureOpen();
    final id = _jobHash(job);
    _db.execute(
      'INSERT OR REPLACE INTO verdicts (inputs, job, outcome) VALUES (?, ?, ?)',
      <Object?>[inputs, id, jsonEncode(outcome.toJson())],
    );
    _promoted.add(id);
  }

  @override
  void finish() {
    _ensureOpen();
    if (_promoted.isEmpty) {
      return;
    }
    _db.execute('BEGIN IMMEDIATE');
    try {
      for (final id in _promoted) {
        _db.execute(
          'DELETE FROM verdicts WHERE inputs = ? AND job = ?',
          <Object?>[inputs, id],
        );
      }
      _db.execute('COMMIT');
      _promoted.clear();
    } on Object {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _db.close();
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('Checkpoint is closed');
    }
  }
}

/// Pure-Dart JSONL checkpoint for environments where SQLite is unavailable.
/// Each update rewrites a sibling temporary file and atomically renames it.
final class JsonlCheckpoint implements CheckpointStore {
  JsonlCheckpoint(this.path, this.inputs) {
    _reload();
  }

  void _reload() {
    _records.clear();
    final file = File(path);
    if (!file.existsSync()) {
      return;
    }
    final lines = file.readAsLinesSync();
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      if (line.trim().isEmpty) {
        continue;
      }
      try {
        final value = jsonDecode(line) as Map<String, Object?>;
        final record = _CheckpointRecord.fromJson(value);
        _records[_recordKey(record.inputs, record.job)] = record;
      } on Object {
        if (index != lines.length - 1) {
          rethrow;
        }
      }
    }
  }

  final String path;
  final String inputs;
  final Map<String, _CheckpointRecord> _records = <String, _CheckpointRecord>{};
  final Set<String> _promoted = <String>{};
  bool _closed = false;

  @override
  List<Job> restore(List<Job> jobs, Tally tally, {required bool killMatrix}) {
    _ensureOpen();
    _reload();
    final remaining = <Job>[];
    for (final job in jobs) {
      final id = _jobHash(job);
      final saved = _records[_recordKey(inputs, id)];
      if (saved == null) {
        remaining.add(job);
        continue;
      }
      final MutantRunResult outcome;
      try {
        outcome = MutantRunResult.fromJson(
          saved.outcome as Map<String, Object?>,
        );
      } on Object {
        remaining.add(job);
        continue;
      }
      if (killMatrix && outcome.attribution != null) {
        remaining.add(job);
        continue;
      }
      final held = tally.report[job.index]!;
      final entry = held.copyWith(
        status: outcome.status,
        killedBy: failuresOf(outcome, killMatrix: killMatrix).killedBy,
        attribution: outcome.attribution,
        matrix: failuresOf(outcome, killMatrix: killMatrix).matrix,
        source: 'reuse',
        reason: outcome.reason,
      );
      tally.settle(
        job.index,
        entry,
        resultOf(entry, durationMs: outcome.durationMs),
      );
      _promoted.add(id);
    }
    return remaining;
  }

  @override
  void save(Job job, MutantRunResult outcome) {
    _ensureOpen();
    final id = _jobHash(job);
    final record = _CheckpointRecord(
      inputs: inputs,
      job: id,
      outcome: outcome.toJson(),
    );
    _update(() => _records[_recordKey(inputs, id)] = record);
    _promoted.add(id);
  }

  @override
  void finish() {
    _ensureOpen();
    if (_promoted.isEmpty) {
      return;
    }
    _update(() {
      for (final id in _promoted) {
        _records.remove(_recordKey(inputs, id));
      }
    });
    _promoted.clear();
  }

  @override
  void close() {
    _closed = true;
  }

  void _update(void Function() change) {
    final lock = File('$path.lock');
    lock.parent.createSync(recursive: true);
    final handle = lock.openSync(mode: FileMode.append);
    try {
      handle.lockSync(FileLock.blockingExclusive);
      _reload();
      change();
      _flush();
    } finally {
      handle.closeSync();
    }
  }

  void _flush() {
    final destination = File(path);
    destination.parent.createSync(recursive: true);
    final temporary = File(
      '${destination.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      final contents = _records.values
          .map((record) => jsonEncode(record.toJson()))
          .join('\n');
      temporary.writeAsStringSync(
        contents.isEmpty ? '' : '$contents\n',
        flush: true,
      );
      temporary.renameSync(destination.path);
    } on Object {
      if (temporary.existsSync()) {
        temporary.deleteSync();
      }
      rethrow;
    }
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('Checkpoint is closed');
    }
  }
}

/// Resume stores backed by both the SQLite file and its JSONL fallback.
///
/// A run writes only to [primary], but restores from [secondary] as well so an
/// interrupted run can still resume if the available backend changes between
/// invocations (for example when SQLite fails transiently on the next run).
final class OpenedCheckpoint implements CheckpointStore {
  OpenedCheckpoint(this.primary, [this.secondary]);

  final CheckpointStore primary;
  final CheckpointStore? secondary;

  @override
  List<Job> restore(List<Job> jobs, Tally tally, {required bool killMatrix}) {
    final remaining = primary.restore(jobs, tally, killMatrix: killMatrix);
    final alternate = secondary;
    if (alternate == null || remaining.isEmpty) {
      return remaining;
    }
    return alternate.restore(remaining, tally, killMatrix: killMatrix);
  }

  @override
  void save(Job job, MutantRunResult outcome) => primary.save(job, outcome);

  @override
  void finish() {
    try {
      primary.finish();
    } finally {
      secondary?.finish();
    }
  }

  @override
  void close() {
    try {
      primary.close();
    } finally {
      secondary?.close();
    }
  }
}

/// Opens the SQLite checkpoint at [sqlitePath], falling back to [jsonlPath].
///
/// Returns both stores when the other backend's file exists so verdicts saved
/// before a backend change are not lost.
OpenedCheckpoint openCheckpoint(
  String sqlitePath,
  String jsonlPath,
  String inputs,
) {
  try {
    final primary = SqliteCheckpoint(sqlitePath, inputs);
    CheckpointStore? secondary;
    if (File(jsonlPath).existsSync()) {
      try {
        secondary = JsonlCheckpoint(jsonlPath, inputs);
      } on Object {
        secondary = null;
      }
    }
    return OpenedCheckpoint(primary, secondary);
  } on Object {
    final primary = JsonlCheckpoint(jsonlPath, inputs);
    CheckpointStore? secondary;
    if (File(sqlitePath).existsSync()) {
      try {
        secondary = SqliteCheckpoint(sqlitePath, inputs);
      } on Object {
        secondary = null;
      }
    }
    return OpenedCheckpoint(primary, secondary);
  }
}

final class _CheckpointRecord {
  const _CheckpointRecord({
    required this.inputs,
    required this.job,
    required this.outcome,
  });

  factory _CheckpointRecord.fromJson(Map<String, Object?> json) =>
      _CheckpointRecord(
        inputs: json['inputs']! as String,
        job: json['job']! as String,
        outcome: json['outcome'],
      );

  final String inputs;
  final String job;
  final Object? outcome;

  Map<String, Object?> toJson() => <String, Object?>{
    'inputs': inputs,
    'job': job,
    'outcome': outcome,
  };
}

String _recordKey(String inputs, String job) => '$inputs\u0000$job';

String _jobHash(Job job) {
  final tests = job.entry.tests.toList()..sort();
  return cyrb53(
    jsonEncode(<Object?>[job.entry.mutant.key, job.entry.isStatic, tests]),
  );
}
