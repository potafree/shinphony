#!/usr/bin/env bash
set -euo pipefail

ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
REPO="$(cd "$ROOT/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || { TMPDIR="$(mktemp -d)"; export TMPDIR; }
TIMEOUT="${MIGRATION_TIMEOUT:-900}"

run() {
  if command -v timeout >/dev/null 2>&1; then timeout "$TIMEOUT" nice -n 10 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$TIMEOUT" nice -n 10 "$@"
  else nice -n 10 "$@"; fi
}

LOG="$(mktemp "$TMPDIR/migration-harness.XXXXXX")"
trap 'rm -f "$LOG"' EXIT

echo "== MigrationTests: swift test"
if (cd "$ROOT/MigrationTests" && run swift test) >"$LOG" 2>&1; then
  count="$(grep -E '^[[:space:]]*Executed [0-9]+ tests?, with' "$LOG" | tail -1 | sed -E 's/^[[:space:]]*Executed ([0-9]+) .*/\1/')"
  echo "  ok   MigrationTests ($(grep -E '^[[:space:]]*Executed [0-9]+ tests?, with' "$LOG" | tail -1 | sed -E 's/^[[:space:]]*//'))"
  [ "${count:-0}" -ge 10 ] || { echo "  FAIL MigrationTests: expected >= 10 tests, got ${count:-0}" >&2; exit 1; }
else
  tail -50 "$LOG" >&2
  echo "  FAIL MigrationTests" >&2
  exit 1
fi

echo "== tool/test_migration_harness.py"
if (cd "$REPO" && run python3 -m unittest tool/test_migration_harness.py) >"$LOG" 2>&1; then
  summary="$(grep -E '^Ran [0-9]+ tests' "$LOG" | tail -1)"
  count="$(printf '%s' "$summary" | sed -E 's/^Ran ([0-9]+) tests.*/\1/')"
  echo "  ok   test_migration_harness ($summary)"
  [ "${count:-0}" -ge 10 ] || { echo "  FAIL test_migration_harness: expected >= 10 tests, got ${count:-0}" >&2; exit 1; }
else
  tail -80 "$LOG" >&2
  echo "  FAIL test_migration_harness" >&2
  exit 1
fi

echo "== tool/migration_run.sh --self-test"
if (cd "$REPO" && run bash tool/migration_run.sh --self-test) >"$LOG" 2>&1; then
  while IFS= read -r line; do echo "  $line"; done <"$LOG"
else
  tail -50 "$LOG" >&2
  echo "  FAIL migration_run.sh --self-test" >&2
  exit 1
fi

if [ -n "${SHINPHONY_APP:-}" ]; then
  echo "== Release app: DebugKeychainInventory absent"
  BIN="$SHINPHONY_APP/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$SHINPHONY_APP/Info.plist" 2>/dev/null || true)"
  failed=0
  symbols="$(nm -arch arm64 "$BIN" 2>/dev/null | grep -c DebugKeychainInventory || true)"
  text="$(strings -a "$BIN" 2>/dev/null | grep -c DebugKeychainInventory || true)"
  echo "  DebugKeychainInventory: $symbols symbol(s), $text string(s)"
  [ "$symbols" -eq 0 ] && [ "$text" -eq 0 ] || failed=1
  flag="$(strings -a "$BIN" 2>/dev/null | grep -c -F -- '--dump-keychain-inventory' || true)"
  echo "  --dump-keychain-inventory: $flag string(s)"
  [ "$flag" -eq 0 ] || failed=1
  [ "$failed" -eq 0 ] || { echo "  FAIL DebugKeychainInventory found in Release app" >&2; exit 1; }
fi
