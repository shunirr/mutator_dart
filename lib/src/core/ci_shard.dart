// Deterministic CI sharding (INDEX/COUNT) for mutant keys.

import 'package:meta/meta.dart';

import 'hash.dart';

/// Maximum safe integer (2^53 - 1) matching JavaScript `Number.MAX_SAFE_INTEGER`.
const int maxSafeShardInt = 9007199254740991;

const String _shardErrorMessage =
    'shard must be INDEX/COUNT with integers 1 <= INDEX <= COUNT';

final RegExp _shardPattern = RegExp(r'^[1-9]\d*/[1-9]\d*$');

/// One-based partition of mutant keys, independent of coverage, timing and
/// cached verdicts.
@immutable
final class Shard {
  const Shard({required this.index, required this.total});

  final int index;
  final int total;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Shard && other.index == index && other.total == total;

  @override
  int get hashCode => Object.hash(index, total);

  @override
  String toString() => 'Shard(index: $index, total: $total)';
}

/// Validates [shard] bounds (`1 <= index <= total <= maxSafeShardInt`).
// mutator-critical
Shard validateShard(Shard shard) {
  if (shard.index < 1 ||
      shard.index > shard.total ||
      shard.total > maxSafeShardInt) {
    throw RangeError(_shardErrorMessage);
  }
  return shard;
}

/// Parses a one-based `INDEX/COUNT` shard specification.
// mutator-critical
Shard parseShard(String value) {
  if (!_shardPattern.hasMatch(value)) {
    throw RangeError(_shardErrorMessage);
  }
  final parts = value.split('/');
  final index = int.tryParse(parts[0]);
  final total = int.tryParse(parts[1]);
  if (index == null || total == null) {
    throw RangeError(_shardErrorMessage);
  }
  return validateShard(Shard(index: index, total: total));
}

/// Returns the canonical shard name `shard-<index>-of-<total>`.
String shardName(Shard shard) => 'shard-${shard.index}-of-${shard.total}';

/// Returns whether [shard] owns mutant [key].
// mutator-critical
bool ownsMutant(String key, Shard shard) =>
    cyrb53Int(key) % shard.total == shard.index - 1;
