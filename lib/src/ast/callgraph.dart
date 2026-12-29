// A small name-resolved static call graph between extracted Dart scopes.

import '../core/types.dart';
import 'scope_tracker.dart';

/// The static facts needed to connect one source file to other files.
final class CallGraphSource {
  CallGraphSource({
    required this.file,
    required List<Scope> scopes,
    required List<CallSite> calls,
    required List<ImportBinding> imports,
  }) : scopes = List<Scope>.unmodifiable(scopes),
       calls = List<CallSite>.unmodifiable(calls),
       imports = List<ImportBinding>.unmodifiable(imports);

  final String file;
  final List<Scope> scopes;
  final List<CallSite> calls;
  final List<ImportBinding> imports;
}

/// Scope key (`file#scopeId`) to the set of scopes it calls.
typedef CallGraph = Map<String, Set<String>>;

String _key(String file, String scope) => '$file#$scope';

String _scopePart(String key) {
  final parts = key.split('#');
  return parts.length == 1 ? '' : parts.skip(1).join('#');
}

String _filePart(String key) => key.split('#').first;

Iterable<String> _scopePrefixes(String caller) {
  if (caller.isEmpty) return const <String>[];
  final segments = caller.split('>');
  return Iterable<String>.generate(
    segments.length,
    (int index) => segments.take(segments.length - index).join('>'),
  );
}

/// Build a name-resolved call graph from source file facts.
CallGraph buildCallGraph(
  List<CallGraphSource> sources,
  String? Function(String from, String specifier) resolve,
) {
  final idsByFile = <String, Set<String>>{
    for (final source in sources)
      source.file: source.scopes.map((Scope scope) => scope.id).toSet(),
  };
  final graph = <String, Set<String>>{};

  for (final source in sources) {
    final ids = idsByFile[source.file]!;
    final bindings = <String, ImportBinding>{
      for (final binding in source.imports) binding.local: binding,
    };

    String? targetFor(String caller, String callee) {
      for (final prefix in _scopePrefixes(caller)) {
        final local = '$prefix>$callee';
        if (ids.contains(local)) return _key(source.file, local);
      }

      if (callee.startsWith('this.')) {
        final method = caller.split('>').first;
        final owner = method.contains('.')
            ? method.substring(0, method.lastIndexOf('.'))
            : null;
        final candidate = owner == null
            ? null
            : '$owner.${callee.substring(5)}';
        if (candidate != null && ids.contains(candidate)) {
          return _key(source.file, candidate);
        }
        return null;
      }

      final method = caller.split('>').first;
      final ownerSeparator = method.lastIndexOf('.');
      if (method.contains('.') && !callee.contains('.')) {
        final owner = caller.split('>').first.substring(0, ownerSeparator);
        final member = '$owner.$callee';
        if (ids.contains(member)) return _key(source.file, member);
      }
      if (ids.contains(callee)) return _key(source.file, callee);

      final calleeParts = callee.split('.');
      final head = calleeParts.first;
      final rest = calleeParts.skip(1).join('.');
      final binding = bindings[head];
      if (binding != null && binding.local != '*') {
        final other = resolve(source.file, binding.source);
        final otherIds = other == null ? null : idsByFile[other];
        if (other == null || otherIds == null) return null;
        final importedName = binding.imported == '*'
            ? rest
            : rest.isEmpty
            ? binding.imported
            : '${binding.imported}.$rest';
        if (importedName.isEmpty) return null;
        return otherIds.contains(importedName)
            ? _key(other, importedName)
            : null;
      }

      for (final unprefixed in source.imports.where(
        (ImportBinding item) => item.local == '*',
      )) {
        final other = resolve(source.file, unprefixed.source);
        final otherIds = other == null ? null : idsByFile[other];
        if (other != null && otherIds != null && otherIds.contains(callee)) {
          return _key(other, callee);
        }
      }
      return null;
    }

    for (final call in source.calls) {
      final target = targetFor(call.scope, call.callee);
      if (target == null) continue;
      final from = _key(source.file, call.scope);
      (graph[from] ??= <String>{}).add(target);
    }
  }
  return graph;
}

/// Whether either scope can reach the other through calls, transitively.
/// Top-level code is related to every scope in its file.
bool Function(String a, String b) relatedScopes(CallGraph graph) {
  final reachability = <String, Set<String>>{};

  Set<String> reachable(String from) {
    final cached = reachability[from];
    if (cached != null) return cached;
    final seen = <String>{};
    final pending = <String>[from];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      for (final next in graph[current] ?? const <String>{}) {
        if (seen.add(next)) pending.add(next);
      }
    }
    reachability[from] = seen;
    return seen;
  }

  return (String a, String b) {
    if (a == b) return true;
    if ((isTopLevelScope(_scopePart(a)) || isTopLevelScope(_scopePart(b))) &&
        _filePart(a) == _filePart(b)) {
      return true;
    }
    return reachable(a).contains(b) || reachable(b).contains(a);
  };
}
