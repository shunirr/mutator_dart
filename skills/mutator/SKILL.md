---
name: mutator
description: Set up and run mutator_dart, diff-driven incremental mutation testing for Dart and Flutter projects tested with `dart test` or `flutter test`. Use when asked to add mutation testing to a Dart/Flutter package, run it on a change or in CI, read its report (killed, survived, not detected / not infected / not reached), or configure thresholds, critical regions, accepted mutants or the kernel/external runners.
license: MIT
compatibility: Dart SDK 3.13+ with `dart test` or Flutter with `flutter test`; git for `--since` and shared caches.
---

# mutator (Dart / Flutter)

`mutator` changes Dart code under test one small edit at a time (a *mutant*: `>=` to `>`, a return value to `""`, a call removed) and runs the tests covering it. A mutant no test fails on is a gap in the tests, whatever line coverage says. Results are cached per function and verified test set, so after the first run only what a change affects runs again.

To close the gaps it finds (write tests, re-check, accept equivalents), use the `mutation-test-loop` skill.

## 1. Install

```sh
dart pub global activate --source git https://github.com/shunirr/mutator_dart.git   # provides the `mutator` executable
# or run directly from a local checkout:
dart run bin/mutator.dart --help
```

- Requires Dart 3.13+ (verified on Dart 3.14.5) and a git repository for `--since`.
- Add `.mutator/` to `.gitignore`: it holds the cache (`snapshot.json`), checkpoint and reports. Commit `mutator.accepted.json` when it appears.
- The target package must have run `dart pub get` (or `flutter pub get`) so `.dart_tool/package_config.json` exists.

## 2. Pick the runner

- `--runner auto` (default) detects Flutter (`pubspec.yaml` dependencies) and selects `flutter-test`; otherwise `dart-test` runs `dart test --reporter=json` inside an isolated shadow workspace.
- `--runner dart-test` / `--runner flutter-test` select the subprocess runner explicitly.
- `--runner dart-kernel` compiles one kernel snapshot and runs mutants in warm Dart isolates (faster for many mutants on pure Dart).
- `--runner external` speaks the external protocol version 1 adapter over stdin/stdout (provide the command through `MUTATOR_EXTERNAL_COMMAND`).
- `--max-workers <n>` caps parallel test workers, `--max-heap-mb <n>` caps each worker VM old-gen heap, and `-j`/`--concurrency <n>` runs multiple sessions.

## 3. First run

```sh
mutator                              # whole project; writes .mutator/snapshot.json
mutator --since main                 # only mutants inside `git diff main`
mutator --include 'lib/core/**'      # a part of the project
mutator --typecheck --reporter agent # JSON for a coding agent, on stdout
```

- What is mutated: `lib/**/*.dart` by default; set `include` (replaces the default) and `exclude` (taken out of it), globs relative to the root. Codegen outputs (`*.g.dart`, `*.freezed.dart`, `*.gr.dart`, `*.mocks.dart`, `*.pb*.dart`) and `test/**` are excluded by default.
- Exit code 4 means the baseline tests fail without any mutant: fix them first.
- A large first run can be bounded with `--time-budget <seconds>` (after it no new mutant is type-checked or started; the rest stay `Pending` and run next time), `--mutants-per-line 1` (the rest stay `Pending` until you raise the number), or `--since`.
- Later runs reuse every result whose scope hash, test fingerprints and environment are unchanged.

## 4. Read the result

The text summary gives the score (detected / scored, in %) and lists undetected mutants by where the tests stopped short:

| group | meaning | fix |
|---|---|---|
| not detected | tests run it, nothing fails | assert on the value that differs |
| not infected | tests run it, never with an input it changes | add an input (a boundary value) |
| not reached | no test runs it | add a test case |
| possibly reached in a child process | only a spawned process may run it | test it in process, or leave it |

`dry run: 1/12 test files` is the coverage run: it re-collects only the test files a change can affect, so `0/12` on a later run is normal. `Timeout` counts as detected: the mutant made the tests hang or loop.

The label after the score is `[high]` (at or above `thresholds.high`, default 80), `[low]` (at or above `thresholds.low`, default 60) or `[danger]`. Weak mutation can decide a covered mutant that no test reaches with a different value as `Survived` without running it (listed as not infected, reason `notInfected`).

An equivalent mutant no input can observe (for example `?.` on a value whose static type is non-nullable) is recorded with `mutator accept <key> --reason "..."`. The text summary does not show keys: they are in `--reporter agent` / `json` output and GitHub annotations. Re-run with `--reporter agent` to get them.

Statuses and reporters:

- `Killed`, `Timeout`, `RuntimeError` are detected; `Survived`, `NoCoverage` are undetected; `Ignored`, `CompileError`, `Pending` are excluded from the score.
- `--reporter text` (default), `json` (`mutation-testing-elements` schema v2 in `<reportDir>/mutation.json`), `html` (self-contained `index.html`), `agent` (compact JSON on stdout for tools/agents), `simplify` (removal-type survivors, no gate effect). Reporters are repeatable.
- `--reporter json`/`html` write under `--report-dir` (default `.mutator/report`, or `.mutator/report/shard-i-of-n` with `--shard`).

## 5. Configure

Put lasting options in `mutator.yaml` (or `mutator.json`), with `"$schema"` pointing at `schema/mutator.config.schema.json`. Precedence is CLI flags > config file > defaults. Boolean flags accept `--no-*` negation.

Common keys: `include`, `exclude`, `runner`, `thresholds` (`high`, `low`, `break` fails below a score), `failOnSurvived`, `critical` (globs whose every mutant must be killed or accepted), `timeBudget`, `mutantsPerLine`, `killMatrix`, `sharedCache`, `weakMutation`, `minimalRelational`, `skipHangs`, `skipSubsumed`, `arid`, `typecheck`, `shard`.

- `--shard <index/count>` partitions mutant keys deterministically (1-based) with separate snapshots and report directories: e.g. `--shard 1/2` and `--shard 2/2`.
- `--kill-matrix` runs every covering test without early exit and reports tests that kill nothing or whose kills another test subsumes.
- `--only <key>` (repeatable) runs and reports only the listed mutants, reusing everything else from the cache; an unknown key exits 1.
- `--watch` reruns on edits, defaulting to `--since HEAD --include-test-changes` in a git repository; `--watch-throttle <ms>` coalesces changes (default 1000).
- Inline comments: `// mutator-disable-next-line`, `// mutator-disable-line`, `// mutator-disable`, `// mutator-enable`, `// mutator-critical`.
- `--skip-hangs` skips loop-advancing mutations and non-positive helper steps; `--minimal-relational` uses the minimal relational set and skips lower-bound equivalents; `--skip-subsumed` skips coarse mutants containing a finer mutant; `--no-arid` runs logging-only code too; `--no-weak-mutation` disables not-infected short-circuiting.

## 6. Subcommands

```sh
mutator accept <key>... --reason <text> [options]   # record accepted mutants with where metadata
mutator select-tests --since <ref> [--format files|json] [options]   # rank impacted tests
mutator skipped [--format text|json] [options]      # list candidates removed by skip rules
mutator init-skill [--dir <dir>] [--force]          # copy shipped Agent Skills (default .claude/skills)
```

- `accept` validates keys against the current instrumentation, refuses unknown keys, and writes `mutator.accepted.json`.
- `select-tests` uses a warm snapshot (or static Dart imports on a first run) and emits `selection.schema.json` v1 JSON with `files`, `killers`, `covering`, `changedTests` and `detections`.
- `skipped` reports skip-rule categories (`duplicate`, `subsumed`, `equivalent`, ...) and the justifying mutant key without running tests.
- `init-skill` copies both shipped skills; a modified copy aborts before writing anything unless `--force` is passed.

## 7. CI

Run on the diff with the cache kept between runs:

```yaml
- run: dart pub global activate --source git https://github.com/shunirr/mutator_dart.git
- run: mutator --since origin/main --time-budget 600 --reporter json --reporter text
```

Gate with `--fail-on-survived` or `thresholds.break` once the baseline is known. `--shared-cache` stores validated snapshots in the Git common directory keyed by environment so worktrees can reuse them. With `GITHUB_ACTIONS=true` (and without `--reporter agent`) undetected mutants are emitted as workflow annotations.

## Agent skills

These skills ship in `skills/`: `mutator` and `mutation-test-loop`. Copy them into `.claude/skills/` with `mutator init-skill [--dir <dir>]` (rerun with `--force` after upgrading mutator).

## Exit codes

| code | meaning |
|---|---|
| 0 | ok |
| 1 | invalid options or config file, an `--only` key that matches no mutant, or a runner that cannot start |
| 2 | quality gate failed: score below `thresholds.break`, a survivor with `--fail-on-survived`, or an undetected or pending mutant in a critical region |
| 4 | tests fail without mutants (baseline) |
