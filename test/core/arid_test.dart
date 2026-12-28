import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:mutator_dart/src/core/arid.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

final class _SnippetRun {
  const _SnippetRun({required this.arid, required this.placed});
  final List<String> arid;
  final List<String> placed;
}

_SnippetRun _analyzeArid(String source, {AridOptions? options}) {
  final parsed = parseString(content: source, throwIfDiagnostics: false);
  final check = createAridCheck(source, options: options);
  final arid = <String>[];
  final placed = <String>[];
  parsed.unit.accept(
    _ProbeVisitor((String label, AstNode node) {
      if (check(node)) {
        arid.add(label);
      } else {
        placed.add(label);
      }
    }),
  );
  return _SnippetRun(arid: arid, placed: placed);
}

final class _ProbeVisitor extends RecursiveAstVisitor<void> {
  _ProbeVisitor(this.record);
  final void Function(String label, AstNode node) record;

  @override
  void visitBinaryExpression(BinaryExpression node) {
    record('Binary: ${node.toSource()}', node);
    super.visitBinaryExpression(node);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    record('String: ${node.toSource()}', node);
    super.visitSimpleStringLiteral(node);
  }

  @override
  void visitExpressionStatement(ExpressionStatement node) {
    record('CallStmt: ${node.toSource()}', node);
    super.visitExpressionStatement(node);
  }

  @override
  void visitBlock(Block node) {
    if (node.parent is! FunctionBody) {
      record('Block: ${node.toSource().replaceAll(RegExp(r'\s+'), ' ')}', node);
    }
    super.visitBlock(node);
  }

  @override
  void visitIfStatement(IfStatement node) {
    record('If: ${node.expression.toSource()}', node);
    super.visitIfStatement(node);
  }
}

void main() {
  group('defaultAridCallees & callee matcher', () {
    test('defaultAridCallees includes expected logging patterns', () {
      expect(identical(DEFAULT_ARID_CALLEES, defaultAridCallees), isTrue);
      expect(
        defaultAridCallees,
        containsAll(<String>[
          'console.*',
          'logger.*',
          'log.*',
          'print',
          'debugPrint',
          '*.debug',
          '*.trace',
          'debug',
        ]),
      );
    });

    test('createCalleeMatcher & matchesAridCallee glob matching', () {
      expect(matchesAridCallee('console.log'), isTrue);
      expect(matchesAridCallee('console'), isTrue);
      expect(matchesAridCallee('app.logger.info'), isTrue);
      expect(matchesAridCallee('app.logger'), isFalse);
      expect(matchesAridCallee('mylogger.info'), isFalse);
      expect(matchesAridCallee('log.warn'), isTrue);
      expect(matchesAridCallee('print'), isTrue);
      expect(matchesAridCallee('printer'), isFalse);
      expect(matchesAridCallee('debugPrint'), isTrue);
      expect(matchesAridCallee('svc.debug'), isTrue);
      expect(matchesAridCallee('svc.debugMore'), isFalse);
      expect(matchesAridCallee('svc.trace'), isTrue);
      expect(matchesAridCallee('debug'), isTrue);
      expect(matchesAridCallee('metrics.count'), isFalse);
      expect(
        matchesAridCallee('metrics.count', const <String>['metrics.*']),
        isTrue,
      );
    });

    test(
      'calleePath normalizes whitespace, null-aware ?., !, parens, and this.',
      () {
        const src = '''
void f(dynamic d, dynamic fn) {
  print('a');
  debugPrint('b');
  this.logger.info('c');
  d?.debug('d');
  (d!).trace('e');
  (this.log.warn)('f');
  (() => 1)();
}
''';
        final parsed = parseString(content: src, throwIfDiagnostics: false);
        final paths = <String?>[];
        parsed.unit.accept(
          _CallCollector((Expression call) {
            paths.add(calleePath(call, src));
          }),
        );
        expect(
          paths,
          equals(<String?>[
            'print',
            'debugPrint',
            'logger.info',
            'd.debug',
            'd.trace',
            'log.warn',
            null,
          ]),
        );
      },
    );
  });

  group('arid node suppression (upstream arid.test.ts 7 cases)', () {
    test('1: mutants inside logging calls are arid', () {
      final res = _analyzeArid('''
int f(int a) {
  print('value');
  console.log('value', a + 1);
  return a * 2;
}
''');
      expect(
        res.arid,
        containsAll(<String>["String: 'value'", 'Binary: a + 1']),
      );
      expect(res.placed, contains('Binary: a * 2'));
    });

    test('2: removing a logging statement is arid', () {
      final res = _analyzeArid('''
int f(int x) {
  logger.info(x);
  return 1;
}
''');
      expect(res.arid, contains('CallStmt: logger.info(x);'));
    });

    test('3: a block or if that only logs is arid (compound rule)', () {
      final res = _analyzeArid('''
int f(int a) {
  if (a > 1) {
    this.logger.debug('big');
  }
  return a;
}
''');
      expect(
        res.arid,
        containsAll(<String>[
          'Binary: a > 1',
          "String: 'big'",
          "Block: {this.logger.debug('big');}",
          'If: a > 1',
        ]),
      );
    });

    test('4: a block mixing logging and logic is not arid', () {
      final res = _analyzeArid('''
int f(int a) {
  if (a > 1) {
    console.warn('big');
    return 0;
  }
  return a;
}
''');
      expect(res.placed, contains('Binary: a > 1'));
      expect(res.arid, contains("String: 'big'"));
    });

    test('5: member calls named debug/trace are arid, other calls are not', () {
      final res = _analyzeArid('''
void f(dynamic d, int a) {
  d.debug(a + 1);
  d.trace(a + 2);
  d.send(a + 3);
}
''');
      expect(res.arid, containsAll(<String>['Binary: a + 1', 'Binary: a + 2']));
      expect(res.placed, contains('Binary: a + 3'));
    });

    test('6: can be disabled or extended', () {
      final disabled = _analyzeArid(
        'void f(int a) { console.log(a + 1); }',
        options: AridOptions.disabled(),
      );
      expect(disabled.arid, isEmpty);

      final custom = _analyzeArid(
        'void f(int a) { metrics.count(a + 1); }',
        options: AridOptions.enabled(callees: const <String>['metrics.*']),
      );
      expect(custom.arid, contains('Binary: a + 1'));
    });

    test('7: arid check marks entire logging-only body statements while empty body is not arid', () {
      const loggingSrc = 'void f(int a) { console.log(a + 1); }';
      final loggingParsed = parseString(content: loggingSrc);
      final loggingFn =
          loggingParsed.unit.declarations.first as FunctionDeclaration;
      final loggingBody =
          (loggingFn.functionExpression.body as BlockFunctionBody).block;
      expect(createAridCheck(loggingSrc)(loggingBody), isTrue);

      const emptySrc = 'void g() {}';
      final emptyParsed = parseString(content: emptySrc);
      final emptyFn =
          emptyParsed.unit.declarations.first as FunctionDeclaration;
      final emptyBody =
          (emptyFn.functionExpression.body as BlockFunctionBody).block;
      expect(createAridCheck(emptySrc)(emptyBody), isFalse);
    });
  });

  group('Dart-specific arid constructs', () {
    test('handles await, parenthesized logging calls, if-else, cascades, and empty statements', () {
      final res = _analyzeArid('''
Future<void> f(int a, dynamic logger, dynamic svc) async {
  await (console.log(a + 1));
  if (a > 0) {
    debugPrint('pos');
  } else ;
  if (a < 0) {
    debugPrint('neg');
  } else {
    throw StateError('bad');
  }
  logger
    ..info(a + 2)
    ..debug(a + 3);
  svc
    ..debug(a + 4)
    ..send(a + 5);
}
''');
      expect(
        res.arid,
        containsAll(<String>[
          'Binary: a + 1',
          'Binary: a > 0',
          "String: 'pos'",
          'Binary: a + 2',
          'Binary: a + 3',
          'Binary: a + 4',
        ]),
      );
      expect(
        res.placed,
        containsAll(<String>['Binary: a < 0', 'Binary: a + 5']),
      );

      const emptyStmtSrc = 'void h() { ; }';
      final parsed = parseString(content: emptyStmtSrc);
      final fn = parsed.unit.declarations.first as FunctionDeclaration;
      final block = (fn.functionExpression.body as BlockFunctionBody).block;
      final emptyStmt = block.statements.single;
      expect(createAridCheck(emptyStmtSrc)(emptyStmt), isTrue);
    });

    test('memoization handles repeated checks on same statement cleanly', () {
      const src =
          'void f(int a) { if (a > 1) { print(a + 1); print(a + 2); } }';
      final parsed = parseString(content: src);
      final check = createAridCheck(src);
      final fn = parsed.unit.declarations.first as FunctionDeclaration;
      final block = (fn.functionExpression.body as BlockFunctionBody).block;
      final ifStmt = block.statements.single as IfStatement;
      expect(check(ifStmt.expression), isTrue);
      expect(check(ifStmt), isTrue);
      expect(check(ifStmt.thenStatement), isTrue);
    });
  });
}

final class _CallCollector extends RecursiveAstVisitor<void> {
  _CallCollector(this.onCall);
  final void Function(Expression) onCall;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    onCall(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitFunctionExpressionInvocation(FunctionExpressionInvocation node) {
    onCall(node);
    super.visitFunctionExpressionInvocation(node);
  }
}
