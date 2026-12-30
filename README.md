# mutator_dart

Diff-driven incremental mutation testing engine for Dart and Flutter, inspired by and ported from [mizchi/mutator](https://github.com/mizchi/mutator).

`mutator_dart` brings the design of `mizchi/mutator` (`v0.5.15`, MIT License) to Dart and Flutter: it mutates Dart source code one small edit at a time (a *mutant*, such as `>=` to `>`, `&&` to `||`, or removing a call statement) and runs only the tests that cover each mutant. Any mutant that survives without failing a test highlights a concrete gap in your test suite—whether a missing branch, a missing boundary value, or a missing assertion.

Because results are cached by **position-independent function scope hash**, **test fingerprints**, and **environment hash**, subsequent runs reuse unaffected verdicts and only re-test what a change can affect.

---

## Features

- **Diff-driven & incremental (`--since`, `--watch`)**: Limit runs to `git diff <ref>`, re-collect coverage only for affected test files, and reuse validated verdicts across runs (or across Git worktrees via `--shared-cache`).
- **Mutation switching**: Instruments source files once in an isolated shadow workspace so mutants toggle via `MUTATOR_ACTIVE` without rewriting or copying the workspace per mutant.
- **Multiple test runners**:
  - `auto` (default): detects Flutter (`flutter-test`) vs pure Dart (`dart-test`) from `pubspec.yaml`.
  - `dart-kernel`: compiles a single `.dill` kernel snapshot and executes mutants inside warm Dart isolates (`Isolate.spawnUri`).
  - `external`: speaks the versioned JSON stdin/stdout protocol (`protocol: 1`) for external runners.
- **Static analysis & equivalence proving**: Uses `package:analyzer` to detect `CompileError` mutants before running tests (`--typecheck`) and proves sound null-safety equivalences (such as `?.` on non-nullable receivers).
- **Weak mutation & smart skip rules**: Short-circuits covered mutants that no test reaches with a differing value (`notInfected`), suppresses logging-only *arid* code (`--no-arid` to disable), and optionally skips likely loop hangs (`--skip-hangs`), coarse subsumed mutants (`--skip-subsumed`), or uses minimal relational operators (`--minimal-relational`).
- **Rich reporters & CI gates**: `text`, `json` (`mutation-testing-elements` schema v2), `html`, `agent` (compact JSON on stdout for coding agents), `simplify`, GitHub Actions annotations, quality gates (`--threshold-break`, `--fail-on-survived`, `--critical`), CI sharding (`--shard`), and kill-matrix analysis (`--kill-matrix`).
- **Crash-safe checkpoints & formal verification**: SQLite checkpointing (`.resume.sqlite`) lets interrupted runs resume without redoing finished mutants, backed by executable Quint specifications (`specs/quint/`), qntgen-generated Dart models, and official Quint MBT traces replayed against both generated models and production adapters.

---

## Requirements

- **Dart SDK**: `>=3.13.0 <4.0.0` (tested on Dart `3.14.5`)
- **Flutter SDK**: required only when testing Flutter packages with `--runner flutter-test` (or `auto` on a Flutter project)
- **Git**: required for `--since`, `--watch` Git defaults, and `--shared-cache`
- **Node.js 24.16.0 + npm and Java 21**: required only for Quint formal verification and qntgen regeneration (`specs/quint/`); Apalache checks invariants to bounds of 30 steps for the run clock and cache models, and 10 steps for the scheduler
- Target packages must have resolved dependencies (`.dart_tool/package_config.json` via `dart pub get` or `flutter pub get`).

---

## Installation

```sh
dart pub global activate mutator_dart
mutator --help
```

Or install from a local checkout:

```sh
dart pub global activate --source path .
# or run without global activation:
dart run bin/mutator.dart --help
```

Add `.mutator/` to your project's `.gitignore` (it stores snapshots, resume checkpoints, and generated reports). Commit `mutator.accepted.json` if you record accepted equivalent mutants.

---

## Quick Start

Run mutation testing on the whole package (`lib/**/*.dart` by default):

```sh
mutator
```

Run only on changes since `main`:

```sh
mutator --since main
```

Watch for file edits (defaults to `--since HEAD --include-test-changes` in a Git repo):

```sh
mutator --watch
```

Emit structured JSON for coding agents and inspect gaps:

```sh
mutator --since main --reporter agent
```

Record an equivalent mutant that no test can observe:

```sh
mutator accept <mutant-key> --reason "equivalent: <why no input can observe it>"
```

List candidates removed by skip rules without running tests:

```sh
mutator skipped
```

Rank tests that a change can break (static imports on cold runs, cached kill/coverage data on warm runs):

```sh
mutator select-tests --since main --format files
```

Install the shipped AI agent skills (`mutator` and `mutation-test-loop`) into `.claude/skills/`:

```sh
mutator init-skill
```

---

## Understanding Output & Exit Codes

### Mutant Statuses

| Status | Score impact | Meaning |
| --- | --- | --- |
| `Killed` | Detected | At least one covering test failed. |
| `Timeout` | Detected | Test execution exceeded the timeout or runtime hit limit. |
| `RuntimeError` | Detected | The mutated code threw an unhandled runtime/isolate error. |
| `Survived` | Undetected | Covering tests ran (or weak mutation marked `notInfected`), and all passed. |
| `NoCoverage` | Undetected | No test executed the mutated code. |
| `Ignored` | Excluded | Disabled by directive, accepted in `mutator.accepted.json`, arid, equivalent, or skipped. |
| `CompileError` | Excluded | Rejected by `package:analyzer` static type checking or unviable in kernel compilation. |
| `Pending` | Excluded | Not yet executed (e.g. stopped by `--time-budget` or capped by `--mutants-per-line`). |

Score formula: `detected / (detected + undetected) * 100`.

### Gap Categories (RIPR)

Undetected mutants are grouped by where the tests stopped short:

| Group | `agent` gap | Meaning | How to fix |
| --- | --- | --- | --- |
| `not detected` | `notDetected` | Tests execute it, nothing fails | Assert on the observable return value, thrown error, state change, or call. |
| `not infected` | `notInfected` | Tests execute it, never with an input that changes its value | Add an input that separates original and replacement (e.g. boundary value for `>=` vs `>`). |
| `not reached` | `notReached` | No test executes the code | Add a test case reaching that branch or function. |
| `possibly reached in a child process` | `childProcess: true` | Only a spawned child process may execute it | Test the behavior in-process if feasible, or leave as-is. |

### Exit Codes

| Code | Meaning |
| --- | --- |
| `0` | Success (all quality gates passed). |
| `1` | Invalid CLI options or config file, unknown `--only` key, or runner setup failure. |
| `2` | Quality gate failed: score below `thresholds.break`, a survivor with `--fail-on-survived`, or an undetected/`Pending` mutant in a `critical` region. |
| `4` | Baseline test suite failed without any active mutant. |

---

## Configuration

`mutator` searches the project root for `mutator.yaml`, `mutator.yml`, `mutator.json`, or `mutator.config.json` (or `--config-file <path>`). Precedence is **CLI flags > config file > defaults**.

Example `mutator.yaml`:

```yaml
$schema: ./schema/mutator.config.schema.json
include:
  - lib/**/*.dart
exclude:
  - '**/*.g.dart'
  - '**/*.freezed.dart'
runner: auto
concurrency: 4
critical:
  - lib/src/core/**
thresholds:
  high: 90
  low: 80
  break: 85
```

Inline source directives are also supported:

- `// mutator-disable-next-line [Mutators][: reason]`
- `// mutator-disable-line [Mutators][: reason]`
- `// mutator-disable [Mutators][: reason]` ... `// mutator-enable [Mutators]`
- `// mutator-critical` (placed before a function or class declaration)

See [doc/configuration.md](doc/configuration.md) for the complete config and CLI option reference.

---

## Runners

| Runner | Flag | Description |
| --- | --- | --- |
| `auto` (default) | `--runner auto` | Selects `flutter-test` when Flutter is in `pubspec.yaml`, otherwise `dart-test`. |
| `dart-test` | `--runner dart-test` | Runs `dart test --reporter=json` in an isolated shadow workspace. |
| `flutter-test` | `--runner flutter-test` | Runs `flutter test --machine` in an isolated shadow workspace. |
| `dart-kernel` | `--runner dart-kernel` | Compiles one `.dill` kernel snapshot and runs mutants in warm `Isolate.spawnUri` workers. |
| `external` | `--runner external` | Delegates discovery/baseline/execution to an external command (`MUTATOR_EXTERNAL_COMMAND`) using protocol `1`. |

See [doc/runners-and-architecture.md](doc/runners-and-architecture.md) for runner internals, caching, and the external adapter protocol.

---

## Built-in Mutators & Plugins

`mutator_dart` ships **22 built-in mutators**:

- **Operators**: `ArithmeticOperator`, `EqualityOperator`, `LogicalOperator`, `UnaryOperator`, `UpdateOperator`, `AssignmentOperator`
- **Control & Calls**: `ConditionalExpression`, `BooleanLiteral`, `BlockStatement`, `ArrowFunction`, `CallExpression`, `MissingAwait`
- **Literals**: `StringLiteral`, `ArrayDeclaration`, `ObjectLiteral`, `Regex`, `RegexFlag`
- **Semantics**: `MethodExpression`, `OptionalChaining`, `FnValue`
- **Opt-in built-ins** (enable via `--enable-mutator` / `enabledMutators`): `ArrayElement`, `ObjectProperty`

Additional opt-in plugins (`nullishMutations`, `numericMutations`) and custom AST mutators (`MutatorPlugin`, `MutatorDefinition`, `MutantIgnorer`) are exported from [`package:mutator_dart/mutator_dart.dart`](lib/mutator_dart.dart). See [doc/mutators-and-plugins.md](doc/mutators-and-plugins.md).

---

## CI Integration

Example GitHub Actions step running diff-driven mutation testing on pull requests:

```yaml
- name: Ensure base branch is available
  run: git fetch origin main:refs/remotes/origin/main

- name: Mutation gate
  run: mutator --since origin/main --time-budget 600 --fail-on-survived --reporter text --reporter json
  env:
    CI: 'true'
```

- When `GITHUB_ACTIONS` is set (without `--reporter agent`), undetected mutants are emitted as workflow annotations (`::error` / `::warning`).
- For large suites, split CI runs with `--shard 1/4` .. `--shard 4/4` (each shard isolates its snapshot and default report directory).

---

## Documentation Index

- [Configuration & CLI Reference](doc/configuration.md) — `mutator.yaml` / `mutator.json`, all CLI flags, directives, `mutator.accepted.json`, and JSON schemas ([mutator.config.schema.json](schema/mutator.config.schema.json), [selection.schema.json](schema/selection.schema.json))
- [Mutators & Plugins Guide](doc/mutators-and-plugins.md) — all 22 built-in mutators, opt-in plugins, skip rules, and writing custom mutators/ignorers
- [Runners, Caching & Architecture](doc/runners-and-architecture.md) — `dart-test`, `flutter-test`, `dart-kernel`, `external` protocol v1, snapshot/checkpoint architecture, and Quint formal verification
- [Agent Skills](skills/mutator/SKILL.md) — shipped skills for AI coding agents ([mutator](skills/mutator/SKILL.md), [mutation-test-loop](skills/mutation-test-loop/SKILL.md))

---

## Development & Verification

Enable local checks with `git config core.hooksPath .githooks`. See the
[contributor workflow](CONTRIBUTING.md#verification) for pre-push verification,
minimal PR checks, Codex review and daily regression.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the contribution workflow and [AGENTS.md](AGENTS.md) for coding-agent instructions. `main` is protected: work in a worktree/branch, open a PR, and merge it through GitHub.

If you use [mise](https://mise.jdx.dev/), install the pinned Dart and Node toolchains from [mise.toml](mise.toml) and [mise.lock](mise.lock):

```sh
mise install --locked
```

Run formatting, strict static analysis, and the full test suite (including property-based tests):

```sh
dart format --output=none --set-exit-if-changed lib bin test tool specs
dart analyze --fatal-infos
dart test
# Faster: bundle test files into one generated entrypoint per worker process.
dart run tool/run_tests.dart
```

Run the unified verification script or Quint formal verification:

```sh
dart run tool/verify.dart --stage full
npm ci --ignore-scripts
bash tool/run_quint.sh
```

Run the self-hosting mutation gate (as configured in [mutator.yaml](mutator.yaml) and [mutator.accepted.json](mutator.accepted.json)):

```sh
dart run bin/mutator.dart --since origin/main --fail-on-survived
```

## Releasing

Preview the release and run it:

```sh
dart run tool/release.dart 0.1.2 --dry-run
dart run tool/release.dart 0.1.2
```

The release script verifies a clean, synchronized `main`, an unused version/tag, and that the version is not already on pub.dev. It updates `pubspec.yaml` and `lib/src/report/mte_report.dart`, prepends a `CHANGELOG.md` section generated from commits since the last tag (unless a `## <version>` section already exists, in which case it is kept as written), runs format/analyze/docs/tests, commits `chore(release): <version>`, runs `dart pub publish --force`, then creates an annotated `<version>` tag and pushes the commit and tag atomically. Use `--yes`, `--skip-tests`, `--skip-publish`, or `--no-push` when needed.

Because the script pushes the release commit and tag directly to `main`, protected branches require a maintainer with bypass permission. If direct pushes are not allowed, use a release branch. The script defaults to `--branch main` and requires the selected branch to already exist on the remote at the same commit, so push the release branch before running the script and pass `--branch <release-branch>`:

```sh
git push -u origin release/0.1.2
dart run tool/release.dart 0.1.2 --skip-publish --no-push --branch release/0.1.2
git push origin release/0.1.2
gh pr create --base main --head release/0.1.2 --fill
```

After merging the PR, the script's local preparation tag still points to the pre-merge commit. Delete it, recreate it on the merged commit, push the tag, and publish. Run the `main` commands from the original worktree where `main` is checked out:

```sh
cd /path/to/original/main-worktree
git switch main
git pull --ff-only origin main
git tag -d 0.1.2
git tag -a 0.1.2 -m "Release 0.1.2"
git push origin 0.1.2
dart pub publish --force
```

See [AGENTS.md](AGENTS.md) for the full release recipe.

---

## Acknowledgments

`mutator_dart` is a Dart/Flutter port inspired by [mizchi/mutator](https://github.com/mizchi/mutator) (`v0.5.15`, commit `d452f084b4f239b42e37eb0f83b017d276fc6e92`, MIT License). Its core architecture—including `cyrb53` hashing, position-independent scope tracking, mutation switching, weak mutation, arid suppression, incremental snapshot planning, reporter formats, and shipped agent skills—is adapted from `mizchi/mutator`.
