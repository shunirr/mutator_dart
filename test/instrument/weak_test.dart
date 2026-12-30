import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/ast/walker.dart';
import 'package:mutator_dart/src/core/span_editor.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/instrument/emit.dart';
import 'package:mutator_dart/src/instrument/instrument.dart';
import 'package:mutator_dart/src/instrument/placement.dart';
import 'package:mutator_dart/src/mutators/loop_step.dart';
import 'package:test/test.dart';

void main() {
  group('weak mutation probes', () {
    test('marks pure operator mutants as weak and emits runtime probes', () {
      final result = instrument(
        'weak.dart',
        'bool value() { if (2 + 3 > 0) return true; return false; }',
      );
      final weak = result.mutants.where((Mutant mutant) => mutant.weak == true);
      expect(weak, isNotEmpty);
      expect(result.code, contains('__mW('));
      expect(result.code, contains('__mCov(const ['));
      expect(parseString(content: result.code).errors, isEmpty);
    });

    for (final (mutator, expression) in [
      ('ArithmeticOperator', '2 + 3'),
      ('EqualityOperator', '2 == 3'),
      ('ConditionalExpression', '2 == 3'),
    ]) {
      test('probes pure expressions with only $mutator enabled', () {
        final result = instrument(
          'weak.dart',
          mutator == 'ConditionalExpression'
              ? 'bool f(){if ($expression) return true; return false;}'
              : 'Object f() => $expression;',
          InstrumentOptions(enabledMutators: [mutator]),
        );
        expect(result.mutants.where((m) => m.weak == true), isNotEmpty);
      });
    }

    test('keeps type-changing division mutants for strong execution', () {
      for (final expression in ['4 ~/ 2', '2 / 1', '2 * 1']) {
        final result = instrument(
          'weak.dart',
          'num f() => $expression;',
          InstrumentOptions(enabledMutators: ['ArithmeticOperator']),
        );
        expect(result.mutants.single.weak, isNot(isTrue), reason: expression);
      }
    });

    test('does not probe impure expression operands', () {
      final result = instrument(
        'weak.dart',
        'int next() => 2; int value() => next() + 3;',
      );
      expect(
        result.mutants.where((Mutant mutant) => mutant.weak == true),
        isEmpty,
      );
    });

    test('can disable weak probes without changing mutant placement', () {
      final result = instrument(
        'weak.dart',
        'bool value() { if (2 + 3 > 0) return true; return false; }',
        InstrumentOptions(weak: false),
      );
      expect(result.mutants, isNotEmpty);
      expect(
        result.mutants.where((Mutant mutant) => mutant.weak == true),
        isEmpty,
      );
      expect(result.code, isNot(contains('__mW((')));
      expect(parseString(content: result.code).errors, isEmpty);
    });

    test('records coverage only in the original branch', () {
      final result = instrument('weak.dart', 'int value() => 2 + 3;');
      expect(result.code, contains('__mC ? __mCov(const ['));
    });

    test(
      'emits weak and non-weak expression wrappers with the default flag',
      () {
        const source = 'int value() => 1 + 2;';
        final node = _find(source, (AstNode node) => node is BinaryExpression);
        final weakEditor = SpanEditor(source);
        final weakKeys = emitPlacement(
          weakEditor,
          source,
          InstrumentPlacement(
            frame: node,
            kind: PlacementKind.expression,
            mutants: <Mutant>[
              _mutant(source, node.node, mutator: 'ArithmeticOperator'),
            ],
          ),
          <String, int>{'key': 0},
        );
        expect(weakKeys, <String>{'key'});
        expect(weakEditor.toString(), contains('__mW('));
        expect(parseString(content: weakEditor.toString()).errors, isEmpty);

        const callSource = 'int value() => compute();';
        final call = _find(
          callSource,
          (AstNode node) => node is MethodInvocation,
        );
        final ordinaryEditor = SpanEditor(callSource);
        emitPlacement(
          ordinaryEditor,
          callSource,
          InstrumentPlacement(
            frame: call,
            kind: PlacementKind.expression,
            mutants: <Mutant>[
              _mutant(callSource, call.node, mutator: 'CallExpression'),
            ],
          ),
          <String, int>{'key': 0},
        );
        expect(ordinaryEditor.toString(), isNot(contains(', null)')));
        expect(parseString(content: ordinaryEditor.toString()).errors, isEmpty);
      },
    );

    test('probes only pure expression trees and excludes multiplication', () {
      _expectProbe('int value() => 1 * 2;', isProbe: false);
      _expectProbe('int value() => next() + 3;', isProbe: false);
      _expectProbe(
        'extension E on bool { int operator +(bool b) => 1; } int value() => true + false;',
        isProbe: false,
      );
      _expectProbe('int run() => field;', isProbe: false);
      _expectProbe('int value() => -1;', isProbe: true);
    });

    test('emits statement and body dispatch branches', () {
      for (final source in <String>[
        'void value() { target(); }',
        'void value() {}',
      ]) {
        final frame = _find(source, (AstNode node) => node is Block);
        final editor = SpanEditor(source);
        emitPlacement(
          editor,
          source,
          InstrumentPlacement(
            frame: frame,
            kind: source.contains('target')
                ? PlacementKind.statement
                : PlacementKind.body,
            mutants: <Mutant>[
              _mutant(
                source,
                frame.node,
                mutator: 'BlockStatement',
                replacement: 'target();',
              ),
            ],
          ),
          <String, int>{'key': 0},
        );
        expect(editor.toString(), contains("if (__mA == 'key' && __mH())"));
        expect(editor.toString(), contains('__mCov(const [0])'));
        expect(parseString(content: editor.toString()).errors, isEmpty);
      }
    });

    test('emits helper step guards only for live in-scope mutants', () {
      const source =
          'int step() => 1; void run() { var limit = 3; for (var i = 0; i < limit; i += step()) {} }';
      final helpers = loopStepHelpers(parseString(content: source).unit);
      expect(helpers, hasLength(1));
      final function = helpers.keys.single;
      final step = helpers.values.single;
      final editor = SpanEditor(source);
      emitStepGuards(editor, source, helpers, <Mutant>[
        _mutant(
          source,
          function,
          mutator: 'ArithmeticOperator',
          scopeRange: Range(start: 0, end: source.length),
        ),
      ]);
      expect(editor.toString(), contains('(__mStepValue = step())'));
      expect(editor.toString(), contains('(__mStepValue is num'));
      expect(editor.toString(), contains('__mH()'));
      expect(parseString(content: editor.toString()).errors, isEmpty);
      expect(step.offset, lessThan(step.end));

      for (final outside in <Mutant>[
        _mutant(
          source,
          function,
          mutator: 'ArithmeticOperator',
          ignored: 'disabled',
          scopeRange: Range(start: 0, end: source.length),
        ),
        _mutant(
          source,
          function,
          mutator: 'ArithmeticOperator',
          scopeRange: Range(start: function.offset + 1, end: function.end),
        ),
        _mutant(
          source,
          function,
          mutator: 'ArithmeticOperator',
          scopeRange: Range(start: function.offset, end: function.end - 1),
        ),
      ]) {
        final skippedEditor = SpanEditor(source);
        emitStepGuards(skippedEditor, source, helpers, <Mutant>[outside]);
        expect(skippedEditor.toString(), source);
      }
    });

    test('inserts the runtime header after directives and version tags', () {
      const directive =
          "import 'dart:math'; // keep this comment\nint value() => 1;";
      final directiveUnit = parseString(content: directive).unit;
      final afterDirective = headerInsertion(
        directiveUnit,
        directive,
        'HEADER',
      );
      expect(directive.substring(0, afterDirective.offset), endsWith(';'));
      expect(afterDirective.text, '\nHEADER\n');

      const eofDirective = "import 'dart:math';";
      final eof = headerInsertion(
        parseString(content: eofDirective).unit,
        eofDirective,
        'HEADER',
      );
      expect(eof.offset, eofDirective.length);
      expect(eof.text, '\nHEADER\n');

      const versioned = '#!/usr/bin/env dart\n// @dart=3.0\nvoid value() {}';
      final version = headerInsertion(
        parseString(content: versioned).unit,
        versioned,
        'HEADER',
      );
      expect(
        versioned.substring(0, version.offset),
        contains('// @dart=3.0\n'),
      );
      expect(version.text, '\nHEADER\n');

      final empty = headerInsertion(
        parseString(content: '').unit,
        '',
        'HEADER',
      );
      expect(empty.offset, 0);
      expect(empty.text, 'HEADER\n');
    });
  });
}

AstFrame _find(String source, bool Function(AstNode) predicate) {
  AstFrame? result;
  walkDartAst(parseString(content: source).unit, (AstFrame frame) {
    if (predicate(frame.node)) {
      result = frame;
      return false;
    }
    return true;
  });
  return result ?? (throw StateError('No matching AST node'));
}

void _expectProbe(String source, {required bool isProbe}) {
  final frame = _find(
    source,
    (AstNode node) =>
        node is BinaryExpression ||
        node is PrefixExpression ||
        node is SimpleIdentifier &&
            node.name == 'field' &&
            node.offset > source.indexOf('=>'),
  );
  final editor = SpanEditor(source);
  final weakKeys = emitPlacement(
    editor,
    source,
    InstrumentPlacement(
      frame: frame,
      kind: PlacementKind.expression,
      mutants: <Mutant>[
        _mutant(source, frame.node, mutator: 'ArithmeticOperator'),
      ],
    ),
    <String, int>{'key': 0},
  );
  expect(weakKeys.isNotEmpty, isProbe, reason: source);
  expect(editor.toString().contains('__mW('), isProbe, reason: source);
}

Mutant _mutant(
  String source,
  AstNode node, {
  required String mutator,
  String? ignored,
  Range? scopeRange,
  String replacement = '1',
}) => Mutant(
  key: 'key',
  file: 'weak.dart',
  mutator: mutator,
  range: Range(start: node.offset, end: node.end),
  location: const Location(
    start: Position(line: 1, column: 0),
    end: Position(line: 1, column: 0),
  ),
  original: source.substring(node.offset, node.end),
  replacement: replacement,
  scope: Scope(
    id: 'scope',
    hash: 'hash',
    range: scopeRange ?? Range(start: 0, end: source.length),
    location: const Location(
      start: Position(line: 1, column: 0),
      end: Position(line: 1, column: 0),
    ),
  ),
  ignored: ignored,
);
