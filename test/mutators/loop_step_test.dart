import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:mutator_dart/src/mutators/loop_step.dart';
import 'package:test/test.dart';

void main() {
  group('loopStepHelpers', () {
    test('recognizes a simple var counter and helper call update', () {
      const source = '''
int increment() => 1;
void work() {
  for (var i = 0; i < limit; i += increment()) { total += i; }
}
''';
      final unit = parseString(content: source).unit;
      final helpers = loopStepHelpers(unit);
      expect(helpers, hasLength(1));
      final helper = helpers.keys.single;
      expect(
        source.substring(helper.offset, helper.end),
        'int increment() => 1;',
      );
    });

    test('resolves a single use in its lexical scope', () {
      const loop = 'for(var i=0;i<limit;i+=step()){}';
      const source =
          'int step()=>1; void f(int limit){$loop} void g(){int step()=>0;}';
      final helper = loopStepHelpers(parseString(content: source).unit)
          .keys
          .single;
      expect(helper.offset, 0);
      for (final extra in [loop, 'step();', 'final callback = step;']) {
        expect(
          loopStepHelpers(
            parseString(
              content: 'int step()=>1; void f(int limit){$loop $extra}',
            ).unit,
          ),
          isEmpty,
        );
      }
    });

    test('recognizes a local function expression as the helper', () {
      const source = '''
void work(int limit) {
  final increment = () => 1;
  for (var i = 0; i < limit; i += increment()) {}
}
''';
      expect(loopStepHelpers(parseString(content: source).unit), hasLength(1));
    });

    test('does not inspect nested function bodies as loop body effects', () {
      const source = '''
int increment() => 1;
void work(int limit) {
  for (var i = 0; i < limit; i += increment()) {
    void nested() { i++; }
    final callback = () { i++; };
    nested;
    callback;
  }
}
''';
      expect(loopStepHelpers(parseString(content: source).unit), hasLength(1));
    });

    test('rejects every shape outside the conservative loop contract', () {
      const invalidLoops = <String>[
        'for (var i = 1; i < limit; i += increment()) {}',
        'for (var i = -1; i < limit; i += increment()) {}',
        'for (var i = 0; limit; i += increment()) {}',
        'for (var i = 0; bound() < limit; i += increment()) {}',
        'for (var i = 0; limit < i; i += increment()) {}',
        'for (var i = 0; i <= limit; i += increment()) {}',
        'for (var i = 0; i < limit.length; i += increment()) {}',
        'for (var i = 0; i < i; i += increment()) {}',
        'for (var i = 0; i < limit; i++) {}',
        'for (var i = 0; i < limit; i = increment()) {}',
        'for (var i = 0; i < limit; i -= increment()) {}',
        'for (var i = 0; i < limit; j += increment()) {}',
        'for (var i = 0; i < limit; holder.index += increment()) {}',
        'for (var i = 0; i < limit; i += helper.increment()) {}',
        'for (var i = 0; i < limit; i += 1) {}',
        'for (var i = 0; i < limit; i += missingHelper()) {}',
        'for (var i = initial; i < limit; i += increment()) {}',
        'for (var i = 0, j = 0; i < limit; i += increment()) {}',
        'for (var i = 0; i < limit; i += increment(), i += increment()) {}',
        'for (var i = 0; i < limit; i += increment()) { i++; }',
        'for (var i = 0; i < limit; i += increment()) { limit--; }',
        'for (var i = 0; i < limit; i += increment()) { break; }',
        'for (var i = 0; i < limit; i += increment()) { continue; }',
        'for (var i = 0; i < limit; i += increment()) { return; }',
        'for (var i = 0; i < limit; i += increment()) { throw error; }',
        'for (var i = 0; i < limit; i += increment()) { values[i]; }',
        'for (var i = 0; i < limit; i += increment()) { values.length; }',
        'for (var i = 0; i < limit; i += increment()) { touch(); }',
        'for (var i = 0; i < limit; i += increment()) { callback(); }',
        'for (var i = 0; i < limit; i += increment()) { final item = Item(); }',
        'for (var i = 0; i < limit; i += increment()) { final xs = [...values]; }',
        'for (var i = 0; i < limit; i += increment()) { for (final x in values) {} }',
        'for (var i = 0; i < limit; i += increment()) { await wait(); }',
      ];
      for (final loop in invalidLoops) {
        final source =
            '''
int increment() => 1;
void work(int limit, Object error, List<int> values) {
  $loop
}
''';
        expect(
          loopStepHelpers(
            parseString(content: source, throwIfDiagnostics: false).unit,
          ),
          isEmpty,
          reason: loop,
        );
      }
      const generator = '''
int increment() => 1;
Iterable<int> work(int limit) sync* {
  for (var i = 0; i < limit; i += increment()) { yield 1; }
}
''';
      expect(loopStepHelpers(parseString(content: generator).unit), isEmpty);
    });

    test('rejects loops with direct counter changes or side effects', () {
      const source = '''
int increment() => 1;
void work() {
  for (var i = 0; i < limit; i += increment()) { i++; }
  for (var j = 0; j < limit; j += increment()) { touch(); }
}
''';
      expect(loopStepHelpers(parseString(content: source).unit), isEmpty);
    });

    test('does not classify for-in loops', () {
      const source = 'void f(List<int> xs) { for (var x in xs) { use(x); } }';
      expect(loopStepHelpers(parseString(content: source).unit), isEmpty);
    });
  });
}
