// Contract layer of mutator_dart.
// Immutable plain data and plugin contracts mirroring packages/core/src/types.ts.

import 'package:analyzer/dart/ast/ast.dart' show AstNode;
import 'package:meta/meta.dart';

/// All 22 built-in mutator names supported by mutator_dart.
const List<String> builtinMutatorNames = <String>[
  'ArithmeticOperator',
  'ArrayDeclaration',
  'ArrayElement',
  'ArrowFunction',
  'AssignmentOperator',
  'BlockStatement',
  'BooleanLiteral',
  'CallExpression',
  'ConditionalExpression',
  'EqualityOperator',
  'FnValue',
  'LogicalOperator',
  'MethodExpression',
  'MissingAwait',
  'ObjectLiteral',
  'ObjectProperty',
  'OptionalChaining',
  'Regex',
  'RegexFlag',
  'StringLiteral',
  'UnaryOperator',
  'UpdateOperator',
];

/// Alias matching upstream `BUILTIN_MUTATOR_NAMES` identifier.
// ignore: constant_identifier_names
const List<String> BUILTIN_MUTATOR_NAMES = builtinMutatorNames;

/// Built-in mutator name or the name of a custom mutator from a plugin.
typedef MutatorName = String;

/// 1-based line, 0-based column (same convention as editors and source maps).
@immutable
final class Position {
  const Position({required this.line, required this.column});

  factory Position.fromJson(Map<String, Object?> json) => Position(
    line: (json['line']! as num).toInt(),
    column: (json['column']! as num).toInt(),
  );

  final int line;
  final int column;

  Map<String, Object?> toJson() => <String, Object?>{
    'line': line,
    'column': column,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Position && other.line == line && other.column == column;

  @override
  int get hashCode => Object.hash(line, column);

  @override
  String toString() => 'Position(line: $line, column: $column)';
}

/// Half-open `[start, end)` UTF-16 code unit offset range in original source.
@immutable
final class Range {
  const Range({required this.start, required this.end});

  factory Range.fromJson(Map<String, Object?> json) => Range(
    start: (json['start']! as num).toInt(),
    end: (json['end']! as num).toInt(),
  );

  final int start;
  final int end;

  int get length => end - start;

  bool get isEmpty => start == end;

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start,
    'end': end,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Range && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'Range(start: $start, end: $end)';
}

/// Inclusive-start, exclusive-end source location.
@immutable
final class Location {
  const Location({required this.start, required this.end});

  factory Location.fromJson(Map<String, Object?> json) => Location(
    start: Position.fromJson(json['start']! as Map<String, Object?>),
    end: Position.fromJson(json['end']! as Map<String, Object?>),
  );

  final Position start;
  final Position end;

  Map<String, Object?> toJson() => <String, Object?>{
    'start': start.toJson(),
    'end': end.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Location && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'Location(start: $start, end: $end)';
}

/// The enclosing unit used for position-independent identity and cache invalidation.
@immutable
final class Scope {
  Scope({
    required this.id,
    required this.hash,
    required this.range,
    required this.location,
    List<String>? refs,
    List<String>? declares,
    this.pure,
    this.initializationHash,
  }) : refs = refs == null ? null : List<String>.unmodifiable(refs),
       declares = declares == null ? null : List<String>.unmodifiable(declares);

  factory Scope.fromJson(Map<String, Object?> json) => Scope(
    id: json['id']! as String,
    hash: json['hash']! as String,
    range: Range.fromJson(json['range']! as Map<String, Object?>),
    location: Location.fromJson(json['location']! as Map<String, Object?>),
    refs: _readNullableStringList(json['refs']),
    declares: _readNullableStringList(json['declares']),
    pure: json['pure'] as bool?,
    initializationHash: json['initializationHash'] as String?,
  );

  /// Human-readable, position-independent path, e.g. `Foo.bar>inner` or `<top:3f2a10>`.
  final String id;

  /// Hash of the scope's normalized source (comments / whitespace removed).
  final String hash;

  final Range range;
  final Location location;

  /// Identifier names the scope's own code mentions (nested functions excluded).
  final List<String>? refs;

  /// Top-level statements: the bindings they declare.
  final List<String>? declares;

  /// Top-level statements: a declaration whose evaluation has no side effects.
  final bool? pure;

  /// Complete top-level statement hash for comparing initialization order.
  final String? initializationHash;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'hash': hash,
    'range': range.toJson(),
    'location': location.toJson(),
    if (refs != null) 'refs': refs,
    if (declares != null) 'declares': declares,
    if (pure != null) 'pure': pure,
    if (initializationHash != null) 'initializationHash': initializationHash,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Scope &&
          other.id == id &&
          other.hash == hash &&
          other.range == range &&
          other.location == location &&
          _nullableListEquals(other.refs, refs) &&
          _nullableListEquals(other.declares, declares) &&
          other.pure == pure &&
          other.initializationHash == initializationHash;

  @override
  int get hashCode => Object.hash(
    id,
    hash,
    range,
    location,
    _nullableListHash(refs),
    _nullableListHash(declares),
    pure,
    initializationHash,
  );

  @override
  String toString() => 'Scope(id: $id, hash: $hash)';
}

/// A single mutation site with position-independent identity.
@immutable
final class Mutant {
  const Mutant({
    required this.key,
    required this.file,
    required this.mutator,
    required this.range,
    required this.location,
    required this.original,
    required this.replacement,
    required this.scope,
    this.ignored,
    this.weak,
    this.critical = false,
  });

  factory Mutant.fromJson(Map<String, Object?> json) => Mutant(
    key: json['key']! as String,
    file: json['file']! as String,
    mutator: json['mutator']! as String,
    range: Range.fromJson(json['range']! as Map<String, Object?>),
    location: Location.fromJson(json['location']! as Map<String, Object?>),
    original: json['original']! as String,
    replacement: json['replacement']! as String,
    scope: Scope.fromJson(json['scope']! as Map<String, Object?>),
    ignored: json['ignored'] as String?,
    weak: json['weak'] as bool?,
    critical: (json['critical'] as bool?) ?? false,
  );

  /// Position-independent identity: `hash(file, scope.id, astPath, mutator, replacement)`.
  final String key;
  final String file;
  final MutatorName mutator;
  final Range range;
  final Location location;
  final String original;
  final String replacement;
  final Scope scope;

  /// Set when the mutant was found but will not be placed (disabled, unplaceable, ...).
  final String? ignored;

  /// Weak-mutation checkable during dry runs.
  final bool? weak;

  /// Inside a `// mutator-critical` function/class: must be killed or accepted.
  final bool critical;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'file': file,
    'mutator': mutator,
    'range': range.toJson(),
    'location': location.toJson(),
    'original': original,
    'replacement': replacement,
    'scope': scope.toJson(),
    if (ignored != null) 'ignored': ignored,
    if (weak != null) 'weak': weak,
    if (critical) 'critical': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Mutant &&
          other.key == key &&
          other.file == file &&
          other.mutator == mutator &&
          other.range == range &&
          other.location == location &&
          other.original == original &&
          other.replacement == replacement &&
          other.scope == scope &&
          other.ignored == ignored &&
          other.weak == weak &&
          other.critical == critical;

  @override
  int get hashCode => Object.hash(
    key,
    file,
    mutator,
    range,
    location,
    original,
    replacement,
    scope,
    ignored,
    weak,
    critical,
  );

  @override
  String toString() => 'Mutant(key: $key, mutator: $mutator, file: $file)';
}

/// Source map payload produced by instrumentation.
@immutable
final class SourceMapLike {
  SourceMapLike({
    required this.version,
    required List<String> sources,
    required List<String> names,
    required this.mappings,
    List<String?>? sourcesContent,
  }) : sources = List<String>.unmodifiable(sources),
       names = List<String>.unmodifiable(names),
       sourcesContent = sourcesContent == null
           ? null
           : List<String?>.unmodifiable(sourcesContent);

  factory SourceMapLike.fromJson(Map<String, Object?> json) => SourceMapLike(
    version: (json['version']! as num).toInt(),
    sources: _readStringList(json['sources']!),
    names: _readStringList(json['names']!),
    mappings: json['mappings']! as String,
    sourcesContent: json['sourcesContent'] == null
        ? null
        : (json['sourcesContent']! as List<Object?>)
              .map((Object? e) => e as String?)
              .toList(),
  );

  final int version;
  final List<String> sources;
  final List<String> names;
  final String mappings;
  final List<String?>? sourcesContent;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': version,
    'sources': sources,
    'names': names,
    'mappings': mappings,
    if (sourcesContent != null) 'sourcesContent': sourcesContent,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SourceMapLike &&
          other.version == version &&
          _listEquals(other.sources, sources) &&
          _listEquals(other.names, names) &&
          other.mappings == mappings &&
          _nullableListEquals(other.sourcesContent, sourcesContent);

  @override
  int get hashCode => Object.hash(
    version,
    Object.hashAll(sources),
    Object.hashAll(names),
    mappings,
    _nullableListHash(sourcesContent),
  );

  @override
  String toString() => 'SourceMapLike(version: $version, sources: $sources)';
}

/// Why a candidate was removed before becoming a mutant.
enum SkipCategory {
  equivalent('equivalent'),
  noise('noise'),
  timeout('timeout'),
  owned('owned'),
  subsumed('subsumed'),
  duplicate('duplicate'),
  invalid('invalid');

  const SkipCategory(this.wireName);

  final String wireName;

  static SkipCategory fromJson(String value) {
    for (final category in values) {
      if (category.wireName == value) {
        return category;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown SkipCategory');
  }

  String toJson() => wireName;
}

/// A candidate removed by a skip rule before becoming a mutant.
@immutable
final class SkippedCandidate {
  const SkippedCandidate({
    required this.key,
    required this.file,
    required this.mutator,
    required this.range,
    required this.location,
    required this.original,
    required this.replacement,
    required this.rule,
    required this.category,
    this.heuristic = false,
    this.by,
  });

  factory SkippedCandidate.fromJson(Map<String, Object?> json) =>
      SkippedCandidate(
        key: json['key']! as String,
        file: json['file']! as String,
        mutator: json['mutator']! as String,
        range: Range.fromJson(json['range']! as Map<String, Object?>),
        location: Location.fromJson(json['location']! as Map<String, Object?>),
        original: json['original']! as String,
        replacement: json['replacement']! as String,
        rule: json['rule']! as String,
        category: SkipCategory.fromJson(json['category']! as String),
        heuristic: (json['heuristic'] as bool?) ?? false,
        by: json['by'] as String?,
      );

  final String key;
  final String file;
  final MutatorName mutator;
  final Range range;
  final Location location;
  final String original;
  final String replacement;
  final String rule;
  final SkipCategory category;
  final bool heuristic;
  final String? by;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'file': file,
    'mutator': mutator,
    'range': range.toJson(),
    'location': location.toJson(),
    'original': original,
    'replacement': replacement,
    'rule': rule,
    'category': category.toJson(),
    if (heuristic) 'heuristic': true,
    if (by != null) 'by': by,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SkippedCandidate &&
          other.key == key &&
          other.file == file &&
          other.mutator == mutator &&
          other.range == range &&
          other.location == location &&
          other.original == original &&
          other.replacement == replacement &&
          other.rule == rule &&
          other.category == category &&
          other.heuristic == heuristic &&
          other.by == by;

  @override
  int get hashCode => Object.hash(
    key,
    file,
    mutator,
    range,
    location,
    original,
    replacement,
    rule,
    category,
    heuristic,
    by,
  );

  @override
  String toString() =>
      'SkippedCandidate(key: $key, rule: $rule, category: ${category.wireName})';
}

/// Static call site recorded per scope for call-graph construction.
@immutable
final class CallSite {
  const CallSite({required this.scope, required this.callee});

  factory CallSite.fromJson(Map<String, Object?> json) => CallSite(
    scope: json['scope']! as String,
    callee: json['callee']! as String,
  );

  final String scope;
  final String callee;

  Map<String, Object?> toJson() => <String, Object?>{
    'scope': scope,
    'callee': callee,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CallSite && other.scope == scope && other.callee == callee;

  @override
  int get hashCode => Object.hash(scope, callee);

  @override
  String toString() => 'CallSite(scope: $scope, callee: $callee)';
}

/// Import or re-export binding extracted from a source file.
@immutable
final class ImportBinding {
  const ImportBinding({
    required this.local,
    required this.imported,
    required this.source,
    this.hidden = const [],
    this.shown,
  });

  factory ImportBinding.fromJson(Map<String, Object?> json) => ImportBinding(
    local: json['local']! as String,
    imported: json['imported']! as String,
    source: json['source']! as String,
    hidden: (json['hidden'] as List?)?.cast<String>() ?? const [],
    shown: (json['shown'] as List?)?.cast<String>(),
  );

  final String local;
  final String imported;
  final String source;
  final List<String> hidden;
  final List<String>? shown;
  bool permits(String name) =>
      !hidden.contains(name) && (shown?.contains(name) ?? true);

  Map<String, Object?> toJson() => <String, Object?>{
    'local': local,
    'imported': imported,
    'source': source,
    if (hidden.isNotEmpty) 'hidden': hidden,
    if (shown != null) 'shown': shown,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImportBinding &&
          other.local == local &&
          other.imported == imported &&
          other.source == source &&
          _listEquals(hidden, other.hidden) &&
          _nullableListEquals(shown, other.shown);

  @override
  int get hashCode => Object.hash(
    local,
    imported,
    source,
    Object.hashAll(hidden),
    _nullableListHash(shown),
  );

  @override
  String toString() =>
      'ImportBinding(local: $local, imported: $imported, source: $source)';
}

/// Static module import/re-export scan output.
@immutable
final class ImportScan {
  ImportScan({
    required List<ImportBinding> imports,
    required List<ImportBinding> reexports,
    required List<String> loads,
    this.opaqueLoads = false,
  }) : imports = List<ImportBinding>.unmodifiable(imports),
       reexports = List<ImportBinding>.unmodifiable(reexports),
       loads = List<String>.unmodifiable(loads);

  factory ImportScan.fromJson(Map<String, Object?> json) => ImportScan(
    imports: (json['imports']! as List<Object?>)
        .map((Object? e) => ImportBinding.fromJson(e! as Map<String, Object?>))
        .toList(),
    reexports: (json['reexports']! as List<Object?>)
        .map((Object? e) => ImportBinding.fromJson(e! as Map<String, Object?>))
        .toList(),
    loads: _readStringList(json['loads']!),
    opaqueLoads: (json['opaqueLoads'] as bool?) ?? false,
  );

  final List<ImportBinding> imports;
  final List<ImportBinding> reexports;
  final List<String> loads;
  final bool opaqueLoads;

  Map<String, Object?> toJson() => <String, Object?>{
    'imports': imports.map((ImportBinding e) => e.toJson()).toList(),
    'reexports': reexports.map((ImportBinding e) => e.toJson()).toList(),
    'loads': loads,
    if (opaqueLoads) 'opaqueLoads': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ImportScan &&
          _listEquals(other.imports, imports) &&
          _listEquals(other.reexports, reexports) &&
          _listEquals(other.loads, loads) &&
          other.opaqueLoads == opaqueLoads;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(imports),
    Object.hashAll(reexports),
    Object.hashAll(loads),
    opaqueLoads,
  );

  @override
  String toString() => 'ImportScan(loads: ${loads.length})';
}

/// Complete output of instrumenting a single source file.
@immutable
final class InstrumentResult {
  InstrumentResult({
    required this.code,
    required this.map,
    required List<Mutant> mutants,
    required List<SkippedCandidate> skipped,
    required List<Scope> scopes,
    required List<CallSite> calls,
    required List<ImportBinding> imports,
    required List<String> loads,
    required List<ImportBinding> reexports,
  }) : mutants = List<Mutant>.unmodifiable(mutants),
       skipped = List<SkippedCandidate>.unmodifiable(skipped),
       scopes = List<Scope>.unmodifiable(scopes),
       calls = List<CallSite>.unmodifiable(calls),
       imports = List<ImportBinding>.unmodifiable(imports),
       loads = List<String>.unmodifiable(loads),
       reexports = List<ImportBinding>.unmodifiable(reexports);

  final String code;
  final SourceMapLike map;
  final List<Mutant> mutants;
  final List<SkippedCandidate> skipped;
  final List<Scope> scopes;
  final List<CallSite> calls;
  final List<ImportBinding> imports;
  final List<String> loads;
  final List<ImportBinding> reexports;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InstrumentResult &&
          other.code == code &&
          other.map == map &&
          _listEquals(other.mutants, mutants) &&
          _listEquals(other.skipped, skipped) &&
          _listEquals(other.scopes, scopes) &&
          _listEquals(other.calls, calls) &&
          _listEquals(other.imports, imports) &&
          _listEquals(other.loads, loads) &&
          _listEquals(other.reexports, reexports);

  @override
  int get hashCode => Object.hash(
    code,
    map,
    Object.hashAll(mutants),
    Object.hashAll(skipped),
    Object.hashAll(scopes),
    Object.hashAll(calls),
    Object.hashAll(imports),
    Object.hashAll(loads),
    Object.hashAll(reexports),
  );

  @override
  String toString() =>
      'InstrumentResult(mutants: ${mutants.length}, skipped: ${skipped.length})';
}

/// Arid node suppression configuration (`false` or `{ callees: [...] }`).
@immutable
final class AridOptions {
  AridOptions._({required this.enabled, List<String>? callees})
    : callees = callees == null ? null : List<String>.unmodifiable(callees);

  factory AridOptions.disabled() => AridOptions._(enabled: false);

  factory AridOptions.enabled({List<String>? callees}) =>
      AridOptions._(enabled: true, callees: callees);

  factory AridOptions.fromJson(Object? json) {
    if (json is bool) {
      return json ? AridOptions.enabled() : AridOptions.disabled();
    }
    if (json is Map<String, Object?>) {
      return AridOptions.enabled(
        callees: _readNullableStringList(json['callees']),
      );
    }
    throw ArgumentError.value(json, 'json', 'Invalid AridOptions JSON value');
  }

  final bool enabled;
  final List<String>? callees;

  Object toJson() {
    if (!enabled) {
      return false;
    }
    return <String, Object?>{if (callees != null) 'callees': callees};
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AridOptions &&
          other.enabled == enabled &&
          _nullableListEquals(other.callees, callees);

  @override
  int get hashCode => Object.hash(enabled, _nullableListHash(callees));

  @override
  String toString() => 'AridOptions(enabled: $enabled, callees: $callees)';
}

/// Options controlling source instrumentation.
@immutable
final class InstrumentOptions {
  InstrumentOptions({
    List<Range>? ranges,
    List<MutatorName>? excludedMutators,
    List<MutatorDefinition>? mutators,
    this.weak,
    this.subsumeCoarse,
    this.minimalRelational,
    this.skipHangs,
    List<String>? enabledMutators,
    List<MutantIgnorer>? ignorers,
    this.arid,
    this.identity,
  }) : ranges = ranges == null ? null : List<Range>.unmodifiable(ranges),
       excludedMutators = excludedMutators == null
           ? null
           : List<MutatorName>.unmodifiable(excludedMutators),
       mutators = mutators == null
           ? null
           : List<MutatorDefinition>.unmodifiable(mutators),
       enabledMutators = enabledMutators == null
           ? null
           : List<String>.unmodifiable(enabledMutators),
       ignorers = ignorers == null
           ? null
           : List<MutantIgnorer>.unmodifiable(ignorers);

  final List<Range>? ranges;
  final List<MutatorName>? excludedMutators;
  final List<MutatorDefinition>? mutators;
  final bool? weak;
  final bool? subsumeCoarse;
  final bool? minimalRelational;
  final bool? skipHangs;
  final List<String>? enabledMutators;
  final List<MutantIgnorer>? ignorers;
  final AridOptions? arid;
  final String? identity;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InstrumentOptions &&
          _nullableListEquals(other.ranges, ranges) &&
          _nullableListEquals(other.excludedMutators, excludedMutators) &&
          _nullableListEquals(other.mutators, mutators) &&
          other.weak == weak &&
          other.subsumeCoarse == subsumeCoarse &&
          other.minimalRelational == minimalRelational &&
          other.skipHangs == skipHangs &&
          _nullableListEquals(other.enabledMutators, enabledMutators) &&
          _nullableListEquals(other.ignorers, ignorers) &&
          other.arid == arid &&
          other.identity == identity;

  @override
  int get hashCode => Object.hash(
    _nullableListHash(ranges),
    _nullableListHash(excludedMutators),
    _nullableListHash(mutators),
    weak,
    subsumeCoarse,
    minimalRelational,
    skipHangs,
    _nullableListHash(enabledMutators),
    _nullableListHash(ignorers),
    arid,
    identity,
  );

  @override
  String toString() => 'InstrumentOptions(identity: $identity, weak: $weak)';
}

// ---- results / cache --------------------------------------------------------

/// Verdict status of a mutant.
enum MutantStatus {
  killed('Killed'),
  survived('Survived'),
  noCoverage('NoCoverage'),
  timeout('Timeout'),
  runtimeError('RuntimeError'),
  ignored('Ignored'),
  compileError('CompileError'),
  pending('Pending');

  const MutantStatus(this.wireName);

  final String wireName;

  static MutantStatus fromJson(String value) {
    for (final status in values) {
      if (status.wireName == value) {
        return status;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown MutantStatus');
  }

  String toJson() => wireName;
}

/// A Killed verdict with file-level or load-error observations.
@immutable
final class KillAttribution {
  KillAttribution({
    required List<String> tests,
    required List<String> files,
    required List<String> loadErrors,
  }) : tests = List<String>.unmodifiable(tests),
       files = List<String>.unmodifiable(files),
       loadErrors = List<String>.unmodifiable(loadErrors);

  factory KillAttribution.fromJson(Map<String, Object?> json) =>
      KillAttribution(
        tests: _readStringList(json['tests']!),
        files: _readStringList(json['files']!),
        loadErrors: _readStringList(json['loadErrors']!),
      );

  final List<String> tests;
  final List<String> files;
  final List<String> loadErrors;

  Map<String, Object?> toJson() => <String, Object?>{
    'tests': tests,
    'files': files,
    'loadErrors': loadErrors,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is KillAttribution &&
          _listEquals(other.tests, tests) &&
          _listEquals(other.files, files) &&
          _listEquals(other.loadErrors, loadErrors);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(tests),
    Object.hashAll(files),
    Object.hashAll(loadErrors),
  );

  @override
  String toString() =>
      'KillAttribution(tests: ${tests.length}, files: ${files.length}, loadErrors: ${loadErrors.length})';
}

/// Recorded verdict for a single mutant.
@immutable
final class MutantResult {
  MutantResult({
    required this.key,
    required this.file,
    required this.scopeId,
    required this.scopeHash,
    required this.status,
    required List<String> killedBy,
    this.attribution,
    required List<String> coveredBy,
    this.durationMs,
    this.reason,
    this.matrix = false,
  }) : killedBy = List<String>.unmodifiable(killedBy),
       coveredBy = List<String>.unmodifiable(coveredBy);

  factory MutantResult.fromJson(Map<String, Object?> json) => MutantResult(
    key: json['key']! as String,
    file: json['file']! as String,
    scopeId: json['scopeId']! as String,
    scopeHash: json['scopeHash']! as String,
    status: MutantStatus.fromJson(json['status']! as String),
    killedBy: _readStringList(json['killedBy']!),
    attribution: json['attribution'] == null
        ? null
        : KillAttribution.fromJson(
            json['attribution']! as Map<String, Object?>,
          ),
    coveredBy: _readStringList(json['coveredBy']!),
    durationMs: (json['durationMs'] as num?)?.toDouble(),
    reason: json['reason'] as String?,
    matrix: (json['matrix'] as bool?) ?? false,
  );

  final String key;
  final String file;
  final String scopeId;
  final String scopeHash;
  final MutantStatus status;
  final List<String> killedBy;
  final KillAttribution? attribution;
  final List<String> coveredBy;
  final double? durationMs;
  final String? reason;
  final bool matrix;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'file': file,
    'scopeId': scopeId,
    'scopeHash': scopeHash,
    'status': status.toJson(),
    'killedBy': killedBy,
    if (attribution != null) 'attribution': attribution!.toJson(),
    'coveredBy': coveredBy,
    if (durationMs != null) 'durationMs': durationMs,
    if (reason != null) 'reason': reason,
    if (matrix) 'matrix': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MutantResult &&
          other.key == key &&
          other.file == file &&
          other.scopeId == scopeId &&
          other.scopeHash == scopeHash &&
          other.status == status &&
          _listEquals(other.killedBy, killedBy) &&
          other.attribution == attribution &&
          _listEquals(other.coveredBy, coveredBy) &&
          other.durationMs == durationMs &&
          other.reason == reason &&
          other.matrix == matrix;

  @override
  int get hashCode => Object.hash(
    key,
    file,
    scopeId,
    scopeHash,
    status,
    Object.hashAll(killedBy),
    attribution,
    Object.hashAll(coveredBy),
    durationMs,
    reason,
    matrix,
  );

  @override
  String toString() => 'MutantResult(key: $key, status: ${status.wireName})';
}

/// Metadata for a single test case known in a run.
@immutable
final class TestInfo {
  const TestInfo({
    required this.id,
    required this.fingerprint,
    required this.durationMs,
  });

  factory TestInfo.fromJson(Map<String, Object?> json) => TestInfo(
    id: json['id']! as String,
    fingerprint: json['fingerprint']! as String,
    durationMs: (json['durationMs']! as num).toDouble(),
  );

  final String id;
  final String fingerprint;
  final double durationMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'fingerprint': fingerprint,
    'durationMs': durationMs,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TestInfo &&
          other.id == id &&
          other.fingerprint == fingerprint &&
          other.durationMs == durationMs;

  @override
  int get hashCode => Object.hash(id, fingerprint, durationMs);

  @override
  String toString() => 'TestInfo(id: $id, durationMs: $durationMs)';
}

/// Persisted outcome of a previous run reused by the incremental planner.
@immutable
final class RunSnapshot {
  RunSnapshot({
    required this.toolVersion,
    required this.envHash,
    required List<MutantResult> results,
    required List<TestInfo> tests,
  }) : results = List<MutantResult>.unmodifiable(results),
       tests = List<TestInfo>.unmodifiable(tests);

  factory RunSnapshot.fromJson(Map<String, Object?> json) => RunSnapshot(
    toolVersion: json['toolVersion']! as String,
    envHash: json['envHash']! as String,
    results: (json['results']! as List<Object?>)
        .map((Object? e) => MutantResult.fromJson(e! as Map<String, Object?>))
        .toList(),
    tests: (json['tests']! as List<Object?>)
        .map((Object? e) => TestInfo.fromJson(e! as Map<String, Object?>))
        .toList(),
  );

  final String toolVersion;
  final String envHash;
  final List<MutantResult> results;
  final List<TestInfo> tests;

  Map<String, Object?> toJson() => <String, Object?>{
    'toolVersion': toolVersion,
    'envHash': envHash,
    'results': results.map((MutantResult e) => e.toJson()).toList(),
    'tests': tests.map((TestInfo e) => e.toJson()).toList(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunSnapshot &&
          other.toolVersion == toolVersion &&
          other.envHash == envHash &&
          _listEquals(other.results, results) &&
          _listEquals(other.tests, tests);

  @override
  int get hashCode => Object.hash(
    toolVersion,
    envHash,
    Object.hashAll(results),
    Object.hashAll(tests),
  );

  @override
  String toString() =>
      'RunSnapshot(toolVersion: $toolVersion, results: ${results.length}, tests: ${tests.length})';
}

/// Timeout tuning parameters for the incremental planner.
@immutable
final class PlanOptions {
  const PlanOptions({this.timeoutFactor, this.timeoutMs});

  factory PlanOptions.fromJson(Map<String, Object?> json) => PlanOptions(
    timeoutFactor: (json['timeoutFactor'] as num?)?.toDouble(),
    timeoutMs: (json['timeoutMs'] as num?)?.toDouble(),
  );

  final double? timeoutFactor;
  final double? timeoutMs;

  Map<String, Object?> toJson() => <String, Object?>{
    if (timeoutFactor != null) 'timeoutFactor': timeoutFactor,
    if (timeoutMs != null) 'timeoutMs': timeoutMs,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlanOptions &&
          other.timeoutFactor == timeoutFactor &&
          other.timeoutMs == timeoutMs;

  @override
  int get hashCode => Object.hash(timeoutFactor, timeoutMs);

  @override
  String toString() =>
      'PlanOptions(timeoutFactor: $timeoutFactor, timeoutMs: $timeoutMs)';
}

/// Weak-mutation infection records from a dry run.
@immutable
final class InfectionData {
  InfectionData({
    required Map<String, List<String>> infected,
    required Set<String> observed,
  }) : infected = _unmodifiableStringListMap(infected),
       observed = Set<String>.unmodifiable(observed);

  final Map<String, List<String>> infected;
  final Set<String> observed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is InfectionData &&
          _stringListMapEquals(other.infected, infected) &&
          _setEquals(other.observed, observed);

  @override
  int get hashCode => Object.hash(
    _stringListMapHash(infected),
    Object.hashAllUnordered(observed),
  );

  @override
  String toString() =>
      'InfectionData(infected: ${infected.length}, observed: ${observed.length})';
}

/// External invalidations not visible directly in scope hashes.
@immutable
final class AffectedChanges {
  AffectedChanges({Set<String>? tests, Set<String>? scopes})
    : tests = tests == null ? null : Set<String>.unmodifiable(tests),
      scopes = scopes == null ? null : Set<String>.unmodifiable(scopes);

  final Set<String>? tests;
  final Set<String>? scopes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AffectedChanges &&
          _nullableSetEquals(other.tests, tests) &&
          _nullableSetEquals(other.scopes, scopes);

  @override
  int get hashCode =>
      Object.hash(_nullableSetHash(tests), _nullableSetHash(scopes));

  @override
  String toString() => 'AffectedChanges(tests: $tests, scopes: $scopes)';
}

/// Predicate determining whether a change in [changedScope] can affect [mutantScope].
typedef ScopeRelation = bool Function(String mutantScope, String changedScope);

/// Complete input to the pure incremental planner.
@immutable
final class PlanInput {
  PlanInput({
    required List<Mutant> mutants,
    required List<TestInfo> tests,
    required Map<String, List<String>>? coverage,
    required Set<String> staticKeys,
    Map<String, List<String>>? staticTests,
    this.infection,
    required this.previous,
    required this.toolVersion,
    required this.envHash,
    this.options,
    this.related,
    this.affected,
    this.killMatrix = false,
  }) : mutants = List<Mutant>.unmodifiable(mutants),
       tests = List<TestInfo>.unmodifiable(tests),
       coverage = coverage == null
           ? null
           : _unmodifiableStringListMap(coverage),
       staticKeys = Set<String>.unmodifiable(staticKeys),
       staticTests = staticTests == null
           ? null
           : _unmodifiableStringListMap(staticTests);

  final List<Mutant> mutants;
  final List<TestInfo> tests;
  final Map<String, List<String>>? coverage;
  final Set<String> staticKeys;
  final Map<String, List<String>>? staticTests;
  final InfectionData? infection;
  final RunSnapshot? previous;
  final String toolVersion;
  final String envHash;
  final PlanOptions? options;
  final ScopeRelation? related;
  final AffectedChanges? affected;
  final bool killMatrix;

  @override
  String toString() =>
      'PlanInput(mutants: ${mutants.length}, tests: ${tests.length}, killMatrix: $killMatrix)';
}

/// Exhaustive sealed planner decision for a single mutant.
@immutable
sealed class PlanEntry {
  const PlanEntry({required this.mutant});

  final Mutant mutant;
}

/// Mutant is ignored and will not be executed.
@immutable
final class IgnoredPlanEntry extends PlanEntry {
  const IgnoredPlanEntry({required super.mutant, required this.reason});

  final String reason;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoredPlanEntry &&
          other.mutant == mutant &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(mutant, reason);

  @override
  String toString() =>
      'IgnoredPlanEntry(mutant: ${mutant.key}, reason: $reason)';
}

/// Previous verdict can be soundly reused.
@immutable
final class ReusePlanEntry extends PlanEntry {
  const ReusePlanEntry({required super.mutant, required this.result});

  final MutantResult result;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReusePlanEntry &&
          other.mutant == mutant &&
          other.result == result;

  @override
  int get hashCode => Object.hash(mutant, result);

  @override
  String toString() =>
      'ReusePlanEntry(mutant: ${mutant.key}, status: ${result.status.wireName})';
}

/// Mutant is not reached by any test.
@immutable
final class NoCoveragePlanEntry extends PlanEntry {
  const NoCoveragePlanEntry({required super.mutant});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NoCoveragePlanEntry && other.mutant == mutant;

  @override
  int get hashCode => Object.hash(NoCoveragePlanEntry, mutant);

  @override
  String toString() => 'NoCoveragePlanEntry(mutant: ${mutant.key})';
}

/// Mutant is covered, but no covering test infects it (weak mutation).
@immutable
final class NotInfectedPlanEntry extends PlanEntry {
  const NotInfectedPlanEntry({required super.mutant});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NotInfectedPlanEntry && other.mutant == mutant;

  @override
  int get hashCode => Object.hash(NotInfectedPlanEntry, mutant);

  @override
  String toString() => 'NotInfectedPlanEntry(mutant: ${mutant.key})';
}

/// Mutant must be executed against [tests] in fail-first order.
@immutable
final class RunPlanEntry extends PlanEntry {
  RunPlanEntry({
    required super.mutant,
    required List<String> tests,
    required this.isStatic,
    required this.timeoutMs,
  }) : tests = List<String>.unmodifiable(tests);

  final List<String> tests;
  final bool isStatic;
  final double timeoutMs;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RunPlanEntry &&
          other.mutant == mutant &&
          _listEquals(other.tests, tests) &&
          other.isStatic == isStatic &&
          other.timeoutMs == timeoutMs;

  @override
  int get hashCode =>
      Object.hash(mutant, Object.hashAll(tests), isStatic, timeoutMs);

  @override
  String toString() =>
      'RunPlanEntry(mutant: ${mutant.key}, tests: ${tests.length}, isStatic: $isStatic)';
}

// ---- plugins ----------------------------------------------------------------

/// Context passed to custom mutators and ignorers during AST traversal.
@immutable
final class MutatorVisitContext {
  const MutatorVisitContext({
    required this.source,
    required this.parent,
    required this.key,
  });

  final String source;
  final AstNode? parent;
  final String key;

  /// Source text slice for [range].
  String text(Range range) => source.substring(range.start, range.end);
}

/// Text replacement specification emitted by a custom mutator.
@immutable
final class MutationSpec {
  const MutationSpec({required this.replacement, this.range});

  final String replacement;
  final Range? range;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MutationSpec &&
          other.replacement == replacement &&
          other.range == range;

  @override
  int get hashCode => Object.hash(replacement, range);

  @override
  String toString() => 'MutationSpec(replacement: $replacement, range: $range)';
}

/// Custom mutator contract invoked on each visited AST node.
abstract interface class MutatorDefinition {
  String get name;
  String? get cacheKey;
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context);
}

/// Subtree ignorer contract (like StrykerJS ignorers).
abstract interface class MutantIgnorer {
  String get name;
  String? shouldIgnore(AstNode node, MutatorVisitContext context);
}

/// Plugin bundle providing custom mutators, ignorers, and arid callee patterns.
@immutable
final class MutatorPlugin {
  MutatorPlugin({
    required this.name,
    List<MutatorDefinition>? mutators,
    List<MutantIgnorer>? ignorers,
    List<String>? aridCallees,
  }) : mutators = mutators == null
           ? null
           : List<MutatorDefinition>.unmodifiable(mutators),
       ignorers = ignorers == null
           ? null
           : List<MutantIgnorer>.unmodifiable(ignorers),
       aridCallees = aridCallees == null
           ? null
           : List<String>.unmodifiable(aridCallees);

  final String name;
  final List<MutatorDefinition>? mutators;
  final List<MutantIgnorer>? ignorers;
  final List<String>? aridCallees;
}

// ---- internal collection helpers -------------------------------------------

List<String> _readStringList(Object value) =>
    (value as List<Object?>).map((Object? e) => e! as String).toList();

List<String>? _readNullableStringList(Object? value) =>
    value == null ? null : _readStringList(value);

Map<String, List<String>> _unmodifiableStringListMap(
  Map<String, List<String>> map,
) => Map<String, List<String>>.unmodifiable(<String, List<String>>{
  for (final entry in map.entries)
    entry.key: List<String>.unmodifiable(entry.value),
});

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

bool _nullableListEquals<T>(List<T>? a, List<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
  return _listEquals(a, b);
}

int _nullableListHash<T>(List<T>? list) =>
    list == null ? 0 : Object.hashAll(list);

bool _setEquals<T>(Set<T> a, Set<T> b) {
  if (a.length != b.length) {
    return false;
  }
  return a.containsAll(b);
}

bool _nullableSetEquals<T>(Set<T>? a, Set<T>? b) {
  if (a == null || b == null) {
    return a == b;
  }
  return _setEquals(a, b);
}

int _nullableSetHash<T>(Set<T>? set) =>
    set == null ? 0 : Object.hashAllUnordered(set);

bool _stringListMapEquals(
  Map<String, List<String>> a,
  Map<String, List<String>> b,
) {
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    final otherValue = b[entry.key];
    if (otherValue == null || !_listEquals(entry.value, otherValue)) {
      return false;
    }
  }
  return true;
}

int _stringListMapHash(Map<String, List<String>> map) =>
    Object.hashAllUnordered(
      map.entries.map(
        (MapEntry<String, List<String>> e) =>
            Object.hash(e.key, Object.hashAll(e.value)),
      ),
    );
