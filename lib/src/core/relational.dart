// The subsumption-minimal replacement set for relational operators (Kaminski,
// Ammann and Offutt, "Better predicate testing", 2011), and lower bounds that
// prove some replacements equivalent.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:meta/meta.dart';

/// Subsumption-minimal replacements for a single relational operator.
@immutable
final class MinimalRelational {
  const MinimalRelational({required this.operators, required this.constant});

  /// The two operator replacements in the minimal set.
  final List<String> operators;

  /// The single boolean constant replacement (`'true'` or `'false'`).
  final String constant;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    if (other is! MinimalRelational ||
        other.constant != constant ||
        other.operators.length != operators.length) {
      return false;
    }
    for (var i = 0; i < operators.length; i++) {
      if (other.operators[i] != operators[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(constant, Object.hashAll(operators));

  @override
  String toString() =>
      'MinimalRelational(operators: $operators, constant: $constant)';
}

/// Each relational operator's minimal set: the two operator replacements and
/// the one constant. Together they are killed by exactly the tests that kill
/// all seven relational replacements.
const Map<String, MinimalRelational>
minimalRelational = <String, MinimalRelational>{
  '<': MinimalRelational(operators: <String>['<=', '!='], constant: 'false'),
  '<=': MinimalRelational(operators: <String>['<', '=='], constant: 'true'),
  '>': MinimalRelational(operators: <String>['>=', '!='], constant: 'false'),
  '>=': MinimalRelational(operators: <String>['>', '=='], constant: 'true'),
};

/// Alias matching upstream `MINIMAL` identifier.
// ignore: constant_identifier_names
const Map<String, MinimalRelational> MINIMAL = minimalRelational;

/// Whether [op] is one of the four ordering relational operators.
bool isRelational(String op) => minimalRelational.containsKey(op);

const Map<String, String> _mirror = <String, String>{
  '<': '>',
  '<=': '>=',
  '>': '<',
  '>=': '<=',
  '==': '==',
  '!=': '!=',
};

/// Methods that return a non-negative index or `-1` when not found.
const Set<String> _indexMethods = <String>{
  'indexOf',
  'lastIndexOf',
  'indexWhere',
  'lastIndexWhere',
  'findIndex',
  'findLastIndex',
  'search',
};

Expression _unwrap(Expression node) {
  var current = node;
  while (true) {
    if (current is ParenthesizedExpression) {
      current = current.expression;
    } else if (current is PostfixExpression &&
        current.operator.type == TokenType.BANG) {
      current = current.operand;
    } else if (current is AsExpression) {
      current = current.expression;
    } else {
      return current;
    }
  }
}

bool _hasNullAwareInChain(Expression expr) {
  Expression? current = expr;
  while (current != null) {
    final unwrapped = _unwrap(current);
    if (unwrapped is PropertyAccess) {
      if (unwrapped.isNullAware) {
        return true;
      }
      current = unwrapped.target;
    } else if (unwrapped is MethodInvocation) {
      if (unwrapped.isNullAware) {
        return true;
      }
      current = unwrapped.target;
    } else if (unwrapped is IndexExpression) {
      if (unwrapped.isNullAware) {
        return true;
      }
      current = unwrapped.target;
    } else {
      return false;
    }
  }
  return false;
}

/// The integer lower bound of an expression known syntactically:
/// - `.length` and `.size` are `>= 0`
/// - SDK String.split with a nonempty literal separator yields at least one item.
/// - index lookups (`indexOf`, `lastIndexOf`, `indexWhere`, `lastIndexWhere`,
///   `findIndex`, `findLastIndex`, `search`) are `>= -1`
///
/// Heuristic: a custom class can define these names otherwise.
int? lowerBound(Expression node) {
  final n = _unwrap(node);
  if (n is PrefixedIdentifier) {
    final name = n.identifier.name;
    if (name == 'length' || name == 'size') {
      return 0;
    }
    return null;
  }
  if (n is PropertyAccess && !n.isNullAware) {
    if (_hasNullAwareInChain(n)) {
      return null;
    }
    final name = n.propertyName.name;
    if (name == 'size') {
      return 0;
    }
    if (name != 'length') {
      return null;
    }
    final target = n.target;
    if (target != null) {
      final unwrappedTarget = _unwrap(target);
      if (unwrappedTarget is MethodInvocation &&
          !unwrappedTarget.isNullAware &&
          unwrappedTarget.methodName.name == 'split') {
        final receiver = unwrappedTarget.target;
        if (receiver is! StringLiteral &&
            receiver?.staticType?.isDartCoreString != true) {
          return null;
        }
        final separator = unwrappedTarget.argumentList.arguments.singleOrNull;
        return separator is StringLiteral &&
                (separator.stringValue?.isNotEmpty ?? false)
            ? 1
            : 0;
      }
    }
    return 0;
  }
  if (n is MethodInvocation &&
      n.target != null &&
      !n.isNullAware &&
      !_hasNullAwareInChain(n) &&
      _indexMethods.contains(n.methodName.name)) {
    return -1;
  }
  return null;
}

num? _numberLiteral(Expression node) {
  final n = _unwrap(node);
  if (n is IntegerLiteral) {
    return n.value;
  }
  if (n is DoubleLiteral) {
    return n.value;
  }
  if (n is PrefixExpression && n.operator.type == TokenType.MINUS) {
    final v = _numberLiteral(n.operand);
    return v == null ? null : -v;
  }
  return null;
}

bool _compare(String op, int x, num c) => switch (op) {
  '<' => x < c,
  '<=' => x <= c,
  '>' => x > c,
  '>=' => x >= c,
  '==' => x == c,
  '!=' => x != c,
  _ => throw ArgumentError.value(op, 'op', 'Not a comparison operator'),
};

/// Whether replacing `x <op> <c>` by [to] (an operator or `'true'`/`'false'`)
/// gives the same boolean value for every integer `x >= lo`.
///
/// Exact: two comparisons against the same finite number [c] can only disagree
/// on the three regions `x < c`, `x == c`, and `x > c`.
bool isEquivalentUnderBound(int lo, String op, num c, String to) {
  if (!_mirror.containsKey(op)) {
    return false;
  }
  if (to != 'true' && to != 'false' && !_mirror.containsKey(to)) {
    return false;
  }
  if (c.isNaN || c.isInfinite || c.abs() > 9007199254740991) {
    return false;
  }
  final floorC = c.floor();
  final ceilC = c.ceil();
  final points = <int>[lo, floorC, ceilC, ceilC + 1];
  for (final x in points) {
    if (x < lo) {
      continue;
    }
    final before = _compare(op, x, c);
    final after = switch (to) {
      'true' => true,
      'false' => false,
      _ => _compare(to, x, c),
    };
    if (before != after) {
      return false;
    }
  }
  return true;
}

/// Whether replacing comparison [node] (`<bounded> op <literal>`, either side)
/// by [to] (an operator or `'true'`/`'false'`) gives the same value for every
/// integer the bounded side can take.
bool equivalentUnderBound(AstNode node, String to) {
  if (node is! BinaryExpression) {
    return false;
  }
  final rawOp = node.operator.lexeme;
  if (!_mirror.containsKey(rawOp)) {
    return false;
  }
  var op = rawOp;
  var bounded = lowerBound(node.leftOperand);
  var c = _numberLiteral(node.rightOperand);
  var mutated = to;
  if (bounded == null || c == null) {
    // `0 <= s.length`: read it as `s.length >= 0`.
    bounded = lowerBound(node.rightOperand);
    c = _numberLiteral(node.leftOperand);
    if (bounded == null || c == null) {
      return false;
    }
    op = _mirror[op]!;
    mutated = _mirror[to] ?? to;
  }
  return isEquivalentUnderBound(bounded, op, c, mutated);
}
