import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:mutator_dart/src/instrument/instrument.dart';
import 'package:test/test.dart';

bool get _mutationSwitching =>
    (Platform.environment['MUTATOR_ACTIVE'] ?? '').isNotEmpty;

const List<String> _oracleCases = <String>[
  'int oracle00() => 8 + 3;',
  'int oracle01() => 9 - 4;',
  'int oracle02() => 3 * 4;',
  'double oracle03() => 8 / 2;',
  'int oracle04() => 11 % 4;',
  'int oracle05() => 1 + (2 * (3 - 1));',
  'int oracle06() => -(2 + 3);',
  'int oracle07() => (8 ~/ 2) + 1;',
  'bool oracle08() => 2 == 2;',
  'bool oracle09() => 3 > 1;',
  'bool oracle10() => !false;',
  'bool oracle11() => false && (1 == 1);',
  'bool oracle12() => true || (1 == 0);',
  'int oracle13() { int? value; return value == null ? 3 : value; }',
  'int oracle14() { var sum = 0; for (var i = 0; i < 3; i++) { sum += i; } return sum; }',
  'int oracle15() { var value = 0; while (value < 3) { value++; } return value; }',
  'int oracle16() { var value = 0; do { value++; } while (value < 2); return value; }',
  'int oracle17() { var count = 0; outer: for (var i = 0; i < 4; i++) { for (var j = 0; j < 4; j++) { count++; if (count == 3) break outer; } } return count; }',
  'int oracle18() { var count = 0; for (var i = 0; i < 4; i++) { if (i == 2) continue; count += i; } return count; }',
  'Future<int> oracle19() async { await Future<void>.value(); return 2 + 3; }',
  'Future<int> oracle20() async => await Future<int>.value(4) + 1;',
  'Future<int> oracle21() async { return await Future<int>.value(1) + await Future<int>.value(2); }',
  'int oracle22() { final add = (int value) => value + 1; return add(2); }',
  'int oracle23() { var base = 2; final add = (int value) => base + value; return add(3); }',
  'bool oracle24() { final invert = (bool value) => !value; return invert(false); }',
  'int oracle25() => OracleChild().value() + 2;',
  'int oracle26() { dynamic value = null; final length = value?.length; return length == null ? 0 : length; }',
  'int oracle27() { dynamic value = "abc"; final length = value?.length; return length == null ? 0 : length; }',
  'int oracle28() { dynamic value = null; final first = value?[0]; return first == null ? 9 : first; }',
  'int oracle29() { final buffer = StringBuffer(); buffer..write("a")..write("b"); return buffer.toString().length + 1; }',
  'int oracle30() { dynamic list = []; list..add(1)..add(2); return list.length; }',
  'int oracle31() { final set = <int>{}; set..add(1)..add(2); return set.length; }',
  r'int oracle32() { final pair = (1, 2); return pair.$1 + pair.$2; }',
  'int oracle33() { final pair = (left: 2, right: 3); return pair.left + pair.right; }',
  'int oracle34() { final (left, right) = (2, 3); return left + right; }',
  'int oracle35() { final value = 0; return switch (value) { 0 => 1, _ => 2 } + 1; }',
  'bool oracle36() { final value = 0; return switch (value) { 0 => true, _ => false }; }',
  'int oracle37() { final value = 2; return switch (value) { 1 => 2, 2 => 3, _ => 4 }; }',
  'int oracle38() { try { return 2 + 3; } finally {} }',
  'int oracle39() { try { throw StateError("x"); } catch (_) { return 4; } }',
  'int oracle40() { var value = 1; try { value += 2; } catch (_) { value = 0; } finally { value += 1; } return value; }',
  'int oracle41() { try { return int.parse("bad"); } on FormatException { return 4; } }',
  'int oracle42() { const value = 1 + 2; return value; }',
  'int oracle43() { final value = const <int>[1 + 2]; return value[0]; }',
  'int oracle44() { const value = <int>[1, 2]; return value[0] + 1; }',
  'int oracle45() { final value = const <String>{"a", "b"}; return value.length; }',
  'int oracle46() { final dynamic values = [1, 2]; return values.length; }',
  'int oracle47() => "ab".length + 2;',
  'int oracle48() { final dynamic values = {"a": 1}; return (values["a"] as int) + 1; }',
  'int oracle49() { var total = 0; for (var i = 0; i < 2; i++) { for (var j = 0; j < 2; j++) { total += i + j; } } return total; }',
  'int oracle50() { var value = 0; outer: while (value < 5) { value++; if (value == 3) break outer; } return value; }',
  'Future<int> oracle51() async { var value = 1; try { value += await Future<int>.value(2); } finally { value += 1; } return value; }',
  r'bool oracle52() => (const (true, 42)).$1;',
  'bool oracle53() => (const (flag: true,)).flag;',
  r'bool oracle54() => (const (const (true, 42), 7)).$1.$1;',
  "int oracle55() => ('a' 'b').length;",
];

const Set<String> _enabled = <String>{
  'ArithmeticOperator',
  'ArrayDeclaration',
  'BooleanLiteral',
  'ConditionalExpression',
  'EqualityOperator',
  'FnValue',
  'LogicalOperator',
  'ObjectLiteral',
  'OptionalChaining',
  'StringLiteral',
  'UnaryOperator',
};

void main() {
  if (_mutationSwitching) {
    test(
      'skipped during self-hosted mutation run',
      () {},
      skip: 'heavy subprocess test',
    );
    return;
  }
  test('mutation switching oracle: Dart behavior cases', () async {
    final dynamicCases = _oracleCases
        .map(
          (String code) => code
              .replaceFirst('Future<int> oracle', 'Future<dynamic> oracle')
              .replaceFirst(RegExp(r'^(int|bool) oracle'), 'dynamic oracle'),
        )
        .join('\n');
    final source =
        '''
import 'dart:async';
import 'dart:convert';
class OracleBase { int value() => 4; }
class OracleChild extends OracleBase {
  @override
  int value() => super.value() + 1;
}
$dynamicCases
''';
    final parsed = parseString(content: source);
    final functions = parsed.unit.declarations
        .whereType<FunctionDeclaration>()
        .where(
          (FunctionDeclaration node) => node.name.lexeme.startsWith('oracle'),
        )
        .toList(growable: false);
    expect(functions.length, _oracleCases.length);
    final ranges = functions
        .map(
          (FunctionDeclaration node) =>
              Range(start: node.offset, end: node.end),
        )
        .toList(growable: false);
    final result = instrument(
      'oracle.dart',
      source,
      InstrumentOptions(ranges: ranges, enabledMutators: _enabled.toList()),
    );
    expect(parseString(content: result.code).errors, isEmpty);
    final placed = result.mutants
        .where((Mutant mutant) => mutant.ignored == null)
        .toList(growable: false);
    expect(placed, isNotEmpty);

    expect(
      placed
          .where(
            (m) => m.scope.id == 'oracle55' && m.mutator == 'StringLiteral',
          )
          .map((m) => m.original),
      unorderedEquals(["'a' 'b'", "'a'", "'b'"]),
    );

    final directFunctions = <String>[];
    final originalNames = <String, String>{};
    for (var i = 0; i < functions.length; i++) {
      final originalName = functions[i].name.lexeme;
      final directName = '_oracleOriginal${i.toString().padLeft(2, '0')}';
      originalNames[originalName] = directName;
      directFunctions.add(_renamedFunction(source, functions[i], directName));
    }
    final mutantCalls = <String>[];
    for (var i = 0; i < placed.length; i++) {
      final mutant = placed[i];
      final owner = functions.firstWhere(
        (FunctionDeclaration function) =>
            function.offset <= mutant.range.start &&
            mutant.range.end <= function.end,
        orElse: () => throw StateError('No oracle function for ${mutant.key}'),
      );
      final directSource = applyMutant(source, mutant);
      final directParsed = parseString(content: directSource);
      final directOwner = directParsed.unit.declarations
          .whereType<FunctionDeclaration>()
          .firstWhere(
            (FunctionDeclaration function) =>
                function.name.lexeme == owner.name.lexeme,
          );
      final directName = '_oracleMutant${i.toString().padLeft(3, '0')}';
      directFunctions.add(
        _renamedFunction(directSource, directOwner, directName),
      );
      mutantCalls.add('''
  __mS['active'] = ${jsonEncode(mutant.key)};
  final actual$i = await _oracleCapture(() => ${owner.name.lexeme}());
  __mS['active'] = null;
  final expected$i = await _oracleCapture(() => $directName());
  if (jsonEncode(actual$i) != jsonEncode(expected$i)) {
    throw StateError('oracle mismatch for ${mutant.key}');
  }
''');
    }

    final originalCalls = <String>[
      for (final function in functions)
        '''
  final actual${function.name.lexeme} = await _oracleCapture(() => ${function.name.lexeme}());
  final expected${function.name.lexeme} = await _oracleCapture(() => ${originalNames[function.name.lexeme]}());
  if (jsonEncode(actual${function.name.lexeme}) != jsonEncode(expected${function.name.lexeme})) {
    throw StateError('original output mismatch for ${function.name.lexeme}');
  }
''',
    ];
    final code =
        '''
${result.code}
${directFunctions.join('\n')}
Future<List<Object?>> _oracleCapture(FutureOr<Object?> Function() action) async {
  try {
    return <Object?>['value', await action()];
  } on Object catch (error) {
    return <Object?>['error', error.runtimeType.toString()];
  }
}
Future<void> main() async {
  __mS['active'] = null;
  __mS['collect'] = true;
${originalCalls.join('\n')}
  final coverage = ((__mS['cov'] as Map<String, Object?>)['static'] as Map<String, int>);
  if (coverage.isEmpty) throw StateError('original run recorded no coverage');
${mutantCalls.join('\n')}
}
''';
    final directory = await Directory.systemTemp.createTemp(
      'mutator-dart-oracle-',
    );
    addTearDown(() async {
      if (directory.existsSync()) await directory.delete(recursive: true);
    });
    final script = File('${directory.path}/oracle.dart');
    await script.writeAsString(code);
    final execution = await Process.run(Platform.resolvedExecutable, <String>[
      script.path,
    ]);
    expect(
      execution.exitCode,
      0,
      reason: '${execution.stdout}\n${execution.stderr}',
    );
  });

  test('instrumented guards preserve values, reads, and promotions', () async {
    const source = '''
import 'dart:math'; int maximum(){
  return max(1,2);
}
int reads = 0;
bool get flag => ++reads == 1;
int f(){if(flag)return 42;return 0;}
bool promoted(int? x){if(x!=null)return x.isEven;return false;}
bool unusedGuard(int? x) => x != null ? true : false;
class C { final bool x; const C(bool b): assert(b == true), x=true; }
''';
    final result = instrument(
      'guard.dart',
      source,
      InstrumentOptions(
        enabledMutators: [
          'ConditionalExpression',
          'EqualityOperator',
          'BooleanLiteral',
        ],
      ),
    );
    final guards = result.mutants.where((m) => m.mutator == 'EqualityOperator');
    expect(
      guards.singleWhere((m) => m.scope.id == 'promoted').ignored,
      'unplaceable',
    );
    expect(
      guards.singleWhere((m) => m.scope.id == 'unusedGuard').ignored,
      isNull,
    );
    expect(
      result.mutants.where((m) => m.range.start >= source.indexOf('assert(')),
      everyElement(predicate<Mutant>((m) => m.ignored == 'const-context')),
    );
    final directory = await Directory.systemTemp.createTemp('mutator-guard-');
    addTearDown(() => directory.delete(recursive: true));
    final script = File('${directory.path}/guard.dart');
    await script.writeAsString(
      '${result.code}\nvoid main(){print([f(),reads,promoted(2),promoted(null),const C(true).x,maximum()]);}',
    );
    for (final collect in [true, false]) {
      final run = await Process.run(Platform.resolvedExecutable, [
        '-DMUTATOR_COLLECT=$collect',
        script.path,
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
      expect(run.stdout.toString().trim(), '[42, 1, true, false, true, 2]');
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('infinite loop mutations stop at the hit limit', () async {
    const source = '''
int stepCalls = 0;
int oracleHitLimit() {
  int step() {
    stepCalls++;
    return 1 + 1;
  }
  final limit = 2;
  var value = 0;
  for (var i = 0; i < limit; i += step()) {
    value++;
  }
  return value;
}
''';
    final result = instrument(
      'hit_limit.dart',
      source,
      InstrumentOptions(
        enabledMutators: <String>{'ArithmeticOperator'}.toList(),
        skipHangs: true,
      ),
    );
    final mutant = result.mutants.firstWhere(
      (Mutant item) =>
          item.mutator == 'ArithmeticOperator' && item.original == '+',
    );
    final directory = await Directory.systemTemp.createTemp(
      'mutator-dart-hit-limit-',
    );
    addTearDown(() async {
      if (directory.existsSync()) await directory.delete(recursive: true);
    });
    final activeScript = File('${directory.path}/active.dart');
    await activeScript.writeAsString('''
${result.code}
void main() {
  __mS['active'] = ${jsonEncode(mutant.key)};
  __mS['hitLimit'] = 4;
  try {
    oracleHitLimit();
  } on StateError catch (error) {
    if (!error.message.contains('mutator: hit limit reached')) rethrow;
    if (stepCalls != 3) throw StateError('loop step helper evaluated more than once');
    print('HIT_LIMIT');
  }
}
''');
    final active = await Process.run(Platform.resolvedExecutable, <String>[
      activeScript.path,
    ]);
    expect(active.exitCode, 0, reason: '${active.stdout}\n${active.stderr}');
    expect(active.stdout, contains('HIT_LIMIT'));

    final directSource = applyMutant(source, mutant);
    final directUnit = parseString(content: directSource).unit;
    final directNode = directUnit.declarations
        .whereType<FunctionDeclaration>()
        .single;
    final directName = _renamedFunction(
      directSource,
      directNode,
      'oracleDirectHitLimit',
    );
    final directScript = File('${directory.path}/direct.dart');
    await directScript.writeAsString('''
int stepCalls = 0;
$directName
void main() { oracleDirectHitLimit(); }
''');
    final process = await Process.start(Platform.resolvedExecutable, <String>[
      directScript.path,
    ]);
    final directStderr = process.stderr.transform(utf8.decoder).join();
    var timedOut = false;
    int? directExitCode;
    try {
      directExitCode = await process.exitCode.timeout(
        const Duration(seconds: 2),
      );
    } on TimeoutException {
      timedOut = true;
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
    final stderrText = await directStderr;
    expect(
      timedOut,
      isTrue,
      reason:
          'direct mutant should reach the hit limit (exit $directExitCode): $stderrText',
    );
  });
}

String _renamedFunction(
  String source,
  FunctionDeclaration function,
  String name,
) {
  final start = function.offset;
  final end = function.end;
  final nameStart = function.name.offset - start;
  final nameEnd = function.name.end - start;
  final functionSource = source.substring(start, end);
  return functionSource.replaceRange(nameStart, nameEnd, name);
}
