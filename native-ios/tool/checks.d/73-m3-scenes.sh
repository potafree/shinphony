#!/usr/bin/env bash
# NR-98: each M3 B scene can be started (host case, no simulator): --print-command names its test class.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
RUN="$ROOT/ShinphonyUITests/run_m3_scenes.sh"
UDID=00000000-0000-0000-0000-000000000000
failed=0
for pair in 1:M3Scene1NewSessionTests 2:M3Scene2SwitcherTests 3:M3Scene3NeedsYouTests \
  4:M3Scene4AppearanceTests 5:M3Scene5ComposerKeyBarTests; do
  scene="${pair%%:*}"; class="${pair#*:}"
  cmd="$(SHIN_B_PASSWORD=secret-not-printed bash "$RUN" "$scene" --udid "$UDID" --print-command)"
  case "$cmd" in *"-only-testing:ShinphonyUITests/$class"*) ;; *) echo "  scene $scene: no $class"; failed=1 ;; esac
  case "$cmd" in *"id=$UDID"*) ;; *) echo "  scene $scene: no destination"; failed=1 ;; esac
  case "$cmd" in *secret-not-printed*) echo "  scene $scene: prints a secret"; failed=1 ;; esac
  case "$cmd" in *CODE_SIGNING_ALLOWED=NO*) echo "  scene $scene: unsigned build cannot use the keychain"; failed=1 ;; esac
  case "$cmd" in *"CODE_SIGN_IDENTITY=-"*) ;; *) echo "  scene $scene: not ad-hoc signed"; failed=1 ;; esac
  case "$cmd" in *SHINPHONY_PRO_UNLOCKED_FOR_INTERNAL_TESTING*) ;; *) echo "  scene $scene: Pro not unlocked (hc targets drop to a shell)"; failed=1 ;; esac
  grep -q "class $class: M3SceneCase" "$ROOT/ShinphonyUITests/M3SceneTests.swift" || { echo "  scene $scene: $class missing"; failed=1; }
  echo "  scene $scene: $class"
done
bash "$RUN" 1 --udid booted --print-command >/dev/null 2>&1 && { echo "  'booted' accepted"; failed=1; }
bash "$RUN" 6 --udid "$UDID" --print-command >/dev/null 2>&1 && { echo "  scene 6 accepted"; failed=1; }
SIM_TEST_ASTRA= bash "$RUN" 1 --udid "$UDID" >/dev/null 2>&1 && { echo "  ran without SIM_TEST_ASTRA"; failed=1; }
exit "$failed"
