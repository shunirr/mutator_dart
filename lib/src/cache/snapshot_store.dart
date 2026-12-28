// Compact snapshot store: Format v2 JSON with deduplicated ids/strings, compact
// row tuples, legacy reading, and atomic temp-file + rename writes.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../core/paths.dart';
import '../core/types.dart';

/// Optional test seam invoked after a temporary file is fully written and just
/// before it atomically replaces the destination.
typedef SnapshotBeforeCommit = void Function(String temporaryPath);

final Random _random = Random.secure();
int _tempCounter = 0;

String _uniqueSuffix() {
  _tempCounter++;
  final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
  final randomPart = _random.nextInt(1 << 30).toRadixString(16);
  return '$micros-$_tempCounter-$randomPart';
}

final RegExp _windowsAbsolutePattern = RegExp(r'^[A-Za-z]:[\\/]');

bool _isAbsolutePath(String path) =>
    p.isAbsolute(path) || _windowsAbsolutePattern.hasMatch(path);

/// A persisted run snapshot plus CLI-level cache metadata.
///
/// Core [RunSnapshot] fields are typed; any additional top-level snapshot
/// fields are kept verbatim in [extra] so future/unknown metadata survives
/// round-trips without data loss.
@immutable
final class CliSnapshot {
  CliSnapshot({
    required this.toolVersion,
    required this.envHash,
    required List<MutantResult> results,
    required List<TestInfo> tests,
    Map<String, Object?> extra = const <String, Object?>{},
  }) : results = List<MutantResult>.unmodifiable(results),
       tests = List<TestInfo>.unmodifiable(tests),
       extra = Map<String, Object?>.unmodifiable(extra);

  factory CliSnapshot.fromRunSnapshot(
    RunSnapshot snapshot, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) => CliSnapshot(
    toolVersion: snapshot.toolVersion,
    envHash: snapshot.envHash,
    results: snapshot.results,
    tests: snapshot.tests,
    extra: extra,
  );

  final String toolVersion;
  final String envHash;
  final List<MutantResult> results;
  final List<TestInfo> tests;

  /// Additional top-level JSON fields preserved on disk.
  final Map<String, Object?> extra;

  /// The core [RunSnapshot] view of this snapshot.
  RunSnapshot get core => RunSnapshot(
    toolVersion: toolVersion,
    envHash: envHash,
    results: results,
    tests: tests,
  );

  /// CLI cache metadata map (`index`), when present.
  Map<String, Object?>? get index => _mapOrNull(extra['index']);

  /// Relative test file hashes, when present.
  Map<String, Object?>? get testFiles => _mapOrNull(extra['testFiles']);

  /// Environment files covered by the environment hash, when present.
  List<String>? get envFiles => _stringListOrNull(extra['envFiles']);

  /// Saved test review metadata, when present.
  Map<String, Object?>? get testReview => _mapOrNull(extra['testReview']);

  /// Saved typecheck cache JSON, when present.
  Map<String, Object?>? get typecheckJson => _mapOrNull(extra['typecheck']);

  /// Returns a copy with [changes] merged over [extra].
  CliSnapshot withExtra(Map<String, Object?> changes) => CliSnapshot(
    toolVersion: toolVersion,
    envHash: envHash,
    results: results,
    tests: tests,
    extra: <String, Object?>{...extra, ...changes},
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CliSnapshot &&
          other.toolVersion == toolVersion &&
          other.envHash == envHash &&
          _listEquals(other.results, results) &&
          _listEquals(other.tests, tests) &&
          _deepEquals(other.extra, extra);

  @override
  int get hashCode => Object.hash(
    toolVersion,
    envHash,
    Object.hashAll(results),
    Object.hashAll(tests),
    _deepHash(extra),
  );

  @override
  String toString() =>
      'CliSnapshot(toolVersion: $toolVersion, results: ${results.length}, tests: ${tests.length})';
}

/// Encodes [snapshot] as a Format v2 compact JSON object rooted at [root].
// mutator-critical
Map<String, Object?> snapshotToJson(CliSnapshot snapshot, String root) {
  final ids = <String, int>{};
  for (final test in snapshot.tests) {
    ids.putIfAbsent(test.id, () => ids.length);
  }
  int idIndex(String testId) => ids.putIfAbsent(testId, () => ids.length);
  final strings = <String, int>{};
  int stringIndex(String value) =>
      strings.putIfAbsent(value, () => strings.length);

  final rows = <List<Object?>>[];
  for (final result in snapshot.results) {
    final row = <Object?>[
      result.key,
      stringIndex(relativePath(root, result.file)),
      stringIndex(result.scopeId),
      result.scopeHash,
      result.status.wireName,
      <int>[for (final id in result.killedBy) idIndex(id)],
      <int>[for (final id in result.coveredBy) idIndex(id)],
    ];
    final reason = result.reason;
    final hasReason = reason != null && reason.isNotEmpty;
    final matrix = result.matrix;
    final attribution = result.attribution;
    final hasAttribution = attribution != null;
    if (result.durationMs != null || hasReason || matrix || hasAttribution) {
      row.add(
        result.durationMs == null ? null : _roundToTenth(result.durationMs!),
      );
    }
    if (hasReason || matrix || hasAttribution) {
      row.add(hasReason ? (reason == 'notInfected' ? 1 : reason) : 0);
    }
    if (matrix || hasAttribution) {
      row.add(matrix ? 1 : 0);
    }
    if (attribution != null) {
      row.add(<Object?>[
        <int>[for (final id in attribution.tests) idIndex(id)],
        <int>[for (final id in attribution.files) idIndex(id)],
        <int>[for (final id in attribution.loadErrors) idIndex(id)],
      ]);
    }
    rows.add(row);
  }

  return <String, Object?>{
    'toolVersion': snapshot.toolVersion,
    'envHash': snapshot.envHash,
    'tests': <Object?>[for (final test in snapshot.tests) test.toJson()],
    ...snapshot.extra,
    'format': 2,
    'ids': ids.keys.toList(),
    'strings': strings.keys.toList(),
    'rows': rows,
  };
}

double _roundToTenth(double value) {
  final scaled = value * 10;
  final rounded = (scaled + 0.5).floorToDouble();
  return rounded / 10;
}

/// Decodes a Format v2 compact snapshot or a legacy uncompacted snapshot,
/// re-basing every result file path against [root]. Returns `null` when the
/// JSON is not a valid snapshot.
CliSnapshot? decodeSnapshot(Object? json, String root) {
  try {
    return _decodeSnapshot(json, root);
  } on Object {
    return null;
  }
}

CliSnapshot? _decodeSnapshot(Object? json, String root) {
  final data = _mapOrNull(json);
  if (data == null) {
    return null;
  }
  if (data['tests'] is! List) {
    return null;
  }
  String absolute(String file) =>
      _isAbsolutePath(file) ? file : p.normalize(p.join(root, file));

  if (data['format'] == 2 &&
      data['rows'] is List &&
      data['ids'] is List &&
      data['strings'] is List) {
    final ids = <String>[for (final id in data['ids']! as List) id! as String];
    final strings = <String>[
      for (final value in data['strings']! as List) value! as String,
    ];
    final results = <MutantResult>[];
    for (final rawRow in data['rows']! as List) {
      if (rawRow is! List || rawRow.length < 7) {
        throw const FormatException('invalid snapshot row');
      }
      final key = rawRow[0]! as String;
      final file = absolute(strings[(rawRow[1]! as num).toInt()]);
      final scopeId = strings[(rawRow[2]! as num).toInt()];
      final scopeHash = rawRow[3]! as String;
      final status = MutantStatus.fromJson(rawRow[4]! as String);
      final killedBy = _decodeIds(rawRow[5], ids);
      final coveredBy = _decodeIds(rawRow[6], ids);
      double? durationMs;
      if (rawRow.length > 7 && rawRow[7] != null) {
        durationMs = (rawRow[7]! as num).toDouble();
      }
      String? reason;
      if (rawRow.length > 8) {
        final rawReason = rawRow[8];
        if (rawReason == 1) {
          reason = 'notInfected';
        } else if (rawReason is String && rawReason.isNotEmpty) {
          reason = rawReason;
        }
      }
      var matrix = false;
      if (rawRow.length > 9) {
        final rawMatrix = rawRow[9];
        matrix = rawMatrix == 1 || rawMatrix == true;
      }
      KillAttribution? attribution;
      if (rawRow.length > 10 && rawRow[10] != null) {
        final raw = rawRow[10];
        if (raw is! List || raw.length < 3) {
          throw const FormatException('invalid snapshot attribution');
        }
        attribution = KillAttribution(
          tests: _decodeIds(raw[0], ids),
          files: _decodeIds(raw[1], ids),
          loadErrors: _decodeIds(raw[2], ids),
        );
      }
      results.add(
        MutantResult(
          key: key,
          file: file,
          scopeId: scopeId,
          scopeHash: scopeHash,
          status: status,
          killedBy: killedBy,
          attribution: attribution,
          coveredBy: coveredBy,
          durationMs: durationMs,
          reason: reason,
          matrix: matrix,
        ),
      );
    }
    final rest = <String, Object?>{
      for (final entry in data.entries)
        if (entry.key != 'format' &&
            entry.key != 'rows' &&
            entry.key != 'ids' &&
            entry.key != 'strings')
          entry.key: entry.value,
    };
    return _snapshotFromRest(rest, results);
  }

  final rawResults = data['results'];
  if (rawResults is! List) {
    return null;
  }
  final results = <MutantResult>[];
  for (final rawResult in rawResults) {
    final resultMap = _mapOrNull(rawResult);
    if (resultMap == null) {
      throw const FormatException('invalid snapshot result');
    }
    final rawFile = resultMap['file'];
    if (rawFile is! String) {
      throw const FormatException('invalid result file');
    }
    results.add(
      MutantResult.fromJson(<String, Object?>{
        ...resultMap,
        'file': absolute(rawFile),
      }),
    );
  }
  final rest = <String, Object?>{
    for (final entry in data.entries)
      if (entry.key != 'results') entry.key: entry.value,
  };
  return _snapshotFromRest(rest, results);
}

CliSnapshot _snapshotFromRest(
  Map<String, Object?> rest,
  List<MutantResult> results,
) {
  final toolVersion = rest['toolVersion']! as String;
  final envHash = rest['envHash']! as String;
  final tests = <TestInfo>[
    for (final rawTest in rest['tests']! as List)
      TestInfo.fromJson(_mapOrThrow(rawTest)),
  ];
  final extra = <String, Object?>{
    for (final entry in rest.entries)
      if (entry.key != 'toolVersion' &&
          entry.key != 'envHash' &&
          entry.key != 'tests')
        entry.key: entry.value,
  };
  return CliSnapshot(
    toolVersion: toolVersion,
    envHash: envHash,
    results: results,
    tests: tests,
    extra: extra,
  );
}

List<String> _decodeIds(Object? raw, List<String> ids) {
  if (raw is! List) {
    throw const FormatException('invalid id list');
  }
  return <String>[for (final value in raw) ids[(value! as num).toInt()]];
}

Map<String, Object?> _mapOrThrow(Object? value) {
  final map = _mapOrNull(value);
  if (map == null) {
    throw const FormatException('invalid object');
  }
  return map;
}

Map<String, Object?>? _mapOrNull(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        return null;
      }
      out[entry.key as String] = entry.value;
    }
    return out;
  }
  return null;
}

List<String>? _stringListOrNull(Object? value) {
  if (value is! List) {
    return null;
  }
  return <String>[
    for (final item in value)
      if (item is String) item,
  ];
}

/// Reads a snapshot from [path], or returns `null` when it is missing or
/// unreadable/malformed.
CliSnapshot? readSnapshot(String path, String root) {
  final file = File(path);
  if (!file.existsSync()) {
    return null;
  }
  try {
    return decodeSnapshot(jsonDecode(file.readAsStringSync()), root);
  } on Object {
    return null;
  }
}

/// Atomically writes [snapshot] to [path] as Format v2 JSON.
void writeSnapshot(
  String path,
  CliSnapshot snapshot,
  String root, {
  SnapshotBeforeCommit? beforeCommit,
}) {
  final encoded = '${jsonEncode(snapshotToJson(snapshot, root))}\n';
  final target = File(path);
  target.parent.createSync(recursive: true);
  final temporary = File('$path.${_uniqueSuffix()}.tmp');
  try {
    temporary.createSync(exclusive: true);
    temporary.writeAsStringSync(encoded);
    beforeCommit?.call(temporary.path);
    temporary.renameSync(path);
  } finally {
    if (temporary.existsSync()) {
      temporary.deleteSync();
    }
  }
}

/// Atomically publishes the snapshot at [path] to the [latest] path.
void publishSnapshot(
  String path,
  String latest, {
  SnapshotBeforeCommit? beforeCommit,
}) {
  if (path == latest) {
    return;
  }
  final bytes = File(path).readAsBytesSync();
  final target = File(latest);
  target.parent.createSync(recursive: true);
  final temporary = File('$latest.${_uniqueSuffix()}.tmp');
  try {
    temporary.createSync(exclusive: true);
    temporary.writeAsBytesSync(bytes);
    beforeCommit?.call(temporary.path);
    temporary.renameSync(latest);
  } finally {
    if (temporary.existsSync()) {
      temporary.deleteSync();
    }
  }
}

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) {
      return false;
    }
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? value) {
  if (value is Map) {
    return Object.hashAllUnordered(
      value.entries.map(
        (MapEntry<Object?, Object?> entry) =>
            Object.hash(entry.key, _deepHash(entry.value)),
      ),
    );
  }
  if (value is List) {
    return Object.hashAll(value.map(_deepHash));
  }
  return value.hashCode;
}

bool _listEquals<T>(List<T> a, List<T> b) {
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
