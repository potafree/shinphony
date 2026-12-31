#!/usr/bin/env bash
# NR-66: check.sh tests only Packages/*; this runs the extensions' host tests: `swift test` in Extensions/Kit
# (Live Activity follow / start sync / recovery, private notifications, the widget's ContentState decoder) and
# the Notification Service Extension's own checks in Extensions/NotificationService/Tests (pass count unchanged).
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
KIT_TIMEOUT="${EXTENSIONS_KIT_TIMEOUT:-900}"
run() {
  if command -v timeout >/dev/null 2>&1; then timeout "$KIT_TIMEOUT" nice -n 10 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$KIT_TIMEOUT" nice -n 10 "$@"
  else nice -n 10 "$@"; fi
}
LOG="$(mktemp "$TMPDIR/extensions-kit.XXXXXX")"
SCRATCH_ARGS=()
if [ -n "${SWIFT_SCRATCH_PATH:-}" ]; then
  SCRATCH_ARGS=(--scratch-path "$SWIFT_SCRATCH_PATH")
fi
echo "== Extensions/Kit: swift test"
if (cd "$ROOT/Extensions/Kit" && run swift test ${SCRATCH_ARGS[@]+"${SCRATCH_ARGS[@]}"}) >"$LOG" 2>&1; then
  echo "  ok   Extensions/Kit ($(grep -E '^[[:space:]]*Executed [0-9]+ tests?, with' "$LOG" | tail -1 | sed -E 's/^[[:space:]]*//'))"
else
  tail -40 "$LOG" >&2
  echo "  FAIL Extensions/Kit (log $LOG)" >&2
  exit 1
fi
echo "== native-ios/Extensions/NotificationService/Tests"
run xcrun swift "$ROOT/Extensions/NotificationService/Tests/vectors.swift" >"$LOG" 2>&1 \
  || { cat "$LOG" >&2; echo "  FAIL vectors.swift" >&2; exit 1; }
echo "  ok   vectors.swift ($(grep -c '^ok ' "$LOG") vector check(s), $(grep -c '^FAIL' "$LOG" || true) failed)"
run sh "$REPO/tool/test_delivered_facts.sh" >"$LOG" 2>&1 \
  || { cat "$LOG" >&2; echo "  FAIL delivered_facts.swift" >&2; exit 1; }
echo "  ok   delivered_facts.swift ($(grep -c '^ *expect(' "$ROOT/Extensions/NotificationService/Tests/delivered_facts.swift") expectations, $(tail -1 "$LOG"))"
rm -f "${LOG:?}"
