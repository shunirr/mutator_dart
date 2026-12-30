// Follows names declared by side-effect-free top-level code to the code that
// reads them. Shared by the dry-run cache planner and static test selection.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/facts.dart';
import '../ast/scope_tracker.dart';
import '../core/paths.dart';
import '../core/types.dart';

/// What the cache planners need to know about each mutated source file.
final class SourceInfo {
  SourceInfo({
    List<Scope> scopes = const <Scope>[],
    List<ImportBinding> imports = const <ImportBinding>[],
    List<ImportBinding> reexports = const <ImportBinding>[],
    List<String>? loads,
    List<String>? parts,
    this.partOf,
  }) : scopes = List<Scope>.unmodifiable(scopes),
       imports = List<ImportBinding>.unmodifiable(imports),
       reexports = List<ImportBinding>.unmodifiable(reexports),
       loads = loads == null ? null : List<String>.unmodifiable(loads),
       parts = parts == null ? null : List<String>.unmodifiable(parts);

  final List<Scope> scopes;
  final List<ImportBinding> imports;
  final List<ImportBinding> reexports;
  final List<String>? loads;

  /// `part '...'` URIs declared by this library file, when known.
  final List<String>? parts;

  /// `part of '...'` URI declared by a part file, when known.
  final String? partOf;

  @override
  String toString() =>
      'SourceInfo(scopes: ${scopes.length}, imports: ${imports.length}, '
      'reexports: ${reexports.length})';
}

/// An import, re-export, or part edge into a mutated source file.
final class Importer {
  const Importer({
    required this.from,
    required this.binding,
    required this.reexport,
    required this.mutated,
  });

  /// Importing file, relative to the project root.
  final String from;
  final ImportBinding binding;
  final bool reexport;

  /// Whether [from] is a mutated source (followed by name) or another file
  /// (invalidated).
  final bool mutated;

  @override
  String toString() =>
      'Importer(from: $from, binding: ${binding.local}<-${binding.imported}, '
      'reexport: $reexport, mutated: $mutated)';
}

final RegExp _dartFilePattern = RegExp(r'\.dart$');
final RegExp _simpleFunctionName = RegExp(r'^[\w$]+$');

bool _isScriptFile(String file) => _dartFilePattern.hasMatch(file);

/// Who imports what from whom (keys and `from` relative to [root]): the mutated
/// [sources] and non-mutated [others] parsed from disk when they exist.
///
/// [resolve] maps a relative import specifier from an absolute file path to
/// one of the mutated files (absolute), or `null` when it is not followed.
Map<String, List<Importer>> importGraph({
  required String root,
  required Map<String, SourceInfo> sources,
  Iterable<String> others = const <String>[],
  required String? Function(String from, String specifier) resolve,
}) {
  final importers = <String, List<Importer>>{};

  void add(
    String from,
    List<ImportBinding> imports,
    bool reexport,
    bool mutated,
  ) {
    for (final binding in imports) {
      final target = resolve(p.join(root, from), binding.source);
      if (target == null) continue;
      final t = relativePath(root, target);
      (importers[t] ??= <Importer>[]).add(
        Importer(
          from: from,
          binding: binding,
          reexport: reexport,
          mutated: mutated,
        ),
      );
    }
  }

  void addConfigurations(
    String from,
    CompilationUnit unit,
    List<ImportBinding> imports,
    List<ImportBinding> exports,
    bool mutated,
  ) {
    for (final directive in unit.directives.whereType<NamespaceDirective>()) {
      final reexport = directive is ExportDirective;
      for (final configuration in directive.configurations) {
        final uri = configuration.uri.stringValue;
        if (uri == null) continue;
        add(
          from,
          [
            for (final binding in reexport ? exports : imports)
              if (binding.source == directive.uri.stringValue)
                ImportBinding(
                  local: binding.local,
                  imported: binding.imported,
                  source: uri,
                ),
          ],
          reexport,
          mutated,
        );
      }
    }
  }

  final mutatedFiles = <String>{};
  final sourcePaths = <String, String>{};
  final sourceByRel = <String, SourceInfo>{};
  for (final entry in sources.entries) {
    final rel = relativePath(root, entry.key);
    mutatedFiles.add(rel);
    sourcePaths[rel] = entry.key;
    sourceByRel[rel] = entry.value;
  }
  // Parts share one library namespace with their main file and sibling parts.
  // Link every mutually-visible part pair with wildcard importers.
  final partLinks = <String, Set<String>>{};
  void linkParts(String from, String? target) {
    if (target == null) return;
    final to = relativePath(root, target);
    if (to == from) return;
    if (!mutatedFiles.contains(to)) return;
    (partLinks[from] ??= <String>{}).add(to);
    (partLinks[to] ??= <String>{}).add(from);
  }

  for (final entry in sourceByRel.entries) {
    final from = entry.key;
    final info = entry.value;
    add(from, info.imports, false, true);
    add(from, info.reexports, true, true);
    final path = sourcePaths[from]!;
    final unit = _readUnit(path);
    if (unit != null) {
      addConfigurations(from, unit, info.imports, info.reexports, true);
    }
    final parts =
        info.parts ??
        (unit == null ? _inferredParts(info) : partDirectives(unit));
    final partOf =
        info.partOf ??
        unit?.directives
            .whereType<PartOfDirective>()
            .firstOrNull
            ?.uri
            ?.stringValue;
    for (final uri in [...parts, ?partOf]) {
      linkParts(from, resolve(path, uri));
    }
  }
  final groups = _partGroups(partLinks);
  for (final group in groups) {
    if (group.length < 2) continue;
    for (final target in group) {
      for (final from in group) {
        if (from == target) continue;
        final binding = ImportBinding(
          local: '*',
          imported: '*',
          source: p.posix.relative(target, from: p.posix.dirname(from)),
        );
        (importers[target] ??= <Importer>[]).add(
          Importer(
            from: from,
            binding: binding,
            reexport: false,
            mutated: true,
          ),
        );
      }
    }
  }

  final seenOthers = <String>{};
  for (final file in others) {
    if (!seenOthers.add(file) ||
        mutatedFiles.contains(file) ||
        !_isScriptFile(file)) {
      continue;
    }
    final path = p.join(root, file);
    final unit = _readUnit(path);
    if (unit != null) {
      final imports = importBindings(unit);
      final exports = exportBindings(unit);
      add(file, imports, false, false);
      add(file, exports, true, false);
      addConfigurations(file, unit, imports, exports, false);
      add(
        file,
        [
          for (final uri in partDirectives(unit))
            ImportBinding(local: '*', imported: '*', source: uri),
        ],
        false,
        false,
      );
    }
  }

  return importers;
}

/// Links parts back to their main library even when only one side declares the
/// directive. `partOf` is handled separately from `part`.
List<List<String>> _partGroups(Map<String, Set<String>> links) {
  final visited = <String>{};
  final groups = <List<String>>[];
  for (final start in links.keys) {
    if (!visited.add(start)) continue;
    final group = <String>[];
    final pending = <String>[start];
    while (pending.isNotEmpty) {
      final current = pending.removeLast();
      group.add(current);
      for (final next in links[current] ?? const <String>{}) {
        if (visited.add(next)) pending.add(next);
      }
    }
    groups.add(group);
  }
  return groups;
}

CompilationUnit? _readUnit(String path) {
  try {
    return parseString(
      content: File(path).readAsStringSync(),
      path: path,
      throwIfDiagnostics: false,
    ).unit;
  } on FileSystemException {
    return null;
  }
}

// Without a source file, retain conservative links for unclassified loads.
List<String> _inferredParts(SourceInfo info) {
  final known = {
    for (final binding in [...info.imports, ...info.reexports]) binding.source,
  };
  return [
    for (final uri in info.loads ?? const <String>[])
      if (!known.contains(uri)) uri,
  ];
}

/// Follows `seeds` (file, declared name) through the code that reads them.
///
/// - A function reading a name offers it to [reach], then to its enclosing
///   functions until one returns `true`. Without one, a plainly named function
///   is followed by its own name unless [skip] says nothing can call it;
///   anything else invalidates its file.
/// - A top-level statement reading a name is followed by what it declares when
///   side-effect free, otherwise its file is invalidated.
/// - An importer mutates sources by local name; other files are invalidated.
///
/// Returns the invalidated files (relative): every test loading one is
/// affected.
Set<String> followNames({
  required Map<String, Map<String, Scope>> scopes,
  required Map<String, List<Importer>> importers,
  required Iterable<(String, String)> seeds,
  required bool Function(String file, String scopeId) reach,
  bool Function(String file, String scopeId)? skip,
}) {
  final invalidated = <String>{};
  final pending = <(String, String)>[];
  final used = <String, Set<String>>{};

  void use(String file, String name) {
    final names = used[file] ??= <String>{};
    if (names.add(name)) {
      pending.add((file, name));
    }
  }

  for (final (file, name) in seeds) {
    use(file, name);
  }

  while (pending.isNotEmpty) {
    final (file, name) = pending.removeLast();
    for (final scope in scopes[file]?.values ?? const <Scope>[]) {
      if (!(scope.refs?.contains(name) ?? false)) continue;
      if (isTopLevelScope(scope.id)) {
        if (!(scope.pure ?? false)) {
          invalidated.add(file);
        } else {
          for (final declared in scope.declares ?? const <String>[]) {
            use(file, declared);
          }
        }
        continue;
      }
      final segments = scope.id.split('>');
      var found = false;
      for (var n = segments.length; n > 0 && !found; n--) {
        found = reach(file, segments.sublist(0, n).join('>'));
      }
      if (found || (skip?.call(file, scope.id) ?? false)) continue;
      if (_simpleFunctionName.hasMatch(scope.id)) {
        use(file, scope.id);
      } else {
        invalidated.add(file);
      }
    }
    for (final importer in importers[file] ?? const <Importer>[]) {
      final binding = importer.binding;
      if (binding.imported != '*' && binding.imported != name) continue;
      if (!importer.mutated) {
        invalidated.add(importer.from);
      } else {
        // An unprefixed Dart import uses `*` for its local name; it imports
        // every name under the same name. Show/alias/reexport bindings carry
        // the actual local name.
        use(importer.from, binding.local == '*' ? name : binding.local);
      }
    }
  }
  return invalidated;
}

/// Test files loading [file] (directly or not), including [file] itself when it
/// is a test file.
List<String> loadersOf(
  String file,
  Map<String, List<String>> deps,
  Map<String, String> testFiles,
) {
  final hit = <String>[
    for (final entry in deps.entries)
      if (entry.value.contains(file)) entry.key,
  ];
  if (testFiles.containsKey(file)) {
    hit.add(file);
  }
  return hit;
}
