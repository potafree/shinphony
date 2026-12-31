#!/usr/bin/env bash
# M95: the app binary defines each native entry point exactly once.
set -euo pipefail
if [ -z "${SHINPHONY_APP:-}" ]; then
  echo "app-symbols: skipped (no app build in this run)"
  exit 0
fi
BIN="$SHINPHONY_APP/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$SHINPHONY_APP/Info.plist")"
SYMS="$(nm -arch arm64 "$BIN")"
failed=0
for sym in ghostty_terminal_new libssh2_session_init_ex; do
  count=$(printf '%s\n' "$SYMS" | grep -cE "^[0-9a-f]+ [TtSsDd] _${sym}\$" || true)
  echo "  $sym: $count definition(s)"
  [ "$count" -eq 1 ] || failed=1
done
exit "$failed"
