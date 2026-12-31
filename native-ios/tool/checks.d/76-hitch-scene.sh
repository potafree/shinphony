#!/usr/bin/env bash
# NR-HITCH: the B scene can be started (host case, no simulator): --print-command names its test class and the
# cadence tool, never prints a secret, refuses 'booted' and needs SIM_TEST_ASTRA.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUN="$ROOT/ShinphonyUITests/run_hitch_scene.sh"
UDID=00000000-0000-0000-0000-000000000000
failed=0
cmd="$(SHIN_B_PASSWORD=secret-not-printed bash "$RUN" --udid "$UDID" --print-command)"
case "$cmd" in *"-only-testing:ShinphonyUITests/HitchSceneFlingTests"*) ;; *) echo "  no HitchSceneFlingTests"; failed=1 ;; esac
case "$cmd" in *"id=$UDID"*) ;; *) echo "  no destination"; failed=1 ;; esac
case "$cmd" in *secret-not-printed*) echo "  prints a secret"; failed=1 ;; esac
case "$cmd" in *"CODE_SIGN_IDENTITY=-"*) ;; *) echo "  not ad-hoc signed"; failed=1 ;; esac
case "$cmd" in *scroll_cadence.py*) ;; *) echo "  no cadence measurement"; failed=1 ;; esac
case "$cmd" in *frame_gap_report.py*) ;; *) echo "  no in-app frame-gap report"; failed=1 ;; esac
grep -q -- '-ShinFrameGapLog' "$ROOT/ShinphonyUITests/HitchSceneTests.swift" || { echo "  scene does not enable the frame-gap log"; failed=1; }
grep -q "class HitchSceneFlingTests: M3SceneCase" "$ROOT/ShinphonyUITests/HitchSceneTests.swift" || { echo "  HitchSceneFlingTests missing"; failed=1; }
bash "$RUN" --udid booted --print-command >/dev/null 2>&1 && { echo "  'booted' accepted"; failed=1; }
SIM_TEST_ASTRA= bash "$RUN" --udid "$UDID" >/dev/null 2>&1 && { echo "  ran without SIM_TEST_ASTRA"; failed=1; }
[ "$failed" -eq 0 ] && echo "  hitch scene: HitchSceneFlingTests"
exit "$failed"
