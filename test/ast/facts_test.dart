import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/src/ast/facts.dart';
import 'package:mutator_dart/src/ast/scope_tracker.dart';
import 'package:mutator_dart/src/ast/walker.dart';
import 'package:mutator_dart/src/core/types.dart';
import 'package:test/test.dart';

void main() {
  group('module facts', () {
    test('extracts imports, exports, parts, and statically loaded URIs', () {
      final unit = parseString(
        content: '''
import 'a.dart' as a;
import 'b.dart' show helper, other;
export 'c.dart' show publicName;
part 'details.dart';
''',
        throwIfDiagnostics: false,
      ).unit;

      expect(
        importBindings(unit),
        equals(const <ImportBinding>[
          ImportBinding(local: 'a', imported: '*', source: 'a.dart'),
          ImportBinding(local: 'helper', imported: 'helper', source: 'b.dart'),
          ImportBinding(local: 'other', imported: 'other', source: 'b.dart'),
        ]),
      );
      expect(
        exportBindings(unit),
        equals(const <ImportBinding>[
          ImportBinding(
            local: 'publicName',
            imported: 'publicName',
            source: 'c.dart',
          ),
        ]),
      );
      expect(partDirectives(unit), equals(<String>['details.dart']));
      expect(
        moduleLoads(unit),
        equals(<String>['a.dart', 'b.dart', 'c.dart', 'details.dart']),
      );

      final scan = scanImports('module.dart', unit.toSource());
      expect(scan.imports, equals(importBindings(unit)));
      expect(scan.reexports, equals(exportBindings(unit)));
      expect(scan.loads, equals(moduleLoads(unit)));
      expect(scan.opaqueLoads, isFalse);
    });

    test(
      'includes conditional module loads and returns fixed-size part lists',
      () {
        final unit = parseString(
          content: '''
import 'base.dart' if (dart.library.io) 'io.dart' as platform;
export 'base_export.dart' if (dart.library.io) 'io_export.dart';
part 'details.dart';
part 'details.dart';
''',
          throwIfDiagnostics: false,
        ).unit;
        expect(
          importBindings(unit),
          equals(const <ImportBinding>[
            ImportBinding(
              local: 'platform',
              imported: '*',
              source: 'base.dart',
            ),
          ]),
        );
        expect(
          moduleLoads(unit),
          equals(<String>[
            'base.dart',
            'io.dart',
            'base_export.dart',
            'io_export.dart',
            'details.dart',
          ]),
        );
        expect(
          () => moduleLoads(unit).add('other.dart'),
          throwsUnsupportedError,
        );
        final parts = partDirectives(unit);
        expect(parts, equals(<String>['details.dart', 'details.dart']));
        expect(() => parts.add('other.dart'), throwsUnsupportedError);
      },
    );

    test('marks parse failures and dynamic loading patterns opaque', () {
      expect(scanImports('bad.dart', 'void x( {').opaqueLoads, isTrue);
      expect(
        scanImports(
          'dynamic.dart',
          "void x() { require('x.dart'); }",
        ).opaqueLoads,
        isTrue,
      );
      expect(
        scanImports(
          'dynamic.dart',
          "import 'dart:mirrors'; void x() {} ",
        ).opaqueLoads,
        isTrue,
      );
      expect(
        scanImports(
          'static.dart',
          "import 'dart:math' as math; void x() { math.max(1, 2); }",
        ).opaqueLoads,
        isFalse,
      );
      for (final source in <String>[
        "void x() { Isolate.spawnUri(Uri.parse('x.dart'), [], null); }",
        "void x() { (require)('x.dart'); }",
      ]) {
        expect(scanImports('dynamic.dart', source).opaqueLoads, isTrue);
      }
    });
  });

  group('references and top-level information', () {
    test('reports declared bindings, purity, and sorted references', () {
      final unit = parseString(
        content: '''
final result = make(seed);
var changed = counter++;
final callback = () => sideEffect();
''',
        throwIfDiagnostics: false,
      ).unit;
      final declarations = unit.declarations;
      final first = topLevelInfo(declarations[0]);
      expect(first.declares, equals(<String>['result']));
      expect(first.pure, isTrue);
      expect(first.refs, equals(<String>['make', 'seed']));

      final second = topLevelInfo(declarations[1]);
      expect(second.declares, equals(<String>['changed']));
      expect(second.pure, isFalse);
      expect(second.refs, equals(<String>['counter']));

      final third = topLevelInfo(declarations[2]);
      expect(third.declares, equals(<String>['callback']));
      expect(third.refs, isEmpty);
      expect(third.pure, isTrue);
    });

    test('distinguishes identifier references from member names', () {
      final unit = parseString(
        content: 'void run() { object.field; this.field; object?.nullableField; object.method(); this.other(); }',
        throwIfDiagnostics: false,
      ).unit;
      final refs = <String, bool>{};
      walkDartAst(unit, (AstFrame frame) {
        if (frame.node is SimpleIdentifier) {
          final identifier = frame.node as SimpleIdentifier;
          refs[identifier.name] = isReference(frame);
        }
        return true;
      });
      expect(refs['object'], isTrue);
      expect(refs['nullableField'], isFalse);
      expect(refs['field'], isFalse);
      expect(refs['method'], isTrue);
      expect(refs['other'], isTrue);
    });

    test('handles non-identifier and root frames', () {
      final unit = parseString(
        content: 'void run() { f(named: value); final number = 1; }',
        throwIfDiagnostics: false,
      ).unit;
      AstFrame? argumentValue;
      AstFrame? integer;
      walkDartAst(unit, (AstFrame frame) {
        if (frame.node is SimpleIdentifier) {
          if (frame.node is SimpleIdentifier &&
              (frame.node as SimpleIdentifier).name == 'value') {
            argumentValue = frame;
          }
        }
        if (frame.node is IntegerLiteral) integer = frame;
        return true;
      });
      final rootIdentifier = argumentValue!.node as SimpleIdentifier;
      expect(
        isReference(
          AstFrame(
            node: rootIdentifier,
            parent: null,
            key: '',
            index: null,
            depth: 0,
          ),
        ),
        isFalse,
      );
      expect(isReference(argumentValue!), isTrue);
      expect(isReference(integer!), isFalse);
    });

    test('rejects declaration names and control-flow labels as references', () {
      final unit = parseString(
        content: '''
void functionName() { var localName = value; label: while (true) { continue label; break label; } }
class ClassName<T> { ClassName(); void methodName() {} }
mixin MixinName {}
enum EnumName { item }
extension ExtensionName on Object {}
''',
        throwIfDiagnostics: false,
      ).unit;
      final identifier = _firstIdentifier(unit);
      final classDeclaration = unit.declarations
          .whereType<ClassDeclaration>()
          .single;
      final declarationNodes = <AstNode>[
        unit.declarations.whereType<FunctionDeclaration>().single,
        classDeclaration,
        unit.declarations.whereType<MixinDeclaration>().single,
        unit.declarations.whereType<EnumDeclaration>().single,
        unit.declarations.whereType<ExtensionDeclaration>().single,
        classDeclaration.body.members
            .whereType<ConstructorDeclaration>()
            .single,
        classDeclaration.body.members.whereType<MethodDeclaration>().single,
        classDeclaration.namePart.typeParameters!.typeParameters.single,
      ];
      VariableDeclaration? variable;
      BreakStatement? breakStatement;
      ContinueStatement? continueStatement;
      walkDartAst(unit, (AstFrame frame) {
        if (frame.node is VariableDeclaration) {
          variable ??= frame.node as VariableDeclaration;
        }
        if (frame.node is BreakStatement) {
          breakStatement ??= frame.node as BreakStatement;
        }
        if (frame.node is ContinueStatement) {
          continueStatement ??= frame.node as ContinueStatement;
        }
        return true;
      });
      declarationNodes.add(variable!);
      for (final parent in declarationNodes) {
        expect(isReference(_frame(identifier, parent, 'name')), isFalse);
      }
      expect(
        isReference(_frame(identifier, breakStatement!, 'label')),
        isFalse,
      );
      expect(
        isReference(_frame(identifier, continueStatement!, 'label')),
        isFalse,
      );
      expect(isReference(_frame(identifier, unit, 'name')), isTrue);
    });

    test(
      'topLevelInfo omits property names and flags assignments and updates',
      () {
        final unit = parseString(
          content: '''
int counter = 0;
final assigned = (counter = 1);
final updated = ++counter;
void run() { object.field; }
''',
          throwIfDiagnostics: false,
        ).unit;
        expect(topLevelInfo(unit.declarations[1]).pure, isFalse);
        expect(topLevelInfo(unit.declarations[2]).pure, isFalse);

        final function = unit.declarations
            .whereType<FunctionDeclaration>()
            .single;
        final block = function.functionExpression.body as BlockFunctionBody;
        final info = topLevelInfo(block.block.statements.first);
        expect(info.refs, equals(<String>['object']));
        expect(info.pure, isFalse);
      },
    );

    test('topLevelInfo declares named type declarations and marks statements impure', () {
      final unit = parseString(
        content: '''
class ClassName {}
mixin MixinName {}
enum EnumName { item }
extension ExtensionName on Object {}
void run() { counter++; final callback = () => hidden; callback(); }
''',
        throwIfDiagnostics: false,
      ).unit;
      expect(
        topLevelInfo(unit.declarations[0]).declares,
        equals(<String>['ClassName']),
      );
      expect(
        topLevelInfo(unit.declarations[1]).declares,
        equals(<String>['MixinName']),
      );
      expect(
        topLevelInfo(unit.declarations[2]).declares,
        equals(<String>['EnumName']),
      );
      expect(
        topLevelInfo(unit.declarations[3]).declares,
        equals(<String>['ExtensionName']),
      );
      expect(topLevelInfo(unit.declarations[3]).pure, isTrue);

      final function = unit.declarations
          .whereType<FunctionDeclaration>()
          .single;
      final functionInfo = topLevelInfo(function);
      expect(functionInfo.pure, isFalse);
      expect(functionInfo.refs, equals(<String>['callback', 'counter']));

      final block = function.functionExpression.body as BlockFunctionBody;
      final info = topLevelInfo(block.block.statements.first);
      expect(info.declares, isEmpty);
      expect(info.pure, isFalse);
    });

    test('extracts simple and receiver-qualified callees and call sites', () {
      final parsed = parseString(
        content: '''
void run() {
  helper(nested());
  prefix.work();
  this.finish();
  final callback = (int value) => value;
  callback(1);
}
''',
        throwIfDiagnostics: false,
      );
      final scopes = ScopeTracker(parsed.content, parsed.unit).scopes;
      final calls = extractCallSites(parsed.unit, scopes);
      expect(
        calls.map((CallSite call) => call.callee),
        equals(<String>[
          'helper',
          'nested',
          'prefix.work',
          'this.finish',
          'callback',
        ]),
      );
      expect(calls.every((CallSite call) => call.scope == 'run'), isTrue);

      final method = calls.first;
      final invocation = _findInvocation(parsed.unit, method.callee);
      expect(calleeName(invocation), equals('helper'));
      final boundaryScope = Scope(
        id: 'boundary',
        hash: 'hash',
        range: Range(start: invocation.offset, end: invocation.end),
        location: const Location(
          start: Position(line: 1, column: 0),
          end: Position(line: 1, column: 1),
        ),
      );
      expect(
        extractCallSites(parsed.unit, <Scope>[
          boundaryScope,
          Scope(
            id: 'boundary2',
            hash: 'hash',
            range: boundaryScope.range,
            location: boundaryScope.location,
          ),
        ]),
        equals(const <CallSite>[
          CallSite(scope: 'boundary', callee: 'helper'),
          CallSite(scope: 'boundary', callee: 'nested'),
        ]),
      );
      final constructors = parseString(
        content: 'class Box { Box(); Box.named(); } void run() { new Box(); new Box.named(); }',
        throwIfDiagnostics: false,
      ).unit;
      final constructorCalls = <String>[];
      walkDartAst(constructors, (AstFrame frame) {
        if (frame.node is InstanceCreationExpression) {
          constructorCalls.add(calleeName(frame.node)!);
        }
        return true;
      });
      expect(constructorCalls, equals(<String>['Box', 'Box.named']));
    });

    test('keeps nested calls inside dynamically invoked expressions', () {
      final parsed = parseString(
        content: 'void run() { getCallback()(); }',
        throwIfDiagnostics: false,
      );
      final scopes = ScopeTracker(parsed.content, parsed.unit).scopes;
      final calls = extractCallSites(parsed.unit, scopes);
      expect(
        calls.map((CallSite call) => call.callee),
        equals(<String>['getCallback']),
      );
    });
  });
}

AstFrame _frame(SimpleIdentifier identifier, AstNode parent, String key) {
  final parentFrame = AstFrame(
    node: parent,
    parent: null,
    key: '',
    index: null,
    depth: 0,
  );
  return AstFrame(
    node: identifier,
    parent: parentFrame,
    key: key,
    index: null,
    depth: 1,
  );
}

SimpleIdentifier _firstIdentifier(CompilationUnit unit) {
  SimpleIdentifier? identifier;
  walkDartAst(unit, (AstFrame frame) {
    if (frame.node is SimpleIdentifier) {
      identifier ??= frame.node as SimpleIdentifier;
    }
    return identifier == null;
  });
  return identifier!;
}

AstNode _findInvocation(CompilationUnit unit, String name) {
  AstNode? result;
  walkDartAst(unit, (AstFrame frame) {
    if (frame.node is MethodInvocation && calleeName(frame.node) == name) {
      result = frame.node;
    }
    return result == null;
  });
  return result!;
}
