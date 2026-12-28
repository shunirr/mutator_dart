// Unified diff parsing, cargo-mutants changed-line semantics, and diff-scoped
// mutant selection. Pure and self-contained over core types.

import 'dart:convert';

import 'package:meta/meta.dart';

import 'types.dart';

/// A single unified diff hunk with raw `' '`, `'+'`, and `'-'` prefixed lines.
@immutable
final class DiffHunk {
  DiffHunk({
    required this.oldStart,
    required this.oldLines,
    required this.newStart,
    required this.newLines,
    required List<String> lines,
  }) : lines = List<String>.unmodifiable(lines);

  factory DiffHunk.fromJson(Map<String, Object?> json) => DiffHunk(
    oldStart: (json['oldStart']! as num).toInt(),
    oldLines: (json['oldLines']! as num).toInt(),
    newStart: (json['newStart']! as num).toInt(),
    newLines: (json['newLines']! as num).toInt(),
    lines: (json['lines']! as List<Object?>)
        .map((Object? e) => e! as String)
        .toList(),
  );

  final int oldStart;
  final int oldLines;
  final int newStart;
  final int newLines;

  /// Raw lines with their `' '` / `'+'` / `'-'` prefix.
  /// `"\ No newline"` markers are dropped.
  final List<String> lines;

  /// Remaining unaccounted `(oldLeft, newLeft)` line counts for this hunk.
  ///
  /// For every well-formed (non-truncated) hunk, `oldLeft == 0 && newLeft == 0`.
  ({int oldLeft, int newLeft}) get lineAccounting {
    var oldLeft = oldLines;
    var newLeft = newLines;
    for (final line in lines) {
      if (line.startsWith(' ')) {
        oldLeft--;
        newLeft--;
      } else if (line.startsWith('-')) {
        oldLeft--;
      } else if (line.startsWith('+')) {
        newLeft--;
      }
    }
    return (oldLeft: oldLeft, newLeft: newLeft);
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'oldStart': oldStart,
    'oldLines': oldLines,
    'newStart': newStart,
    'newLines': newLines,
    'lines': lines,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DiffHunk &&
          other.oldStart == oldStart &&
          other.oldLines == oldLines &&
          other.newStart == newStart &&
          other.newLines == newLines &&
          _listEquals(other.lines, lines);

  @override
  int get hashCode => Object.hash(
    oldStart,
    oldLines,
    newStart,
    newLines,
    Object.hashAll(lines),
  );

  @override
  String toString() =>
      'DiffHunk(@@ -$oldStart,$oldLines +$newStart,$newLines @@, lines: ${lines.length})';
}

/// Parsed diff entry for a single file.
@immutable
final class FileDiff {
  FileDiff({
    required this.oldPath,
    required this.newPath,
    required List<DiffHunk> hunks,
    required this.binary,
  }) : hunks = List<DiffHunk>.unmodifiable(hunks);

  factory FileDiff.fromJson(Map<String, Object?> json) => FileDiff(
    oldPath: json['oldPath'] as String?,
    newPath: json['newPath'] as String?,
    hunks: (json['hunks']! as List<Object?>)
        .map((Object? e) => DiffHunk.fromJson(e! as Map<String, Object?>))
        .toList(),
    binary: json['binary']! as bool,
  );

  /// `null` represents `/dev/null`.
  final String? oldPath;

  /// `null` represents `/dev/null`.
  final String? newPath;

  final List<DiffHunk> hunks;
  final bool binary;

  Map<String, Object?> toJson() => <String, Object?>{
    'oldPath': oldPath,
    'newPath': newPath,
    'hunks': hunks.map((DiffHunk h) => h.toJson()).toList(),
    'binary': binary,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FileDiff &&
          other.oldPath == oldPath &&
          other.newPath == newPath &&
          other.binary == binary &&
          _listEquals(other.hunks, hunks);

  @override
  int get hashCode =>
      Object.hash(oldPath, newPath, binary, Object.hashAll(hunks));

  @override
  String toString() =>
      'FileDiff(oldPath: $oldPath, newPath: $newPath, hunks: ${hunks.length}, binary: $binary)';
}

/// Granularity for matching mutants against changed diff ranges.
enum SelectMode {
  node('node'),
  scope('scope');

  const SelectMode(this.wireName);

  final String wireName;

  static SelectMode fromJson(String value) {
    for (final mode in values) {
      if (mode.wireName == value) {
        return mode;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown SelectMode');
  }

  String toJson() => wireName;
}

const String _devNull = '/dev/null';
final RegExp _mnemonicPrefix = RegExp(r'^[abciwo]/');
final RegExp _hunkHeader = RegExp(
  r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@',
);
final RegExp _binaryFilesPattern = RegExp(
  r'^Binary files (.*) and (.*) differ$',
);
final RegExp _lineBreakPattern = RegExp(r'\r?\n');

const Map<int, int> _cEscapes = <int, int>{
  0x61: 7, // \a
  0x62: 8, // \b
  0x74: 9, // \t
  0x6E: 10, // \n
  0x76: 11, // \v
  0x66: 12, // \f
  0x72: 13, // \r
  0x22: 34, // \"
  0x5C: 92, // \\
};

// ---- parsing ----------------------------------------------------------------

final class _RawFile {
  _RawFile({this.header});

  final (String, String)? header;
  String? minus;
  String? plus;
  String? renameFrom;
  String? renameTo;
  (String, String)? binaryPaths;
  bool created = false;
  bool deleted = false;
  bool binary = false;
  final List<DiffHunk> hunks = <DiffHunk>[];
}

// mutator-critical
List<FileDiff> parseUnifiedDiff(String text) {
  final lines = text.split(_lineBreakPattern);
  final raws = <_RawFile>[];
  _RawFile? cur;
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (line.startsWith('diff --git ')) {
      cur = _RawFile(
        header: _splitGitHeader(line.substring('diff --git '.length)),
      );
      raws.add(cur);
    } else if (line.startsWith('--- ') &&
        i + 1 < lines.length &&
        lines[i + 1].startsWith('+++ ')) {
      if (cur == null || cur.minus != null || cur.hunks.isNotEmpty) {
        cur = _RawFile();
        raws.add(cur);
      }
      cur.minus = _headerPath(line.substring(4));
      cur.plus = _headerPath(lines[i + 1].substring(4));
      i += 2;
      continue;
    } else if (cur != null) {
      final hunk = _hunkHeader.firstMatch(line);
      if (hunk != null) {
        i = _readHunk(lines, i + 1, hunk, cur.hunks);
        continue;
      }
      _readExtendedHeader(line, cur);
    }
    i++;
  }
  return raws.map(_toFileDiff).toList();
}

int _readHunk(List<String> lines, int from, RegExpMatch m, List<DiffHunk> out) {
  final oldStart = int.parse(m.group(1)!);
  final oldLines = m.group(2) == null ? 1 : int.parse(m.group(2)!);
  final newStart = int.parse(m.group(3)!);
  final newLines = m.group(4) == null ? 1 : int.parse(m.group(4)!);
  final hunkLines = <String>[];
  var oldLeft = oldLines;
  var newLeft = newLines;
  var i = from;
  for (; i < lines.length; i++) {
    final line = lines[i];
    if (line.startsWith(r'\')) {
      continue;
    }
    if (oldLeft <= 0 && newLeft <= 0) {
      break;
    }
    if (line.isEmpty && i == lines.length - 1) {
      break;
    }
    final kind = line.isEmpty ? ' ' : line[0];
    if (kind == ' ') {
      oldLeft--;
      newLeft--;
      hunkLines.add(line.isEmpty ? ' ' : line);
    } else if (kind == '-') {
      oldLeft--;
      hunkLines.add(line);
    } else if (kind == '+') {
      newLeft--;
      hunkLines.add(line);
    } else {
      break;
    }
  }
  out.add(
    DiffHunk(
      oldStart: oldStart,
      oldLines: oldLines,
      newStart: newStart,
      newLines: newLines,
      lines: hunkLines,
    ),
  );
  return i;
}

void _readExtendedHeader(String line, _RawFile cur) {
  if (line.startsWith('rename from ')) {
    cur.renameFrom = unquoteGitPath(line.substring('rename from '.length));
  } else if (line.startsWith('rename to ')) {
    cur.renameTo = unquoteGitPath(line.substring('rename to '.length));
  } else if (line.startsWith('new file mode ')) {
    cur.created = true;
  } else if (line.startsWith('deleted file mode ')) {
    cur.deleted = true;
  } else if (line.startsWith('Binary files ') || line == 'GIT binary patch') {
    cur.binary = true;
    final m = _binaryFilesPattern.firstMatch(line);
    if (m != null) {
      cur.binaryPaths = (
        unquoteGitPath(m.group(1)!),
        unquoteGitPath(m.group(2)!),
      );
    }
  }
}

FileDiff _toFileDiff(_RawFile raw) {
  (String, String)? pair;
  var prefixed = false;
  if (raw.renameFrom != null && raw.renameTo != null) {
    pair = (raw.renameFrom!, raw.renameTo!);
  } else {
    final candidate = (raw.minus != null && raw.plus != null)
        ? (raw.minus!, raw.plus!)
        : (raw.binaryPaths ?? raw.header);
    if (candidate != null) {
      pair = candidate;
      prefixed = _hasPrefixes(raw.header ?? candidate);
    }
  }
  final (oldRaw, newRaw) = pair ?? (_devNull, _devNull);
  String? norm(String p) => p == _devNull
      ? null
      : (prefixed ? p.replaceFirst(_mnemonicPrefix, '') : p);
  return FileDiff(
    oldPath: raw.created ? null : norm(oldRaw),
    newPath: raw.deleted ? null : norm(newRaw),
    hunks: raw.hunks,
    binary: raw.binary,
  );
}

/// Prefixes are stripped only when every non-`/dev/null` side carries one.
bool _hasPrefixes((String, String) pair) {
  final (a, b) = pair;
  final sides = <String>[if (a != _devNull) a, if (b != _devNull) b];
  return sides.isNotEmpty && sides.every(_mnemonicPrefix.hasMatch);
}

String _headerPath(String s) {
  if (s.startsWith('"')) {
    return unquoteGitPath(s);
  }
  final tab = s.indexOf('\t');
  return tab == -1 ? s : s.substring(0, tab);
}

/// Splits `a/x b/x`. Unquoted paths with spaces are resolved by assuming both
/// sides name the same file.
(String, String)? _splitGitHeader(String rest) {
  if (rest.startsWith('"')) {
    final end = _quotedEnd(rest);
    final second = rest.substring(end).trimLeft();
    return (unquoteGitPath(rest.substring(0, end)), unquoteGitPath(second));
  }
  final quotedSecond = rest.indexOf(' "');
  if (quotedSecond != -1) {
    return (
      rest.substring(0, quotedSecond),
      unquoteGitPath(rest.substring(quotedSecond + 1)),
    );
  }
  final spaces = <int>[];
  for (var i = 0; i < rest.length; i++) {
    if (rest.codeUnitAt(i) == 0x20) {
      spaces.add(i);
    }
  }
  if (spaces.length == 1) {
    final split = spaces[0];
    return (rest.substring(0, split), rest.substring(split + 1));
  }
  for (final s in spaces) {
    final a = rest.substring(0, s);
    final b = rest.substring(s + 1);
    if (a == b || (_hasPrefixes((a, b)) && a.substring(2) == b.substring(2))) {
      return (a, b);
    }
  }
  return null;
}

int _quotedEnd(String s) {
  for (var i = 1; i < s.length; i++) {
    final ch = s.codeUnitAt(i);
    if (ch == 0x5C) {
      i++;
    } else if (ch == 0x22) {
      return i + 1;
    }
  }
  return s.length;
}

bool _isOctalDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x37;

bool _isOctalTriple(String s, int index) =>
    index + 3 <= s.length &&
    _isOctalDigit(s.codeUnitAt(index)) &&
    _isOctalDigit(s.codeUnitAt(index + 1)) &&
    _isOctalDigit(s.codeUnitAt(index + 2));

/// Decodes git's C-style quoted path (octal escapes are UTF-8 bytes).
/// Unquoted input is returned as is.
// mutator-critical
String unquoteGitPath(String value) {
  if (!value.startsWith('"')) {
    return value;
  }
  final end = _quotedEnd(value);
  final bodyEnd = end > 1 && value.codeUnitAt(end - 1) == 0x22 ? end - 1 : end;
  final body = value.substring(1, bodyEnd);
  final bytes = <int>[];
  var literalStart = 0;
  var i = 0;
  while (i < body.length) {
    if (body.codeUnitAt(i) != 0x5C) {
      i++;
      continue;
    }
    bytes.addAll(utf8.encode(body.substring(literalStart, i)));
    i++;
    if (i >= body.length) {
      literalStart = i;
      break;
    }
    if (_isOctalTriple(body, i)) {
      bytes.add(int.parse(body.substring(i, i + 3), radix: 8) & 0xFF);
      i += 3;
    } else {
      final code = body.codeUnitAt(i);
      final escaped = _cEscapes[code];
      if (escaped != null) {
        bytes.add(escaped);
      } else {
        bytes.addAll(utf8.encode(body[i]));
      }
      i++;
    }
    literalStart = i;
  }
  bytes.addAll(utf8.encode(body.substring(literalStart)));
  return utf8.decode(bytes, allowMalformed: true);
}

// ---- line analysis ----------------------------------------------------------

/// 1-based new-side line where the hunk's first line sits.
/// A `+k,0` hunk lies after line `k`.
int _firstNewLine(DiffHunk h) => h.newLines == 0 ? h.newStart + 1 : h.newStart;

/// Mirrors `cargo-mutants` `affected_lines`: `'+'` lines are changed; a `'-'`
/// marks the new-side line before it, and the "after delete" flag is cleared
/// only by the next context line, which is also marked.
// mutator-critical
List<int> changedLines(FileDiff file) {
  final out = <int>{};
  for (final h in file.hunks) {
    var lineno = _firstNewLine(h);
    var afterDelete = false;
    for (final line in h.lines) {
      if (line.startsWith('-')) {
        if (lineno > 1) {
          out.add(lineno - 1);
        }
        afterDelete = true;
        continue;
      }
      if (line.startsWith('+') || afterDelete) {
        out.add(lineno);
      }
      if (line.startsWith(' ')) {
        afterDelete = false;
      }
      lineno++;
    }
  }
  final sorted = out.toList()..sort();
  return sorted;
}

/// Maps 1-based line numbers into merged half-open UTF-16 offset [Range]s,
/// excluding trailing `\n` (and `\r` of CRLF line endings).
// mutator-critical
List<Range> lineRanges(String source, Iterable<int> lines) {
  final starts = _lineStarts(source);
  int lineEnd(int n) {
    if (n >= starts.length) {
      return source.length;
    }
    final next = starts[n];
    return next >= 2 && source.codeUnitAt(next - 2) == 0x0D
        ? next - 2
        : next - 1;
  }

  final wanted =
      lines.toSet().where((int n) => n >= 1 && n <= starts.length).toList()
        ..sort();
  final out = <Range>[];
  var prev = -1;
  for (final n in wanted) {
    if (n == prev + 1) {
      out[out.length - 1] = Range(start: out.last.start, end: lineEnd(n));
    } else {
      out.add(Range(start: starts[n - 1], end: lineEnd(n)));
    }
    prev = n;
  }
  return out;
}

// ---- selection --------------------------------------------------------------

/// Selects mutants whose node or enclosing scope range intersects any changed
/// range for their file.
// mutator-critical
List<Mutant> selectMutants(
  Iterable<Mutant> mutants,
  Map<String, List<Range>> changed,
  SelectMode mode,
) {
  final selected = <Mutant>[];
  for (final mutant in mutants) {
    final ranges = changed[mutant.file];
    if (ranges == null) {
      continue;
    }
    final target = switch (mode) {
      SelectMode.node => mutant.range,
      SelectMode.scope => mutant.scope.range,
    };
    if (ranges.any((Range r) => _intersects(r, target))) {
      selected.add(mutant);
    }
  }
  return selected;
}

// ---- internal text & collection helpers ------------------------------------

List<int> _lineStarts(String source) {
  final starts = <int>[0];
  for (var i = 0; i < source.length; i++) {
    if (source.codeUnitAt(i) == 0x0A) {
      starts.add(i + 1);
    }
  }
  return starts;
}

bool _intersects(Range a, Range b) {
  if (a.start == a.end || b.start == b.end) {
    return a.start <= b.end && b.start <= a.end;
  }
  return a.start < b.end && b.start < a.end;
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
