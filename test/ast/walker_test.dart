import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/ast/walker.dart';
import 'package:test/test.dart';

void main() {
  group('walkDartAst', () {
    test('walks runtime children and skips types, directives, metadata, and declarations without bodies', () {
      final parsed = parseString(
        content: '''
import 'dart:math' as math;
export 'public.dart';
part 'details.dart';

@Deprecated('old')
external int externalValue();

abstract class Base {
  void missing();
  int present(int value) => value;
}

void run<T>(T value) {
  final callback = (int input) => input;
  callback(1);
  consume<int>(1);
}
''',
        throwIfDiagnostics: false,
      );
      expect(parsed.errors, isEmpty);

      final entered = <AstFrame>[];
      final left = <AstFrame>[];
      walkDartAst(parsed.unit, (AstFrame frame) {
        entered.add(frame);
        return true;
      }, left.add);

      expect(entered.length, equals(left.length));
      expect(entered.first.node, isA<CompilationUnit>());
      expect(
        entered.where((AstFrame frame) => frame.node is Directive),
        isEmpty,
      );
      expect(
        entered.where((AstFrame frame) => frame.node is Annotation),
        isEmpty,
      );
      expect(
        entered.where((AstFrame frame) => frame.node is TypeAnnotation),
        isEmpty,
      );
      expect(
        entered.where((AstFrame frame) => frame.node is TypeParameterList),
        isEmpty,
      );
      expect(
        entered.where((AstFrame frame) => frame.node is TypeArgumentList),
        isEmpty,
      );
      expect(
        entered.where((AstFrame frame) => frame.node is FunctionDeclaration),
        hasLength(1),
      );
      expect(
        entered.where((AstFrame frame) => frame.node is MethodDeclaration),
        hasLength(1),
      );
      expect(
        entered.where((AstFrame frame) => frame.node is FunctionExpression),
        hasLength(2),
      );
      expect(
        entered.where((AstFrame frame) => frame.node is EmptyFunctionBody),
        isEmpty,
      );
      expect(entered.last.node, isA<IntegerLiteral>());
      expect(left.last.node, same(entered.first.node));
      expect(
        entered.every(
          (AstFrame frame) => frame.parent == null
              ? frame.depth == 0
              : frame.depth == frame.parent!.depth + 1,
        ),
        isTrue,
      );
      expect(
        entered
            .where((AstFrame frame) => frame.parent != null)
            .every((AstFrame frame) => frame.key.isNotEmpty),
        isTrue,
      );
      final indexedChildren = entered
          .where((AstFrame frame) => frame.index != null)
          .toList();
      expect(indexedChildren, isNotEmpty);
      expect(indexedChildren.any((AstFrame frame) => frame.index! > 0), isTrue);
      expect(
        entered.any(
          (AstFrame frame) =>
              frame.node is Block &&
              frame.index == null &&
              frame.key == 'block',
        ),
        isTrue,
      );
    });

    test(
      'prunes children when visit returns false and still leaves that frame',
      () {
        final unit = parseString(
          content: 'void run() { print("hidden"); }',
          throwIfDiagnostics: false,
        ).unit;
        final entered = <AstNode>[];
        final left = <AstNode>[];
        walkDartAst(unit, (AstFrame frame) {
          entered.add(frame.node);
          return frame.node is! Block;
        }, (AstFrame frame) => left.add(frame.node));
        expect(entered.whereType<Block>(), hasLength(1));
        expect(entered.whereType<MethodInvocation>(), isEmpty);
        expect(left, containsAll(entered));
        final block = entered.whereType<Block>().single;
        expect(left.indexOf(block), lessThan(left.indexOf(unit)));
        expect(left.last, same(unit));
      },
    );

    test('accepts a void pre-order callback', () {
      final unit = parseString(
        content: 'void run() {}',
        throwIfDiagnostics: false,
      ).unit;
      var visits = 0;
      walkDartAst(unit, (AstFrame frame) {
        visits++;
      });
      expect(visits, greaterThan(1));
    });

    test('skips an external declaration with a recovered executable body', () {
      final parsed = parseString(
        content: 'external int invalid() { return 1; }',
        throwIfDiagnostics: false,
      );
      final declaration =
          parsed.unit.declarations.single as FunctionDeclaration;
      expect(declaration.externalKeyword, isNotNull);
      expect(declaration.functionExpression.body, isA<BlockFunctionBody>());
      final visited = <AstNode>[];
      walkDartAst(parsed.unit, (AstFrame frame) {
        visited.add(frame.node);
        return true;
      });
      expect(visited, isNot(contains(declaration)));
    });
  });
}
