// Hashing primitives: exact cyrb53 (JS parity) and SHA-256 helpers.

import 'dart:convert';

import 'package:crypto/crypto.dart';

const int _mask32 = 0xFFFFFFFF;

int _imul32(int a, int b) => ((a & _mask32) * (b & _mask32)) & _mask32;

// mutator-critical
/// Fast non-cryptographic 53-bit string hash encoded in lowercase base-36.
///
/// Bit-for-bit compatible with upstream `packages/test-impact/src/hash.ts`:
/// iterates UTF-16 code units with 32-bit `Math.imul` overflow semantics.
String cyrb53(String input, {int seed = 0}) =>
    cyrb53Int(input, seed: seed).toRadixString(36);

/// Numeric value of [cyrb53] before base-36 encoding.
int cyrb53Int(String input, {int seed = 0}) {
  var h1 = (0xdeadbeef ^ seed) & _mask32;
  var h2 = (0x41c6ce57 ^ seed) & _mask32;
  for (var i = 0; i < input.length; i++) {
    final ch = input.codeUnitAt(i);
    h1 = _imul32(h1 ^ ch, 2654435761);
    h2 = _imul32(h2 ^ ch, 1597334677);
  }
  h1 =
      _imul32(h1 ^ (h1 >>> 16), 2246822507) ^
      _imul32(h2 ^ (h2 >>> 13), 3266489909);
  h2 =
      _imul32(h2 ^ (h2 >>> 16), 2246822507) ^
      _imul32(h1 ^ (h1 >>> 13), 3266489909);
  return 4294967296 * (2097151 & h2) + h1;
}

/// Alias matching upstream `hash(input, seed)` export name.
String hash(String input, {int seed = 0}) => cyrb53(input, seed: seed);

/// Lowercase hexadecimal SHA-256 digest of a UTF-8 encoded string.
String sha256Hex(String input) => sha256.convert(utf8.encode(input)).toString();

/// Lowercase hexadecimal SHA-256 digest of raw bytes.
String sha256BytesHex(List<int> bytes) => sha256.convert(bytes).toString();
