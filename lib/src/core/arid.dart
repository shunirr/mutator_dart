// Arid node suppression (Google, "Practical Mutation Testing at Scale"):
// a simple node is arid when an expert rule says so, a compound node when all
// of its parts are. Mutants anchored in arid code are reported but not run.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'types.dart';

/// Default logging-like callee patterns suppressed as arid.
const List<String> defaultAridCallees = <String>[
  'console.*',
  'logger.*',
  'log.*',
  'print',
  'debugPrint',
  '*.debug',
  '*.trace',
  'debug',
];

/// Alias matching upstream `DEFAULT_ARID_CALLEES` identifier.
// ignore: constant_identifier_names
const List<String> DEFAULT_ARID_CALLEES = defaultAridCallees;

/// Predicate testing whether a normalized callee path matches arid patterns.
typedef CalleeMatcher = bool Function(String path);

/// Predicate testing whether an AST anchor node resides inside arid code.
typedef AridCheck = bool Function(AstNode anchor);

final RegExp _whitespace = RegExp(r'\s+');
final RegExp _leadingThis = RegExp(r'^this\.');

String _normalizePath(String raw) => raw
    .replaceAll(_whitespace, '')
    .replaceAll('?.', '.')
    .replaceFirst(_leadingThis, '');

Expression _unwrapCallee(Expression node) {
  var current = node;
  while (true) {
    if (current is ParenthesizedExpression) {
      current = current.expression;
    } else if (current is PostfixExpression &&
        current.operator.type == TokenType.BANG) {
      current = current.operand;
    } else {
      return current;
    }
  }
}

/// Extracts the normalized dotted callee path for a call expression, or `null`
/// if the callee is not a recognizable identifier or member path.
String? calleePath(Expression call, String source) {
  if (call is MethodInvocation) {
    final target = call.realTarget;
    if (target == null) {
      return call.methodName.name;
    }
    final unwrapped = _unwrapCallee(target);
    final targetText = source.substring(unwrapped.offset, unwrapped.end);
    return _normalizePath('$targetText.${call.methodName.name}');
  }
  if (call is FunctionExpressionInvocation) {
    final fn = _unwrapCallee(call.function);
    if (fn is SimpleIdentifier ||
        fn is PrefixedIdentifier ||
        fn is PropertyAccess) {
      return _normalizePath(source.substring(fn.offset, fn.end));
    }
    return null;
  }
  return null;
}

/// Compiles callee glob patterns (`console.*`, `*.debug`, `print`) into a
/// reusable path matcher.
CalleeMatcher createCalleeMatcher(List<String> patterns) {
  final tests = <CalleeMatcher>[
    for (final pattern in patterns)
      if (pattern.endsWith('.*'))
        _prefixMatcher(pattern.substring(0, pattern.length - 2))
      else if (pattern.startsWith('*.'))
        _suffixMatcher(pattern.substring(2))
      else
        (String path) => path == pattern,
  ];
  return (String path) {
    for (final test in tests) {
      if (test(path)) {
        return true;
      }
    }
    return false;
  };
}

CalleeMatcher _prefixMatcher(String head) {
  final dotted = '$head.';
  return (String path) {
    if (path == head || path.startsWith(dotted)) {
      return true;
    }
    final segments = path.split('.');
    for (var i = 0; i < segments.length - 1; i++) {
      if (segments[i] == head) {
        return true;
      }
    }
    return false;
  };
}

CalleeMatcher _suffixMatcher(String tail) {
  final dotted = '.$tail';
  return (String path) => path.endsWith(dotted);
}

/// Convenience helper testing [path] directly against [patterns].
bool matchesAridCallee(
  String path, [
  List<String> patterns = defaultAridCallees,
]) => createCalleeMatcher(patterns)(path);

/// Creates an arid-node predicate for [source] under [options].
///
/// When [options] is disabled (`AridOptions.disabled()`), always returns
/// `false`. Otherwise applies Google's compound arid rule:
/// - Simple logging calls (`MethodInvocation`, `FunctionExpressionInvocation`,
///   or all-logging `CascadeExpression`) are arid.
/// - `ExpressionStatement` is arid iff its expression is a logging call
///   (unwrapping `await` and parentheses).
/// - `Block` is arid iff it is non-empty and every statement is arid.
/// - `IfStatement` is arid iff both `thenStatement` and `elseStatement` (if
///   present) are arid.
/// - `EmptyStatement` is arid.
AridCheck createAridCheck(String source, {AridOptions? options}) {
  if (options != null && !options.enabled) {
    return (AstNode _) => false;
  }
  final isLoggingPath = createCalleeMatcher(
    options?.callees ?? defaultAridCallees,
  );
  final memo = <AstNode, bool>{};

  bool isLoggingCall(Expression expr) {
    var current = expr;
    while (true) {
      if (current is ParenthesizedExpression) {
        current = current.expression;
      } else if (current is AwaitExpression) {
        current = current.expression;
      } else {
        break;
      }
    }
    if (current is CascadeExpression) {
      return current.cascadeSections.isNotEmpty &&
          current.cascadeSections.every(isLoggingCall);
    }
    final path = calleePath(current, source);
    return path != null && isLoggingPath(path);
  }

  bool isAridStatement(Statement? node) {
    if (node == null) {
      return true;
    }
    final cached = memo[node];
    if (cached != null) {
      return cached;
    }
    final result = switch (node) {
      ExpressionStatement() => isLoggingCall(node.expression),
      Block() =>
        node.statements.isNotEmpty && node.statements.every(isAridStatement),
      IfStatement() =>
        isAridStatement(node.thenStatement) &&
            isAridStatement(node.elseStatement),
      EmptyStatement() => true,
      _ => false,
    };
    memo[node] = result;
    return result;
  }

  return (AstNode anchor) {
    for (AstNode? node = anchor; node != null; node = node.parent) {
      if ((node is MethodInvocation ||
              node is FunctionExpressionInvocation ||
              node is CascadeExpression) &&
          isLoggingCall(node as Expression)) {
        return true;
      }
      if ((node is ExpressionStatement ||
              node is Block ||
              node is IfStatement ||
              node is EmptyStatement) &&
          isAridStatement(node as Statement)) {
        return true;
      }
      if (node is Statement &&
          node is! ExpressionStatement &&
          node is! Block &&
          node is! IfStatement &&
          node is! EmptyStatement) {
        return false;
      }
      if (node is Declaration ||
          node is FunctionBody ||
          node is FunctionExpression ||
          node is CompilationUnit) {
        return false;
      }
    }
    return false;
  };
}
