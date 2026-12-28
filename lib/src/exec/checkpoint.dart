// Durable per-mutant verdicts allow interrupted runs to resume safely.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/hash.dart';
import '../core/runner_contract.dart';
import 'tally.dart';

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
    _db.execute('''
      PRAGMA busy_timeout = 5000;
      CREATE TABLE IF NOT EXISTS verdicts (
        inputs TEXT NOT NULL,
        job TEXT NOT NULL,
        outcome TEXT NOT NULL,
        PRIMARY KEY (inputs, job)
      ) WITHOUT ROWID;
    ''');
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
      final outcome = MutantRunResult.fromJson(
        jsonDecode(saved) as Map<String, Object?>,
      );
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
      } on FormatException {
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
    final remaining = <Job>[];
    for (final job in jobs) {
      final id = _jobHash(job);
      final saved = _records[_recordKey(inputs, id)];
      if (saved == null) {
        remaining.add(job);
        continue;
      }
      final outcome = MutantRunResult.fromJson(saved.outcome);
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
    _records[_recordKey(inputs, id)] = record;
    _promoted.add(id);
    _flush();
  }

  @override
  void finish() {
    _ensureOpen();
    if (_promoted.isEmpty) {
      return;
    }
    for (final id in _promoted) {
      _records.remove(_recordKey(inputs, id));
    }
    _promoted.clear();
    _flush();
  }

  @override
  void close() {
    _closed = true;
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
        outcome: json['outcome']! as Map<String, Object?>,
      );

  final String inputs;
  final String job;
  final Map<String, Object?> outcome;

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
