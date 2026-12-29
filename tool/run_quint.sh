#!/usr/bin/env bash
# Formal verification for mutator_dart with Quint + qntgen.
#
# - Checks specs with randomized Quint simulation and bounded Apalache model checking.
# - Lowers Quint specs to Portable Model IR and verifies committed generated
#   Dart models and MBT harnesses are up to date.
# - Generates official Quint MBT ITF traces and replays them against the
#   generated Dart state machines and production implementation adapters.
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
APALACHE_VERSION="0.62.4"
APALACHE_SHA256="8ac8488422c30d552735bae11b92a2d014d8e02e8608702acc08f9a2d8a9abb2"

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

max_steps_for() {
  case "$1" in
    run_clock|incremental_cache)
      echo 30
      ;;
    sharded_scheduler)
      echo 10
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

ensure_apalache_distribution() {
  local quint_home="${QUINT_HOME:-$HOME/.quint}"
  local distribution_dir="$quint_home/apalache-dist-$APALACHE_VERSION/apalache"
  local checksum_marker="$distribution_dir/.mutator-dart-sha256"
  if [[ -x "$distribution_dir/bin/apalache-mc" && -f "$checksum_marker" ]] &&
    [[ "$(<"$checksum_marker")" == "$APALACHE_SHA256" ]]; then
    return
  fi

  local archive="$TMP_DIR/apalache.tgz"
  local unpack_dir="$TMP_DIR/apalache-unpacked"
  echo "Downloading checksum-pinned Apalache $APALACHE_VERSION"
  curl -fsSL --retry 3 \
    "https://github.com/apalache-mc/apalache/releases/download/v$APALACHE_VERSION/apalache.tgz" \
    -o "$archive"
  python3 - "$archive" "$APALACHE_SHA256" <<'PY'
import hashlib
import pathlib
import sys

archive = pathlib.Path(sys.argv[1])
expected = sys.argv[2]
digest = hashlib.sha256()
with archive.open("rb") as stream:
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        digest.update(chunk)
actual = digest.hexdigest()
if actual != expected:
    raise SystemExit(
        f"Apalache SHA-256 mismatch: expected {expected}, got {actual}"
    )
print(f"Apalache SHA-256 verified: {actual}")
PY

  mkdir -p "$unpack_dir"
  tar -xzf "$archive" -C "$unpack_dir"
  if [[ ! -x "$unpack_dir/apalache/bin/apalache-mc" ]]; then
    echo "Apalache archive did not contain apalache/bin/apalache-mc" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$distribution_dir")"
  if [[ -e "$distribution_dir" ]]; then
    mv "$distribution_dir" "$TMP_DIR/unverified-apalache"
  fi
  mv "$unpack_dir/apalache" "$distribution_dir"
  printf '%s\n' "$APALACHE_SHA256" > "$checksum_marker"
}

echo "==> Quint simulation and invariant checks"
for model in "${MODELS[@]}"; do
  invariants="$(invariants_for "$model")"
  echo "-- $model: $invariants"
  # shellcheck disable=SC2086
  "$QUINT_BIN" run "$SPEC_DIR/$model.qnt" --main "$model" \
    --invariants $invariants \
    --max-steps=30 --n-traces=100 --max-samples=1000 --seed=0x42 \
    --backend=typescript --verbosity=1
done

echo "==> Quint progress observation: sharded_scheduler"
"$QUINT_BIN" run "$SPEC_DIR/sharded_scheduler.qnt" --main sharded_scheduler \
  --no-invariant --observation allJobsSettledOrUnsettled \
  --max-steps=40 --n-traces=1 --max-samples=1000 --seed=0x42 \
  --backend=typescript --verbosity=1

echo "==> Quint bounded invariant verification with Apalache"
ensure_apalache_distribution
for model in "${MODELS[@]}"; do
  invariants="$(invariants_for "$model")"
  max_steps="$(max_steps_for "$model")"
  echo "-- $model (max steps: $max_steps): $invariants"
  # shellcheck disable=SC2086
  "$QUINT_BIN" verify "$SPEC_DIR/$model.qnt" --main "$model" \
    --invariants $invariants --max-steps="$max_steps" \
    --apalache-version="$APALACHE_VERSION" --verbosity=1
done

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
    --backend=typescript --verbosity=1 \
    --out-itf="$trace_dir/${model}_{seq}.itf.json"
  TRACE_DIRS+=("$trace_dir")
  GENERATED_TESTS+=("$GEN_DIR/$model/test/${model}_mbt_test.dart")
done

GENERATED_TESTS+=("$ROOT_DIR/test/formal/production_mbt_test.dart")

echo "==> Replay official Quint traces against generated models and production code"
env_args=()
for i in "${!MODELS[@]}"; do
  model="${MODELS[i]}"
  env_name="QUINT_MBT_TRACE_DIR_$(printf '%s' "$model" | tr '[:lower:]' '[:upper:]')"
  env_args+=("$env_name=${TRACE_DIRS[i]}")
done
env "${env_args[@]}" "$DART_BIN" test "${GENERATED_TESTS[@]}"

echo "==> Quint formal verification passed"
