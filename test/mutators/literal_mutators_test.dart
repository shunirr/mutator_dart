import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/mutators/registry.dart';
import 'package:test/test.dart';

List<String> replacements(String source, String name, {bool optIn = true}) =>
    collectCandidates(
      parseString(content: source).unit,
      source,
      includeOptIn: optIn,
    ).where((candidate) => candidate.mutator == name).map((candidate) {
      final range = candidate.range;
      return source.replaceRange(range.start, range.end, candidate.replacement);
    }).toList();

void main() {
  group('ArrayDeclaration and ArrayElement', () {
    test('empties lists and adds one placeholder to empty lists', () {
      expect(replacements('var xs = [1, 2];', 'ArrayDeclaration'), <String>[
        'var xs = [];',
      ]);
      expect(replacements('var xs = <int>[];', 'ArrayDeclaration'), <String>[
        'var xs = <int>["Stryker was here!"];',
      ]);
      expect(
        replacements('var xs = List<int>.empty();', 'ArrayDeclaration'),
        <String>['var xs = List<int>.filled(1, "Stryker was here!");'],
      );
      expect(
        replacements('var xs = List<int>.filled(3, 0);', 'ArrayDeclaration'),
        <String>['var xs = List<int>.empty();'],
      );
    });

    test('opt-in removal drops one entry and is capped', () {
      expect(replacements('var xs = [1, 2, 3];', 'ArrayElement'), <String>[
        'var xs = [2, 3];',
        'var xs = [1, 3];',
        'var xs = [1, 2];',
      ]);
      expect(
        replacements('var xs = [1, 2];', 'ArrayElement', optIn: false),
        isEmpty,
      );
      final many = List<int>.generate(17, (i) => i).join(', ');
      expect(replacements('var xs = [$many];', 'ArrayElement'), isEmpty);
      final limit = List<int>.generate(16, (i) => i).join(', ');
      expect(replacements('var xs = [$limit];', 'ArrayElement'), hasLength(16));
    });
  });

  group('ObjectLiteral and ObjectProperty', () {
    test('empties maps and removes one property at a time', () {
      expect(
        replacements('var map = {"a": 1, "b": 2};', 'ObjectLiteral'),
        <String>['var map = {};'],
      );
      expect(
        replacements('var map = {"a": 1, "b": 2};', 'ObjectProperty'),
        <String>['var map = {"b": 2};', 'var map = {"a": 1};'],
      );
    });

    test('does not remove too many properties', () {
      final entries = List<String>.generate(17, (i) => '"k$i": $i').join(', ');
      expect(replacements('var map = {$entries};', 'ObjectProperty'), isEmpty);
      final limit = List<String>.generate(16, (i) => '"k$i": $i').join(', ');
      expect(
        replacements('var map = {$limit};', 'ObjectProperty'),
        hasLength(16),
      );
      expect(replacements('var set = <int>{1, 2};', 'ObjectLiteral'), <String>[
        'var set = <int>{};',
      ]);
    });
  });

  group('StringLiteral', () {
    test('empties non-empty strings and fills empty strings', () {
      expect(replacements("var a = 'value';", 'StringLiteral'), <String>[
        "var a = '';",
      ]);
      expect(replacements('var a = "";', 'StringLiteral'), <String>[
        'var a = "Stryker was here!";',
      ]);
      expect(replacements("var a = r'raw\\text';", 'StringLiteral'), <String>[
        "var a = '';",
      ]);
      expect(replacements('var a = r"";', 'StringLiteral'), <String>[
        'var a = "Stryker was here!";',
      ]);
      expect(replacements('var a = "${r'${x}'}";', 'StringLiteral'), <String>[
        'var a = "";',
      ]);
    });

    test('excludes directive URIs and annotations', () {
      const source =
          "import 'package:foo/foo.dart';\n@Deprecated('old')\nclass C {}";
      expect(replacements(source, 'StringLiteral'), isEmpty);
    });
  });

  group('Regex and RegexFlag', () {
    test('mutates RegExp patterns and explicit Dart flags', () {
      const source =
          r'''final r = RegExp(r'^abc$', caseSensitive: false, multiLine: true);''';
      final patterns = replacements(source, 'Regex');
      expect(patterns, <String>[
        r'final r = RegExp("abc\$", caseSensitive: false, multiLine: true);',
        'final r = RegExp("^abc", caseSensitive: false, multiLine: true);',
      ]);
      expect(replacements(source, 'RegexFlag'), <String>[
        r"final r = RegExp(r'^abc$', caseSensitive: true, multiLine: true);",
        r"final r = RegExp(r'^abc$', caseSensitive: false, multiLine: false);",
      ]);
      const allFlags =
          'var r = RegExp("x", caseSensitive: true, multiLine: false, unicode: false, dotAll: false);';
      expect(replacements(allFlags, 'RegexFlag'), <String>[
        'var r = RegExp("x", caseSensitive: false, multiLine: false, unicode: false, dotAll: false);',
        'var r = RegExp("x", caseSensitive: true, multiLine: true, unicode: false, dotAll: false);',
        'var r = RegExp("x", caseSensitive: true, multiLine: false, unicode: true, dotAll: false);',
        'var r = RegExp("x", caseSensitive: true, multiLine: false, unicode: false, dotAll: true);',
      ]);
      const trueFlags =
          'var r = RegExp(r"[a]+", caseSensitive: false, multiLine: true, unicode: true, dotAll: true);';
      expect(replacements(trueFlags, 'RegexFlag'), hasLength(4));
      expect(replacements('var r = new RegExp(r"[a]+");', 'Regex'), isNotEmpty);
      expect(replacements("var r = RegExp('^');", 'Regex'), isEmpty);
      expect(
        replacements(r"var r = RegExp(r'\w+', unicode: useUnicode);", 'Regex'),
        isNotEmpty,
      );
    });

    test('leaves non-RegExp strings alone', () {
      expect(replacements("final text = '\\d+';", 'Regex'), isEmpty);
      expect(replacements("final r = RegExp('plain');", 'Regex'), isEmpty);
      expect(replacements("final r = RegExp(pattern: 'x');", 'Regex'), isEmpty);
      expect(replacements(r"final r = RegExp('$value');", 'Regex'), isEmpty);
    });
  });
}
