#!/usr/bin/env bash
# NR-98: the M3 B scenes 1-5 as XCUITests on one dedicated iPhone simulator, Dark (Astra only).
#   run_m3_scenes.sh <1-5|all> --udid <UDID> [--print-command]
# Erase the simulator first, then: simslim on <UDID> --except widgets,store.
# Ad-hoc signed (not CODE_SIGNING_ALLOWED=NO): an unsigned app on the simulator cannot write to the keychain.
# Pro unlocked for internal testing (as the spike TF build, tool/native_tf.sh): the scenes open hc, Rex and tmux
# targets, which a free tier drops to a plain shell.
# Test host (never printed): SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD; the host has hc (herdr), Rex
# and tmux so New session offers all three kinds.
#   scenes 2, 4, 5: SHIN_B_SESSION (a home row title); scene 2: SHIN_B_SECOND_SESSION;
#   scene 3: SHIN_B_NEEDS_YOU (hc row title), blocked on a question after the app's first home read.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-/Volumes/work/tmp}"
TIMEOUT="${TIMEOUT:-1800}"

usage() {
  echo "usage: $(basename "$0") <1-5|all> --udid <UDID> [--print-command]" >&2
  exit 2
}

[ $# -ge 1 ] || usage
SCENE="$1"; shift
PRINT=0
UDID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --print-command) PRINT=1 ;;
    --udid) [ $# -ge 2 ] || usage; UDID="$2"; shift ;;
    *) usage ;;
  esac
  shift
done

case "$SCENE" in
  1) CLASSES=(M3Scene1NewSessionTests) ;;
  2) CLASSES=(M3Scene2SwitcherTests) ;;
  3) CLASSES=(M3Scene3NeedsYouTests) ;;
  4) CLASSES=(M3Scene4AppearanceTests) ;;
  5) CLASSES=(M3Scene5ComposerKeyBarTests) ;;
  all) CLASSES=(M3Scene1NewSessionTests M3Scene2SwitcherTests M3Scene3NeedsYouTests M3Scene4AppearanceTests M3Scene5ComposerKeyBarTests) ;;
  *) usage ;;
esac

[ -n "$UDID" ] || { echo "run_m3_scenes: --udid is required (a dedicated simulator)" >&2; exit 2; }
if [ "$(printf '%s' "$UDID" | tr '[:upper:]' '[:lower:]')" = "booted" ]; then
  echo "run_m3_scenes: refusing 'booted'; pass the dedicated simulator's UDID" >&2
  exit 2
fi
printf '%s' "$UDID" | grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' || {
  echo "run_m3_scenes: --udid '$UDID' is not a simulator UDID" >&2
  exit 2
}

NAMES=(SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD SHIN_B_SESSION SHIN_B_SECOND_SESSION SHIN_B_NEEDS_YOU)
CMD=(xcodebuild test -project "$ROOT/Shinphony.xcodeproj" -scheme Shinphony -destination "id=$UDID"
  -derivedDataPath "$TMPDIR/m3-scenes"
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
  "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING"
  "GCC_PREPROCESSOR_DEFINITIONS=DEBUG=1 SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING=1")
for c in "${CLASSES[@]}"; do CMD+=("-only-testing:ShinphonyUITests/$c"); done

if [ "$PRINT" -eq 1 ]; then
  printf 'env'
  for n in "${NAMES[@]}"; do printf ' TEST_RUNNER_%s="$%s"' "$n" "$n"; done
  printf ' timeout %s nice -n 10' "$TIMEOUT"
  printf ' %q' "${CMD[@]}"
  printf '\n'
  exit 0
fi

if [ "${SIM_TEST_ASTRA:-}" != "1" ]; then
  echo "run_m3_scenes: simulator runs are Astra-only; set SIM_TEST_ASTRA=1 (or use --print-command)" >&2
  exit 5
fi
for n in "${NAMES[@]}"; do export "TEST_RUNNER_$n=${!n:-}"; done
exec timeout "$TIMEOUT" nice -n 10 "${CMD[@]}"
