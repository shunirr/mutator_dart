// Mutators that depend on Dart expression semantics and declared return types.

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/element/type.dart';

import '../core/plugin.dart';
import '../core/types.dart';

Candidate _whole(AstFrame frame, String name, String replacement) => Candidate(
  mutator: name,
  range: Range(start: frame.node.offset, end: frame.node.end),
  replacement: replacement,
  anchor: frame,
);

Candidate _range(
  AstFrame frame,
  String name,
  int start,
  int end,
  String replacement,
) => Candidate(
  mutator: name,
  range: Range(start: start, end: end),
  replacement: replacement,
  anchor: frame,
);

final class _MethodRule {
  const _MethodRule({this.swap, this.remove = false, required this.types});

  final String? swap;
  final bool remove;
  final Set<String> types;
}

const Map<String, _MethodRule> _methodRules = <String, _MethodRule>{
  'substring': _MethodRule(remove: true, types: <String>{'String'}),
  'trim': _MethodRule(remove: true, types: <String>{'String'}),
  'trimLeft': _MethodRule(remove: true, types: <String>{'String'}),
  'trimRight': _MethodRule(remove: true, types: <String>{'String'}),
  'toLowerCase': _MethodRule(swap: 'toUpperCase', types: <String>{'String'}),
  'toUpperCase': _MethodRule(swap: 'toLowerCase', types: <String>{'String'}),
  'startsWith': _MethodRule(swap: 'endsWith', types: <String>{'String'}),
  'endsWith': _MethodRule(swap: 'startsWith', types: <String>{'String'}),
  'where': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'map': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'skip': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'take': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'toList': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'toSet': _MethodRule(remove: true, types: <String>{'Iterable'}),
  'any': _MethodRule(swap: 'every', types: <String>{'Iterable'}),
  'every': _MethodRule(swap: 'any', types: <String>{'Iterable'}),
  'firstWhere': _MethodRule(swap: 'lastWhere', types: <String>{'Iterable'}),
  'lastWhere': _MethodRule(swap: 'firstWhere', types: <String>{'Iterable'}),
  'containsKey': _MethodRule(swap: 'containsValue', types: <String>{'Map'}),
  'containsValue': _MethodRule(swap: 'containsKey', types: <String>{'Map'}),
  'abs': _MethodRule(remove: true, types: <String>{'num', 'Duration'}),
  'ceil': _MethodRule(remove: true, types: <String>{'num'}),
  'floor': _MethodRule(remove: true, types: <String>{'num'}),
  'round': _MethodRule(remove: true, types: <String>{'num'}),
  'truncate': _MethodRule(remove: true, types: <String>{'num'}),
  'isBefore': _MethodRule(swap: 'isAfter', types: <String>{'DateTime'}),
  'isAfter': _MethodRule(swap: 'isBefore', types: <String>{'DateTime'}),
  'add': _MethodRule(remove: true, types: <String>{'DateTime'}),
  'subtract': _MethodRule(remove: true, types: <String>{'DateTime'}),
};

bool _receiverMayHaveType(Expression receiver, Set<String> allowed) {
  final type = receiver.staticType;
  if (type == null || type is DynamicType) return true;
  if (type is InterfaceType) {
    if (type.element.name == 'Object') return true;
    if (allowed.contains(type.element.name)) return true;
    if (allowed.contains('num') &&
        const <String>{'int', 'double'}.contains(type.element.name)) {
      return true;
    }
    if (allowed.contains('Iterable') &&
        <String>{
          'List',
          'Set',
          'Iterable',
          'EfficientLengthIterable',
        }.contains(type.element.name)) {
      return true;
    }
  }
  return false;
}

List<Candidate> methodExpression(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! MethodInvocation || node.isCascaded) {
    return const <Candidate>[];
  }
  final receiver = node.realTarget;
  if (receiver == null) return const <Candidate>[];
  final rule = _methodRules[node.methodName.name];
  if (rule == null) return const <Candidate>[];
  if (context.useResolvedTypes && !_receiverMayHaveType(receiver, rule.types)) {
    return const <Candidate>[];
  }
  if (rule.remove) {
    return <Candidate>[
      _whole(frame, 'MethodExpression', context.slice(receiver)),
    ];
  }
  final swap = rule.swap;
  if (swap == null) return const <Candidate>[];
  return <Candidate>[
    _range(
      frame,
      'MethodExpression',
      node.methodName.offset,
      node.methodName.end,
      swap,
    ),
  ];
}

List<Candidate> optionalChaining(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  Token? token;
  var replacement = '';
  if (node is PropertyAccess && node.isNullAware) {
    if (node.isCascaded) return const <Candidate>[];
    token = node.operator;
    replacement = '.';
    final target = node.target;
    if (target is IntegerLiteral && token.offset == target.end) {
      replacement = ' .';
    }
  } else if (node is MethodInvocation && node.isNullAware) {
    if (node.isCascaded) return const <Candidate>[];
    token = node.operator;
    replacement = '.';
  } else if (node is IndexExpression && node.isNullAware) {
    if (node.isCascaded) return const <Candidate>[];
    token = node.question;
  } else if (node is CascadeExpression && node.isNullAware) {
    final firstToken = node.cascadeSections.isNotEmpty
        ? node.cascadeSections.first.beginToken
        : null;
    final operator = firstToken != null && firstToken.lexeme == '?..'
        ? firstToken.offset
        : context.source.indexOf('?..', node.target.end);
    if (operator < 0) return const <Candidate>[];
    return <Candidate>[
      _range(frame, 'OptionalChaining', operator, operator + 3, '..'),
    ];
  } else if (node is SpreadElement && node.isNullAware) {
    return <Candidate>[
      _range(
        frame,
        'OptionalChaining',
        node.spreadOperator.offset,
        node.spreadOperator.end,
        '...',
      ),
    ];
  }
  if (token == null) return const <Candidate>[];
  return <Candidate>[
    _range(frame, 'OptionalChaining', token.offset, token.end, replacement),
  ];
}

AstFrame _childFrame(AstFrame parent, AstNode child, String key) => AstFrame(
  node: child,
  parent: parent,
  key: key,
  index: null,
  depth: parent.depth + 1,
);

List<Candidate> _functionValues(
  AstFrame frame,
  TypeAnnotation? returnType,
  FunctionBody body,
  bool isAsync,
  bool isGenerator,
  MutatorContext context,
) {
  if (returnType == null || isGenerator || body.star != null) {
    return const <Candidate>[];
  }
  final parsed = _functionReturnValues(returnType, isAsync, context);
  if (parsed.isEmpty) return const <Candidate>[];
  final bodyNode = switch (body) {
    BlockFunctionBody(:final block) => block,
    ExpressionFunctionBody(:final expression) => expression,
    _ => null,
  };
  if (bodyNode == null) return const <Candidate>[];
  final bodyFrame = _childFrame(frame, bodyNode, 'body');
  final original = switch (body) {
    BlockFunctionBody(:final block) => _singleReturnValue(block),
    ExpressionFunctionBody(:final expression) => expression,
    _ => null,
  };
  final block = body is BlockFunctionBody;
  final candidates = <Candidate>[];
  for (final value in parsed) {
    if (block && value == 'null' && _isVoidReturn(returnType, isAsync)) {
      continue;
    }
    if (original != null && _sameExpression(original, value)) continue;
    final replacement = block ? '{ return $value; }' : value;
    final candidate = Candidate(
      mutator: 'FnValue',
      range: Range(start: bodyNode.offset, end: bodyNode.end),
      replacement: replacement,
      anchor: bodyFrame,
    );
    final helper = context.loopStepHelpers.containsKey(frame.node)
        ? value
        : null;
    if (context.skipHangs && (helper == '0' || helper == '-1')) {
      candidates.add(
        Candidate(
          mutator: candidate.mutator,
          range: candidate.range,
          replacement: candidate.replacement,
          anchor: candidate.anchor,
          skip: const CandidateSkip(
            rule: 'loop-step',
            category: SkipCategory.timeout,
            heuristic: true,
          ),
        ),
      );
    } else {
      candidates.add(candidate);
    }
  }
  return candidates;
}

List<Candidate> fnValue(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is FunctionDeclaration) {
    return _functionValues(
      frame,
      node.returnType,
      node.functionExpression.body,
      node.functionExpression.body.keyword?.lexeme == 'async',
      node.functionExpression.body.star != null,
      context,
    );
  }
  if (node is MethodDeclaration && !node.isGetter && !node.isSetter) {
    return _functionValues(
      frame,
      node.returnType,
      node.body,
      node.body.keyword?.lexeme == 'async',
      node.body.star != null,
      context,
    );
  }
  return const <Candidate>[];
}

String _baseType(TypeAnnotation type) {
  if (type is NamedType) return type.name.lexeme;
  return type.toSource().replaceAll('?', '').trim();
}

bool _isVoidReturn(TypeAnnotation type, bool isAsync) {
  if (_baseType(type) == 'void') {
    return true;
  }
  if (isAsync && type is NamedType) {
    final name = type.name.lexeme;
    final args = type.typeArguments?.arguments;
    if ((name == 'Future' || name == 'FutureOr') &&
        args != null &&
        args.length == 1 &&
        _baseType(args.first) == 'void') {
      return true;
    }
  }
  return false;
}

List<String> _valuesForType(TypeAnnotation type, MutatorContext context) {
  if (type is! NamedType) return const <String>[];
  final name = type.name.lexeme;
  final args = type.typeArguments?.arguments ?? const <TypeAnnotation>[];
  final values = switch (name) {
    'bool' => <String>['true', 'false'],
    'int' || 'num' => <String>['0', '1', '-1'],
    'double' => <String>['0.0', '1.0', '-1.0'],
    'String' => <String>['""', '"xyzzy"'],
    'BigInt' => <String>['BigInt.zero', 'BigInt.one'],
    'Null' => <String>['null'],
    'void' => <String>['null'],
    'List' || 'Iterable' => <String>[
      args.isEmpty ? '[]' : '<${args.first.toSource()}>[]',
    ],
    'Set' => <String>[
      args.isEmpty ? '<dynamic>{}' : '<${args.first.toSource()}>{}',
    ],
    'Map' => <String>[
      args.length < 2
          ? '{}'
          : '<${args[0].toSource()}, ${args[1].toSource()}>{}',
    ],
    'Duration' => <String>['Duration.zero'],
    'DateTime' => <String>['DateTime.fromMillisecondsSinceEpoch(0)'],
    'Future' || 'FutureOr' => const <String>[],
    'Object' || 'dynamic' => <String>['null', '0', '""'],
    _ => const <String>[],
  };
  final nullable = type.toSource().trim().endsWith('?');
  final result = <String>[...values];
  if (nullable && name != 'void' && !result.contains('null')) {
    result.add('null');
  }
  return result.toSet().toList();
}

List<String> _functionReturnValues(
  TypeAnnotation type,
  bool isAsync,
  MutatorContext context,
) {
  if (type is NamedType &&
      (type.name.lexeme == 'Future' || type.name.lexeme == 'FutureOr')) {
    final arguments = type.typeArguments?.arguments;
    if (arguments == null || arguments.isEmpty) return const <String>[];
    final argument = arguments.first;
    final values = _valuesForType(argument, context);
    if (type.name.lexeme == 'FutureOr' || isAsync) return values;
    return values.map((String value) => 'Future.value($value)').toList();
  }
  return _valuesForType(type, context);
}

Expression? _singleReturnValue(Block block) {
  if (block.statements.length != 1) return null;
  final statement = block.statements.single;
  return statement is ReturnStatement ? statement.expression : null;
}

bool _sameExpression(Expression expression, String candidate) =>
    expression.toSource().replaceAll(RegExp(r'\s+'), '') ==
    candidate.replaceAll(RegExp(r'\s+'), '');

AstFrame? _returnedBy(AstFrame frame) {
  var current = frame;
  while (current.parent != null) {
    final parent = current.parent!;
    if (parent.node is ParenthesizedExpression) {
      current = parent;
      continue;
    }
    if (parent.node is ReturnStatement) {
      return parent;
    }
    if (parent.node is ExpressionFunctionBody) {
      return parent;
    }
    if (parent.node is FunctionDeclaration) {
      return null;
    }
    if (parent.node is MethodDeclaration) {
      return null;
    }
    if (parent.node is FunctionExpression) {
      return null;
    }
    current = parent;
  }
  return null;
}

bool _isAwaitGuarded(AstFrame returned) {
  var current = returned;
  while (current.parent != null) {
    final parent = current.parent!;
    final parentNode = parent.node;
    if (parentNode is FunctionExpression) {
      return false;
    }
    if (parentNode is FunctionDeclaration) {
      return false;
    }
    if (parentNode is MethodDeclaration) {
      return false;
    }
    if (parentNode is TryStatement) {
      final isInTryBody = identical(current.node, parentNode.body);
      final inCatch = parentNode.catchClauses.any(
        (CatchClause clause) => identical(clause, current.node),
      );
      if (isInTryBody || (inCatch && parentNode.finallyBlock != null)) {
        return true;
      }
    }
    current = parent;
  }
  return false;
}

List<Candidate> missingAwait(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! AwaitExpression) return const <Candidate>[];
  final candidate = _whole(
    frame,
    'MissingAwait',
    context.slice(node.expression),
  );
  final returned = _returnedBy(frame);
  if (returned != null && !_isAwaitGuarded(returned)) {
    return <Candidate>[
      Candidate(
        mutator: candidate.mutator,
        range: candidate.range,
        replacement: candidate.replacement,
        anchor: candidate.anchor,
        skip: const CandidateSkip(
          rule: 'awaited-by-caller',
          category: SkipCategory.equivalent,
          heuristic: true,
        ),
      ),
    ];
  }
  return <Candidate>[candidate];
}
