#!/usr/bin/env bash
# Tier A for native-ios: `swift test` for every local package on the Mac
# host (up to JOBS=4 at once, each under nice and `timeout $TIMEOUT`), the
# tool unit tests, a Release iOS-device build without signing, then every
# tool/checks.d/*.sh in name order. Other tasks add checks as their own file
# in checks.d and do not edit this script. Wall-clock budget tests gate on
# SHINPHONY_PERF_BUDGET=1 (and skip under TSan), so the parallel package step
# never runs them; checks.d/60-perf-budgets.sh runs them serially (M114).
#
# Environment: JOBS (default 4), TIMEOUT seconds per heavy command (default
# 900, 0 = none), CHECK_PACKAGES (space-separated package names; unset = all,
# empty = none), SKIP_TOOL_TESTS=1, SKIP_XCODEBUILD=1, SKIP_APP_WIRING=1,
# CHECKS_D (drop-in dir),
# SKIP_PERF_BUDGETS=1, PERF_BUDGET_ATTEMPTS, PERF_BUDGET_TIMEOUT.
# Drop-ins see NATIVE_IOS_ROOT, CHECK_LOG_DIR and, after the app build,
# SHINPHONY_APP (the built Shinphony.app).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${TMPDIR:-}" in
  ""|/var/folders/*/*/T|/var/folders/*/*/T/) [ -d /tmp ] && TMPDIR=/tmp ;;
esac
export TMPDIR="${TMPDIR:-/tmp}"
if [ ! -d "$TMPDIR" ]; then
  TMPDIR="$(mktemp -d)"
  export TMPDIR
fi
export TIMEOUT="${TIMEOUT:-900}"
JOBS="${JOBS:-4}"
CHECKS_D="${CHECKS_D:-$ROOT/tool/checks.d}"
LOG_DIR="$(mktemp -d "$TMPDIR/native-check.XXXXXX")"
export NATIVE_IOS_ROOT="$ROOT" CHECK_LOG_DIR="$LOG_DIR"
# One DerivedData per checkout: two worktrees sharing one hit "build.db is locked".
DERIVED="${DERIVED_DATA:-$TMPDIR/shinphony-native-derived-$(printf %s "$ROOT" | shasum | cut -c1-8)}"

run_heavy() {
  if [ "$TIMEOUT" != "0" ] && command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT" nice -n 10 "$@"
  elif [ "$TIMEOUT" != "0" ] && command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT" nice -n 10 "$@"
  else
    nice -n 10 "$@"
  fi
}

test_package() {
  local name="$1" log="$CHECK_LOG_DIR/pkg-$1.log" rc=0
  (cd "$NATIVE_IOS_ROOT/Packages/$name" && run_heavy swift test) >"$log" 2>&1 || rc=$?
  local xc st
  xc=$(grep -E "^[[:space:]]*Executed [0-9]+ tests?, with" "$log" | tail -1 | sed -E 's/^[[:space:]]*Executed ([0-9]+) .*/\1/')
  st=$(grep -E "Test run with [0-9]+ tests?" "$log" | tail -1 | sed -E 's/.*Test run with ([0-9]+) .*/\1/')
  echo "$rc ${xc:-0} ${st:-0}" >"$CHECK_LOG_DIR/pkg-$name.status"
  if [ "$rc" -eq 0 ]; then
    echo "  ok   $name (XCTest ${xc:-0}, swift-testing ${st:-0})"
  else
    echo "  FAIL $name (exit $rc, log $log)"
  fi
}
export -f run_heavy test_package

failures=0
fail() {
  echo "FAIL: $1" >&2
  failures=$((failures + 1))
}

if [ -n "${CHECK_PACKAGES+set}" ]; then
  packages="$CHECK_PACKAGES"
else
  packages=""
  for manifest in "$ROOT"/Packages/*/Package.swift; do
    packages="$packages $(basename "$(dirname "$manifest")")"
  done
fi

if [ -n "${packages// /}" ]; then
  echo "== packages: swift test ($JOBS at a time, logs in $LOG_DIR)"
  printf '%s\n' $packages | xargs -P "$JOBS" -I{} bash -c 'test_package "$1"' _ {}
  total=0
  for name in $packages; do
    read -r rc xc st <"$LOG_DIR/pkg-$name.status" || { fail "$name: no status"; continue; }
    total=$((total + xc + st))
    [ "$rc" -eq 0 ] || { tail -40 "$LOG_DIR/pkg-$name.log" >&2; fail "$name"; }
  done
  wiring_tests=0
  if [ -z "${SKIP_APP_WIRING:-}" ] && [ -d "$ROOT/App/Wiring" ] && [ -z "${CHECK_PACKAGES+set}" ]; then
    # M119: App/Wiring (not under Packages/) counts into the package total here;
    # checks.d/70-app-wiring.sh then skips (APP_WIRING_DONE=1) instead of re-running.
    export APP_WIRING_DONE=1
    echo "== App/Wiring: swift test (counts into the package total)"
    wlog="$CHECK_LOG_DIR/pkg-AppWiring.log"
    if (cd "$ROOT/App/Wiring" && run_heavy swift test) >"$wlog" 2>&1; then
      wiring_tests=$(grep -E "^[[:space:]]*Executed [0-9]+ tests?, with" "$wlog" | tail -1 | sed -E 's/^[[:space:]]*Executed ([0-9]+) .*/\1/' || true)
      wiring_st=$(grep -E "Test run with [0-9]+ tests?" "$wlog" | tail -1 | sed -E 's/.*Test run with ([0-9]+) .*/\1/' || true)
      wiring_tests=$((${wiring_tests:-0} + ${wiring_st:-0}))
      total=$((total + wiring_tests))
      echo "  ok   App/Wiring (${wiring_tests} tests)"
    else
      tail -40 "$wlog" >&2
      fail "App/Wiring"
    fi
  fi
  echo "== packages: $total tests (incl. App/Wiring ${wiring_tests:-0})"
fi

if [ -z "${SKIP_TOOL_TESTS:-}" ]; then
  echo "== tool: python unit tests"
  run_heavy python3 -m unittest discover -s "$ROOT/tool" -p 'test_*.py' || fail "tool python tests"
fi

if [ -z "${SKIP_XCODEBUILD:-}" ] && [ -d "$ROOT/Shinphony.xcodeproj" ]; then
  echo "== Shinphony: xcodebuild Release (iOS device, no codesign)"
  if run_heavy xcodebuild build \
    -project "$ROOT/Shinphony.xcodeproj" \
    -scheme Shinphony \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO >"$LOG_DIR/xcodebuild-app.log" 2>&1; then
    export SHINPHONY_APP="$DERIVED/Build/Products/Release-iphoneos/Shinphony.app"
    echo "== Shinphony.app: Info.plist identity keys"
    for key in CFBundleIdentifier CFBundleExecutable CFBundleShortVersionString CFBundleVersion; do
      value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$SHINPHONY_APP/Info.plist" 2>/dev/null || true)
      case "$value" in
        ""|*'$('*) fail "built app Info.plist $key is '${value}'" ;;
        *) echo "  $key = $value" ;;
      esac
    done
  else
    tail -40 "$LOG_DIR/xcodebuild-app.log" >&2
    fail "xcodebuild Shinphony"
  fi
  echo "== BenchUITests: xcodebuild build-for-testing Release (iOS device, no codesign)"
  run_heavy xcodebuild build-for-testing \
    -project "$ROOT/Shinphony.xcodeproj" \
    -scheme Bench \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO >"$LOG_DIR/xcodebuild-bench.log" 2>&1 \
    || { tail -40 "$LOG_DIR/xcodebuild-bench.log" >&2; fail "xcodebuild Bench"; }
fi

if [ -d "$CHECKS_D" ]; then
  for check in "$CHECKS_D"/*.sh; do
    [ -e "$check" ] || continue
    echo "== checks.d: $(basename "$check")"
    run_heavy bash "$check" || fail "checks.d/$(basename "$check")"
  done
fi

if [ "$failures" -ne 0 ]; then
  echo "check.sh: $failures check(s) failed (logs in $LOG_DIR)" >&2
  exit 1
fi
rm -rf "${LOG_DIR:?}"
echo "check.sh: all checks passed"
