# Configuration & CLI Reference

`mutator_dart` loads settings from a project configuration file and command-line flags, merging them with the precedence:

**CLI flags > config file > built-in defaults**

Boolean flags accept `--no-*` negation on the CLI (for example `--no-fail-on-survived` or `--no-arid`) to override values set in the config file.

---

## Config File Discovery

When `--config-file <path>` is not passed, `mutator` searches `--root` (default: current working directory) for the first existing file in this order:

1. `mutator.yaml`
2. `mutator.yml`
3. `mutator.json`
4. `mutator.config.json`

Configurations are strictly validated against [schema/mutator.config.schema.json](../schema/mutator.config.schema.json) (`additionalProperties: false` — unknown keys fail with exit code `1`).

---

## Configuration Keys & CLI Flags

### Target Selection & Diff Focus

| Config key | CLI flag | Default | Description |
| --- | --- | --- | --- |
| `include` | `--include <glob>` (repeatable) | `['lib/**/*.dart']` | POSIX globs (relative to root) of Dart source files to mutate. Passing `include` replaces the default list. |
| `exclude` | `--exclude <glob>` (repeatable) | See below | POSIX globs of files to skip. CLI/config values are appended to the built-in excludes. |
| `since` | `--since <ref>` | `null` | Git ref: run and report only mutants inside `git diff <ref>` (plus mutants whose prior killing tests disappeared). |
| `scope` | `--scope node\|scope` | `node` | Diff granularity with `--since`: changed AST nodes (`node`) or whole enclosing functions (`scope`). |
| `includeTestChanges` | `--[no-]include-test-changes` | `false` (`true` in `--watch` with Git HEAD) | With `--since`, also select mutants covered or imported by changed test files. |
| `experimentalCallgraph` | `--[no-]experimental-callgraph` | `false` | Re-run survivors transitively connected to changed code in the static call graph. |
| — | `--only <key>` (repeatable) | `null` | Run and report only the listed mutant key(s), reusing everything else from the snapshot. Exits `1` if a key is unknown. |

Default `exclude` patterns (from `defaultExclude` in [config.dart](../lib/src/policy/config.dart)):

- `test/**`, `**/*_test.dart`
- `**/*.g.dart`, `**/*.freezed.dart`, `**/*.gr.dart`, `**/*.mocks.dart`, `**/*.pb.dart`, `**/*.pbenum.dart`, `**/*.pbjson.dart`
- `**/.dart_tool/**`, `**/.mutator/**`

### Runners, Concurrency & Caching

| Config key | CLI flag | Default | Description |
| --- | --- | --- | --- |
| `runner` | `--runner <name>` | `auto` | `auto`, `dart-test`, `flutter-test`, `dart-kernel`, or `external`. (`vitest`, `jest`, `bun`, `playwright` exist in the shared config schema for upstream compatibility, but are rejected by `mutator_dart`.) |
| `concurrency` | `-j`, `--concurrency <n>` | Runner default | Number of parallel test-runner sessions (`>= 1`). |
| `maxWorkers` | `--max-workers <n>` | `null` | Maximum active test workers across all sessions, including the dry run. |
| `maxHeapMb` | `--max-heap-mb <n>` | `null` | Maximum old-gen heap size in MiB (`--old_gen_heap_size`) for each Dart test worker VM. |
| `shard` | `--shard <index/count>` | `null` | Deterministic 1-based CI partition of mutant keys (e.g. `1/4`). Uses isolated snapshot and default report directories (`shard-1-of-4`). |
| `sharedCache` | `--[no-]shared-cache` | `false` | Store snapshots in the Git common directory (`<git-common-dir>/mutator/...`) so multiple worktrees reuse validated results. |
| `fullDryRun` | `--[no-]full-dry-run` | `false` | Collect coverage from every test file instead of only impacted test files. |
| `timeBudget` | `--time-budget <s>` | `null` | Seconds from the start of the run (dry run included) after which no new mutant is type-checked or started; remaining mutants stay `Pending`. |

### Type Checking, Skipping & Mutator Selection

| Config key | CLI flag | Default | Description |
| --- | --- | --- | --- |
| `typecheck` | `--[no-]typecheck` | `'auto'` | Type-check mutants with `package:analyzer` before running tests (`true`, `false`, or `'auto'`). |
| `weakMutation` | `--[no-]weak-mutation` | `true` | Mark covered, side-effect-free mutants as `Survived` (`notInfected`) without running tests when no test reaches them with a differing value. |
| `arid` | `--[no-]arid`, `--arid-callee <pat>` | `true` | Suppress mutants in logging-only *arid* code. In YAML/JSON, accepts `false`, `true`, or `{ callees: [...] }`. |
| `minimalRelational` | `--[no-]minimal-relational` | `false` | Use the subsumption-minimal relational operator set and skip `.length` / `indexOf` lower-bound equivalents. |
| `skipHangs` | `--[no-]skip-hangs` | `false` | Skip mutations likely to cause infinite loops (reversing loop updates, emptying advancing loop bodies, or non-positive loop helper steps). |
| `skipSubsumed` | `--[no-]skip-subsumed` | `false` | Skip coarse removal mutants (statement, block, literal, body removals) that contain a finer mutant inside them. |
| `mutantsPerLine` | `--mutants-per-line <n>` | `null` | Run at most `n` mutants per source line (most productive mutators first); remaining mutants stay `Pending`. |
| `excludedMutators` | `--exclude-mutator <name>` | `[]` | Built-in or custom mutator names to skip. |
| `enabledMutators` | `--enable-mutator <name>` | `null` | Additional mutators to enable on top of the default built-ins (used e.g. to enable opt-in mutators `ArrayElement`, `ObjectProperty`), minus `excludedMutators`. |
| `plugins` | `--plugin <module>` | `[]` | Reserved for plugin module identifiers. The CLI does not dynamically load plugins yet (passing `--plugin` or configuring `plugins` is rejected with an error); pass `MutatorPlugin` instances via `RunOptions.plugins` in Dart code instead. |
| `killMatrix` | `--[no-]kill-matrix` | `false` | Run every covering test for each mutant without early exit, and report tests with zero kills or subsumed/duplicate kills. |

### Reporters & Quality Gates

| Config key | CLI flag | Default | Description |
| --- | --- | --- | --- |
| `reporters` | `--reporter <name>` (repeatable) | `['text']` | `text`, `json`, `html`, `agent`, `simplify`. |
| `reportDir` | `--report-dir <dir>` | `.mutator/report` | Output directory for `json` (`mutation.json`) and `html` (`index.html`) reports. With `--shard`, defaults to `.mutator/report/shard-<i>-of-<n>`. |
| `thresholds.high` | — | `80` | Score (%) at or above which status is `[high]`. |
| `thresholds.low` | — | `60` | Score (%) at or above which status is `[low]`; below is `[danger]`. (`high` must be `>= low`.) |
| `thresholds.break` | `--threshold-break <n>` | `null` | Exit `2` when the mutation score (%) is below `n`. |
| `failOnSurvived` | `--[no-]fail-on-survived` | `false` | Exit `2` when any mutant is `Survived` or `NoCoverage`. |
| `critical` | `--critical <glob>` (repeatable) | `[]` | Globs of critical sources: any undetected or `Pending` mutant there (not accepted in `mutator.accepted.json`) fails with exit `2`. |

### Watch Mode & Shared Upstream Schema Keys

| CLI flag | Default | Description |
| --- | --- | --- |
| `--[no-]watch` | `false` | Watch for source/test edits and re-run automatically. In a Git repo with `HEAD`, defaults `--since HEAD --include-test-changes`. |
| `--watch-throttle <ms>` | `1000` | Debounce/batch interval in milliseconds (`0..2147483647`). |
| `--root <dir>` | `.` | Project root directory. |
| `--config-file <file>` | auto-discovered | Explicit path to `mutator.yaml` / `mutator.json`. |
| `-h`, `--help` | — | Print usage and exit `0`. |
| `-v`, `--version` | — | Print version and exit `0`. |

> **Note on JS-ecosystem schema keys**: `vitestConfig` (`--config`), `jestConfig` (`--jest-config`), `bunConfig` (`--bun-config`), `playwrightConfig` (`--playwright-config`), `playwrightSourceCoverage`, and `typecheckTsconfig` (`--typecheck-tsconfig`) are accepted by the shared config schema for parity with upstream `mizchi/mutator`, and are unused by Dart runners.

---

## Subcommands

### `mutator accept <key>... --reason <text> [options]`

Records one or more undetected mutants in `<root>/mutator.accepted.json` with their `reason` and `where` location (`file:line:col original -> replacement`). Unknown mutant keys are rejected with exit code `1`.

```sh
mutator accept xkgzwie6uu --reason "equivalent: _needsSeparator returns false for 1 and -1"
```

Later runs check `mutator.accepted.json` and report:
- `acceptance.killed`: accepted mutants that a test now detects (remove them from `mutator.accepted.json`).
- `acceptance.compileError`: accepted mutants that no longer type-check.
- `acceptance.stale`: accepted mutants whose key no longer exists in the scanned files.

### `mutator select-tests --since <ref> [--format files|json] [options]`

Ranks tests that a change since `<ref>` can break, using cached kill/coverage data from a warm snapshot or static Dart import analysis on a cold run. `--format json` conforms to [schema/selection.schema.json](../schema/selection.schema.json) (`schemaVersion: 1`).

### `mutator skipped [--format text|json] [options]`

Lists candidates removed by skip rules (`duplicate`, `subsumed`, `equivalent`, `timeout`, `arid`, etc.) along with the rule name and justifying mutant key, without running any tests.

### `mutator init-skill [--dir <dir>] [--force]`

Copies the shipped agent skills (`mutator` and `mutation-test-loop`) into `<dir>/<skill>/` (default `<dir>`: `.claude/skills`). Refuses to overwrite modified files unless `--force` is passed.

---

## Inline Source Directives

Comments parsed by [disable.dart](../lib/src/core/disable.dart) let you suppress mutants or mark critical regions directly in Dart files:

```dart
// mutator-disable-next-line ArithmeticOperator: intentional wrap
final next = index + 1;

final keep = value + 1; // mutator-disable-line all: display offset

// mutator-disable StringLiteral
const banner = 'debug header';
// mutator-enable StringLiteral

// mutator-critical
int authorize(String token) {
  ...
}
```

Stryker-style directives (`// Stryker disable [next-line] <Mutators>: <reason>` and `// Stryker restore ...`) are also recognized.
