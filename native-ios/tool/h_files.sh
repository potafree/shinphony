#!/usr/bin/env bash
# Tier H for NR-73a: 1 MiB upload/download round trip against an example host
# (SHIN_H_HOST, optional SHIN_H_PORT/SHIN_H_USER/SHIN_H_PASSWORD; loopback or
# example user only, M84). Without SHIN_H_HOST the Swift H case skips.
# usage: tool/h_files.sh [--print-command]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG="$ROOT/Packages/ShinFiles"
export TMPDIR="${TMPDIR:-/tmp}"
: "${TMPDIR:?}"
TIMEOUT="${TIMEOUT:-900}"

run=(env SHIN_H_HOST="${SHIN_H_HOST:-}" SHIN_H_PORT="${SHIN_H_PORT:-}" SHIN_H_USER="${SHIN_H_USER:-}" SHIN_H_PASSWORD="${SHIN_H_PASSWORD:-}" timeout "$TIMEOUT" nice -n 10 swift test --package-path "$PKG" --filter HFilesTests)

if [ "${1:-}" = "--print-command" ]; then
  printf 'SHIN_H_HOST=%q ' "${SHIN_H_HOST:-<example-host>}"
  printf '%q ' "${run[@]}"
  printf '\n'
  exit 0
fi

if [ -z "${SHIN_H_HOST:-}" ]; then
  echo "h_files: SHIN_H_HOST unset; H case would skip (set it to an example host to run)"
  exit 0
fi

log="$(mktemp "$TMPDIR/shinfiles-h.XXXXXX")"
rc=0
"${run[@]}" >"$log" 2>&1 || rc=$?
grep -E "Test Case .*HFilesTests|Executed [0-9]+ tests" "$log" || true
if grep -q "skipped" "$log"; then
  echo "FAIL: H case was skipped despite SHIN_H_HOST being set" >&2
  rc=1
fi
rm -f "$log"
exit "$rc"
