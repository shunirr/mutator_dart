#!/usr/bin/env bash
# Print a boolean so Git failures are distinct from a clean diff.
set -euo pipefail
base=${1-}
head=${2:-HEAD}
if [[ -z "$base" || "$base" =~ ^0+$ ]] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
  echo true
  exit 0
fi
paths=$(mktemp)
trap 'rm -f "$paths"' EXIT
git diff --name-only --no-renames -z "$base" "$head" -- >"$paths"
while IFS= read -r -d '' path; do
  case "$path" in
    skills/*|.githooks/*|.github/workflows/*|*.dart) ;;
    *.md|doc/*|LICENSE|.gitignore|.github/ISSUE_TEMPLATE/*|.github/PULL_REQUEST_TEMPLATE/*|.github/dependabot.yml) continue ;;
  esac
  echo true
  exit 0
done <"$paths"
echo false
