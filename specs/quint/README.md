# Quint formal specifications

These executable Quint specifications replace the previous TLA+ models. They
describe the deterministic state machines behind the scheduler, incremental
cache, and run clock; qntgen lowers each spec into Dart model code and an MBT
harness, which are checked against official Quint traces.

| Model | Spec | Generated Dart model | MBT test | Invariants |
| --- | --- | --- | --- | --- |
| Run clock | [run_clock.qnt](run_clock.qnt) | [run_clock.g.dart](generated/run_clock/lib/run_clock.g.dart) | [run_clock_mbt_test.dart](generated/run_clock/test/run_clock_mbt_test.dart) | `pausedWhileLoading`, `noNegativeBudget`, `atMostOneExpiry` |
| Incremental cache | [incremental_cache.qnt](incremental_cache.qnt) | [incremental_cache.g.dart](generated/incremental_cache/lib/incremental_cache.g.dart) | [incremental_cache_mbt_test.dart](generated/incremental_cache/test/incremental_cache_mbt_test.dart) | `noStaleVerdictReuse`, `crashResumeEquivalence`, `atomicPublishConsistency` |
| Sharded scheduler | [sharded_scheduler.qnt](sharded_scheduler.qnt) | [sharded_scheduler.g.dart](generated/sharded_scheduler/lib/sharded_scheduler.g.dart) | [sharded_scheduler_mbt_test.dart](generated/sharded_scheduler/test/sharded_scheduler_mbt_test.dart) | `noDoubleSettle`, `noShardDuringPrecheck`, `killMatrixCombinesAllNonTimeoutShards`, `deadlineOverrunAtMostInFlight` (progress observation: `allJobsSettledOrUnsettled`) |

## Tooling

The toolchain is pinned in the repository root:

- Node.js `24.16.0` via [mise.toml](../../mise.toml) / [mise.lock](../../mise.lock)
- `@informalsystems/quint` `0.35.1` and `@shunirr/qntgen` `0.1.0` via
  [package.json](../../package.json) / [package-lock.json](../../package-lock.json)
  (`npm ci --ignore-scripts`)
- `qntgen_dart` / `qntgen_mbt` `^0.1.0` as Dart dev dependencies

Generated files carry `// GENERATED CODE - DO NOT MODIFY BY HAND.` headers with
the Quint version, IR fingerprint, and generator version. Do not edit them by
hand.

## Running verification

```sh
npm ci --ignore-scripts
bash tool/run_quint.sh
```

The script checks each spec's invariants with `quint run`, checks qntgen's
supported subset, compiles Portable Model IR, regenerates Dart into a temp
directory and diffs it against the committed generated files, generates
official `quint run --mbt` ITF traces, and replays them through the generated
Dart state machines with `qntgen_mbt`.

To regenerate the committed Dart models and MBT harnesses after editing a
spec:

```sh
bash tool/run_quint.sh --update
```

`tool/run_quint.sh --update` only rewrites generated files; commit them with
the spec change. CI fails if committed generated artifacts drift.
