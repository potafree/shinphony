#!/usr/bin/env bash
# NR-99: the M4 B scenes 1-7 as XCUITests on one dedicated iPhone simulator, Dark (Astra only).
#   run_m4_scenes.sh <1-7|all> --udid <UDID> [--print-command]
# Erase the simulator first, then: simslim on <UDID> --except widgets,store.
# Ad-hoc signed (not CODE_SIGNING_ALLOWED=NO): an unsigned app on the simulator cannot write to the keychain.
# Pro unlocked for internal testing, as the M3 runner.
# Test host (never printed): SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD (scene 3 adds the computer).
#   scene 1: SHIN_B_PAIR_LINK, a fresh `shinphony://ssh-pair#<invitation>` link from the test host's Hook
#            (`hook pair` prints it; it expires after a few minutes, so create it just before the run).
#   scene 2: an erased simulator (empty Home); skips otherwise. Run it first.
#   scene 5: SHIN_B_KEY_B64 (base64 of an encrypted ed25519 OpenSSH key) SHIN_B_KEY_PASSPHRASE.
#   scene 6 (NR-99b): Face ID enrolled on the simulator (Features ▸ Face ID ▸ Enrolled). While it runs the runner
#            matches Face ID every 3 s and prints the count of `shinphony:` lines in the host's authorized_keys
#            before and after (needs ssh to the host with SHIN_B_PASSWORD via SSH_ASKPASS; the count only, no key).
#   scene 7 (NR-99c): push_status_scene.sh runs beside the test and pushes with `xcrun simctl push`; its send log
#            is SHIN_B_PUSH_LOG (default $TMPDIR/b7-push.log). It pushes only after the test logs "ready" (its
#            computer is saved), so in `all` nothing is pushed during scenes 1-6. Notifications must be allowed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-/Volumes/work/tmp}"
TIMEOUT="${TIMEOUT:-1800}"

usage() {
  echo "usage: $(basename "$0") <1-7|all> --udid <UDID> [--print-command]" >&2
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
  1) CLASSES=(M4Scene1PairingLinkTests) ;;
  2) CLASSES=(M4Scene2EmptyHomeTests) ;;
  3) CLASSES=(M4Scene3NotificationsHostTests) ;;
  4) CLASSES=(M4Scene4PairedDevicesTests) ;;
  5) CLASSES=(M4Scene5KeySwipeDeleteTests) ;;
  6) CLASSES=(M4Scene6DeviceKeySetupTests) ;;
  7) CLASSES=(M4Scene7PushStatusTests) ;;
  all) CLASSES=(M4Scene2EmptyHomeTests M4Scene1PairingLinkTests M4Scene3NotificationsHostTests M4Scene4PairedDevicesTests M4Scene5KeySwipeDeleteTests M4Scene6DeviceKeySetupTests M4Scene7PushStatusTests) ;;
  *) usage ;;
esac

[ -n "$UDID" ] || { echo "run_m4_scenes: --udid is required (a dedicated simulator)" >&2; exit 2; }
if [ "$(printf '%s' "$UDID" | tr '[:upper:]' '[:lower:]')" = "booted" ]; then
  echo "run_m4_scenes: refusing 'booted'; pass the dedicated simulator's UDID" >&2
  exit 2
fi
printf '%s' "$UDID" | grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' || {
  echo "run_m4_scenes: --udid '$UDID' is not a simulator UDID" >&2
  exit 2
}

SHIN_B_PUSH_LOG="${SHIN_B_PUSH_LOG:-$TMPDIR/b7-push.log}"
NAMES=(SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD SHIN_B_PAIR_LINK SHIN_B_KEY_B64 SHIN_B_KEY_PASSPHRASE SHIN_B_PUSH_LOG)
CMD=(xcodebuild test -project "$ROOT/Shinphony.xcodeproj" -scheme Shinphony -destination "id=$UDID"
  -derivedDataPath "$TMPDIR/m4-scenes"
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
  echo "run_m4_scenes: simulator runs are Astra-only; set SIM_TEST_ASTRA=1 (or use --print-command)" >&2
  exit 5
fi
for n in "${NAMES[@]}"; do export "TEST_RUNNER_$n=${!n:-}"; done
has() { case " ${CLASSES[*]} " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }
if ! has M4Scene6DeviceKeySetupTests && ! has M4Scene7PushStatusTests; then
  exec timeout "$TIMEOUT" nice -n 10 "${CMD[@]}"
fi

HELPERS=()
trap 'for p in ${HELPERS[@]+"${HELPERS[@]}"}; do kill "$p" 2>/dev/null || true; done' EXIT

# Scene 7: the pusher waits for the test's "ready" line in SHIN_B_PUSH_LOG, then pushes.
if has M4Scene7PushStatusTests; then
  "$(dirname "$0")/push_status_scene.sh" "$UDID" "$SHIN_B_PUSH_LOG" &
  HELPERS+=($!)
fi

# Scene 6: the host's device-key line count (never the lines) and a Face ID match loop on this simulator only.
key_lines() {
  local askpass="$TMPDIR/m4-askpass.$$"
  printf '#!/bin/sh\nprintf "%%s\\n" "$SHIN_B_PASSWORD"\n' >"$askpass"; chmod 700 "$askpass"
  SHIN_B_PASSWORD="$SHIN_B_PASSWORD" SSH_ASKPASS="$askpass" SSH_ASKPASS_REQUIRE=force DISPLAY=: timeout 30 ssh -p "${SHIN_B_PORT:-22}" \
    -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$TMPDIR/m4-known_hosts" \
    -o PreferredAuthentications=password -o PubkeyAuthentication=no \
    "$SHIN_B_USER@$SHIN_B_HOST" 'grep -c "shinphony:" ~/.ssh/authorized_keys 2>/dev/null || true' 2>/dev/null
  rm -f "$askpass"
}
if has M4Scene6DeviceKeySetupTests; then
  echo "run_m4_scenes: scene 6 host device-key lines before: $(key_lines)"
  ( while :; do xcrun simctl spawn "$UDID" notifyutil -p com.apple.BiometricKit_Sim.pearl.match >/dev/null 2>&1; sleep 3; done ) &
  HELPERS+=($!)
fi
status=0
timeout "$TIMEOUT" nice -n 10 "${CMD[@]}" || status=$?
if has M4Scene6DeviceKeySetupTests; then
  echo "run_m4_scenes: scene 6 host device-key lines after: $(key_lines) (must equal before)"
fi
exit "$status"
