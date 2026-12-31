#!/usr/bin/env bash
# NR-97: host tests of the composition root's logic (native-ios/App/Wiring).
set -euo pipefail
# M119: check.sh runs App/Wiring in its package step (counted in the total) and sets APP_WIRING_DONE=1.
if [ -n "${APP_WIRING_DONE:-}" ]; then
  echo "app-wiring: already run by check.sh package step (counted in its total)"
  exit 0
fi
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT/App/Wiring"
if command -v timeout >/dev/null 2>&1; then
  timeout 900 nice -n 10 swift test
else
  nice -n 10 swift test
fi
