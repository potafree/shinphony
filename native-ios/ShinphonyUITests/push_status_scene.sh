#!/usr/bin/env bash
# NR-99c B7 pusher (Astra only; started by run_m4_scenes.sh 7 or all): waits until the B7 test logs "ready <ms>"
# (it has saved its computer; in `all`, scenes 1-6 run first and nothing may be pushed into them), reads the computer,
# then sends a route-less task_started and, 8 s later, a task_complete for it with `xcrun simctl push`, and logs
# "<category> <epoch ms>" per send to <log>. When it gives up it logs "error <reason>", which the test reports at once.
#   push_status_scene.sh <UDID> <log> [bundle id]
#   push_status_scene.sh --print-key      # the defaults key the app keeps its computers under
# Waits (seconds, for the host test): B7_READY_WAIT (the test's ready line, default 3600: `all` runs scenes 1-6
# first), B7_COMPUTER_WAIT (a saved computer after ready, default 120: under the test's 180 s), B7_STEP (poll, 1),
# B7_SETTLE (4), B7_GAP (8).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

# The key is derived from ShinStore (DefaultsKey.storagePrefix + DefaultsKeys.serverProfiles), never typed here.
profiles_key() {
  python3 - "$HERE/../Packages/ShinStore/Sources/ShinStore/Defaults" <<'PY'
import pathlib, re, sys
d = pathlib.Path(sys.argv[1])
source = (d / "DefaultsKey.swift").read_text()
prefix = re.search(r'storagePrefix:\s*String\s*\{\s*"([^"]*)"', source)
if not prefix:
    prefix = re.search(r'DefaultsNamespace\b[\s\S]{0,600}?static let prefix\s*=\s*"([^"]*)"', source)
name = re.search(r'static let serverProfiles = DefaultsKey\("([^"]+)"', (d / "DefaultsKeys.swift").read_text())
if not prefix or not name:
    sys.exit("push_status_scene: cannot find the server profiles key in ShinStore")
print(prefix.group(1) + name.group(1))
PY
}

if [ "${1:-}" = "--print-key" ]; then profiles_key; exit; fi

UDID="$1"; LOG="$2"; BUNDLE="${3:-net.potafree.shinphony}"
READY_WAIT="${B7_READY_WAIT:-3600}"; COMPUTER_WAIT="${B7_COMPUTER_WAIT:-120}"; STEP="${B7_STEP:-1}"
SETTLE="${B7_SETTLE:-4}"; GAP="${B7_GAP:-8}"
: >"$LOG"
give_up() { echo "error $*" >>"$LOG"; echo "push_status_scene: $*" >&2; exit 1; }
KEY="$(profiles_key)" || give_up "cannot derive the server profiles key"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/b7-push.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
before() { python3 -c 'import sys,time; sys.exit(0 if time.time() < float(sys.argv[1]) else 1)' "$1"; }
deadline() { python3 -c 'import sys,time; print(time.time() + float(sys.argv[1]))' "$1"; }

end="$(deadline "$READY_WAIT")"
until grep -q '^ready ' "$LOG" 2>/dev/null; do
  before "$end" || give_up "the B7 test never logged ready in $READY_WAIT s"
  sleep "$STEP"
done

HOST_ID=""
end="$(deadline "$COMPUTER_WAIT")"
while :; do
  # An app's preferences live in its data container (simctl spawn defaults reads the simulator user's own domain).
  CONTAINER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data 2>/dev/null || true)"
  HOST_ID="$(python3 - "$CONTAINER/Library/Preferences/$BUNDLE.plist" "$KEY" <<'PY' 2>/dev/null || true
import json, plistlib, sys
try:
    with open(sys.argv[1], "rb") as f:
        v = plistlib.load(f).get(sys.argv[2])
    if isinstance(v, (str, bytes)):
        v = json.loads(v)
    print(v[0]["id"] if v else "")
except Exception:
    print("")
PY
)"
  [ -n "$HOST_ID" ] && break
  before "$end" || give_up "no saved computer under $KEY in $COMPUTER_WAIT s after ready"
  sleep "$STEP"
done
sleep "$SETTLE"
SESSION="0123456789abcdef0123456789abcdef"
send() { # category status event body
  python3 - "$HOST_ID" "$1" "$2" "$3" "$4" "$SESSION" >"$TMP/$1.json" <<'PY'
import json, sys
host, category, status, event, body, session = sys.argv[1:7]
print(json.dumps({
  "aps": {"alert": {"title": "Claude", "body": body}},
  "shinphony": {"version": 1, "hostId": host, "eventId": event, "status": status,
                "details": {"category": category, "agent": "claude", "project": "Shinsoku", "session": session}},
}))
PY
  local at
  at="$(python3 -c 'import time; print(int(time.time()*1000))')"
  xcrun simctl push "$UDID" "$BUNDLE" "$TMP/$1.json" >/dev/null || give_up "simctl push $1 failed"
  printf '%s %s\n' "$1" "$at" >>"$LOG"
}
send task_started completed b7-started "NR-99c scene 7 started"
sleep "$GAP"
send task_complete completed b7-done "NR-99c scene 7 finished"
