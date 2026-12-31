#!/usr/bin/env bash
# CalVer: YY.MMDD.Patch — no leading zero on MMDD (e.g. 26.210.0 for Feb 10, 2026).
# Patch resets daily and auto-increments from the git tags already cut today.
set -euo pipefail

today="$(date +%y).$(date +%-m%d)"

# Highest patch among tags matching today's date, e.g. v26.712.3 -> 3
latest=$(git tag --list "v${today}.*" 2>/dev/null \
  | sed -E "s/^v${today}\.//" \
  | grep -E '^[0-9]+$' \
  | sort -n | tail -1 || true)

if [[ "${1:-}" == "--next" ]]; then
  # No tag today yet -> first build of the day is .0
  if [[ -z "$latest" ]]; then patch=0; else patch=$((latest + 1)); fi
else
  patch="${latest:-0}"
fi

echo "${today}.${patch}"
