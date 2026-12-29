// Compiler input fingerprinting and cached type verdicts: a type verdict is
// reusable only while every compiler input and resolution directory agrees.

import 'dart:convert';
import 'dart:io';

import 'package:glob/glob.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../core/hash.dart';
import '../core/paths.dart';
import '../core/types.dart';
import '../typecheck/checker.dart' show TypecheckInputs, TypecheckSearch;

/// Cached verdict for a single mutant key.
@immutable
final class TypecheckCacheEntry {
  const TypecheckCacheEntry({
    required this.source,
    this.error,
    this.equivalent,
  });

  factory TypecheckCacheEntry.fromJson(Map<String, Object?> json) =>
      TypecheckCacheEntry(
        source: json['source']! as String,
        error: json['error'] as String?,
        equivalent: json['equivalent'] as String?,
      );

  final String source;
  final String? error;
  final String? equivalent;

  Map<String, Object?> toJson() => <String, Object?>{
    'source': source,
    if (error != null) 'error': error,
    if (equivalent != null) 'equivalent': equivalent,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TypecheckCacheEntry &&
          other.source == source &&
          other.error == error &&
          other.equivalent == equivalent;

  @override
  int get hashCode => Object.hash(source, error, equivalent);

  @override
  String toString() =>
      'TypecheckCacheEntry(source: $source, error: $error, equivalent: $equivalent)';
}

/// Persisted typecheck cache stored inside a snapshot.
@immutable
final class TypecheckCache {
  TypecheckCache({
    required this.inputs,
    required this.fingerprint,
    required Map<String, TypecheckCacheEntry> results,
  }) : results = Map<String, TypecheckCacheEntry>.unmodifiable(results);

  factory TypecheckCache.fromJson(Map<String, Object?> json) => TypecheckCache(
    inputs: _inputsFromJson(_mapOrThrow(json['inputs'])),
    fingerprint: json['fingerprint']! as String,
    results: <String, TypecheckCacheEntry>{
      for (final entry in _mapOrThrow(json['results']).entries)
        entry.key: TypecheckCacheEntry.fromJson(_mapOrThrow(entry.value)),
    },
  );

  final TypecheckInputs inputs;
  final String fingerprint;
  final Map<String, TypecheckCacheEntry> results;

  Map<String, Object?> toJson() => <String, Object?>{
    'inputs': _inputsToJson(inputs),
    'fingerprint': fingerprint,
    'results': <String, Object?>{
      for (final entry in results.entries) entry.key: entry.value.toJson(),
    },
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TypecheckCache &&
          other.inputs == inputs &&
          other.fingerprint == fingerprint &&
          _mapEquals(other.results, results);

  @override
  int get hashCode => Object.hash(
    inputs,
    fingerprint,
    Object.hashAllUnordered(
      results.entries.map(
        (MapEntry<String, TypecheckCacheEntry> entry) =>
            Object.hash(entry.key, entry.value),
      ),
    ),
  );

  @override
  String toString() =>
      'TypecheckCache(fingerprint: $fingerprint, results: ${results.length})';
}

/// Result of looking up cached type verdicts for the current mutants.
@immutable
final class CachedTypechecks {
  CachedTypechecks({
    required this.valid,
    required Map<String, TypecheckCacheEntry> hits,
    required List<Mutant> missing,
  }) : hits = Map<String, TypecheckCacheEntry>.unmodifiable(hits),
       missing = List<Mutant>.unmodifiable(missing);

  final bool valid;
  final Map<String, TypecheckCacheEntry> hits;
  final List<Mutant> missing;
}

final RegExp _windowsAbsolutePattern = RegExp(r'^[A-Za-z]:[\\/]');

bool _isAbsolutePath(String path) =>
    p.isAbsolute(path) || _windowsAbsolutePattern.hasMatch(path);

String _joinRoot(String root, String file) {
  if (_isAbsolutePath(file)) {
    return p.normalize(file);
  }
  return p.normalize(p.join(root, file));
}

String _content(String file) {
  try {
    return base64Encode(File(file).readAsBytesSync());
  } on FileSystemException {
    return '<missing>';
  }
}

bool _isInternal(String path) => path
    .split(RegExp(r'[\\/]'))
    .any((String part) => part == '.mutator' || part == '.git');

List<Object?> _directoryListing(String root, String directory) {
  final path = _joinRoot(root, directory);
  try {
    final entries = <List<String>>[];
    for (final entity in Directory(path).listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (_isInternal(name)) {
        continue;
      }
      final kind = entity is Directory
          ? 'd'
          : entity is Link
          ? 'l'
          : 'f';
      entries.add(<String>[name, kind]);
    }
    entries.sort((List<String> a, List<String> b) => a[0].compareTo(b[0]));
    return <Object?>[directory, entries];
  } on FileSystemException {
    return <Object?>[directory, '<missing>'];
  }
}

bool _matchesAny(String relative, List<Glob> globs) {
  for (final glob in globs) {
    if (glob.matches(relative)) {
      return true;
    }
  }
  return false;
}

bool _matchesExtensions(String path, List<String>? extensions) {
  if (extensions == null || extensions.isEmpty) {
    return true;
  }
  final name = p.basename(path);
  for (final extension in extensions) {
    if (name.endsWith(extension)) {
      return true;
    }
  }
  return false;
}

List<String> _searchFiles(String root, TypecheckSearch search) {
  final base = _joinRoot(root, search.directory);
  if (FileSystemEntity.typeSync(base) != FileSystemEntityType.directory) {
    return const <String>[];
  }
  final includes = search.includes == null || search.includes!.isEmpty
      ? <Glob>[Glob('**/*', context: p.posix)]
      : <Glob>[
          for (final pattern in search.includes!)
            Glob(pattern, context: p.posix),
        ];
  final excludes = <Glob>[
    for (final pattern in search.excludes ?? const <String>[])
      Glob(pattern, recursive: true, context: p.posix),
  ];
  final found = <String>[];
  void walk(String directory, int level) {
    final entities = Directory(directory).listSync(followLinks: false);
    for (final entity in entities) {
      if (entity is Directory) {
        if (search.depth == null || level < search.depth!) {
          walk(entity.path, level + 1);
        }
        continue;
      }
      if (entity is! File) {
        continue;
      }
      final relative = relativePath(base, entity.path);
      if (!_matchesAny(relative, includes)) {
        continue;
      }
      if (_matchesAny(relative, excludes)) {
        continue;
      }
      if (!_matchesExtensions(entity.path, search.extensions)) {
        continue;
      }
      found.add(entity.path);
    }
  }

  walk(base, 0);
  found.sort();
  return found;
}

Map<String, Object?> _searchToJson(TypecheckSearch search) => <String, Object?>{
  'directory': search.directory,
  if (search.extensions != null) 'extensions': search.extensions,
  if (search.excludes != null) 'excludes': search.excludes,
  if (search.includes != null) 'includes': search.includes,
  if (search.depth != null) 'depth': search.depth,
};

TypecheckSearch _searchFromJson(Map<String, Object?> json) => TypecheckSearch(
  directory: json['directory']! as String,
  extensions: _stringListOrNull(json['extensions']),
  excludes: _stringListOrNull(json['excludes']),
  includes: _stringListOrNull(json['includes']),
  depth: (json['depth'] as num?)?.toInt(),
);

Map<String, Object?> _inputsToJson(TypecheckInputs inputs) => <String, Object?>{
  'files': inputs.files,
  'directories': inputs.directories,
  'directoryChecks': inputs.directoryChecks,
  'searches': <Object?>[
    for (final search in inputs.searches) _searchToJson(search),
  ],
};

TypecheckInputs _inputsFromJson(Map<String, Object?> json) => TypecheckInputs(
  files: _stringList(json['files']),
  directories: _stringList(json['directories']),
  directoryChecks: _stringList(json['directoryChecks']),
  searches: <TypecheckSearch>[
    for (final raw in (json['searches'] as List?) ?? const <Object?>[])
      _searchFromJson(_mapOrThrow(raw)),
  ],
);

List<String> _stringList(Object? value) {
  if (value is! List) {
    return const <String>[];
  }
  return <String>[
    for (final item in value)
      if (item is String) item,
  ];
}

List<String>? _stringListOrNull(Object? value) {
  if (value is! List) {
    return null;
  }
  return _stringList(value);
}

Map<String, Object?> _mapOrThrow(Object? value) {
  final map = _mapOrNull(value);
  if (map == null) {
    throw const FormatException('invalid object');
  }
  return map;
}

Map<String, Object?>? _mapOrNull(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map) {
    final out = <String, Object?>{};
    for (final entry in value.entries) {
      if (entry.key is! String) {
        return null;
      }
      out[entry.key as String] = entry.value;
    }
    return out;
  }
  return null;
}

bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
  if (a.length != b.length) {
    return false;
  }
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
      return false;
    }
  }
  return true;
}

/// Fingerprints all compiler inputs, enumerated directories, existence checks,
/// and replayed compiler searches for [root]. Returns `null` when a search
/// cannot be replayed reliably.
String? typeInputHash(String root, TypecheckInputs inputs) {
  final files = <Object?>[];
  for (final file in inputs.files) {
    files.add(file);
    files.add(_content(_joinRoot(root, file)));
  }

  final directories = <Object?>[];
  for (final directory in inputs.directories) {
    if (_isInternal(directory)) {
      continue;
    }
    directories.add(_directoryListing(root, directory));
  }

  final directoryChecks = <Object?>[];
  for (final directory in inputs.directoryChecks) {
    directoryChecks.add(<Object?>[
      directory,
      FileSystemEntity.isDirectorySync(_joinRoot(root, directory)),
    ]);
  }

  final searches = <Object?>[];
  if (inputs.searches.isNotEmpty) {
    try {
      for (final search in inputs.searches) {
        final found = _searchFiles(root, search);
        final relativeFound = <String>[
          for (final file in found) relativePath(root, file),
        ]..sort();
        searches.add(<Object?>[
          jsonEncode(_searchToJson(search)),
          ...relativeFound,
        ]);
      }
    } on Object {
      return null;
    }
  }

  return hash(
    jsonEncode(<Object?>[files, directories, directoryChecks, searches]),
  );
}

/// Converts absolute [inputs] to root-relative, sorted, deduplicated inputs
/// that remain valid across checkouts.
TypecheckInputs portableTypeInputs(String root, List<TypecheckInputs> inputs) {
  String relativize(String path) {
    if (_isAbsolutePath(path)) {
      return relativePath(root, path);
    }
    return p.posix.normalize(toPosixPath(path));
  }

  final files = <String>{};
  final directories = <String>{};
  final directoryChecks = <String>{};
  final searches = <String, TypecheckSearch>{};
  for (final input in inputs) {
    for (final file in input.files) {
      files.add(relativize(file));
    }
    for (final directory in input.directories) {
      directories.add(relativize(directory));
    }
    for (final directory in input.directoryChecks) {
      directoryChecks.add(relativize(directory));
    }
    for (final search in input.searches) {
      final portable = TypecheckSearch(
        directory: relativize(search.directory),
        extensions: search.extensions,
        excludes: search.excludes,
        includes: search.includes,
        depth: search.depth,
      );
      searches[jsonEncode(_searchToJson(portable))] = portable;
    }
  }
  return TypecheckInputs(
    files: files.toList()..sort(),
    directories: directories.toList()..sort(),
    directoryChecks: directoryChecks.toList()..sort(),
    searches: searches.values.toList(),
  );
}

/// Returns cached verdicts for the mutants whose source content still matches,
/// and the remaining mutants that must be re-checked.
CachedTypechecks cachedTypechecks(
  String root,
  TypecheckCache? previous,
  List<Mutant> mutants,
) {
  final valid =
      previous != null &&
      previous.fingerprint == typeInputHash(root, previous.inputs);
  final hits = <String, TypecheckCacheEntry>{};
  if (valid) {
    final sources = <String, String>{};
    for (final mutant in mutants) {
      final source =
          sources[mutant.file] ?? hash(_content(_joinRoot(root, mutant.file)));
      sources[mutant.file] = source;
      final result = previous.results[mutant.key];
      if (result != null && result.source == source) {
        hits[mutant.key] = result;
      }
    }
  }
  return CachedTypechecks(
    valid: valid,
    hits: hits,
    missing: <Mutant>[
      for (final mutant in mutants)
        if (!hits.containsKey(mutant.key)) mutant,
    ],
  );
}

/// Stores verdicts for [mutants], preserving [previous] results for overall
/// cache merging when supplied.
TypecheckCache? storeTypechecks(
  String root,
  List<TypecheckInputs> inputs,
  List<Mutant> mutants,
  Map<String, String> errors,
  Map<String, String> equivalent, [
  TypecheckCache? previous,
]) {
  final validPrevious =
      previous != null &&
      previous.fingerprint == typeInputHash(root, previous.inputs);
  final portable = portableTypeInputs(root, <TypecheckInputs>[
    if (validPrevious) previous.inputs,
    ...inputs,
  ]);
  final results = <String, TypecheckCacheEntry>{
    if (validPrevious) ...previous.results,
  };
  final sources = <String, String>{};
  for (final mutant in mutants) {
    final source =
        sources[mutant.file] ?? hash(_content(_joinRoot(root, mutant.file)));
    sources[mutant.file] = source;
    results[mutant.key] = TypecheckCacheEntry(
      source: source,
      error: errors[mutant.key],
      equivalent: equivalent[mutant.key],
    );
  }
  final fingerprint = typeInputHash(root, portable);
  if (fingerprint == null) {
    return null;
  }
  return TypecheckCache(
    inputs: portable,
    fingerprint: fingerprint,
    results: results,
  );
}
