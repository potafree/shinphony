#!/usr/bin/env bash
# NR-97 + MG-1: a Release app of the production configuration carries no spike scaffolding.
#   - no SpikeStore/SpikeLogic symbol or string;
#   - no string of the spike bundle id (`net.potafree.shinphony.spike`, from Spike.xcconfig) once the app
#     is built with the formal bundle id (Formal.xcconfig): a service, a group or a URL that still names the
#     spike identity under the production identity belongs to another app's Keychain (MG-1 item 1);
#   - no `WebKit`/`SafariServices` dylib: the app has no built-in browser, so it qualifies for App Store 4+
#     (issue #854);
#   - no `DebugStoreDemo` or `DebugAtlas` symbol or string: the debug-only App Store demo (#865) and UI
#     Visual Atlas (#891) scene harnesses mount the real UI with deterministic fixtures and must never ship
#     in a Release archive;
#   - no Remote screen Lab / Beta wording (PR-A3, 1.3.1 GA): `Remote screen (Beta)`, `Screen · Beta`,
#     `Remote screen (lab)`, `Settings › Lab` or the retired `ShinHideLabForAppStore` key, in the binary or
#     its Info.plist, on every build (the Lab is gone from spike builds too).
# The spike build itself names its own identity: that string is expected there and only there.
# `--self-test` proves the check with fixture apps before it looks at a real build; `--app DIR` checks one app.
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
CONFIG="$ROOT/Extensions/Config"

config_value() {
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$2" | head -1 | tr -d '[:space:]'
}

FORMAL_ID="$(config_value SHIN_APP_BUNDLE_ID "$CONFIG/Formal.xcconfig")"
SPIKE_ID="$(config_value SHIN_APP_BUNDLE_ID "$CONFIG/Spike.xcconfig")"
if [ -z "$FORMAL_ID" ] || [ -z "$SPIKE_ID" ] || [ "$FORMAL_ID" = "$SPIKE_ID" ]; then
  echo "release-no-spike: cannot read the formal and spike bundle ids from $CONFIG" >&2
  exit 1
fi

check_app() {
  local app="$1" plist="$1/Info.plist" problems=0
  local exe bundle binary symbols text found name webview
  exe="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$plist" 2>/dev/null || true)"
  bundle="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$plist" 2>/dev/null || true)"
  if [ -z "$exe" ] || [ ! -f "$app/$exe" ]; then
    echo "  no executable '$exe' in $app" >&2
    return 1
  fi
  binary="$app/$exe"
  webview=$(otool -L "$binary" 2>/dev/null | grep -c -E "WebKit|SafariServices" || true)
  echo "  WebKit/SafariServices: $webview link(s)"
  [ "$webview" -eq 0 ] || problems=1
  for name in SpikeStore SpikeLogic DebugStoreDemo DebugAtlas; do
    symbols=$(nm -arch arm64 "$binary" 2>/dev/null | grep -c "$name" || true)
    text=$(strings -a "$binary" | grep -c "$name" || true)
    echo "  $name: $symbols symbol(s), $text string(s)"
    [ "$symbols" -eq 0 ] && [ "$text" -eq 0 ] || problems=1
  done
  local ga_strings=("Remote screen (Beta)" "Screen · Beta" "Remote screen (lab)" "Settings › Lab" "ShinHideLabForAppStore")
  for name in "${ga_strings[@]}"; do
    # `grep -a` on the raw bytes: `strings` drops the non-ASCII `·` / `›`.
    text=$(LC_ALL=C grep -a -c -F "$name" "$binary" || true)
    found=$(LC_ALL=C grep -a -c -F "$name" "$plist" || true)
    echo "  '$name': $text binary match(es), $found Info.plist match(es)"
    [ "$text" -eq 0 ] && [ "$found" -eq 0 ] || problems=1
  done
  case "$bundle" in
    "$FORMAL_ID")
      found=$(strings -a "$binary" | grep -c -F "$SPIKE_ID" || true)
      echo "  $FORMAL_ID: $found '$SPIKE_ID' string(s)"
      [ "$found" -eq 0 ] || problems=1
      found=$(strings -a "$binary" | grep -c -F "SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING" || true)
      echo "  $FORMAL_ID: $found SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING string(s)"
      [ "$found" -eq 0 ] || problems=1
      ;;
    "$SPIKE_ID")
      echo "  $SPIKE_ID: spike identity, its own strings are expected"
      ;;
    *)
      echo "  unknown bundle id '$bundle' (formal $FORMAL_ID, spike $SPIKE_ID)" >&2
      problems=1
      ;;
  esac
  return "$problems"
}

write_fixture() {
  local dir="$1" bundle="$2" body="$3"
  mkdir -p "$dir/App.app"
  cat > "$dir/App.app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle</string>
<key>CFBundleExecutable</key><string>Shinphony</string>
</dict></plist>
PLIST
  printf '%s\n' "$body" > "$dir/App.app/Shinphony"
}

self_test() {
  local out failures=0 total=0 case_dir expect status
  out="$(mktemp -d "${TMPDIR:-/tmp}/release-no-spike-selftest.XXXXXX")" || return 1
  trap 'rm -rf "${out:-}"' EXIT
  while IFS='|' read -r name bundle body expect; do
    [ -n "$name" ] || continue
    total=$((total + 1))
    case_dir="$out/$name"
    write_fixture "$case_dir" "$bundle" "$body"
    status=0
    check_app "$case_dir/App.app" >"$out/$name.log" 2>&1 || status=1
    echo "  selftest $name: $([ "$status" -eq 0 ] && echo pass || echo fail), expected $expect"
    [ "$status" -eq "$expect" ] || { failures=$((failures + 1)); cat "$out/$name.log" >&2; }
  done <<CASES
production-with-spike-string|$FORMAL_ID|service=$SPIKE_ID.activity|1
production-clean|$FORMAL_ID|service=$FORMAL_ID.activity|0
spike-build-with-its-own-string|$SPIKE_ID|service=$SPIKE_ID.activity|0
production-with-spike-symbol|$FORMAL_ID|SpikeStore.shared|1
production-with-pro-unlock-flag|$FORMAL_ID|SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING=YES|1
production-with-debug-demo-symbol|$FORMAL_ID|DebugStoreDemoSceneRouter.shared|1
production-with-debug-atlas-symbol|$FORMAL_ID|DebugAtlasScenes.makeRoot|1
production-remote-screen-ga|$FORMAL_ID|title=Remote screen|0
production-with-remote-screen-beta|$FORMAL_ID|title=Remote screen (Beta)|1
spike-with-remote-screen-beta|$SPIKE_ID|title=Remote screen (Beta)|1
production-with-screen-beta-badge|$FORMAL_ID|badge=Screen · Beta|1
production-with-remote-screen-lab|$FORMAL_ID|toggle=Remote screen (lab)|1
production-with-hide-lab-key|$FORMAL_ID|key=ShinHideLabForAppStore|1
production-with-settings-lab-path|$FORMAL_ID|hint=Settings › Lab › Screen host|1
CASES
  if [ "$failures" -ne 0 ]; then
    echo "release-no-spike self-test: $failures fixture(s) not caught" >&2
    return 1
  fi
  echo "release-no-spike self-test: $total/$total fixtures behave"
}

if [ "${1:-}" = "--self-test" ]; then
  self_test
  exit $?
fi
self_test

case "${1:-}" in
  "") app="${SHINPHONY_APP:-}" ;;
  --app) app="${2:-}" ;;
  *) app="$1" ;;
esac
if [ -z "$app" ]; then
  echo "release-no-spike: skipped (no app build in this run)"
  exit 0
fi
check_app "$app"
