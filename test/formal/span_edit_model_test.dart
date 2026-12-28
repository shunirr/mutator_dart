import 'dart:math' as math;

import 'package:mutator_dart/src/core/span_editor.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

/// Independent slot-based operational model of a [SpanEditor] state.
final class _SlotReferenceModel {
  _SlotReferenceModel(this.original)
    : _leftAt = List<List<String>>.generate(
        original.length + 1,
        (_) => <String>[],
      ),
      _rightAt = List<List<String>>.generate(
        original.length + 1,
        (_) => <String>[],
      ),
      _overwrites = <Range, String>{};

  final String original;
  final List<List<String>> _leftAt;
  final List<List<String>> _rightAt;
  final Map<Range, String> _overwrites;

  void appendRight(int offset, String text) {
    if (text.isNotEmpty) {
      _rightAt[offset].add(text);
    }
  }

  void prependRight(int offset, String text) {
    if (text.isNotEmpty) {
      _rightAt[offset].insert(0, text);
    }
  }

  void prependLeft(int offset, String text) {
    if (text.isNotEmpty) {
      _leftAt[offset].insert(0, text);
    }
  }

  void appendLeft(int offset, String text) {
    if (text.isNotEmpty) {
      _leftAt[offset].add(text);
    }
  }

  void overwrite(int start, int end, String text) {
    _overwrites[Range(start: start, end: end)] = text;
  }

  int get totalInserted {
    var sum = 0;
    for (var i = 0; i <= original.length; i++) {
      for (final s in _leftAt[i]) {
        sum += s.length;
      }
      for (final s in _rightAt[i]) {
        sum += s.length;
      }
    }
    for (final s in _overwrites.values) {
      sum += s.length;
    }
    return sum;
  }

  int get totalDeleted {
    var sum = 0;
    for (final r in _overwrites.keys) {
      sum += r.length;
    }
    return sum;
  }

  String render() {
    final sortedOv = _overwrites.entries.toList()
      ..sort((a, b) => a.key.start.compareTo(b.key.start));
    final byStart = <int, MapEntry<Range, String>>{
      for (final e in sortedOv) e.key.start: e,
    };

    final buf = StringBuffer();
    var i = 0;
    while (i <= original.length) {
      for (final s in _leftAt[i]) {
        buf.write(s);
      }
      for (final s in _rightAt[i]) {
        buf.write(s);
      }
      if (i == original.length) {
        break;
      }
      final ov = byStart[i];
      if (ov != null) {
        buf.write(ov.value);
        i = ov.key.end;
      } else {
        buf.write(original[i]);
        i++;
      }
    }
    return buf.toString();
  }
}

final class _WrapperNode {
  const _WrapperNode({
    required this.start,
    required this.end,
    required this.prefix,
    required this.suffix,
    required this.children,
  });

  final int start;
  final int end;
  final String prefix;
  final String suffix;
  final List<_WrapperNode> children;
}

List<_WrapperNode> _buildEditTree(
  math.Random rng,
  int start,
  int end,
  int depth,
  int Function() nextId,
) {
  if (depth >= 4 || start >= end) {
    return const <_WrapperNode>[];
  }
  final nodes = <_WrapperNode>[];
  var cursor = start;
  while (cursor < end && nodes.length < 3) {
    final remaining = end - cursor;
    final subStart = cursor + (remaining > 2 && rng.nextBool() ? 1 : 0);
    final maxSpan = end - subStart;
    if (maxSpan <= 0) {
      break;
    }
    final subEnd = subStart + 1 + rng.nextInt(maxSpan);
    final id = nextId();
    final children = rng.nextBool()
        ? _buildEditTree(rng, subStart, subEnd, depth + 1, nextId)
        : const <_WrapperNode>[];
    nodes.add(
      _WrapperNode(
        start: subStart,
        end: subEnd,
        prefix: '<$id:',
        suffix: ':$id>',
        children: children,
      ),
    );
    cursor = subEnd;
  }
  return nodes;
}

void _applyTreePreOrder(
  _WrapperNode node,
  SpanEditor editor,
  _SlotReferenceModel model,
) {
  editor
    ..appendRight(node.start, node.prefix)
    ..prependLeft(node.end, node.suffix);
  model
    ..appendRight(node.start, node.prefix)
    ..prependLeft(node.end, node.suffix);
  for (final child in node.children) {
    _applyTreePreOrder(child, editor, model);
  }
}

void _verifyTreeNesting(
  _WrapperNode node,
  SpanEditor editor,
  String generated,
) {
  final startMap = editor.mapOffset(node.start);
  final endMap = editor.mapOffset(node.end);
  final slice = generated.substring(startMap.before, endMap.after);
  expect(
    slice,
    contains(node.prefix),
    reason: 'missing prefix ${node.prefix} inside [${node.start}, ${node.end})',
  );
  expect(
    slice,
    contains(node.suffix),
    reason: 'missing suffix ${node.suffix} inside [${node.start}, ${node.end})',
  );
  final preIdx = slice.indexOf(node.prefix);
  final sufIdx = slice.lastIndexOf(node.suffix);
  expect(preIdx, lessThan(sufIdx));

  for (final child in node.children) {
    _verifyTreeNesting(child, editor, generated);
    final childPre = generated.indexOf(child.prefix);
    final childSuf = generated.lastIndexOf(child.suffix);
    final parentPre = generated.indexOf(node.prefix);
    final parentSuf = generated.lastIndexOf(node.suffix);
    expect(parentPre, lessThan(childPre));
    expect(childSuf, lessThan(parentSuf));
  }
}

void main() {
  group('Formal executable model of SpanEditor algebra', () {
    test('verifies disjointness, nesting well-formedness, monotonicity, and slot parity across 600 edit trees', () {
      const treeCount = 600;
      final rng = math.Random(20261228);

      for (var treeIdx = 0; treeIdx < treeCount; treeIdx++) {
        final len = 6 + rng.nextInt(36);
        final source = List<String>.generate(
          len,
          (int i) => String.fromCharCode(65 + (i % 26)),
        ).join();

        var idCounter = 0;
        final roots = _buildEditTree(rng, 0, len, 0, () => idCounter++);

        final editor = SpanEditor(source);
        final model = _SlotReferenceModel(source);

        // Apply nested wrapper trees (outer before inner).
        for (final root in roots) {
          _applyTreePreOrder(root, editor, model);
        }

        // Collect all boundary offsets used by trees so overwrites never enclose them.
        final forbiddenInside = <int>{};
        void collectBoundaries(_WrapperNode n) {
          forbiddenInside.add(n.start);
          forbiddenInside.add(n.end);
          for (final c in n.children) {
            collectBoundaries(c);
          }
        }

        for (final root in roots) {
          collectBoundaries(root);
        }

        // Add non-overlapping overwrites on gaps free of interior boundary edits.
        final leafGaps = <Range>[];
        var gapCursor = 0;
        final sortedBounds = forbiddenInside.toList()..sort();
        for (final b in sortedBounds) {
          if (gapCursor < b) {
            leafGaps.add(Range(start: gapCursor, end: b));
          }
          gapCursor = b;
        }
        if (gapCursor < len) {
          leafGaps.add(Range(start: gapCursor, end: len));
        }

        for (final gap in leafGaps) {
          if (rng.nextInt(3) == 0 && !gap.isEmpty) {
            final repl = rng.nextBool() ? '' : '[OV_${gap.start}_${gap.end}]';
            editor.overwrite(gap.start, gap.end, repl);
            model.overwrite(gap.start, gap.end, repl);
          }
        }

        // Optionally prepend an outer runtime header at 0.
        if (rng.nextBool()) {
          const header = '/*HDR*/';
          editor.prependRight(0, header);
          model.prependRight(0, header);
        }

        // 1. Disjointness & ordering of overwrittenRanges
        final ovRanges = editor.overwrittenRanges;
        for (var i = 0; i < ovRanges.length; i++) {
          expect(ovRanges[i].start, lessThan(ovRanges[i].end));
          if (i > 0) {
            expect(ovRanges[i - 1].end, lessThanOrEqualTo(ovRanges[i].start));
          }
        }

        // 2. Operational equivalence & exact length law
        final generated = editor.toString();
        expect(generated, equals(model.render()));
        expect(
          generated.length,
          equals(source.length + model.totalInserted - model.totalDeleted),
        );

        // 3. Nesting well-formedness across every tree node
        for (final root in roots) {
          _verifyTreeNesting(root, editor, generated);
        }

        // 4. Offset monotonicity and unedited-slice preservation
        final validOffsets = <int>[];
        for (var pos = 0; pos <= len; pos++) {
          final insideOverwrite = ovRanges.any(
            (Range r) => r.start < pos && pos < r.end,
          );
          if (!insideOverwrite) {
            validOffsets.add(pos);
          }
        }

        ({int before, int after})? prevMapped;
        int? prevPos;
        for (final pos in validOffsets) {
          final mapped = editor.mapOffset(pos);
          expect(mapped.before, lessThanOrEqualTo(mapped.after));
          expect(mapped.after, lessThanOrEqualTo(generated.length));

          if (prevMapped != null && prevPos != null) {
            final priorPos = prevPos;
            expect(prevMapped.after, lessThanOrEqualTo(mapped.before));
            final spansSingleOriginalUnit =
                pos == priorPos + 1 &&
                !ovRanges.any((Range r) => r.start <= priorPos && pos <= r.end);
            if (spansSingleOriginalUnit) {
              expect(
                generated.substring(prevMapped.after, mapped.before),
                equals(source.substring(priorPos, pos)),
              );
            }
          }
          prevMapped = mapped;
          prevPos = pos;
        }
      }
    });

    test('strong exception safety: rejected edits leave SpanEditor state unchanged', () {
      final editor = SpanEditor('0123456789')
        ..appendRight(2, '<')
        ..overwrite(4, 7, 'XYZ')
        ..prependLeft(8, '>');

      final snapshotText = editor.toString();
      final snapshotRanges = List<Range>.of(editor.overwrittenRanges);

      expect(() => editor.appendRight(5, 'bad'), throwsStateError);
      expect(() => editor.prependLeft(6, 'bad'), throwsStateError);
      expect(() => editor.overwrite(3, 5, 'bad'), throwsStateError);
      expect(() => editor.overwrite(0, 4, 'bad'), throwsStateError);
      expect(() => editor.overwrite(5, 5, 'bad'), throwsArgumentError);
      expect(() => editor.overwrite(-1, 2, 'bad'), throwsRangeError);

      expect(editor.toString(), equals(snapshotText));
      expect(editor.overwrittenRanges, equals(snapshotRanges));
    });
  });
}
