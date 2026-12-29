import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/ast/walker.dart';
import 'package:mutator_dart/src/instrument/placement.dart';
import 'package:test/test.dart';

AstFrame _frameFor(String source, bool Function(AstNode) predicate) {
  final unit = parseString(content: source).unit;
  AstFrame? found;
  walkDartAst(unit, (AstFrame frame) {
    if (predicate(frame.node)) {
      found = frame;
      return false;
    }
    return true;
  });
  return found ?? (throw StateError('No matching node in source'));
}

AstFrame _rekey(AstFrame frame, String key) => AstFrame(
  node: frame.node,
  parent: frame.parent,
  key: key,
  index: frame.index,
  depth: frame.depth,
);

void main() {
  group('findPlacement', () {
    test('places ordinary expressions and statements', () {
      final frame = _frameFor(
        'int value() => 1 + 2;',
        (AstNode node) => node is BinaryExpression,
      );
      expect(findPlacement(frame)?.kind, PlacementKind.expression);
    });

    test('hoists a nested const expression to its const literal', () {
      final frame = _frameFor(
        'List<int> value() => const <int>[1 + 2];',
        (AstNode node) => node is BinaryExpression,
      );
      final placement = findPlacement(frame);
      expect(placement?.kind, PlacementKind.expression);
      expect(placement?.frame.node, isA<ListLiteral>());
    });

    test('rejects const declarations and parameter defaults', () {
      for (final source in <String>[
        'const value = 1 + 2;',
        'int value([int x = 1 + 2]) => x;',
        'const value = <int>[1 + 2];',
      ]) {
        final frame = _frameFor(
          source,
          (AstNode node) => node is BinaryExpression,
        );
        expect(isInConstantContext(frame), isTrue, reason: source);
        expect(findPlacement(frame), isNull, reason: source);
      }
    });

    test('hoists void calls to their containing expression statement', () {
      final frame = _frameFor(
        'void value() { print(1 + 2); }',
        (AstNode node) => node is MethodInvocation,
      );
      final placement = findPlacement(frame);
      expect(placement?.kind, PlacementKind.statement);
      expect(placement?.frame.node, isA<ExpressionStatement>());
    });

    test('protects cascade targets and assignment left sides', () {
      final cascadeFrame = _frameFor(
        'Object value() => target()..toString();',
        (AstNode node) => node is CascadeExpression,
      );
      final cascade = cascadeFrame.node as CascadeExpression;
      final targetFrame = AstFrame(
        node: cascade.target,
        parent: cascadeFrame,
        key: 'target',
        index: null,
        depth: cascadeFrame.depth + 1,
      );
      expect(findPlacement(targetFrame)?.frame.node, isA<CascadeExpression>());

      final assignment = _frameFor(
        'void value() { target = 1 + 2; }',
        (AstNode node) => node is SimpleIdentifier && node.name == 'target',
      );
      expect(
        findPlacement(assignment)?.frame.node,
        isA<AssignmentExpression>(),
      );
    });

    test('does not instrument named arguments or constant patterns in place', () {
      final named = _frameFor(
        'void call({required int value}) {} void run() { call(value: 1 + 2); }',
        (AstNode node) => node is BinaryExpression,
      );
      expect(findPlacement(named)?.frame.node, isA<ExpressionStatement>());

      final pattern = _frameFor(
        'int run(int value) => switch (value) { 3 => 1, _ => 0 };',
        (AstNode node) => node is IntegerLiteral && node.value == 3,
      );
      expect(isInConstantContext(pattern), isTrue);
      expect(findPlacement(pattern), isNull);
    });

    test(
      'does not hoist super initializer arguments into the constructor body',
      () {
        final frame = _frameFor(
          'class A { A(int value); } class B extends A { B() : super(1 + 2); }',
          (AstNode node) => node is BinaryExpression,
        );
        expect(findPlacement(frame), isNull);
      },
    );

    test('places a block at its owning function and constructor body', () {
      final sources = <String>[
        'void run() {}',
        'class A { void run() {} }',
        'void run() { void nested() {} }',
        'class A { A() {} }',
      ];
      for (final source in sources) {
        final frame = _frameFor(source, (AstNode node) => node is Block);
        final placement = findPlacement(frame);
        expect(placement?.kind, PlacementKind.body, reason: source);
        expect(placement?.frame.node, same(frame.node), reason: source);
      }
    });

    test(
      'protects constructors with super initializers from body placement',
      () {
        const source =
            'class A { A(); } class B extends A { B() : super() {} }';
        final frame = _frameFor(source, (AstNode node) => node is Block);
        expect(findPlacement(frame), isNull);
      },
    );

    test('places control-flow statements and rejects labeled statements', () {
      const sources = <String>[
        'void run() { if (true) target(); }',
        'void run() { while (false) target(); }',
        'void run() { do target(); while (false); }',
        'void run() { for (;;) target(); }',
        'void run(int x) { switch (x) { case 0: target(); break; default: target(); } }',
      ];
      for (final source in sources) {
        final frame = _frameFor(
          source,
          (AstNode node) => node is ExpressionStatement,
        );
        final placement = findPlacement(frame);
        expect(placement?.kind, PlacementKind.statement, reason: source);
        expect(placement?.frame.node, same(frame.node), reason: source);
      }

      const labeled = 'void run() { label: target(); }';
      final labeledFrame = _frameFor(
        labeled,
        (AstNode node) => node is LabeledStatement,
      );
      expect(findPlacement(labeledFrame)?.frame.node, isA<LabeledStatement>());
      final labeledBody = _frameFor(
        labeled,
        (AstNode node) => node is ExpressionStatement,
      );
      expect(findPlacement(labeledBody)?.frame.node, isA<LabeledStatement>());

      const superCallSource = 'class A { void run() { super.toString(); } }';
      final superCall = _frameFor(
        superCallSource,
        (AstNode node) => node is ExpressionStatement,
      );
      expect(findPlacement(superCall)?.frame.node, isA<Block>());
    });

    test('places try and catch blocks as independent bodies', () {
      const source =
          'void run() { try { target(); } on Object { target(); } finally { target(); } }';
      final blocks = <AstFrame>[];
      walkDartAst(parseString(content: source).unit, (AstFrame frame) {
        if (frame.node is Block && frame.parent?.node is TryStatement ||
            frame.node is Block && frame.parent?.node is CatchClause) {
          blocks.add(frame);
        }
        return true;
      });
      expect(blocks, hasLength(3));
      for (final frame in blocks) {
        expect(findPlacement(frame)?.kind, PlacementKind.body);
        expect(findPlacement(frame)?.frame.node, same(frame.node));
      }
    });

    test(
      'hoists expression guards across write, property, and call targets',
      () {
        final assignment = _frameFor(
          'void run() { target.value = 1; }',
          (AstNode node) => node is PrefixedIdentifier,
        );
        expect(
          findPlacement(assignment)?.frame.node,
          isA<AssignmentExpression>(),
        );

        final propertyName = _frameFor(
          'class A { int get value => 1; int run() => this.value; }',
          (AstNode node) => node is SimpleIdentifier && node.name == 'value',
        );
        expect(findPlacement(propertyName)?.frame.node, isA<PropertyAccess>());

        final prefixedName = _frameFor(
          'int run() => target.value;',
          (AstNode node) => node is SimpleIdentifier && node.name == 'value',
        );
        expect(
          findPlacement(prefixedName)?.frame.node,
          isA<PrefixedIdentifier>(),
        );

        final castTarget = _frameFor(
          'void run(Object target) { (target as dynamic).value = 1; }',
          (AstNode node) => node is AsExpression,
        );
        expect(
          findPlacement(castTarget)?.frame.node,
          isA<AssignmentExpression>(),
        );

        for (final source in <String>[
          'void run() { (target).value = 1; }',
          'void run() { (target as dynamic).value = 1; }',
          'void run() { target[0][0] = 1; }',
        ]) {
          final targetFrame = _frameFor(
            source,
            (AstNode node) => node is SimpleIdentifier && node.name == 'target',
          );
          expect(
            findPlacement(targetFrame)?.frame.node,
            isA<AssignmentExpression>(),
            reason: source,
          );
        }

        final callTarget = _frameFor(
          'int run() => (callback)(1 + 2);',
          (AstNode node) => node is SimpleIdentifier && node.name == 'callback',
        );
        expect(
          findPlacement(callTarget)?.frame.node,
          isA<FunctionExpressionInvocation>(),
        );

        final castCallTarget = _frameFor(
          'int run() => (callback as dynamic)(1 + 2);',
          (AstNode node) => node is AsExpression,
        );
        expect(
          findPlacement(castCallTarget)?.frame.node,
          isA<FunctionExpressionInvocation>(),
        );

        const cascadeSource =
            'Object value() => (target(1 + 2) as Object)..toString();';
        final nestedTarget = _frameFor(
          cascadeSource,
          (AstNode node) => node is BinaryExpression,
        );
        expect(
          findPlacement(nestedTarget)?.frame.node,
          isA<CascadeExpression>(),
        );

        final methodName = _frameFor(
          'String run(Object value) => value.toString();',
          (AstNode node) => node is SimpleIdentifier && node.name == 'toString',
        );
        expect(findPlacement(methodName)?.frame.node, isA<MethodInvocation>());

        for (final frame in <AstFrame>[
          _rekey(propertyName, 'otherProperty'),
          _rekey(prefixedName, 'otherIdentifier'),
          _rekey(methodName, 'otherMethod'),
        ]) {
          expect(findPlacement(frame)?.frame.node, same(frame.node));
        }

        final ordinaryBlock = _frameFor(
          'void run() { if (true) { target(); } targetAgain(); }',
          (AstNode node) => node is Block && node.statements.length == 1,
        );
        expect(findPlacement(ordinaryBlock)?.kind, PlacementKind.statement);

        final constructorBody = _frameFor(
          'class A { A() { target(1 + 2); } }',
          (AstNode node) => node is BinaryExpression,
        );
        expect(
          findPlacement(constructorBody)?.frame.node,
          isA<BinaryExpression>(),
        );
      },
    );

    test('rejects annotation and enum constant expression contexts', () {
      const annotationSource = '@Deprecated("old") class A {}';
      final annotation =
          (parseString(content: annotationSource).unit.declarations.single
                  as ClassDeclaration)
              .metadata
              .single;
      final annotationFrame = AstFrame(
        node: annotation,
        parent: null,
        key: 'metadata',
        index: 0,
        depth: 0,
      );
      expect(isInConstantContext(annotationFrame), isTrue);
      expect(findPlacement(annotationFrame), isNull);

      const enumSource = 'enum E { first }';
      final enumFrame = _frameFor(
        enumSource,
        (AstNode node) => node is EnumConstantDeclaration,
      );
      expect(isInConstantContext(enumFrame), isTrue);
      expect(findPlacement(enumFrame), isNull);
    });

    test('rejects detached root frames and switch statement case values', () {
      final expression = _frameFor(
        'int run() => 1 + 2;',
        (AstNode node) => node is BinaryExpression,
      );
      final detachedExpression = AstFrame(
        node: expression.node,
        parent: null,
        key: '',
        index: null,
        depth: 0,
      );
      expect(findPlacement(detachedExpression), isNull);

      final statement = _frameFor(
        'void run() { target(); }',
        (AstNode node) => node is ExpressionStatement,
      );
      final detachedStatement = AstFrame(
        node: statement.node,
        parent: null,
        key: '',
        index: null,
        depth: 0,
      );
      expect(findPlacement(detachedStatement), isNull);

      const switchSource =
          'int run(int value) { switch (value) { case 3: return 1; default: return 0; } }';
      final caseValue = _frameFor(
        switchSource,
        (AstNode node) => node is IntegerLiteral && node.value == 3,
      );
      expect(caseValue.parent?.node, isA<ConstantPattern>());
      expect(isInConstantContext(caseValue), isTrue);
      expect(findPlacement(caseValue), isNull);
    });

    test('recognizes const constructor and collection boundaries', () {
      for (final source in <String>[
        'class A { const A(this.value); final int value; } int run() => const A(1 + 2).value;',
        'Set<int> run() => const <int>{1 + 2};',
        'Map<int, int> run() => const <int, int>{1: 1 + 2};',
      ]) {
        final frame = _frameFor(
          source,
          (AstNode node) => node is BinaryExpression,
        );
        final placement = findPlacement(frame);
        expect(placement?.kind, PlacementKind.expression, reason: source);
        expect(
          placement?.frame.node,
          anyOf(isA<InstanceCreationExpression>(), isA<SetOrMapLiteral>()),
          reason: source,
        );
      }

      final constList = _frameFor(
        'const values = <int>[1];',
        (AstNode node) => node is VariableDeclarationList,
      );
      expect(isInConstantContext(constList), isTrue);

      const outerSource = 'const value = 1;';
      const innerSource =
          '                                        int run() => 1 + 2;';
      final outer = _frameFor(
        outerSource,
        (AstNode node) => node is VariableDeclarationList,
      );
      final inner = _frameFor(
        innerSource,
        (AstNode node) => node is BinaryExpression,
      );
      final detachedChild = AstFrame(
        node: inner.node,
        parent: outer,
        key: 'initializer',
        index: null,
        depth: outer.depth + 1,
      );
      expect(isInConstantContext(detachedChild), isFalse);
    });

    test('protects super, update, and invocation target expressions', () {
      final superTarget = _frameFor(
        'class A { String run() => super.toString(); }',
        (AstNode node) => node is SuperExpression,
      );
      expect(findPlacement(superTarget)?.frame.node, isA<MethodInvocation>());

      for (final source in <String>[
        'void run() { value++; }',
        'void run() { ++value; }',
      ]) {
        final update = _frameFor(
          source,
          (AstNode node) => node is SimpleIdentifier && node.name == 'value',
        );
        expect(
          findPlacement(update)?.frame.node,
          source.contains('++value')
              ? isA<PrefixExpression>()
              : isA<PostfixExpression>(),
        );
      }
    });

    test(
      'hoists super calls and void expression calls to statement boundaries',
      () {
        final superCall = _frameFor(
          'class A { void run() { super.toString(); } }',
          (AstNode node) => node is ExpressionStatement,
        );
        expect(findPlacement(superCall)?.frame.node, isA<Block>());

        for (final source in <String>[
          'void run() { (callback)(); }',
          'Future<void> run() async { await Future<void>.value(); }',
        ]) {
          final call = _frameFor(
            source,
            (AstNode node) =>
                node is FunctionExpressionInvocation || node is AwaitExpression,
          );
          expect(
            findPlacement(call)?.kind,
            PlacementKind.statement,
            reason: source,
          );
          expect(
            findPlacement(call)?.frame.node,
            isA<ExpressionStatement>(),
            reason: source,
          );
        }
      },
    );

    test('protects index and compound assignment targets', () {
      for (final source in <String>[
        'void run(List<int> values) { values[0] = 1; }',
        'void run() { target.value += 1; }',
      ]) {
        final lhs = _frameFor(
          source,
          (AstNode node) =>
              node is IndexExpression || node is PrefixedIdentifier,
        );
        expect(
          findPlacement(lhs)?.frame.node,
          isA<AssignmentExpression>(),
          reason: source,
        );
      }
    });

    test('allows statement placement inside Dart 3 switch pattern cases', () {
      const source = '''
int f(Object x) {
  switch (x) {
    case int():
      return x + 1;
    default:
      return 0;
  }
}
''';
      final returnStmt = _frameFor(
        source,
        (AstNode node) => node is ReturnStatement,
      );
      expect(findPlacement(returnStmt)?.kind, PlacementKind.statement);
      expect(findPlacement(returnStmt)?.frame.node, isA<ReturnStatement>());
    });
  });
}
