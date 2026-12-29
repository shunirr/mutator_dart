# Mutators, Skip Rules & Plugins

`mutator_dart` mutates Dart 3 ASTs parsed by `package:analyzer` and wraps expressions, statements, and function bodies using **mutation switching** so all mutants in a file are compiled once.

---

## Built-in Mutators (22)

Implemented in [lib/src/mutators/](../lib/src/mutators/) and registered in [registry.dart](../lib/src/mutators/registry.dart):

### Default Enabled (20)

| Mutator | Category | Examples in Dart |
| --- | --- | --- |
| `ArithmeticOperator` | Operators | `+` <-> `-`, `*` <-> `/`, `%` -> `*`, `~/` -> `/` (skips string `+` concatenation) |
| `EqualityOperator` | Operators | `==` <-> `!=`, `<` -> `<=` / `>=`, etc. (see `--minimal-relational`) |
| `LogicalOperator` | Operators | `&&` <-> `\|\|` |
| `UnaryOperator` | Operators | `-x` -> `x`, `~x` -> `x` |
| `UpdateOperator` | Operators | `++x` <-> `--x`, `x++` <-> `x--` |
| `AssignmentOperator` | Operators | `+=` <-> `-=`, `*=` <-> `/=`, `%=` -> `*=`, `~/=` -> `/=`, `??=` -> `=`, bitwise/shift compound swaps |
| `ConditionalExpression` | Control | Conditionals (`if`, `while`, `do`, `for`, `?:`, collection-`if`, collection-`for`) forced to `true` / `false` |
| `BooleanLiteral` | Control | `true` <-> `false` |
| `BlockStatement` | Control | Non-empty block body `{ ... }` -> `{}` |
| `ArrowFunction` | Control | `=> expr` -> `=> ...` / block return removal (respecting return type) |
| `CallExpression` | Control | Standalone expression-statement calls removed (or replaced with no-op) |
| `MissingAwait` | Control | `await expr` -> `expr` when the caller awaits or returns a `Future` |
| `StringLiteral` | Literals | Non-empty string -> `""` / `''`; empty string -> `"Stryker was here!"` (skips `import`/`export`/`part` URIs and annotations) |
| `ArrayDeclaration` | Literals | `[a, b]` -> `[]`, `[]` -> `["Stryker was here!"]`, `List(...)` -> `List.empty()` (preserving type args) |
| `ObjectLiteral` | Literals | Non-empty `Set`/`Map` literal `{...}` -> `{}` (preserving type args) |
| `Regex` | Literals | Pattern mutations inside `RegExp('...')` validated against Dart's `RegExp` compiler |
| `RegexFlag` | Literals | Toggles `RegExp` flags `multiLine`, `unicode`, `dotAll`, `caseSensitive` |
| `MethodExpression` | Semantics | Dart stdlib method swaps/removals (e.g. `startsWith` <-> `endsWith`, `toLowerCase` <-> `toUpperCase`, `any` <-> `every`, `firstWhere` <-> `lastWhere`, `containsKey` <-> `containsValue`, `isBefore` <-> `isAfter`, removing `trim`/`where`/`map`/`take`/`skip`/`abs`/`round`) |
| `OptionalChaining` | Semantics | `?.` -> `.`, `?[]` -> `[]`, `?..` -> `..`, `...?` -> `...` |
| `FnValue` | Semantics | Function return-value replacements guided by the Dart return type (`null`, `0`, `''`, `[]`, `{}`) |

### Opt-in Built-in Mutators (2)

Disabled by default because they can generate high mutant counts on large literals (up to 16 elements/entries per literal):

- `ArrayElement`: removes one element at a time from a non-empty `List` literal.
- `ObjectProperty`: removes one entry at a time from a non-empty `Set` or `Map` literal.

Enable them via CLI (`--enable-mutator`) or `mutator.yaml` (`enabledMutators`), or include all mutators programmatically via `collectCandidates(..., includeOptIn: true)`.

> **Note**: In CLI runs (`--enable-mutator`) and `mutator.yaml` (`enabledMutators`), named mutators are enabled **in addition to** the default built-in mutators (minus `excludedMutators`). Direct programmatic calls to `collectCandidates(..., enabledMutators: ...)` and `instrument(..., InstrumentOptions(enabledMutators: ...))` treat `enabledMutators` as an explicit allowlist; pass `includeOptIn: true` to add opt-in mutators alongside defaults.

---

## Smart Skip Rules & Suppression

- **Arid code suppression** (`arid`, enabled by default; disable with `--no-arid`):
  Mutants inside logging-only expressions or compound statements composed exclusively of arid parts are reported as `Ignored` (`arid`) without running tests. Default callee patterns ([arid.dart](../lib/src/core/arid.dart)): `console.*`, `logger.*`, `log.*`, `print`, `debugPrint`, `*.debug`, `*.trace`, `debug`. Add patterns with `--arid-callee` or `arid: { callees: [...] }`.
- **Sound nullability equivalence** ([equivalence.dart](../lib/src/typecheck/equivalence.dart)):
  When resolved analyzer types are available, `?.`, `?[]`, `?..`, and `??` mutations on non-nullable receivers are proven equivalent (`Ignored`) before execution.
- **Minimal relational operators** (`--minimal-relational`, [relational.dart](../lib/src/core/relational.dart)):
  Reduces redundant relational mutations to the subsumption-minimal set and proves lower-bound equivalents for `.length` (`>= 0`), `.split(...).length` (`>= 1`), and `indexOf`/`lastIndexOf` (`>= -1`).
- **Loop hang avoidance** (`--skip-hangs`, [loop_step.dart](../lib/src/mutators/loop_step.dart)):
  Skips mutations that reverse loop update operators, empty loop bodies that advance loop variables, or turn private helper step functions in `for (var i = 0; i < bound; i += step())` non-positive.
- **Coarse subsumption** (`--skip-subsumed`, [instrument.dart](../lib/src/instrument/instrument.dart)):
  Skips coarse removal mutants (such as `BlockStatement` or `CallExpression`) that wrap finer mutants inside them.

Inspect everything skipped on your codebase without executing tests:

```sh
mutator skipped --format text
```

---

## Opt-in Fault-Model Plugins & Custom Plugins

[`package:mutator_dart/mutator_dart.dart`](../lib/mutator_dart.dart) exports helpers for programmatic mutation runs (`runMutation(RunOptions(..., plugins: [...]))`):

### Built-in Optional Plugins

Defined in [opt_in_plugins.dart](../lib/src/mutators/opt_in_plugins.dart):

- `nullishMutations({bool logicalOr = false, bool alwaysFallback = false, bool skipFalsyDefaults = false})` — adds `NullishToOr` (`a ?? b` -> `(a || b)`) and `AlwaysFallback` (`a ?? b` -> `(b)`).
- `numericMutations({bool rounding = false, List<NumericConstantRule> constants = const []})` — adds `MathRounding` (`floor` / `ceil` / `round` / `truncate` swaps) and project-specific `NumericConstant` literal replacements.

### Authoring Custom Mutators & Ignorers

Use `definePlugin`, `defineMutator`, and `defineIgnorer` from [plugin.dart](../lib/src/core/plugin.dart):

```dart
import 'package:analyzer/dart/ast/ast.dart';
import 'package:mutator_dart/mutator_dart.dart';

final class ZeroTimeoutMutator implements MutatorDefinition {
  @override
  String get name => 'ZeroTimeout';

  @override
  String? get cacheKey => 'v1';

  @override
  List<MutationSpec>? visit(AstNode node, MutatorVisitContext context) {
    if (node is InstanceCreationExpression &&
        node.constructorName.type.name.lexeme == 'Duration') {
      return const <MutationSpec>[MutationSpec(replacement: 'Duration.zero')];
    }
    return null;
  }
}

final customPlugin = definePlugin(
  MutatorPlugin(
    name: 'timeout-faults',
    mutators: <MutatorDefinition>[defineMutator(ZeroTimeoutMutator())],
  ),
);
```

Custom mutator names must not shadow built-in mutator names, and returned `MutationSpec.range` spans (when specified) must stay within the visited `AstNode`.
