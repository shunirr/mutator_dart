# Runners, Caching & Architecture

This guide covers how `mutator_dart` executes tests, caches incremental state, integrates external runners, and verifies concurrency/cache invariants.

---

## Architecture Overview

```text
CLI / Config (cli_runner.dart, config.dart, options.dart)
  └─> Orchestrator (run.dart)
        ├─> Git & Impact (git_client.dart, since.dart, test_impact.dart, select_tests.dart)
        ├─> AST & Scopes (walker.dart, scope_tracker.dart, facts.dart, callgraph.dart)
        ├─> Mutators & Instrumenter (registry.dart, placement.dart, emit.dart, instrument.dart)
        ├─> Static Typecheck & Equivalence (checker.dart, diagnostic_diff.dart, equivalence.dart)
        ├─> Incremental Planner & Cache (plan.dart, reuse.dart, snapshot_store.dart, coverage_cache.dart)
        ├─> Sharded Executor & Checkpoint (shard_scheduler.dart, checkpoint.dart, run_clock.dart, timeout_retry.dart)
        ├─> Concrete Runner Session (dart_test_session.dart, kernel_session.dart, external_adapter.dart)
        └─> Reporters & Quality Gates (text_report.dart, mte_report.dart, agent_report.dart, simplify_report.dart, gate.dart)
```

---

## Runners

### `dart-test` and `flutter-test` (`DartTestSession`)

Implemented in [dart_test_session.dart](../lib/src/runner/dart_test_session.dart), [shadow_workspace.dart](../lib/src/runner/shadow_workspace.dart), [runtime_package.dart](../lib/src/runner/runtime_package.dart), and [process_guard.dart](../lib/src/runner/process_guard.dart):

1. Creates an isolated **shadow workspace** and rewrites `.dart_tool/package_config.json` so mutated sources and the generated `_mutator_runtime` package resolve cleanly without touching your working tree.
2. Instruments target Dart files once using Dart 3 record wrappers and weak-mutation probes.
3. Executes `dart test --reporter=json` (or `flutter test --machine`), parsing NDJSON test events in real time to collect per-test coverage, weak-mutation infection sets, and hit counts.
4. Runs each mutant only against its covering tests, ordered with previous killers first, then by sibling kill count and fastest duration (`plan.dart`), exiting on the first failing test (unless `--kill-matrix` is set).
5. Uses `RunClock` (pausing timeouts while suites are still loading) and `ProcessGuard` to cleanly terminate hung test subprocess trees.

### `dart-kernel` (`KernelIsolateSession`)

Implemented in [kernel_session.dart](../lib/src/runner/kernel_session.dart):

- Rewrites instrumented files to import `_mutator_runtime`, neutralizes unviable mutants that fail static analysis so the shared program compiles, compiles a single `.dill` kernel snapshot once via `dart compile kernel`, and runs each mutant in a fresh `Isolate.spawnUri` worker.
- Ideal for pure Dart packages with many mutants where subprocess startup overhead dominates.
- Aborts hung isolates immediately with `Isolate.immediate`.

### `external` (`ExternalAdapterSession`, Protocol v1)

Implemented in [external_adapter.dart](../lib/src/runner/external_adapter.dart). When `--runner external` is selected, `mutator` reads the adapter command from `MUTATOR_EXTERNAL_COMMAND` (either whitespace-separated or a JSON string array) and invokes it for each operation, sending one JSON object on `stdin` and reading one JSON response on `stdout`:

- Request envelope: `{"protocol": 1, "op": "<op>", ...}`
- Operations (`adapterOperations`):
  1. `describe` -> `{ "protocol": 1, "op": "describe", "name": "...", "extension": ".ext", "globalPaths": ["..."] }`
  2. `fingerprint` -> `{ "protocol": 1, "op": "fingerprint", "stamp": "..." }`
  3. `discover` (receives `workDir`, `jobs`) -> `{ "protocol": 1, "op": "discover", "records": [{ "id": "...", "file": "...", "line": 1, "end": 1, "scope": [1, 10], "operator": "...", "coveredBy": ["..."] }] }`
  4. `baseline` (receives `workDir`, `jobs`) -> `{ "protocol": 1, "op": "baseline", "passed": true }`
  5. `execute` (receives `workDir`, `jobs`, `ids`, `inventory`) -> `{ "protocol": 1, "op": "execute", "records": [{ ..., "outcome": "CaughtMutant" | "MissedMutant" | "Unviable" | "Timeout" }] }`

All responses are strictly validated against the discovered inventory and requested mutant IDs.

---

## Incremental Caching, Checkpoints & Sharding

### Position-Independent Scopes & Keys

- [scope_tracker.dart](../lib/src/ast/scope_tracker.dart) assigns hierarchical, position-independent `Scope.id`s (`ClassName.method`, `outer>inner`, `<top:xxxxxx>`) and normalizes whitespace/comments while replacing nested function bodies with `\u0192` holes. Editing a comment or an inner closure does not invalidate unrelated enclosing scopes.
- Mutant keys and hashes use exact 32-bit `cyrb53` ([hash.dart](../lib/src/core/hash.dart)).

### Snapshots (`snapshot.json`) & `--shared-cache`

- [snapshot_store.dart](../lib/src/cache/snapshot_store.dart) persists format v2 compact snapshots (deduplicated string/id tables) using atomic temp-file writes and renames.
- Snapshots record tool version, mutation settings, environment hash (`pubspec.yaml`, `pubspec.lock`, `analysis_options.yaml`, `dart_test.yaml`), test fingerprints, scope hashes, coverage hits, and per-mutant verdicts.
- `--shared-cache` stores snapshots inside the Git common directory (`<git-common-dir>/mutator/...`) keyed by scope and environment so multiple Git worktrees share verified verdicts.

### SQLite Resume Checkpoint (`.resume.sqlite`)

- [checkpoint.dart](../lib/src/exec/checkpoint.dart) persists completed mutant verdicts incrementally to `.resume.sqlite` (`WITHOUT ROWID`, `PRAGMA busy_timeout = 5000`, with a JSONL fallback).
- If a run is interrupted (`Ctrl-C` / CI timeout), re-running the same command resumes from completed verdicts without re-executing finished mutants.

### CI Sharding (`--shard <index/count>`)

- [ci_shard.dart](../lib/src/core/ci_shard.dart) deterministically partitions mutant keys across `1 <= index <= count` independently of coverage or timings, isolating snapshots and default report directories under `shard-<i>-of-<n>`.

---

## Formal Verification & Deterministic Quality Gates

Concurrency and cache safety invariants are modeled in executable [Quint](https://github.com/quint-co/quint) specifications (`specs/quint/`). qntgen lowers each spec to a Portable Model IR and generates a Dart state machine plus an MBT harness under `specs/quint/generated/`; CI checks invariants with randomized `quint run` simulation and Apalache-backed `quint verify` to 30 steps for the run clock and cache models and 10 steps for the scheduler. Official Quint ITF traces are replayed against both the generated models and production adapters for `RunClock`, checkpoint/snapshot persistence, and `runSharded`. These bounded checks do not establish behavior beyond the configured depths:

| Model | Quint Spec | Generated Dart Model / MBT Test | Verified Invariants |
| --- | --- | --- | --- |
| Sharded Scheduler | [sharded_scheduler.qnt](../specs/quint/sharded_scheduler.qnt) | [sharded_scheduler.g.dart](../specs/quint/generated/sharded_scheduler/lib/sharded_scheduler.g.dart) / [sharded_scheduler_mbt_test.dart](../specs/quint/generated/sharded_scheduler/test/sharded_scheduler_mbt_test.dart) | `noDoubleSettle`, `noShardDuringPrecheck`, `killMatrixCombinesAllNonTimeoutShards`, `deadlineOverrunAtMostInFlight` (`allJobsSettledOrUnsettled` progress observation) |
| Incremental Cache | [incremental_cache.qnt](../specs/quint/incremental_cache.qnt) | [incremental_cache.g.dart](../specs/quint/generated/incremental_cache/lib/incremental_cache.g.dart) / [incremental_cache_mbt_test.dart](../specs/quint/generated/incremental_cache/test/incremental_cache_mbt_test.dart) | `noStaleVerdictReuse`, `crashResumeEquivalence`, `atomicPublishConsistency` |
| Run Clock | [run_clock.qnt](../specs/quint/run_clock.qnt) | [run_clock.g.dart](../specs/quint/generated/run_clock/lib/run_clock.g.dart) / [run_clock_mbt_test.dart](../specs/quint/generated/run_clock/test/run_clock_mbt_test.dart) | `pausedWhileLoading`, `noNegativeBudget`, `atMostOneExpiry` |
| Span Edit Algebra | — | [span_edit_model_test.dart](../test/formal/span_edit_model_test.dart) (Dart property test) | Disjointness, nested wrap preservation, offset monotonicity |

Generated formal-model files are deterministic and must not be edited by hand;
see [specs/quint/README.md](../specs/quint/README.md). Run all checks locally:

```sh
dart run tool/verify.dart --stage full
npm ci --ignore-scripts
bash tool/run_quint.sh
```
