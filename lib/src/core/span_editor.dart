// Pure SpanEditor algebra: MagicString-compatible span rewriting and source maps.

import 'package:source_maps/source_maps.dart';
import 'package:source_span/source_span.dart';

import 'types.dart';

final class _Boundary {
  final List<String> left = <String>[];
  final List<String> right = <String>[];
}

final class _Overwrite {
  const _Overwrite({
    required this.start,
    required this.end,
    required this.replacement,
  });

  final int start;
  final int end;
  final String replacement;
}

// mutator-critical
/// Pure offset-based source editor supporting nested wrappers (`appendRight` /
/// `prependLeft`), outer boundary insertions (`prependRight` / `appendLeft`),
/// disjoint span `overwrite`s, and V3 source map generation.
///
/// Algebraic invariants enforced on every mutation:
/// 1. All overwritten ranges `[start, end)` are non-empty (`start < end`) and
///    strictly pairwise disjoint (`a.end <= b.start || b.end <= a.start`).
/// 2. No insertion occurs strictly inside an overwritten range `(start, end)`.
/// 3. At every original boundary `offset in [0, original.length]`, left-side
///    insertions (`prependLeft`/`appendLeft`) always precede right-side
///    insertions (`prependRight`/`appendRight`).
final class SpanEditor {
  SpanEditor(this.original);

  /// The immutable original source text.
  final String original;

  final Map<int, _Boundary> _boundaries = <int, _Boundary>{};
  final List<_Overwrite> _overwrites = <_Overwrite>[];

  /// Whether any boundary insertion or overwrite has been recorded.
  bool get hasEdits => _boundaries.isNotEmpty || _overwrites.isNotEmpty;

  /// Disjoint, sorted list of overwritten ranges in original coordinates.
  List<Range> get overwrittenRanges => List<Range>.unmodifiable(<Range>[
    for (final ov in _overwrites) Range(start: ov.start, end: ov.end),
  ]);

  /// Appends [text] to the right side of [offset] (immediately before the
  /// character at [offset], inside any earlier `appendRight` at [offset]).
  SpanEditor appendRight(int offset, String text) {
    _checkInsertionOffset(offset);
    if (text.isNotEmpty) {
      _boundaryAt(offset).right.add(text);
    }
    return this;
  }

  /// Prepends [text] to the right side of [offset] (before earlier
  /// `appendRight`/`prependRight` insertions at [offset], e.g. runtime headers).
  SpanEditor prependRight(int offset, String text) {
    _checkInsertionOffset(offset);
    if (text.isNotEmpty) {
      _boundaryAt(offset).right.insert(0, text);
    }
    return this;
  }

  /// Prepends [text] to the left side of [offset] (immediately after the
  /// character at `offset - 1`, inside any earlier `prependLeft` at [offset]).
  SpanEditor prependLeft(int offset, String text) {
    _checkInsertionOffset(offset);
    if (text.isNotEmpty) {
      _boundaryAt(offset).left.insert(0, text);
    }
    return this;
  }

  /// Appends [text] to the left side of [offset] (after earlier
  /// `prependLeft`/`appendLeft` insertions at [offset]).
  SpanEditor appendLeft(int offset, String text) {
    _checkInsertionOffset(offset);
    if (text.isNotEmpty) {
      _boundaryAt(offset).left.add(text);
    }
    return this;
  }

  /// Replaces the non-empty original slice `[start, end)` with [text].
  ///
  /// Throws [RangeError] if `[start, end)` is out of bounds, [ArgumentError]
  /// if `start >= end`, or [StateError] if `[start, end)` overlaps an existing
  /// overwrite or encloses an interior boundary insertion.
  SpanEditor overwrite(int start, int end, String text) {
    if (start < 0 || end > original.length) {
      throw RangeError(
        'Overwrite range [$start, $end) is out of bounds for length ${original.length}',
      );
    }
    if (start >= end) {
      throw ArgumentError(
        'Overwrite range [$start, $end) must be non-empty (start < end)',
      );
    }
    final insertIdx = _findOverwriteInsertIndex(start, end);
    for (final offset in _boundaries.keys) {
      if (start < offset && offset < end) {
        throw StateError(
          'Cannot overwrite [$start, $end): interior insertion exists at $offset',
        );
      }
    }
    _overwrites.insert(
      insertIdx,
      _Overwrite(start: start, end: end, replacement: text),
    );
    return this;
  }

  /// Maps an [originalOffset] (not strictly inside an overwrite) to its
  /// generated positions:
  /// - `before`: offset immediately before any insertions at [originalOffset]
  ///   (the end position of content ending at [originalOffset]).
  /// - `after`: offset immediately after all insertions at [originalOffset]
  ///   (the start position of content beginning at [originalOffset]).
  ({int before, int after}) mapOffset(int originalOffset) {
    _checkInsertionOffset(originalOffset);
    var delta = 0;
    for (final ov in _overwrites) {
      if (ov.end <= originalOffset) {
        delta += ov.replacement.length - (ov.end - ov.start);
      }
    }
    var atOffsetLength = 0;
    for (final entry in _boundaries.entries) {
      final len = _boundaryLength(entry.value);
      if (entry.key < originalOffset) {
        delta += len;
      } else if (entry.key == originalOffset) {
        atOffsetLength = len;
      }
    }
    final before = originalOffset + delta;
    return (before: before, after: before + atOffsetLength);
  }

  /// Renders the edited output string.
  @override
  String toString() {
    if (!hasEdits) {
      return original;
    }
    final buffer = StringBuffer();
    _visitSegments(
      onBoundary: (int offset, _Boundary boundary) {
        for (final piece in boundary.left) {
          buffer.write(piece);
        }
        for (final piece in boundary.right) {
          buffer.write(piece);
        }
      },
      onOriginal: (int start, int end) {
        buffer.write(original.substring(start, end));
      },
      onOverwrite: (_Overwrite ov) {
        buffer.write(ov.replacement);
      },
    );
    return buffer.toString();
  }

  /// Generates a V3 source map using `package:source_maps`.
  SourceMapLike generateSourceMap({
    String source = '',
    String? file,
    bool hires = true,
    bool includeContent = true,
  }) {
    final generated = toString();
    final sourceFile = SourceFile.fromString(original, url: source);
    final targetFile = SourceFile.fromString(generated, url: file ?? source);
    final builder = SourceMapBuilder();

    var genOffset = 0;
    _visitSegments(
      onBoundary: (int offset, _Boundary boundary) {
        genOffset += _boundaryLength(boundary);
      },
      onOriginal: (int start, int end) {
        if (hires) {
          for (var orig = start; orig < end; orig++) {
            builder.addLocation(
              sourceFile.location(orig),
              targetFile.location(genOffset),
              null,
            );
            genOffset++;
          }
        } else {
          var emitNext = true;
          for (var orig = start; orig < end; orig++) {
            if (emitNext) {
              builder.addLocation(
                sourceFile.location(orig),
                targetFile.location(genOffset),
                null,
              );
              emitNext = false;
            }
            if (original.codeUnitAt(orig) == 10) {
              emitNext = true;
            }
            genOffset++;
          }
        }
      },
      onOverwrite: (_Overwrite ov) {
        if (ov.replacement.isNotEmpty) {
          builder.addLocation(
            sourceFile.location(ov.start),
            targetFile.location(genOffset),
            null,
          );
          genOffset += ov.replacement.length;
        }
      },
    );

    final built = builder.build(file ?? '');
    final rawSources = (built['sources'] as List<Object?>).cast<String>();
    final sources = rawSources.isEmpty ? <String>[source] : rawSources;
    final names = (built['names'] as List<Object?>).cast<String>();
    final mappings = built['mappings'] as String;
    return SourceMapLike(
      version: (built['version'] as num).toInt(),
      sources: sources,
      names: names,
      mappings: mappings,
      sourcesContent: includeContent ? <String?>[original] : null,
    );
  }

  void _visitSegments({
    required void Function(int offset, _Boundary boundary) onBoundary,
    required void Function(int start, int end) onOriginal,
    required void Function(_Overwrite overwrite) onOverwrite,
  }) {
    final points = <int>{0, original.length, ..._boundaries.keys};
    final overwriteByStart = <int, _Overwrite>{};
    for (final ov in _overwrites) {
      points.add(ov.start);
      points.add(ov.end);
      overwriteByStart[ov.start] = ov;
    }
    final sortedPoints = points.toList()..sort();

    for (var i = 0; i < sortedPoints.length; i++) {
      final offset = sortedPoints[i];
      final boundary = _boundaries[offset];
      if (boundary != null) {
        onBoundary(offset, boundary);
      }
      if (i + 1 < sortedPoints.length) {
        final next = sortedPoints[i + 1];
        final ov = overwriteByStart[offset];
        if (ov != null) {
          onOverwrite(ov);
        } else {
          onOriginal(offset, next);
        }
      }
    }
  }

  _Boundary _boundaryAt(int offset) =>
      _boundaries.putIfAbsent(offset, _Boundary.new);

  int _boundaryLength(_Boundary boundary) {
    var total = 0;
    for (final piece in boundary.left) {
      total += piece.length;
    }
    for (final piece in boundary.right) {
      total += piece.length;
    }
    return total;
  }

  void _checkInsertionOffset(int offset) {
    if (offset < 0 || offset > original.length) {
      throw RangeError.range(offset, 0, original.length, 'offset');
    }
    for (final ov in _overwrites) {
      if (ov.start < offset && offset < ov.end) {
        throw StateError(
          'Cannot insert at $offset: strictly inside overwritten range [${ov.start}, ${ov.end})',
        );
      }
    }
  }

  int _findOverwriteInsertIndex(int start, int end) {
    var insertIdx = 0;
    for (final ov in _overwrites) {
      if (start < ov.end && ov.start < end) {
        throw StateError(
          'Cannot overwrite [$start, $end): overlaps existing overwrite [${ov.start}, ${ov.end})',
        );
      }
      if (ov.end <= start) {
        insertIdx++;
      }
    }
    return insertIdx;
  }
}
