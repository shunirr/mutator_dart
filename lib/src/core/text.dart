// Source text helpers: offset ranges, line positions, and interval geometry.

import 'types.dart';

// mutator-critical
/// Overlap of half-open ranges; an empty range is a point and touches a range
/// at either edge (`start` or `end`).
bool intersects(Range a, Range b) {
  if (a.start == a.end) {
    return b.start <= a.start && a.start <= b.end;
  }
  if (b.start == b.end) {
    return a.start <= b.start && b.start <= a.end;
  }
  return a.start < b.end && b.start < a.end;
}

// mutator-critical
/// UTF-16 offset of the first character of each line (`\n`-separated; `\r`
/// stays at the end of its line).
List<int> lineStarts(String source) {
  final starts = <int>[0];
  for (var i = 0; i < source.length; i++) {
    if (source.codeUnitAt(i) == 10) {
      starts.add(i + 1);
    }
  }
  return starts;
}

// mutator-critical
/// 1-based line and 0-based column of [offset] using binary search over
/// [starts] produced by [lineStarts].
Position position(List<int> starts, int offset) {
  if (starts.isEmpty) {
    throw ArgumentError.value(starts, 'starts', 'must not be empty');
  }
  var lo = 0;
  var hi = starts.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (starts[mid] <= offset) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return Position(line: lo + 1, column: offset - starts[lo]);
}

// mutator-critical
/// Converts a 1-based line, 0-based column [pos] back to a UTF-16 offset using
/// [starts] produced by [lineStarts].
int offsetAt(List<int> starts, Position pos) {
  if (starts.isEmpty) {
    throw ArgumentError.value(starts, 'starts', 'must not be empty');
  }
  if (pos.line < 1 || pos.line > starts.length) {
    throw RangeError.range(pos.line, 1, starts.length, 'pos.line');
  }
  if (pos.column < 0) {
    throw RangeError.value(pos.column, 'pos.column', 'must be non-negative');
  }
  return starts[pos.line - 1] + pos.column;
}

/// Converts a UTF-16 [range] into a [Location] using [starts].
Location locationOf(List<int> starts, Range range) => Location(
  start: position(starts, range.start),
  end: position(starts, range.end),
);

/// Extracts the substring covered by [range] from [source].
String sliceRange(String source, Range range) =>
    source.substring(range.start, range.end);

/// Whether [offset] lies within half-open `[range.start, range.end)`.
bool containsOffset(Range range, int offset) =>
    range.start <= offset && offset < range.end;

/// Whether [outer] encloses [inner] (`outer.start <= inner.start` and
/// `inner.end <= outer.end`).
bool containsRange(Range outer, Range inner) =>
    outer.start <= inner.start && inner.end <= outer.end;

// mutator-critical
/// Sorts and merges overlapping or directly adjacent half-open [ranges] into a
/// canonical list of strictly separated ranges (`result[i].end < result[i+1].start`).
List<Range> mergeRanges(Iterable<Range> ranges) {
  final sorted = ranges.toList()
    ..sort((Range a, Range b) {
      final cmp = a.start.compareTo(b.start);
      return cmp != 0 ? cmp : a.end.compareTo(b.end);
    });
  if (sorted.isEmpty) {
    return const <Range>[];
  }
  final merged = <Range>[sorted.first];
  for (var i = 1; i < sorted.length; i++) {
    final current = sorted[i];
    final previous = merged.last;
    if (current.start <= previous.end) {
      if (current.end > previous.end) {
        merged[merged.length - 1] = Range(
          start: previous.start,
          end: current.end,
        );
      }
    } else {
      merged.add(current);
    }
  }
  return merged;
}
