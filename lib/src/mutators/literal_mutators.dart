// Mutators for collection, string, and RegExp literals.

import 'dart:convert';

import 'package:analyzer/dart/ast/ast.dart';

import '../core/plugin.dart';
import '../core/regex.dart';

const int _maxEntries = 16;
const String _placeholder = 'Stryker was here!';
const Map<String, String> _enabledRegexFlags = <String, String>{
  'multiLine': 'm',
  'unicode': 'u',
  'dotAll': 's',
};
const Map<String, String> _disabledRegexFlags = <String, String>{
  'caseSensitive': 'i',
};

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

String _typedListPrefix(ListLiteral node) =>
    node.typeArguments?.toSource() ?? '';

String _typedSetMapPrefix(SetOrMapLiteral node) =>
    node.typeArguments?.toSource() ?? '';

List<Candidate> arrayDeclaration(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is ListLiteral) {
    final prefix = _typedListPrefix(node);
    return <Candidate>[
      _whole(
        frame,
        'ArrayDeclaration',
        node.elements.isEmpty ? '$prefix["$_placeholder"]' : '$prefix[]',
      ),
    ];
  }
  if (node is InstanceCreationExpression &&
      node.constructorName.type.name.lexeme == 'List') {
    final typeName = node.constructorName.type.toSource();
    return <Candidate>[
      _whole(
        frame,
        'ArrayDeclaration',
        node.argumentList.arguments.isEmpty
            ? '$typeName.filled(1, "$_placeholder")'
            : '$typeName.empty()',
      ),
    ];
  }
  return const <Candidate>[];
}

List<Candidate> arrayElement(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! ListLiteral ||
      node.elements.length > _maxEntries ||
      node.elements.isEmpty) {
    return const <Candidate>[];
  }
  final elements = node.elements.map(context.slice).toList();
  final prefix = _typedListPrefix(node);
  return List<Candidate>.generate(elements.length, (int removeAt) {
    final remaining = <String>[
      for (var i = 0; i < elements.length; i++)
        if (i != removeAt) elements[i],
    ];
    return _whole(frame, 'ArrayElement', '$prefix[${remaining.join(', ')}]');
  });
}

List<Candidate> objectLiteral(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is SetOrMapLiteral && node.elements.isNotEmpty) {
    return <Candidate>[
      _whole(frame, 'ObjectLiteral', '${_typedSetMapPrefix(node)}{}'),
    ];
  }
  return const <Candidate>[];
}

List<Candidate> objectProperty(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! SetOrMapLiteral ||
      node.elements.isEmpty ||
      node.elements.length > _maxEntries) {
    return const <Candidate>[];
  }
  final elements = node.elements.map(context.slice).toList();
  final prefix = _typedSetMapPrefix(node);
  return List<Candidate>.generate(elements.length, (int removeAt) {
    final remaining = <String>[
      for (var i = 0; i < elements.length; i++)
        if (i != removeAt) elements[i],
    ];
    return _whole(frame, 'ObjectProperty', '$prefix{${remaining.join(', ')}}');
  });
}

String _quoted(String value, {bool single = false}) {
  final encoded = jsonEncode(value);
  if (!single) {
    return encoded.replaceAll(r'$', r'\$');
  }
  final body = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return "'$body'";
}

List<Candidate> stringLiteral(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! StringLiteral) return const <Candidate>[];
  final sourceText = context.slice(node);
  final isEmpty = node is SimpleStringLiteral
      ? node.value.isEmpty
      : node is AdjacentStrings
      ? (node.stringValue?.isEmpty ?? false)
      : node is StringInterpolation && node.elements.isEmpty;
  final single = sourceText.startsWith("'") || sourceText.startsWith("r'");
  final replacement = isEmpty
      ? _quoted(_placeholder, single: single)
      : _quoted('', single: single);
  return <Candidate>[_whole(frame, 'StringLiteral', replacement)];
}

String _regExpPatternReplacement(String pattern) => _quoted(pattern);

ArgumentList? _regExpArguments(AstNode? node) {
  if (node is InstanceCreationExpression &&
      node.constructorName.type.name.lexeme == 'RegExp') {
    return node.argumentList;
  }
  if (node is MethodInvocation &&
      node.target == null &&
      node.methodName.name == 'RegExp') {
    return node.argumentList;
  }
  return null;
}

List<Candidate> regex(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  final arguments = _regExpArguments(node);
  if (arguments == null || arguments.arguments.isEmpty) {
    return const <Candidate>[];
  }
  final patternNode = switch (arguments.arguments.first) {
    NamedArgument() => null,
    Expression expression => expression,
    _ => null,
  };
  if (patternNode is! StringLiteral) return const <Candidate>[];
  final pattern = patternNode.stringValue;
  if (pattern == null) return const <Candidate>[];
  final flags = <String>[];
  for (final argument in arguments.arguments.skip(1)) {
    if (argument case NamedArgument(
      argumentExpression: BooleanLiteral(:final value),
    )) {
      final flag = (value
          ? _enabledRegexFlags
          : _disabledRegexFlags)[argument.name.lexeme];
      if (flag case final String flagName) flags.add(flagName);
    }
  }
  var patterns = regexMutations(pattern, flags.join());
  final unicodeIsDynamic = arguments.arguments
      .skip(1)
      .whereType<NamedArgument>()
      .where(
        (NamedArgument argument) =>
            const <String>{'unicode'}.contains(argument.name.lexeme),
      )
      .any(
        (NamedArgument argument) =>
            argument.argumentExpression is! BooleanLiteral,
      );
  if (unicodeIsDynamic) {
    final unicodePatterns = regexMutations(pattern, '${flags.join()}u').toSet();
    patterns = patterns.where(unicodePatterns.contains).toList();
  }
  return patterns
      .where((String changed) => changed.isNotEmpty && changed != pattern)
      .map(
        (String changed) => _range(
          frame,
          'Regex',
          patternNode.offset,
          patternNode.end,
          _regExpPatternReplacement(changed),
        ),
      )
      .toList();
}

List<Candidate> regexFlag(AstFrame frame, MutatorContext context) {
  final node = frame.node;
  if (node is! NamedArgument || node.argumentExpression is! BooleanLiteral) {
    return const <Candidate>[];
  }
  if (frame.parent?.node is! ArgumentList) return const <Candidate>[];
  final invocation = frame.parent?.parent?.node;
  if (_regExpArguments(invocation) == null) return const <Candidate>[];
  const flags = <String>{'caseSensitive', 'multiLine', 'unicode', 'dotAll'};
  if (!flags.contains(node.name.lexeme)) return const <Candidate>[];
  final literal = node.argumentExpression as BooleanLiteral;
  return <Candidate>[
    _range(
      frame,
      'RegexFlag',
      literal.offset,
      literal.end,
      literal.value ? 'false' : 'true',
    ),
  ];
}
