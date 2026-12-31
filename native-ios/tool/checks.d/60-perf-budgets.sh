#!/usr/bin/env bash
# FU-388 / M114: wall-clock budget tests run serially here, after the
# parallel package step, never under --sanitize=thread. Each test gates
# itself on SHINPHONY_PERF_BUDGET=1 plus absence of the TSan runtime, so
# parallel `swift test` and TSan runs skip them instead of failing red
# under load. Best-of-N: a budget passes if any attempt passes; every
# attempt's measured line is echoed. A skipped test cannot pass here:
# pure budgets must print a PERF_BUDGET line, all must print "passed".
# The budget list is the table in perf_budgets.txt next to this script, plus
# every perf_budgets.d/*.txt (one file per task)
# (kind name package config filter require-perf-line; hostrender rows
# carry '-' placeholders), read in order.
#
# Env: SKIP_PERF_BUDGETS=1 skips the step, PERF_BUDGET_ATTEMPTS (default 3),
# PERF_BUDGET_TIMEOUT seconds per invocation (default 600),
# PERF_BUDGET_TABLE overrides the table path (selftest hook).
set -uo pipefail

ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || { TMPDIR="$(mktemp -d)"; export TMPDIR; }
ATTEMPTS="${PERF_BUDGET_ATTEMPTS:-3}"
TIMEOUT_S="${PERF_BUDGET_TIMEOUT:-600}"
LOG_DIR="${CHECK_LOG_DIR:-$(mktemp -d "$TMPDIR/native-perf.XXXXXX")}"

if [ -n "${SKIP_PERF_BUDGETS:-}" ]; then
  echo "60-perf-budgets: skipped (SKIP_PERF_BUDGETS set)"
  exit 0
fi

export SHINPHONY_PERF_BUDGET=1

run_bounded() {
  if command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT_S" nice -n 10 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT_S" nice -n 10 "$@"
  else
    nice -n 10 "$@"
  fi
}

failures=0

run_swift_budget() {
  local name="$1" pkg="$2" config="$3" filter="$4" require_perf="$5"
  local attempt rc log measured passed skipped
  for attempt in $(seq 1 "$ATTEMPTS"); do
    log="$LOG_DIR/perf-$name-$attempt.log"
    rc=0
    if [ "$config" != "debug" ]; then
      (cd "$ROOT/Packages/$pkg" && run_bounded swift test -c "$config" --filter "$filter") >"$log" 2>&1 || rc=$?
    else
      (cd "$ROOT/Packages/$pkg" && run_bounded swift test --filter "$filter") >"$log" 2>&1 || rc=$?
    fi
    measured="$(grep -E 'PERF_BUDGET|SP03 budget|METRIC' "$log" | tr '\n' ';' || true)"
    passed="$(grep -cE "Test Case .*${filter##*/}.*passed" "$log" || true)"
    skipped="$(grep -cE "Test Case .*${filter##*/}.*skipped" "$log" || true)"
    echo "perf-budget: $name attempt=$attempt/$ATTEMPTS config=$config rc=$rc passed=$passed skipped=$skipped measured=${measured:-none}"
    if [ "$rc" -eq 0 ] && [ "$passed" -ge 1 ] && [ "$skipped" -eq 0 ]; then
      if [ "$require_perf" != "1" ] || [ -n "$(grep -E 'PERF_BUDGET' "$log" || true)" ]; then
        echo "perf-budget: $name PASS (${config})"
        return 0
      fi
      echo "perf-budget: $name no PERF_BUDGET line in $log (a skip must not pass as a budget)" >&2
    fi
    [ "$attempt" -lt "$ATTEMPTS" ] && tail -5 "$log" >&2
  done
  echo "perf-budget: $name FAIL after $ATTEMPTS attempt(s), logs in $LOG_DIR/perf-$name-*.log" >&2
  failures=$((failures + 1))
}

run_hostrender_budget() {
  local name="${1:-hostrender-one-render-5s}" attempt rc log measured result_dir before_result
  local hr_derived
  hr_derived="$(bash "$ROOT/tool/host_ui_test.sh" HostRender --print-derived)"
  for attempt in $(seq 1 "$ATTEMPTS"); do
    log="$LOG_DIR/perf-$name-$attempt.log"
    rc=0
    before_result="$(ls -td "$hr_derived/Logs/Test/"*.xcresult 2>/dev/null | head -1 || true)"
    TEST_RUNNER_SHINPHONY_PERF_BUDGET=1 run_bounded bash "$ROOT/tool/host_ui_test.sh" HostRender \
      --only-testing HostRenderUIKitTests/HostRenderTests/testOneRenderTakesAtMostFiveSeconds >"$log" 2>&1 || rc=$?
    result_dir="$(ls -td "$hr_derived/Logs/Test/"*.xcresult 2>/dev/null | head -1 || true)"
    measured=""
    if [ -n "$result_dir" ] && [ "$result_dir" != "$before_result" ]; then
      measured="$(xcrun xcresulttool get test-results tests --path "$result_dir" 2>/dev/null | python3 -c '
import json, sys
data = json.load(sys.stdin)
def walk(node):
    if isinstance(node, dict):
        if node.get("name") == "testOneRenderTakesAtMostFiveSeconds()":
            print(node.get("result", ""), node.get("durationInSeconds", ""))
            return True
        return any(walk(v) for v in node.values())
    if isinstance(node, list):
        return any(walk(v) for v in node)
    return False
walk(data)
' || true)"
    fi
    echo "perf-budget: $name attempt=$attempt/$ATTEMPTS config=catalyst rc=$rc result_duration_sec=${measured:-none} budget_sec=5"
    case "${measured%% *}" in
      Passed)
        echo "perf-budget: $name PASS (catalyst, measured in xcresult $result_dir)"
        return 0
        ;;
    esac
    [ "$attempt" -lt "$ATTEMPTS" ] && tail -5 "$log" >&2
  done
  echo "perf-budget: $name FAIL after $ATTEMPTS attempt(s), logs in $LOG_DIR/perf-$name-*.log" >&2
  failures=$((failures + 1))
}

# catalyst rows (NR-HITCH): a gated *UIKitTests test on the Mac host. The test writes its PERF_BUDGET line to
# $PERF_BUDGET_REPORT (xcodebuild -quiet keeps test stdout out of the log); a skip writes none and fails.
run_catalyst_budget() {
  local name="$1" pkg="$2" filter="$4" require_perf="$5" attempt rc log report measured
  for attempt in $(seq 1 "$ATTEMPTS"); do
    log="$LOG_DIR/perf-$name-$attempt.log"
    report="$LOG_DIR/perf-$name-$attempt.report"
    rm -f "$report"
    rc=0
    TEST_RUNNER_SHINPHONY_PERF_BUDGET=1 TEST_RUNNER_PERF_BUDGET_REPORT="$report" \
      run_bounded bash "$ROOT/tool/host_ui_test.sh" "$pkg" --only-testing "$filter" >"$log" 2>&1 || rc=$?
    measured="$(grep -E 'PERF_BUDGET' "$report" 2>/dev/null | tr '\n' ';' || true)"
    echo "perf-budget: $name attempt=$attempt/$ATTEMPTS config=catalyst rc=$rc measured=${measured:-none}"
    if [ "$rc" -eq 0 ] && { [ "$require_perf" != "1" ] || [ -n "$measured" ]; }; then
      echo "perf-budget: $name PASS (catalyst)"
      return 0
    fi
    [ "$attempt" -lt "$ATTEMPTS" ] && tail -5 "$log" >&2
  done
  echo "perf-budget: $name FAIL after $ATTEMPTS attempt(s), logs in $LOG_DIR/perf-$name-*.log" >&2
  failures=$((failures + 1))
}

TABLE="${PERF_BUDGET_TABLE:-$(cd "$(dirname "$0")" && pwd)/perf_budgets.txt}"
if [ ! -f "$TABLE" ]; then
  echo "60-perf-budgets: budget table not found: $TABLE" >&2
  exit 1
fi
# Tasks add their rows in perf_budgets.d/<task>.txt so parallel PRs never edit
# the same file; those run after the main table, in file-name order.
TABLES=("$TABLE")
if [ -z "${PERF_BUDGET_TABLE:-}" ]; then
  for extra in "$(cd "$(dirname "$0")" && pwd)"/perf_budgets.d/*.txt; do
    [ -f "$extra" ] && TABLES+=("$extra")
  done
fi
count=0
while read -r kind name pkg config filter require_perf || [ -n "${kind:-}" ]; do
  case "${kind:-}" in
    ''|'#'*) continue ;;
  esac
  count=$((count + 1))
  case "$kind" in
    swift) run_swift_budget "$name" "$pkg" "$config" "$filter" "$require_perf" ;;
    hostrender) run_hostrender_budget "$name" ;;
    catalyst) run_catalyst_budget "$name" "$pkg" "$config" "$filter" "$require_perf" ;;
    *)
      echo "60-perf-budgets: unknown budget kind '$kind' in $TABLE" >&2
      failures=$((failures + 1))
      ;;
  esac
done < <(for t in "${TABLES[@]}"; do cat "$t"; echo; done)
if [ "$count" -eq 0 ]; then
  echo "60-perf-budgets: no budgets in ${TABLES[*]}" >&2
  exit 1
fi

if [ "$failures" -ne 0 ]; then
  echo "60-perf-budgets: $failures budget(s) failed" >&2
  exit 1
fi
echo "60-perf-budgets: all $count budgets passed serially (logs in $LOG_DIR)"
