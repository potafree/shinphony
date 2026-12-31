#!/usr/bin/env bash
# NR-HITCH round 2: the Debug-only frame-gap log (AppFrameGapLog, -ShinFrameGapLog) is absent from the Release app.
set -euo pipefail
if [ -z "${SHINPHONY_APP:-}" ]; then
  echo "release-no-frame-gap-log: skipped (no app build in this run)"
  exit 0
fi
BIN="$SHINPHONY_APP/$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$SHINPHONY_APP/Info.plist")"
failed=0
for name in AppFrameGapLog ShinFrameGapLog frame-gaps.log frame-gap-watchdog; do
  symbols=$(nm -arch arm64 "$BIN" 2>/dev/null | grep -c "$name" || true)
  text=$(strings -a "$BIN" | grep -c -- "$name" || true)
  echo "  $name: $symbols symbol(s), $text string(s)"
  [ "$symbols" -eq 0 ] && [ "$text" -eq 0 ] || failed=1
done
exit "$failed"
