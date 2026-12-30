// Static module, identifier, and call facts extracted from Dart ASTs.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import '../core/types.dart';
import 'walker.dart';

/// Bindings introduced by namespace imports.
///
/// A prefixed import is represented as a namespace binding (`imported: '*'`).
/// An unprefixed import uses `local: '*'` because its imported names depend on
/// the export namespace of the target library.
List<ImportBinding> importBindings(CompilationUnit unit) {
  final result = <ImportBinding>[];
  for (final directive in unit.directives.whereType<ImportDirective>()) {
    final source = _uriValue(directive.uri);
    final prefix = directive.prefix?.name;
    Set<String>? shown;
    final hidden = <String>{};
    for (final combinator in directive.combinators) {
      if (combinator is ShowCombinator) {
        final names = combinator.shownNames.map((id) => id.name).toSet();
        shown = shown == null ? names : shown.intersection(names);
      } else if (combinator is HideCombinator) {
        hidden.addAll(combinator.hiddenNames.map((id) => id.name));
      }
    }
    if (prefix == null && shown != null) {
      for (final name in shown.difference(hidden)) {
        result.add(ImportBinding(local: name, imported: name, source: source));
      }
    } else {
      result.add(
        ImportBinding(
          local: prefix ?? '*',
          imported: '*',
          source: source,
          hidden: List.unmodifiable(hidden),
          shown: shown == null ? null : List.unmodifiable(shown),
        ),
      );
    }
  }
  return result;
}

/// Bindings introduced by export directives.
List<ImportBinding> exportBindings(CompilationUnit unit) {
  final result = <ImportBinding>[];
  for (final directive in unit.directives.whereType<ExportDirective>()) {
    final source = _uriValue(directive.uri);
    final showNames = _shownNames(directive.combinators);
    if (showNames.isEmpty) {
      result.add(ImportBinding(local: '*', imported: '*', source: source));
    } else {
      for (final name in showNames) {
        result.add(ImportBinding(local: name, imported: name, source: source));
      }
    }
  }
  return result;
}

/// Compatibility alias for the upstream name used for re-exports.
List<ImportBinding> reexportBindings(CompilationUnit unit) =>
    exportBindings(unit);

/// URI strings named by `part` directives, in source order.
List<String> partDirectives(CompilationUnit unit) => unit.directives
    .whereType<PartDirective>()
    .map((PartDirective directive) => _uriValue(directive.uri))
    .toList(growable: false);

/// Statically referenced library and part URIs, without duplicates.
List<String> moduleLoads(CompilationUnit unit) {
  final loads = <String>{};
  for (final directive in unit.directives) {
    final uri = switch (directive) {
      UriBasedDirective(:final uri) => uri,
      _ => null,
    };
    if (uri == null) continue;
    loads.add(_uriValue(uri));
    if (directive case NamespaceDirective(:final configurations)) {
      for (final configuration in configurations) {
        loads.add(_uriValue(configuration.uri));
      }
    }
  }
  return loads.toList(growable: false);
}

/// Parse [source] and report static imports, exports, parts, and opaque loads.
ImportScan scanImports(String file, String source) {
  final parsed = parseString(
    content: source,
    path: file,
    throwIfDiagnostics: false,
  );
  final unit = parsed.unit;
  var opaque = parsed.errors.isNotEmpty;
  if (moduleLoads(unit).any((String uri) => uri == 'dart:mirrors')) {
    opaque = true;
  }
  walkDartAst(unit, (AstFrame frame) {
    final node = frame.node;
    if (node is MethodInvocation) {
      final name = calleeName(node) ?? '';
      if (const <String>{
        'require',
        'import',
        'Isolate.spawnUri',
      }.contains(name)) {
        opaque = true;
      }
    } else if (node is FunctionExpressionInvocation) {
      final name = calleeName(node) ?? '';
      if (const <String>{'require', 'import'}.contains(name)) opaque = true;
    }
    return true;
  });
  return ImportScan(
    imports: importBindings(unit),
    reexports: exportBindings(unit),
    loads: moduleLoads(unit),
    opaqueLoads: opaque,
  );
}

/// Whether an identifier occurrence reads or writes a Dart name.
bool isReference(AstFrame frame) {
  final node = frame.node;
  final parent = frame.parent?.node;
  if (node is! SimpleIdentifier || parent == null) return false;

  if (parent is PrefixedIdentifier && frame.key == 'identifier') return false;
  if (parent is PropertyAccess && frame.key == 'propertyName') return false;
  if (frame.key == 'name' &&
      (parent is VariableDeclaration ||
          parent is FunctionDeclaration ||
          parent is MethodDeclaration ||
          parent is ConstructorDeclaration ||
          parent is ClassDeclaration ||
          parent is MixinDeclaration ||
          parent is EnumDeclaration ||
          parent is ExtensionDeclaration ||
          parent is TypeParameter)) {
    return false;
  }
  if (switch (parent) {
    BreakStatement() || ContinueStatement() => frame.key == 'label',
    _ => false,
  }) {
    return false;
  }
  return true;
}

/// Return a static callee name such as `f`, `this.m`, or `prefix.Class.run`.
String? calleeName(AstNode callee) {
  if (callee is MethodInvocation) {
    final target = callee.realTarget;
    return target == null
        ? callee.methodName.name
        : '${_expressionName(target)}.${callee.methodName.name}';
  }
  if (callee is FunctionExpressionInvocation) {
    return _expressionName(callee.function);
  }
  if (callee is InstanceCreationExpression) {
    return _constructorName(callee.constructorName);
  }
  if (callee is ConstructorName) return _constructorName(callee);
  return _expressionName(callee);
}

/// Call sites paired with the innermost extracted scope containing the call.
List<CallSite> extractCallSites(CompilationUnit unit, List<Scope> scopes) {
  final result = <CallSite>[];
  walkDartAst(unit, (AstFrame frame) {
    final node = frame.node;
    if (node is! MethodInvocation &&
        node is! FunctionExpressionInvocation &&
        node is! InstanceCreationExpression) {
      return true;
    }
    final name = calleeName(node);
    if (name == null || name.isEmpty) return true;
    Scope? enclosing;
    for (final scope in scopes) {
      if (scope.range.start <= node.offset &&
          node.end <= scope.range.end &&
          (enclosing == null || scope.range.length < enclosing.range.length)) {
        enclosing = scope;
      }
    }
    if (enclosing != null) {
      result.add(CallSite(scope: enclosing.id, callee: name));
    }
    return true;
  });
  return List<CallSite>.unmodifiable(result);
}

/// Top-level declaration facts used by import and cache invalidation logic.
TopLevelInfo topLevelInfo(AstNode statement) {
  final declares = <String>[];
  if (statement is TopLevelVariableDeclaration) {
    for (final variable in statement.variables.variables) {
      declares.add(variable.name.lexeme);
    }
  } else if (statement is FunctionDeclaration) {
    declares.add(statement.name.lexeme);
  } else if (statement is ClassDeclaration) {
    declares.add(statement.namePart.typeName.lexeme);
  } else if (statement is MixinDeclaration) {
    declares.add(statement.name.lexeme);
  } else if (statement is EnumDeclaration) {
    declares.add(statement.namePart.typeName.lexeme);
  } else if (statement is ExtensionTypeDeclaration) {
    declares.add(statement.namePart.typeName.lexeme);
  } else if (statement is ExtensionDeclaration && statement.name != null) {
    declares.add(statement.name!.lexeme);
  }

  final isDeclaration = switch (statement) {
    TopLevelVariableDeclaration() ||
    FunctionDeclaration() ||
    ClassDeclaration() ||
    MixinDeclaration() ||
    EnumDeclaration() ||
    ExtensionDeclaration() => true,
    _ => false,
  };
  var pure = isDeclaration;
  final refs = <String>{};
  walkDartNode(statement, (AstFrame frame) {
    final functionExpressionWrapper =
        statement is FunctionDeclaration &&
        frame.node is FunctionExpression &&
        identical(frame.parent?.node, statement);
    if (!identical(frame.node, statement) &&
        _isFunctionScopeNode(frame.node) &&
        !functionExpressionWrapper) {
      return false;
    }
    if (isReference(frame) && frame.node is SimpleIdentifier) {
      refs.add((frame.node as SimpleIdentifier).name);
    }
    final node = frame.node;
    if (node is AssignmentExpression ||
        node is YieldStatement ||
        node is PrefixExpression && _isUpdateOperator(node.operator.lexeme) ||
        node is PostfixExpression && _isUpdateOperator(node.operator.lexeme)) {
      pure = false;
    }
    return true;
  });
  final orderedDeclares = declares.toSet().toList();
  final sortedRefs = refs.toList()..sort();
  return TopLevelInfo(declares: orderedDeclares, pure: pure, refs: sortedRefs);
}

/// Facts produced for one top-level statement or executable scope.
final class TopLevelInfo {
  TopLevelInfo({
    required List<String> declares,
    required this.pure,
    required List<String> refs,
  }) : declares = List<String>.unmodifiable(declares),
       refs = List<String>.unmodifiable(refs);

  final List<String> declares;
  final bool pure;
  final List<String> refs;
}

bool _isFunctionScopeNode(AstNode node) => switch (node) {
  FunctionDeclaration() ||
  MethodDeclaration() ||
  ConstructorDeclaration() ||
  FunctionExpression() => true,
  _ => false,
};

bool _isUpdateOperator(String operator) =>
    const <String>{'++', '--'}.contains(operator);

String _uriValue(StringLiteral literal) =>
    literal.stringValue ?? literal.toSource();

List<String> _shownNames(List<Combinator> combinators) {
  final names = <String>{};
  for (final combinator in combinators.whereType<ShowCombinator>()) {
    names.addAll(
      combinator.shownNames.map((SimpleIdentifier name) => name.name),
    );
  }
  return names.toList()..sort();
}

String _constructorName(ConstructorName constructor) {
  final typeName = constructor.type.toSource();
  final name = constructor.name;
  if (name == null) return typeName;
  return '$typeName.${name.name}';
}

String? _expressionName(AstNode expression) {
  if (expression is ParenthesizedExpression) {
    return _expressionName(expression.expression);
  }
  if (expression is ThisExpression) return 'this';
  if (expression is SuperExpression) return 'super';
  if (expression is SimpleIdentifier) return expression.name;
  if (expression is PrefixedIdentifier) {
    return '${expression.prefix.name}.${expression.identifier.name}';
  }
  if (expression is PropertyAccess) {
    final target = expression.target;
    final prefix = target == null
        ? 'this'
        : _expressionName(target) ?? target.toSource();
    return '$prefix.${expression.propertyName.name}';
  }
  return null;
}
