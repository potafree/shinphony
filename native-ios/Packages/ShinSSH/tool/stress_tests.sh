#!/usr/bin/env bash
# FU-SSHHANG load reproduction: ROUNDS x (PARALLEL ShinSSH `swift test` runs
# + one TerminalRenderer run), each under nice and `timeout $TIMEOUT`.
# Counts hangs (exit 124 = timeout, 70 = HangWatchdog report), EC-curve
# failures and other failures; logs stay in $OUT.
# Usage: tool/stress_tests.sh [ROUNDS=10] [PARALLEL=4]
set -uo pipefail

PKG="$(cd "$(dirname "$0")/.." && pwd)"
RENDERER="$PKG/../TerminalRenderer"
ROUNDS="${1:-10}"
PARALLEL="${2:-4}"
TIMEOUT="${TIMEOUT:-900}"
export TMPDIR="${TMPDIR:-/tmp}"
OUT="${OUT:-$(mktemp -d "$TMPDIR/shinssh-stress.XXXXXX")}"
SCRATCH="$TMPDIR/shinssh-stress-build"
echo "logs: $OUT"

for i in $(seq 1 "$PARALLEL"); do
  (cd "$PKG" && nice -n 10 swift build --build-tests --scratch-path "$SCRATCH/ssh$i" >"$OUT/build-ssh$i.log" 2>&1) \
    || { echo "build ssh$i failed"; tail -20 "$OUT/build-ssh$i.log"; exit 2; }
done
(cd "$RENDERER" && nice -n 10 swift build --build-tests --scratch-path "$SCRATCH/renderer" >"$OUT/build-renderer.log" 2>&1) \
  || { echo "build renderer failed"; exit 2; }

hangs=0 ec=0 other=0 runs=0
for r in $(seq 1 "$ROUNDS"); do
  pids=()
  for i in $(seq 1 "$PARALLEL"); do
    (cd "$PKG" && timeout "$TIMEOUT" nice -n 10 swift test --skip-build --scratch-path "$SCRATCH/ssh$i" \
      >"$OUT/r$r-ssh$i.log" 2>&1; echo $? >"$OUT/r$r-ssh$i.rc") &
    pids+=($!)
  done
  (cd "$RENDERER" && timeout "$TIMEOUT" nice -n 10 swift test --skip-build --scratch-path "$SCRATCH/renderer" \
    >"$OUT/r$r-renderer.log" 2>&1; echo $? >"$OUT/r$r-renderer.rc") &
  pids+=($!)
  wait "${pids[@]}"
  line="round $r:"
  for i in $(seq 1 "$PARALLEL"); do
    rc=$(cat "$OUT/r$r-ssh$i.rc"); log="$OUT/r$r-ssh$i.log"; runs=$((runs + 1))
    tests=$(grep -E "Executed [0-9]+ tests" "$log" | tail -1 | sed -E 's/.*Executed ([0-9]+) tests.*/\1/')
    if [ "$rc" = 124 ] || [ "$rc" = 70 ] || grep -q SHINSSH-HANG "$log"; then
      hangs=$((hangs + 1)); line="$line ssh$i=HANG($rc)"
      grep -A6 SHINSSH-HANG "$log" | head -8
    elif grep -q "unsupported EC curve" "$log"; then
      ec=$((ec + 1)); line="$line ssh$i=EC"
    elif [ "$rc" != 0 ]; then
      other=$((other + 1)); line="$line ssh$i=FAIL($rc)"
      grep -E "error: -\[" "$log" | head -3
    else
      line="$line ssh$i=ok(${tests:-?})"
    fi
  done
  echo "$line renderer=rc$(cat "$OUT/r$r-renderer.rc") load=$(sysctl -n vm.loadavg | awk '{print $2}')"
done
echo "SUMMARY rounds=$ROUNDS runs=$runs hangs=$hangs ec_curve=$ec other_failures=$other"
[ "$hangs" -eq 0 ] && [ "$ec" -eq 0 ] && [ "$other" -eq 0 ]
