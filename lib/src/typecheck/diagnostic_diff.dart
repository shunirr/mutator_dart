// Multiset diagnostic diffing and mutant-checking driver.
// Port of packages/typecheck/src/diff.ts with exception-safe overlay restoration.

import 'package:meta/meta.dart';

import '../core/types.dart';

/// Minimal mutant representation needed by static type checking and equivalence proofs.
@immutable
final class TypecheckMutant {
  const TypecheckMutant({
    required this.key,
    required this.file,
    required this.range,
    required this.replacement,
  });

  /// Adapts a full [Mutant] into a [TypecheckMutant], optionally overriding [file]
  /// with an absolute path.
  factory TypecheckMutant.fromMutant(Mutant mutant, {String? file}) =>
      TypecheckMutant(
        key: mutant.key,
        file: file ?? mutant.file,
        range: mutant.range,
        replacement: mutant.replacement,
      );

  final String key;

  /// Absolute path of the mutated source file.
  final String file;
  final Range range;
  final String replacement;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TypecheckMutant &&
          other.key == key &&
          other.file == file &&
          other.range == range &&
          other.replacement == replacement;

  @override
  int get hashCode => Object.hash(key, file, range, replacement);

  @override
  String toString() => 'TypecheckMutant(key: $key, file: $file, range: $range)';
}

/// Applies [mutant]'s single span replacement to [source].
String applyTypecheckMutant(String source, TypecheckMutant mutant) => source
    .replaceRange(mutant.range.start, mutant.range.end, mutant.replacement);

/// Returns the first diagnostic in [current] that [baseline] does not account for
/// using exact multiset difference.
///
/// If diagnostic `e` appears `k` times in [baseline] and `k + 1` times in
/// [current], the `(k + 1)`-th occurrence is reported as new.
String? firstNewError(Iterable<String> baseline, Iterable<String> current) {
  final remaining = <String, int>{};
  for (final diagnostic in baseline) {
    remaining[diagnostic] = (remaining[diagnostic] ?? 0) + 1;
  }
  for (final diagnostic in current) {
    final count = remaining[diagnostic] ?? 0;
    if (count == 0) {
      return diagnostic;
    }
    remaining[diagnostic] = count - 1;
  }
  return null;
}

/// Synchronous driver: for each mutant, swaps its file text, collects diagnostics,
/// compares against the original file baseline with [firstNewError], and always
/// restores the active file (including when [read] or [diagnose] throws).
Map<String, String> checkEach(
  Iterable<TypecheckMutant> mutants,
  String Function(String file) read,
  List<String> Function(String file, String? text) diagnose, {
  String Function(String file)? canonicalize,
}) {
  final result = <String, String>{};
  final baseline = <String, List<String>>{};
  String? active;

  void clearActive() {
    final current = active;
    if (current != null) {
      active = null;
      diagnose(current, null);
    }
  }

  try {
    for (final mutant in mutants) {
      final file = canonicalize == null
          ? mutant.file
          : canonicalize(mutant.file);
      var before = baseline[file];
      if (before == null) {
        clearActive();
        before = diagnose(file, null);
        baseline[file] = before;
      }
      if (active != file) {
        clearActive();
      }
      active = file;
      final mutatedText = applyTypecheckMutant(read(file), mutant);
      final error = firstNewError(before, diagnose(file, mutatedText));
      if (error != null) {
        result[mutant.key] = error;
      }
    }
  } finally {
    clearActive();
  }
  return result;
}

/// Asynchronous driver mirroring [checkEach] for async analyzers such as
/// `package:analyzer`. Always restores the active overlay on normal return or
/// exception unwind.
Future<Map<String, String>> checkEachAsync(
  Iterable<TypecheckMutant> mutants,
  String Function(String file) read,
  Future<List<String>> Function(String file, String? text) diagnose, {
  String Function(String file)? canonicalize,
}) async {
  final result = <String, String>{};
  final baseline = <String, List<String>>{};
  String? active;

  Future<void> clearActive() async {
    final current = active;
    if (current != null) {
      active = null;
      await diagnose(current, null);
    }
  }

  try {
    for (final mutant in mutants) {
      final file = canonicalize == null
          ? mutant.file
          : canonicalize(mutant.file);
      var before = baseline[file];
      if (before == null) {
        await clearActive();
        before = await diagnose(file, null);
        baseline[file] = before;
      }
      if (active != file) {
        await clearActive();
      }
      active = file;
      final mutatedText = applyTypecheckMutant(read(file), mutant);
      final error = firstNewError(before, await diagnose(file, mutatedText));
      if (error != null) {
        result[mutant.key] = error;
      }
    }
  } finally {
    await clearActive();
  }
  return result;
}
