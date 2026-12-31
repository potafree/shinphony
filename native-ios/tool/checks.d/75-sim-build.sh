#!/usr/bin/env bash
# NR-98 (approved scope): build the Shinphony scheme for the iOS Simulator so a simulator-only API break
# (e.g. #540, FrameClock) fails check.sh instead of surfacing at B time. Skips when the Simulator SDK is missing.
# M119 (#579): also `build-for-testing` (the ShinphonyUITests bundle builds via the scheme's test action)
# and assert both app extensions are embedded in the built app with the expected bundle ids
# (<app id>.NotificationService, <app id>.TaskActivity — the spike ids while Active.xcconfig is Spike).
# Prints elapsed seconds per step.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
case "${TMPDIR:-}" in
  ""|/var/folders/*/*/T|/var/folders/*/*/T/) [ -d /tmp ] && TMPDIR=/tmp ;;
esac
export TMPDIR="${TMPDIR:-/tmp}"
SIM_TIMEOUT="${SIM_BUILD_TIMEOUT:-1800}"
if ! xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
  echo "sim-build: SKIPPED: the iOS Simulator SDK is not installed (xcrun --sdk iphonesimulator failed)"
  exit 0
fi
DERIVED="$TMPDIR/shinphony-sim-build-$(printf %s "$ROOT" | shasum | cut -c1-8)"
APPEX_DIR="$DERIVED/Build/Products/Debug-iphonesimulator/Shinphony.app/PlugIns"
APP_PLIST="$DERIVED/Build/Products/Debug-iphonesimulator/Shinphony.app/Info.plist"
LOG="$(mktemp "$TMPDIR/sim-build.XXXXXX")"
run() {
  if command -v timeout >/dev/null 2>&1; then timeout "$SIM_TIMEOUT" nice -n 10 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then gtimeout "$SIM_TIMEOUT" nice -n 10 "$@"
  else nice -n 10 "$@"; fi
}
xcodebuild_step() {
  local label="$1"; shift
  local start=$SECONDS
  echo "== Shinphony: xcodebuild $label (generic iOS Simulator, no codesign)"
  if run xcodebuild "$@" -project "$ROOT/Shinphony.xcodeproj" -scheme Shinphony -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO >"$LOG" 2>&1; then
    echo "  sim-build $label: ok in $((SECONDS - start))s"
  else
    grep -E "error:" "$LOG" | head -20 >&2 || true
    tail -20 "$LOG" >&2
    echo "  sim-build $label: FAILED (log $LOG)" >&2
    exit 1
  fi
}
xcodebuild_step build build
xcodebuild_step build-for-testing build-for-testing

# Both appex embedded, with ids derived from the built app's own bundle id.
appex_start=$SECONDS
app_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP_PLIST" 2>/dev/null || true)"
if [ -z "$app_id" ] || [ ! -d "$APPEX_DIR" ]; then
  echo "  sim-build appex: FAILED (app id '$app_id', PlugIns dir $APPEX_DIR missing)" >&2
  exit 1
fi
found=""
for appex in "$APPEX_DIR"/*.appex; do
  [ -e "$appex" ] || continue
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$appex/Info.plist" 2>/dev/null || true)"
  found="$found $id"
  echo "  sim-build appex embedded: $id ($(basename "$appex"))"
done
for suffix in NotificationService TaskActivity; do
  case " $found " in
    *" $app_id.$suffix "*) ;;
    *) echo "  sim-build appex: FAILED ($app_id.$suffix not embedded; found:$found)" >&2; exit 1 ;;
  esac
done
echo "  sim-build appex: ok in $((SECONDS - appex_start))s (app $app_id)"
rm -f "${LOG:?}"
