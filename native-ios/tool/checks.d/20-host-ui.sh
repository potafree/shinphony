#!/usr/bin/env bash
# Tier A: UIKit tests of every package with a *UIKitTests target, on the Mac host (Mac Catalyst, no simulator),
# plus the HostRender script tests.
set -euo pipefail

NATIVE="$(cd "$(dirname "$0")/../.." && pwd)"
failures=0
ran=0

if [ -d "$NATIVE/Packages/HostRender/tool" ]; then
  echo "== HostRender: script tests"
  python3 -m unittest discover -s "$NATIVE/Packages/HostRender/tool" -p 'test_*.py' || failures=$((failures + 1))
fi

for manifest in "$NATIVE"/Packages/*/Package.swift; do
  pkg="$(basename "$(dirname "$manifest")")"
  if grep -Eq 'testTarget\([[:space:]]*name:[[:space:]]*"[A-Za-z0-9_]+UIKitTests"' "$manifest"; then
    ran=$((ran + 1))
    "$NATIVE/tool/host_ui_test.sh" "$pkg" || failures=$((failures + 1))
  fi
done

if [ "$ran" -eq 0 ]; then
  echo "20-host-ui: skipped, no package has a *UIKitTests test target"
fi
if [ "$failures" -ne 0 ]; then
  echo "20-host-ui: $failures failure(s)" >&2
  exit 1
fi
echo "20-host-ui: $ran package(s) passed"
