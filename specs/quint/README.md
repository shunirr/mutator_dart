# Quint formal specifications

These executable Quint specifications replace the previous TLA+ models. They
describe the deterministic state machines behind the scheduler, incremental
cache, and run clock; qntgen lowers each spec into Dart model code and an MBT
harness, which are checked against official Quint traces. The same ITF traces
also drive adapters for the production RunClock, checkpoint/snapshot code, and
sharded scheduler in `test/formal/production_mbt_test.dart`.

| Model | Spec | Generated Dart model | MBT test | Invariants |
| --- | --- | --- | --- | --- |
| Run clock | [run_clock.qnt](run_clock.qnt) | [run_clock.g.dart](generated/run_clock/lib/run_clock.g.dart) | [run_clock_mbt_test.dart](generated/run_clock/test/run_clock_mbt_test.dart) | `pausedWhileLoading`, `noNegativeBudget`, `atMostOneExpiry` |
| Incremental cache | [incremental_cache.qnt](incremental_cache.qnt) | [incremental_cache.g.dart](generated/incremental_cache/lib/incremental_cache.g.dart) | [incremental_cache_mbt_test.dart](generated/incremental_cache/test/incremental_cache_mbt_test.dart) | `noStaleVerdictReuse`, `crashResumeEquivalence`, `atomicPublishConsistency` |
| Sharded scheduler | [sharded_scheduler.qnt](sharded_scheduler.qnt) | [sharded_scheduler.g.dart](generated/sharded_scheduler/lib/sharded_scheduler.g.dart) | [sharded_scheduler_mbt_test.dart](generated/sharded_scheduler/test/sharded_scheduler_mbt_test.dart) | `noDoubleSettle`, `noShardDuringPrecheck`, `killMatrixCombinesAllNonTimeoutShards`, `deadlineOverrunAtMostInFlight` (progress observation: `allJobsSettledOrUnsettled`) |

## Tooling

The toolchain is pinned in the repository root:

- Node.js `24.16.0` via [mise.toml](../../mise.toml) / [mise.lock](../../mise.lock)
- Temurin Java `21.0.13+9` via [mise.toml](../../mise.toml) / [mise.lock](../../mise.lock)
- `@informalsystems/quint` `0.35.1` and `@shunirr/qntgen` `0.1.0` via
  [package.json](../../package.json) / [package-lock.json](../../package-lock.json)
  (`npm ci --ignore-scripts`)
- Apalache `0.62.4`, downloaded by the verification script and checked against
  its pinned SHA-256 before extraction
- `qntgen_dart` / `qntgen_mbt` `^0.1.0` as Dart dev dependencies

Generated files carry `// GENERATED CODE - DO NOT MODIFY BY HAND.` headers with
the Quint version, IR fingerprint, and generator version. Do not edit them by
hand.

## Running verification

```sh
npm ci --ignore-scripts
bash tool/run_quint.sh
```

The script checks each spec's invariants with randomized `quint run` simulation
and with Apalache via `quint verify`. The bounds are 30 steps for the run clock
and incremental cache, and 10 steps for the sharded scheduler. It checks
qntgen's supported subset, compiles Portable Model IR, regenerates Dart into a
temp directory and diffs it against the committed generated files, generates
official `quint run --mbt` ITF traces, and replays them through the generated
Dart state machines with `qntgen_mbt` and through adapters that call the
production RunClock, JSONL and SQLite checkpoints, the snapshot store, and `runSharded`. The
scheduler model keeps at most one in-flight shard per job; broader scheduler
concurrency remains covered by `test/exec/shard_scheduler_test.dart`. The
Apalache checks establish the invariants only for executions up to their
configured bounds.

To regenerate the committed Dart models and MBT harnesses after editing a
spec:

```sh
bash tool/run_quint.sh --update
```

`tool/run_quint.sh --update` only rewrites generated files; commit them with
the spec change. CI fails if committed generated artifacts drift.

The directed scenarios under `scenarios/` exercise overlapping suites and
crashes on either side of checkpoint cleanup. Their checked-in ITF traces run
with `dart test test/formal`, including when no randomized trace directory is
configured. Regenerate them from the repository root:

```sh
for scenario in overlap before_finish after_finish; do
  case "$scenario" in
    overlap) model=run_clock; steps=5 ;;
    before_finish) model=incremental_cache; steps=7 ;;
    after_finish) model=incremental_cache; steps=8 ;;
  esac
  node_modules/.bin/quint run "specs/quint/scenarios/$scenario.qnt" \
    --step scenario --mbt --seed=0x42 --max-steps="$steps" --n-traces=1 \
    --backend=typescript --out-itf="test/formal/traces/$model/$scenario.itf.json"
done
```
