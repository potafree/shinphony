#!/usr/bin/env bash
# Host tests for the pure logic inside BenchUITests (SP-12): config
# parsing/validation, L6 sample trimming (spike_plan §4.2: drop highest
# and lowest, mean the rest), and the BENCH_JSON payloads. Compiles the
# real BenchConfig.swift with swiftc and runs a generated harness —
# no simulator involved.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/BenchUITests/BenchConfig.swift"
export TMPDIR="${TMPDIR:-/tmp}"
D="$(mktemp -d "$TMPDIR/sp12-bench-logic.XXXXXX")"
trap 'rm -rf "${D:?}"' EXIT

if [ ! -f "$SRC" ]; then
  echo "FAIL: BenchConfig.swift missing" >&2
  exit 1
fi

cat >"$D/main.swift" <<'SWIFT'
import Foundation

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    if !cond { failures += 1; print("FAIL: \(msg)") }
}
func expectThrow(_ msg: String, _ body: () throws -> BenchConfig) {
    do { _ = try body(); failures += 1; print("FAIL: \(msg) (no throw)") }
    catch { print("ok: \(msg) threw \(error)") }
}

// Defaults: spike bundle fallback, marker, 10 iterations, 20 s spacing.
let def = try! BenchConfig(environment: [:])
check(def.bundleId == "net.potafree.shinphony", "default bundle id, got \(def.bundleId)")
check(def.readyId == "terminal-ready", "default ready id, got \(def.readyId)")
check(def.iterations == 10, "default iterations 10, got \(def.iterations)")
check(def.intervalS == 20, "default interval 20, got \(def.intervalS)")
check(def.readyTimeoutS == 30, "default ready timeout 30, got \(def.readyTimeoutS)")
check(def.probeEcho == false, "default probeEcho false")

// Overrides.
let env: [String: String] = [
    "BENCH_APP_BUNDLE_ID": "com.example.other",
    "BENCH_READY_ID": "custom-ready",
    "BENCH_ITERATIONS": "3",
    "BENCH_INTERVAL_S": "0",
    "BENCH_READY_TIMEOUT_S": "5",
    "BENCH_PROBE_ECHO": "1",
    "BENCH_PROBE_CHAR": "q",
]
let cfg = try! BenchConfig(environment: env)
check(cfg.bundleId == "com.example.other", "override bundle id")
check(cfg.readyId == "custom-ready", "override ready id")
check(cfg.iterations == 3 && cfg.intervalS == 0 && cfg.readyTimeoutS == 5, "override numbers")
check(cfg.probeEcho && cfg.probeChar == "q", "override probe")

// Invalid input is rejected, not silently defaulted.
expectThrow("bundle id with space") { try BenchConfig(environment: ["BENCH_APP_BUNDLE_ID": "not a bundle"]) }
expectThrow("bundle id without dot") { try BenchConfig(environment: ["BENCH_APP_BUNDLE_ID": "localhost"]) }
expectThrow("iterations 0") { try BenchConfig(environment: ["BENCH_ITERATIONS": "0"]) }
expectThrow("iterations non-numeric") { try BenchConfig(environment: ["BENCH_ITERATIONS": "ten"]) }
expectThrow("negative interval") { try BenchConfig(environment: ["BENCH_INTERVAL_S": "-1"]) }
expectThrow("multi-char probe") { try BenchConfig(environment: ["BENCH_PROBE_CHAR": "ab"]) }
expectThrow("empty ready id") { try BenchConfig(environment: ["BENCH_READY_ID": "   "]) }

// Trimmed mean per spike_plan L6: drop highest+lowest, mean the rest.
let samples = [100.0, 200, 300, 400, 10000, 250, 260, 240, 255, 245]
let trimmed = BenchStats.trimmedMean(samples)
check(abs(trimmed - 268.75) < 0.001, "trimmed mean 268.75, got \(trimmed)")
check(abs(BenchStats.median(samples) - 252.5) < 0.001, "median 252.5, got \(BenchStats.median(samples))")
check(abs(BenchStats.trimmedMean([5.0]) - 5.0) < 0.001, "trimmed mean of 1")
check(abs(BenchStats.trimmedMean([5.0, 9.0]) - 7.0) < 0.001, "trimmed mean of 2 = plain mean")
check(BenchStats.trimmedMean([]) == 0, "trimmed mean of empty = 0")

// JSON payloads carry the schema and escaped values.
let run = cfg.runJSON(index: 0, launchedMs: 123.5, readyMs: 456.25, echoMs: nil)
check(run.contains("\"schema\":\"shinphony.cold-start.v1\""), "run schema: \(run)")
check(run.contains("\"bundle_id\":\"com.example.other\""), "run bundle id")
check(run.contains("\"ready_ms\":456.25"), "run ready_ms: \(run)")
check(run.contains("\"echo_ms\":null"), "run echo null")
let summary = cfg.summaryJSON(samplesMs: samples)
check(summary.contains("\"kind\":\"summary\""), "summary kind")
check(summary.contains("\"n\":10"), "summary n")
check(summary.contains("\"trimmed_mean_ms\":268.75"), "summary trimmed mean: \(summary)")
check(summary.contains("\"median_ms\":252.5"), "summary median")

exit(failures == 0 ? 0 : 1)
SWIFT

if ! timeout 120 nice -n 10 swiftc -O -o "$D/logic-tests" "$SRC" "$D/main.swift" 2>"$D/build.log"; then
  echo "FAIL: swiftc build:"; cat "$D/build.log" >&2; exit 1
fi
"$D/logic-tests"
rc=$?
[ "$rc" -eq 0 ] && echo "test_bench_logic: all checks passed" || echo "test_bench_logic: FAILED" >&2
[ "$rc" -eq 0 ] || exit "$rc"

# measure_cold_start.sh host surface (no simulator run): --print-command
# renders the bounded xcodebuild invocation; bad usage exits 2.
WRAP="$ROOT/tool/measure_cold_start.sh"
[ -x "$WRAP" ] || { echo "FAIL: measure_cold_start.sh missing" >&2; exit 1; }
CMD="$(timeout 30 "$WRAP" --print-command --bundle-id com.example.other \
  --destination 'platform=iOS Simulator,name=iPhone 17' --iterations 3 --interval-s 0)" || {
  echo "FAIL: --print-command exited non-zero" >&2; exit 1; }
case "$CMD" in *"scheme Bench"*) ;; *) echo "FAIL: command lacks Bench scheme: $CMD" >&2; exit 1;; esac
case "$CMD" in *"BENCH_APP_BUNDLE_ID=com.example.other"*) ;; *) echo "FAIL: command lacks bundle env: $CMD" >&2; exit 1;; esac
case "$CMD" in *"BENCH_ITERATIONS=3"*) ;; *) echo "FAIL: command lacks iterations env: $CMD" >&2; exit 1;; esac
case "$CMD" in *booted*) echo "FAIL: command targets booted destination" >&2; exit 1;; esac
echo "ok: --print-command renders Bench scheme with env"

"$WRAP" --bundle-id com.example.other 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL: missing --destination should exit 2" >&2; exit 1; }
"$WRAP" --destination 'platform=iOS Simulator,name=iPhone 17' 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL: missing --bundle-id should exit 2" >&2; exit 1; }
"$WRAP" --print-command --bundle-id 'not a bundle' --destination 'platform=iOS Simulator,name=iPhone 17' 2>/dev/null; [ $? -eq 2 ] || { echo "FAIL: invalid bundle id should exit 2" >&2; exit 1; }
echo "ok: wrapper usage errors exit 2"
exit 0
