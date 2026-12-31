#!/usr/bin/env bash
# Host tests for measure_process.sh (SP-12, tier A, no simulator/device).
# Exercises the real script against a throwaway local process and checks
# the JSON contract plus the failure behaviour (non-zero exit, bounded
# by --timeout). Run under nice with an outer timeout by the caller.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/tool/measure_process.sh"
export TMPDIR="${TMPDIR:-/tmp}"
D="$(mktemp -d "$TMPDIR/sp12-measure-test.XXXXXX")"
fail=0
note() { echo "test_measure_process: $*"; }
bad() { echo "FAIL: $*" >&2; fail=$((fail + 1)); }

if [ ! -x "$SCRIPT" ]; then
  bad "measure_process.sh missing or not executable: $SCRIPT"
  echo "test_measure_process: $fail failure(s)" >&2
  exit 1
fi

# A uniquely-named sleeper so --name resolution is unambiguous. A symlink,
# not a copy: a copied /bin/sleep loses its signature and is killed by AMFI.
ln -s /bin/sleep "$D/sp12sleeper"
"$D/sp12sleeper" 60 &
SLEEPER=$!
cleanup() { kill "$SLEEPER" 2>/dev/null || true; rm -rf "${D:?}"; }
trap cleanup EXIT
sleep 1

# 1. Happy path by --pid: one JSON object on stdout, xctrace method,
#    physical footprint and CPU present.
OUT="$D/out.json"; ERR="$D/err.log"
if timeout 120 nice -n 10 "$SCRIPT" --pid "$SLEEPER" --duration 3 --timeout 90 >"$OUT" 2>"$ERR"; then
  python3 - "$OUT" "$SLEEPER" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
pid = int(sys.argv[2])
errs = []
def chk(cond, msg):
    if not cond: errs.append(msg)
chk(data.get("schema") == "shinphony.measure-process.v1", f"schema={data.get('schema')!r}")
chk(data.get("method") == "xctrace-activity-monitor", f"method={data.get('method')!r}")
chk(data.get("pid") == pid, f"pid={data.get('pid')!r} want {pid}")
chk(isinstance(data.get("process_name"), str) and data["process_name"], "process_name empty")
mem = data.get("phys_footprint_mb") or {}
chk(isinstance(mem.get("median"), (int, float)) and mem["median"] > 0, f"phys_footprint_mb={mem!r}")
chk(isinstance(mem.get("mean"), (int, float)) and mem["mean"] > 0, "phys_footprint_mb.mean missing")
cpu = data.get("cpu_percent") or {}
chk(isinstance(cpu.get("mean"), (int, float)) and cpu["mean"] >= 0, f"cpu_percent={cpu!r}")
chk(data.get("samples", 0) >= 1, f"samples={data.get('samples')!r}")
chk(isinstance(data.get("duration_s"), (int, float)) and data["duration_s"] > 0, "duration_s missing")
chk(isinstance(data.get("recorded_at"), str) and "T" in data["recorded_at"], "recorded_at missing")
if errs:
    print("FAIL: " + "; ".join(errs)); sys.exit(1)
print(f"ok: pid={pid} name={data['process_name']} phys_median_mb={mem['median']} cpu_mean={cpu['mean']} samples={data['samples']}")
PY
  [ $? -eq 0 ] || bad "JSON contract check failed (see above); script stderr: $(tail -5 "$ERR")"
else
  bad "measure by --pid exited non-zero; stderr: $(tail -5 "$ERR")"
fi

# 2. --name resolution finds the same process.
if timeout 120 nice -n 10 "$SCRIPT" --name sp12sleeper --duration 2 --timeout 90 >"$D/out2.json" 2>"$D/err2.log"; then
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["pid"]==int(sys.argv[2]), d; print("ok: --name resolved pid", d["pid"])' "$D/out2.json" "$SLEEPER" \
    || bad "--name resolved wrong pid"
else
  bad "measure by --name exited non-zero; stderr: $(tail -5 "$D/err2.log")"
fi

# 3. Nonexistent pid: non-zero exit, no JSON success object.
if timeout 30 "$SCRIPT" --pid 999999 --duration 2 --timeout 20 >"$D/out3.json" 2>"$D/err3.log"; then
  bad "nonexistent pid unexpectedly succeeded"
fi

# 4. No target / both targets: usage error exit 2.
"$SCRIPT" --duration 1 2>/dev/null; [ $? -eq 2 ] || bad "no-target should exit 2"
"$SCRIPT" --pid "$SLEEPER" --name sp12sleeper --duration 1 2>/dev/null; [ $? -eq 2 ] || bad "both-targets should exit 2"

# 5. --timeout bounds a long recording: exit non-zero well before duration.
START=$(python3 -c 'import time; print(time.time())')
if timeout 30 "$SCRIPT" --pid "$SLEEPER" --duration 60 --timeout 3 >"$D/out5.json" 2>"$D/err5.log"; then
  bad "timed-out recording unexpectedly succeeded"
fi
ELAPSED=$(python3 -c "import time; print(round(time.time()-$START,1))")
python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) < 25 else 1)" "$ELAPSED" \
  || bad "timeout case took ${ELAPSED}s (want < 25)"

if [ "$fail" -ne 0 ]; then
  echo "test_measure_process: $fail failure(s)" >&2
  exit 1
fi
note "all checks passed"
