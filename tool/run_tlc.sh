#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAVA_BIN="${JAVA_BIN:-}"
TLA_JAR="${TLA_JAR:-${HOME}/.local/share/tla/tla2tools.jar}"

if [[ -z "$JAVA_BIN" ]]; then
  if command -v java >/dev/null 2>&1; then
    JAVA_BIN="$(command -v java)"
  elif command -v mise >/dev/null 2>&1; then
    JAVA_BIN="$(mise which java)"
  else
    echo "Java was not found; set JAVA_BIN to a Java 17 executable." >&2
    exit 1
  fi
fi

if [[ ! -x "$JAVA_BIN" ]]; then
  echo "JAVA_BIN is not executable: $JAVA_BIN" >&2
  exit 1
fi
if [[ ! -f "$TLA_JAR" ]]; then
  echo "TLA+ tools jar was not found: $TLA_JAR" >&2
  exit 1
fi

TLC_META_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mutator-tlc.XXXXXX")"
trap 'python3 -c '\''import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)'\'' "$TLC_META_DIR"' EXIT

for model in ShardedScheduler IncrementalCache RunClock; do
  echo "Checking ${model}.tla"
  "$JAVA_BIN" -cp "$TLA_JAR" tlc2.TLC \
    -metadir "$TLC_META_DIR" \
    -config "$ROOT_DIR/specs/tla/${model}.cfg" \
    "$ROOT_DIR/specs/tla/${model}.tla"
done
