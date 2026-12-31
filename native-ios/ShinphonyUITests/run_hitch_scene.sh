#!/usr/bin/env bash
# NR-HITCH (#590) B scene on one dedicated iPhone simulator (Astra only): five flings up through the scrollback of
# a bench session printing a spinner every 120 ms, recorded and measured.
#   run_hitch_scene.sh --udid <UDID> [--out <dir>] [--print-command]
# Erase the simulator first, then: simslim on <UDID> --except widgets,store.
# Test host (never printed): SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD, SHIN_B_SESSION (a home row title
# of a shell session on the bench host, e.g. a tmux session on shinbench).
# The test writes start/end marks into a temp dir; the recording (simctl io recordVideo) runs between them and
# stops with SIGINT (M49). Output: <out>/hitch-scene.mp4 and <out>/cadence.txt from tool/scroll_cadence.py (60 fps
# resampled; last line "hitches=N stalls=S frames=M", done when N = 0), and <out>/frame-gaps.txt from
# tool/frame_gap_report.py over the app's Debug log (-ShinFrameGapLog, Library/Caches/frame-gaps.log): per fling the
# largest main-thread frame gap and run-loop pass, timed against the gesture call, with stall stacks, the input,
# the scroll view's still frames and the renderer's present intervals (-ShinFrameTrace, log show).
# B criterion (round 2): the in-app trace's last line, verdict=pass (gap, still run and present interval during
# motion each <= 50 ms). The recording is supporting evidence only: simctl's recorder writes variable-rate frames and
# froze for 16.9 s while the renderer presented 145 frames (r2b), so it is not a reliable clock.
# Flings 1-3 are element swipes, 4-5 drags from app coordinates.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-/Volumes/work/tmp}"
TIMEOUT="${TIMEOUT:-1800}"

usage() {
  echo "usage: $(basename "$0") --udid <UDID> [--out <dir>] [--print-command]" >&2
  exit 2
}

PRINT=0
UDID=""
OUT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --print-command) PRINT=1 ;;
    --udid) [ $# -ge 2 ] || usage; UDID="$2"; shift ;;
    --out) [ $# -ge 2 ] || usage; OUT="$2"; shift ;;
    *) usage ;;
  esac
  shift
done

[ -n "$UDID" ] || { echo "run_hitch_scene: --udid is required (a dedicated simulator)" >&2; exit 2; }
if [ "$(printf '%s' "$UDID" | tr '[:upper:]' '[:lower:]')" = "booted" ]; then
  echo "run_hitch_scene: refusing 'booted'; pass the dedicated simulator's UDID" >&2
  exit 2
fi
printf '%s' "$UDID" | grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$' || {
  echo "run_hitch_scene: --udid '$UDID' is not a simulator UDID" >&2
  exit 2
}
OUT="${OUT:-$ROOT/../build/ui-review/iter-20261211-native-rewrite/hitch-scene/$(date +%Y%m%d-%H%M%S)}"

NAMES=(SHIN_B_HOST SHIN_B_PORT SHIN_B_USER SHIN_B_PASSWORD SHIN_B_SESSION)
CMD=(xcodebuild test -project "$ROOT/Shinphony.xcodeproj" -scheme Shinphony -destination "id=$UDID"
  -derivedDataPath "$TMPDIR/hitch-scene"
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
  "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING"
  "GCC_PREPROCESSOR_DEFINITIONS=DEBUG=1 SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING=1"
  -only-testing:ShinphonyUITests/HitchSceneFlingTests)

if [ "$PRINT" -eq 1 ]; then
  printf 'env'
  for n in "${NAMES[@]}"; do printf ' TEST_RUNNER_%s="$%s"' "$n" "$n"; done
  printf ' TEST_RUNNER_SHIN_B_HITCH_MARKS=<marks dir>'
  printf ' timeout %s nice -n 10' "$TIMEOUT"
  printf ' %q' "${CMD[@]}"
  printf '\n# then: python3 %q %q --crop-top 0.1 --crop-bottom 0.15\n' "$ROOT/tool/scroll_cadence.py" "$OUT/hitch-scene.mp4"
  printf '# and: python3 %q %q %q\n' "$ROOT/tool/frame_gap_report.py" "$OUT/frame-gaps.log" "$OUT/marks"
  exit 0
fi

if [ "${SIM_TEST_ASTRA:-}" != "1" ]; then
  echo "run_hitch_scene: simulator runs are Astra-only; set SIM_TEST_ASTRA=1 (or use --print-command)" >&2
  exit 5
fi

mkdir -p "$OUT"
MARKS="$(mktemp -d "$TMPDIR/hitch-marks.XXXXXX")"
for n in "${NAMES[@]}"; do export "TEST_RUNNER_$n=${!n:-}"; done
export TEST_RUNNER_SHIN_B_HITCH_MARKS="$MARKS"

timeout "$TIMEOUT" nice -n 10 "${CMD[@]}" >"$OUT/xcodebuild.log" 2>&1 &
TEST_PID=$!
REC_PID=""
stop_recording() {
  if [ -n "$REC_PID" ]; then
    kill -INT "$REC_PID" 2>/dev/null || true
    wait "$REC_PID" || true
    REC_PID=""
  fi
}
trap 'stop_recording; kill "$TEST_PID" 2>/dev/null || true; rm -rf "${MARKS:?}"' EXIT

while [ ! -e "$MARKS/start" ]; do
  kill -0 "$TEST_PID" 2>/dev/null || { echo "run_hitch_scene: the test ended before the start mark (log $OUT/xcodebuild.log)" >&2; exit 1; }
  sleep 0.2
done
LOG_FROM="$(date '+%Y-%m-%d %H:%M:%S')"
xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/hitch-scene.mp4" 2>"$OUT/record.log" &
REC_PID=$!
# The recorder reports when its first frame is written; that instant is frame 0 of the video's clock.
for _ in $(seq 1 100); do grep -q "Recording started" "$OUT/record.log" 2>/dev/null && break; sleep 0.02; done
python3 -c 'import time; print("%.3f" % time.time())' >"$MARKS/recording-started"
while [ ! -e "$MARKS/end" ] && kill -0 "$TEST_PID" 2>/dev/null; do sleep 0.2; done
stop_recording
status=0
wait "$TEST_PID" || status=$?
[ "$status" -eq 0 ] || { echo "run_hitch_scene: test failed (exit $status, log $OUT/xcodebuild.log)" >&2; exit "$status"; }
mkdir -p "$OUT/marks"
cp "$MARKS"/* "$OUT/marks/" 2>/dev/null || true
CONTAINER="$(xcrun simctl get_app_container "$UDID" net.potafree.shinphony data)"
cp "$CONTAINER/Library/Caches/frame-gaps.log" "$OUT/frame-gaps.log"
xcrun simctl spawn "$UDID" log show --style compact --start "$LOG_FROM" \
  --predicate 'subsystem == "net.potafree.shinphony" AND category == "frames"' >"$OUT/frames.log" 2>/dev/null || true
python3 "$ROOT/tool/scroll_cadence.py" "$OUT/hitch-scene.mp4" --crop-top 0.1 --crop-bottom 0.15 >"$OUT/cadence.txt"
python3 "$ROOT/tool/frame_gap_report.py" "$OUT/frame-gaps.log" "$OUT/marks" --frames "$OUT/frames.log" \
  --cadence "$OUT/cadence.txt" >"$OUT/frame-gaps.txt"
grep -vE '^    ' "$OUT/frame-gaps.txt"
tail -1 "$OUT/frame-gaps.txt"
tail -1 "$OUT/cadence.txt"
