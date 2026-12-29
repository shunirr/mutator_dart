#!/usr/bin/env bash
# Formal verification for mutator_dart with Quint + qntgen.
#
# - Checks specs and invariants with the official Quint CLI.
# - Lowers Quint specs to Portable Model IR and verifies committed generated
#   Dart models and MBT harnesses are up to date.
# - Generates official Quint MBT ITF traces and replays them against the
#   generated Dart state machines via qntgen_mbt.
#
# Usage: bash tool/run_quint.sh [--update]
#   --update  regenerate specs/quint/generated/ from the specs before testing.

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

UPDATE=0
for arg in "$@"; do
  case "$arg" in
    --update)
      UPDATE=1
      ;;
    -h|--help)
      echo "Usage: bash tool/run_quint.sh [--update]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 64
      ;;
  esac
done

QUINT_BIN="${QUINT_BIN:-$ROOT_DIR/node_modules/.bin/quint}"
QNTGEN_BIN="${QNTGEN_BIN:-$ROOT_DIR/node_modules/.bin/qntgen}"
if [[ -z "${DART_BIN:-}" ]]; then
  if command -v dart >/dev/null 2>&1; then
    DART_BIN="$(command -v dart)"
  elif command -v mise >/dev/null 2>&1; then
    DART_BIN="$(mise which dart)"
  else
    echo "Dart was not found; set DART_BIN or install Dart via mise." >&2
    exit 1
  fi
fi
if [[ ! -x "$DART_BIN" ]]; then
  echo "DART_BIN is not executable: $DART_BIN" >&2
  exit 1
fi
if [[ ! -x "$QUINT_BIN" || ! -x "$QNTGEN_BIN" ]]; then
  echo "Quint/qntgen are missing; run 'npm ci --ignore-scripts' first." >&2
  exit 1
fi

MODELS=(run_clock incremental_cache sharded_scheduler)
SPEC_DIR="$ROOT_DIR/specs/quint"
GEN_DIR="$SPEC_DIR/generated"

invariants_for() {
  case "$1" in
    run_clock)
      echo "pausedWhileLoading noNegativeBudget atMostOneExpiry"
      ;;
    incremental_cache)
      echo "noStaleVerdictReuse crashResumeEquivalence atomicPublishConsistency"
      ;;
    sharded_scheduler)
      echo "noDoubleSettle noShardDuringPrecheck killMatrixCombinesAllNonTimeoutShards deadlineOverrunAtMostInFlight"
      ;;
    *)
      echo "Unknown model: $1" >&2
      exit 1
      ;;
  esac
}

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mutator-quint.XXXXXX")"
cleanup() {
  python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$TMP_DIR"
}
trap cleanup EXIT

echo "==> Quint simulation and invariant checks"
for model in "${MODELS[@]}"; do
  invariants="$(invariants_for "$model")"
  echo "-- $model: $invariants"
  # shellcheck disable=SC2086
  "$QUINT_BIN" run "$SPEC_DIR/$model.qnt" --main "$model" \
    --invariants $invariants \
    --max-steps=30 --n-traces=100 --max-samples=1000 --seed=0x42 --verbosity=1
done

echo "==> Quint progress observation: sharded_scheduler"
"$QUINT_BIN" run "$SPEC_DIR/sharded_scheduler.qnt" --main sharded_scheduler \
  --no-invariant --observation allJobsSettledOrUnsettled \
  --max-steps=40 --n-traces=1 --max-samples=1000 --seed=0x42 --verbosity=1

echo "==> qntgen subset check, IR compile, and generated Dart verification"
for model in "${MODELS[@]}"; do
  echo "-- $model"
  "$QNTGEN_BIN" check "$SPEC_DIR/$model.qnt" --main "$model"
  "$QNTGEN_BIN" compile "$SPEC_DIR/$model.qnt" --main "$model" \
    --out "$TMP_DIR/$model.ir.json"
  if [[ "$UPDATE" -eq 1 ]]; then
    rm -rf "$GEN_DIR/$model"
    "$DART_BIN" run qntgen_dart:generate \
      --ir "$TMP_DIR/$model.ir.json" \
      --out "$GEN_DIR/$model/lib" \
      --test-out "$GEN_DIR/$model/test"
  else
    "$DART_BIN" run qntgen_dart:generate \
      --ir "$TMP_DIR/$model.ir.json" \
      --out "$TMP_DIR/gen/$model/lib" \
      --test-out "$TMP_DIR/gen/$model/test"
    if ! diff -ru "$GEN_DIR/$model" "$TMP_DIR/gen/$model"; then
      echo "Generated formal artifacts are out of date." >&2
      echo "Run: bash tool/run_quint.sh --update" >&2
      exit 1
    fi
  fi
done

echo "==> Generate official Quint MBT traces"
TRACE_DIRS=()
GENERATED_TESTS=()
for model in "${MODELS[@]}"; do
  trace_dir="$TMP_DIR/traces/$model"
  mkdir -p "$trace_dir"
  "$QUINT_BIN" run "$SPEC_DIR/$model.qnt" --main "$model" --mbt \
    --seed=0x42 --max-steps=30 --n-traces=30 --max-samples=1000 \
    --verbosity=1 --out-itf="$trace_dir/${model}_{seq}.itf.json"
  TRACE_DIRS+=("$trace_dir")
  GENERATED_TESTS+=("$GEN_DIR/$model/test/${model}_mbt_test.dart")
done

echo "==> Replay official Quint traces against generated Dart models"
env_args=()
for i in "${!MODELS[@]}"; do
  model="${MODELS[i]}"
  env_name="QUINT_MBT_TRACE_DIR_$(printf '%s' "$model" | tr '[:lower:]' '[:upper:]')"
  env_args+=("$env_name=${TRACE_DIRS[i]}")
done
env "${env_args[@]}" "$DART_BIN" test "${GENERATED_TESTS[@]}"

echo "==> Quint formal verification passed"
