// Small, dependency-free regex pattern mutator (a subset of weapon-regex level 1)
// plus single-match detection for RegexFlag `g` removal.
//
// The pattern is tokenized just enough to know which characters are anchors,
// quantifiers, predefined classes, and character classes; escapes and the inside
// of character classes are never edited (except for the class negation itself).

import 'dart:math' as math;

const Map<String, String> _predefined = <String, String>{
  'd': 'D',
  'D': 'd',
  'w': 'W',
  'W': 'w',
  's': 'S',
  'S': 's',
};

final RegExp _braceQuantifier = RegExp(r'^\{(\d+)(,(\d*))?\}');
final RegExp _lookaroundPrefix = RegExp(r'^\(\?<?[=!]');
final RegExp _trailingDollar = RegExp(r'(\\*)\$$');

final class _Edit {
  const _Edit(this.start, this.end, this.text);

  final int start;
  final int end;
  final String text;
}

List<_Edit> _collectEdits(String pattern, String flags) {
  final edits = <_Edit>[];
  final unicodeSets = flags.contains('v');
  final n = pattern.length;
  // Whether the previous token can take a quantifier.
  var atom = false;
  var i = 0;

  void skipTo(String close) {
    final end = pattern.indexOf(close, i);
    i = end < 0 ? n : end + 1;
  }

  while (i < n) {
    final c = pattern[i];
    if (c == r'\') {
      final start = i;
      final next = i + 1 < n ? pattern[i + 1] : null;
      i += 2;
      if (next != null &&
          'pPku'.contains(next) &&
          i < n &&
          (pattern[i] == '{' || pattern[i] == '<')) {
        skipTo(pattern[i] == '{' ? '}' : '>');
      } else if (next != null && _predefined.containsKey(next)) {
        edits.add(_Edit(start + 1, start + 2, _predefined[next]!));
      }
      atom = true;
      continue;
    }
    if (c == '[') {
      final start = i;
      i++;
      final negated = i < n && pattern[i] == '^';
      var depth = 1;
      while (i < n && depth > 0) {
        final ch = pattern[i];
        if (ch == r'\') {
          i += 2;
          continue;
        }
        if (ch == '[' && unicodeSets) {
          depth++;
        } else if (ch == ']') {
          depth--;
        }
        i++;
      }
      edits.add(
        negated
            ? _Edit(start + 1, start + 2, '')
            : _Edit(start + 1, start + 1, '^'),
      );
      atom = true;
      continue;
    }
    if (c == '(') {
      i++;
      if (i < n && pattern[i] == '?') {
        i++;
        if (i < n) {
          final kind = pattern[i];
          if (kind == '<' &&
              (i + 1 >= n ||
                  (pattern[i + 1] != '=' && pattern[i + 1] != '!'))) {
            skipTo('>');
          } else if (kind == '<') {
            i += 2;
          } else if (kind == ':' || kind == '=' || kind == '!') {
            i++;
          } else {
            // Modifiers such as `(?i:...)`.
            skipTo(':');
          }
        }
      }
      atom = false;
      continue;
    }
    if (c == ')') {
      i++;
      atom = true;
      continue;
    }
    if (c == '^' || c == r'$') {
      edits.add(_Edit(i, i + 1, ''));
      i++;
      atom = false;
      continue;
    }
    if (c == '|') {
      i++;
      atom = false;
      continue;
    }
    if (c == '*' || c == '+' || c == '?') {
      final start = i;
      i++;
      if (i < n && pattern[i] == '?') {
        i++;
      }
      if (atom) {
        edits.add(_Edit(start, i, ''));
      }
      atom = false;
      continue;
    }
    if (c == '{') {
      final m = _braceQuantifier.firstMatch(pattern.substring(i));
      if (m != null && atom) {
        if (m.group(2) != null) {
          edits.add(_Edit(i, i + m.group(0)!.length, '{${m.group(1)}}'));
        }
        i += m.group(0)!.length;
        if (i < n && pattern[i] == '?') {
          i++;
        }
        atom = false;
        continue;
      }
    }
    i++;
    atom = true;
  }
  return edits;
}

RegExp _compileRegExp(String pattern, String flags) => RegExp(
  pattern,
  multiLine: flags.contains('m'),
  caseSensitive: !flags.contains('i'),
  unicode: flags.contains('u') || flags.contains('v'),
  dotAll: flags.contains('s'),
);

/// Returns whether [pattern] compiles with Dart's [RegExp] under [flags].
bool isValidRegExp(String pattern, [String flags = '']) {
  try {
    _compileRegExp(pattern, flags);
    return true;
  } on FormatException {
    return false;
  }
}

/// Mutated variants of [pattern]; every result compiles under Dart's [RegExp]
/// with [flags], differs from [pattern], and is unique.
List<String> regexMutations(String pattern, [String flags = '']) {
  final out = <String>[];
  final seen = <String>{};
  for (final edit in _collectEdits(pattern, flags)) {
    final mutated =
        pattern.substring(0, edit.start) +
        edit.text +
        pattern.substring(edit.end);
    if (mutated == pattern ||
        seen.contains(mutated) ||
        !isValidRegExp(mutated, flags)) {
      continue;
    }
    seen.add(mutated);
    out.add(mutated);
  }
  return out;
}

/// Whether [pattern] can match at most once in a string: anchored at the start
/// or the end, without the `m` flag and without a top-level alternative
/// (`/^-+|-+$/` matches at both ends).
bool singleMatch(String pattern, [String flags = '']) {
  if (flags.contains('m')) {
    return false;
  }
  var depth = 0;
  var inClass = false;
  // Assertions (\b, \B, lookarounds) outside a character class: they can allow
  // an empty match in context that '' alone does not show. Inside a class
  // `[\b]` is a backspace, not an assertion.
  var assertion = false;
  final n = pattern.length;
  for (var i = 0; i < n; i++) {
    final c = pattern[i];
    if (c == r'\') {
      if (!inClass &&
          i + 1 < n &&
          (pattern[i + 1] == 'b' || pattern[i + 1] == 'B')) {
        assertion = true;
      }
      i++;
      continue;
    }
    if (inClass) {
      if (c == ']') {
        inClass = false;
      }
      continue;
    }
    if (c == '[') {
      inClass = true;
    } else if (c == '(') {
      depth++;
      final sliceEnd = math.min(i + 4, n);
      if (_lookaroundPrefix.hasMatch(pattern.substring(i, sliceEnd))) {
        assertion = true;
      }
    } else if (c == ')') {
      depth--;
    } else if (c == '|' && depth == 0) {
      return false;
    }
  }
  // `^` without `m` matches at index 0 only. An end `$` must not be escaped
  // (an odd number of backslashes before it escapes it), and the pattern must
  // not match empty: `/a*$/g` matches the trailing run and then '' at the end.
  if (pattern.startsWith('^')) {
    return true;
  }
  final trailing = _trailingDollar.firstMatch(pattern);
  if (trailing == null || trailing.group(1)!.length.isOdd || assertion) {
    return false;
  }
  try {
    return !_compileRegExp(pattern, flags.replaceAll('g', '')).hasMatch('');
  } on FormatException {
    return false;
  }
}
