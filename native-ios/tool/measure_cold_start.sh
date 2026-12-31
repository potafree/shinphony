#!/usr/bin/env bash
# SP-12 (L6, spike_plan §4.2): run the BenchUITests cold-start harness
# against any app by bundle id and collect its BENCH_JSON lines.
#
#   measure_cold_start.sh --bundle-id com.example.app \
#       --destination 'platform=iOS Simulator,name=<dedicated simulator>' \
#       [--iterations 10] [--interval-s 20] [--ready-id terminal-ready] \
#       [--ready-timeout-s 30] [--probe-echo] [--timeout 1800] \
#       [--output FILE] [--print-command]
#
# --destination is REQUIRED and must name a specific simulator/device;
# this script never targets 'booted' (AGENTS.md dedicated-simulator rule).
# The BENCH_* values are passed in the xcodebuild environment, which the
# UI-test runner inherits. Running this is tier B/D (Astra operates the
# simulator/device); --print-command only renders the invocation.
#
# Output: BENCH_JSON payloads (one per cold start + one summary line)
# are written to --output if given, and the summary line to stdout.
# Exit codes: 0 ok, 1 test/build failure or no results, 2 usage error.
set -uo pipefail

diag() { echo "measure_cold_start: $*" >&2; }
usage() { diag "usage: measure_cold_start.sh --bundle-id ID --destination DEST [--iterations N] [--interval-s S] [--ready-id ID] [--ready-timeout-s S] [--probe-echo] [--timeout S] [--output FILE] [--print-command]"; }

BUNDLE_ID=""; DESTINATION=""; ITERATIONS=10; INTERVAL_S=20; READY_ID="terminal-ready"
READY_TIMEOUT_S=30; PROBE_ECHO=0; TIMEOUT=1800; OUTPUT=""; PRINT_COMMAND=0
while [ $# -gt 0 ]; do
  case "$1" in
    --bundle-id) [ $# -ge 2 ] || { usage; exit 2; }; BUNDLE_ID="$2"; shift 2 ;;
    --destination) [ $# -ge 2 ] || { usage; exit 2; }; DESTINATION="$2"; shift 2 ;;
    --iterations) [ $# -ge 2 ] || { usage; exit 2; }; ITERATIONS="$2"; shift 2 ;;
    --interval-s) [ $# -ge 2 ] || { usage; exit 2; }; INTERVAL_S="$2"; shift 2 ;;
    --ready-id) [ $# -ge 2 ] || { usage; exit 2; }; READY_ID="$2"; shift 2 ;;
    --ready-timeout-s) [ $# -ge 2 ] || { usage; exit 2; }; READY_TIMEOUT_S="$2"; shift 2 ;;
    --probe-echo) PROBE_ECHO=1; shift ;;
    --timeout) [ $# -ge 2 ] || { usage; exit 2; }; TIMEOUT="$2"; shift 2 ;;
    --output) [ $# -ge 2 ] || { usage; exit 2; }; OUTPUT="$2"; shift 2 ;;
    --print-command) PRINT_COMMAND=1; shift ;;
    -h|--help) usage; exit 2 ;;
    *) diag "unknown argument: $1"; usage; exit 2 ;;
  esac
done

[ -n "$BUNDLE_ID" ] || { diag "missing --bundle-id"; usage; exit 2; }
[ -n "$DESTINATION" ] || { diag "missing --destination (a specific simulator/device; never 'booted')"; usage; exit 2; }
case "$DESTINATION" in *booted*) diag "--destination must not target 'booted'"; exit 2 ;; esac
# Same dotted-bundle-id rule as BenchConfig.isBundleId.
case "$BUNDLE_ID" in
  *[!A-Za-z0-9.-]*|.*|*.|*..*) diag "invalid --bundle-id: $BUNDLE_ID"; exit 2 ;;
esac
case "$BUNDLE_ID" in *.*) ;; *) diag "invalid --bundle-id (needs a dot): $BUNDLE_ID"; exit 2 ;; esac
[ -n "$READY_ID" ] || { diag "--ready-id must not be empty"; exit 2; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
DERIVED="${DERIVED_DATA:-$TMPDIR/shinphony-native-derived}"
export BENCH_APP_BUNDLE_ID="$BUNDLE_ID"
export BENCH_READY_ID="$READY_ID"
export BENCH_ITERATIONS="$ITERATIONS"
export BENCH_INTERVAL_S="$INTERVAL_S"
export BENCH_READY_TIMEOUT_S="$READY_TIMEOUT_S"
if [ "$PROBE_ECHO" = 1 ]; then export BENCH_PROBE_ECHO=1; fi

CMD=(xcodebuild test
  -project "$ROOT/Shinphony.xcodeproj"
  -scheme Bench
  -destination "$DESTINATION"
  -derivedDataPath "$DERIVED"
  CODE_SIGNING_ALLOWED=NO)

if [ "$PRINT_COMMAND" = 1 ]; then
  printf 'BENCH_APP_BUNDLE_ID=%s BENCH_READY_ID=%s BENCH_ITERATIONS=%s BENCH_INTERVAL_S=%s BENCH_READY_TIMEOUT_S=%s' \
    "$BUNDLE_ID" "$READY_ID" "$ITERATIONS" "$INTERVAL_S" "$READY_TIMEOUT_S"
  [ "$PROBE_ECHO" = 1 ] && printf ' BENCH_PROBE_ECHO=1'
  printf ' timeout %s nice -n 10' "$TIMEOUT"
  printf ' %q' "${CMD[@]}"
  printf '\n'
  exit 0
fi

LOG="$(mktemp "$TMPDIR/sp12-cold-start.XXXXXX.log")"
diag "running cold-start harness for $BUNDLE_ID on $DESTINATION (iterations=$ITERATIONS, timeout=${TIMEOUT}s); log: $LOG"
if command -v timeout >/dev/null 2>&1; then
  timeout "$TIMEOUT" nice -n 10 "${CMD[@]}" >"$LOG" 2>&1; rc=$?
elif command -v gtimeout >/dev/null 2>&1; then
  gtimeout "$TIMEOUT" nice -n 10 "${CMD[@]}" >"$LOG" 2>&1; rc=$?
else
  nice -n 10 "${CMD[@]}" >"$LOG" 2>&1; rc=$?
fi

# BENCH_JSON lines survive in the xcodebuild log as test stdout.
RESULTS="$(grep '^BENCH_JSON ' "$LOG" 2>/dev/null | sed 's/^BENCH_JSON //' || true)"
if [ -z "$RESULTS" ]; then
  diag "no BENCH_JSON results (xcodebuild exit $rc); tail of log:"; tail -20 "$LOG" >&2
  exit 1
fi
if [ -n "$OUTPUT" ]; then printf '%s\n' "$RESULTS" >"$OUTPUT"; diag "results written to $OUTPUT"; fi
printf '%s\n' "$RESULTS" | grep '"kind":"summary"' || printf '%s\n' "$RESULTS"

if [ "$rc" -ne 0 ]; then
  diag "xcodebuild test exited $rc (results above may be partial)"
  exit "$rc"
fi
