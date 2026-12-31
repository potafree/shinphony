#!/usr/bin/env bash
# SP-12 (L5, spike_plan §4.2): measure one process's physical memory
# (phys_footprint) and CPU with xctrace's Activity Monitor template and
# print one JSON object (schema shinphony.measure-process.v1) to stdout.
#
#   measure_process.sh --pid 4215 [--duration 10] [--timeout 120]
#   measure_process.sh --name sleep [--duration 10] [--timeout 120]
#   measure_process.sh --device <UDID|name> --name <app> ...   (on-device)
#
# --duration  recording length in seconds (default 10)
# --timeout   hard wall-clock bound for the recording (default 120);
#             on expiry the script exits non-zero (124 from timeout(1))
# --output    also write the JSON to FILE
# --keep-trace  keep the .trace bundle (path printed to stderr)
#
# Exit codes: 0 ok, 1 measurement/resolution failure, 2 usage error.
set -uo pipefail

diag() { echo "measure_process: $*" >&2; }
usage() { diag "usage: measure_process.sh (--pid PID | --name NAME) [--device DEV] [--duration S] [--timeout S] [--output FILE] [--keep-trace]"; }

PID=""; NAME=""; DEVICE=""; DURATION=10; TIMEOUT=120; OUTPUT=""; KEEP_TRACE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --pid) [ $# -ge 2 ] || { usage; exit 2; }; PID="$2"; shift 2 ;;
    --name) [ $# -ge 2 ] || { usage; exit 2; }; NAME="$2"; shift 2 ;;
    --device) [ $# -ge 2 ] || { usage; exit 2; }; DEVICE="$2"; shift 2 ;;
    --duration) [ $# -ge 2 ] || { usage; exit 2; }; DURATION="$2"; shift 2 ;;
    --timeout) [ $# -ge 2 ] || { usage; exit 2; }; TIMEOUT="$2"; shift 2 ;;
    --output) [ $# -ge 2 ] || { usage; exit 2; }; OUTPUT="$2"; shift 2 ;;
    --keep-trace) KEEP_TRACE=1; shift ;;
    -h|--help) usage; exit 2 ;;
    *) diag "unknown argument: $1"; usage; exit 2 ;;
  esac
done

if [ -n "$PID" ] && [ -n "$NAME" ]; then diag "give only one of --pid/--name"; usage; exit 2; fi
if [ -z "$PID" ] && [ -z "$NAME" ]; then diag "no target: give --pid or --name"; usage; exit 2; fi
case "$DURATION" in ''|*[!0-9]*) diag "--duration must be a positive integer"; exit 2 ;; esac
case "$TIMEOUT" in ''|*[!0-9]*) diag "--timeout must be a positive integer"; exit 2 ;; esac
[ "$DURATION" -ge 1 ] || { diag "--duration must be >= 1"; exit 2; }
[ "$TIMEOUT" -ge 1 ] || { diag "--timeout must be >= 1"; exit 2; }

# Resolve the target. On the host a --name must match exactly one process;
# with --device the name is handed to xctrace as the on-device target.
ATTACH=""; PROC_NAME=""
if [ -n "$DEVICE" ]; then
  ATTACH="${PID:-$NAME}"; PROC_NAME="$NAME"
else
  if [ -n "$NAME" ]; then
    MATCHES="$(pgrep -x "$NAME" 2>/dev/null | tr '\n' ' ')"
    case "$(echo "$MATCHES" | wc -w | tr -d ' ')" in
      0) diag "no process named '$NAME'"; exit 1 ;;
      1) PID="$(echo "$MATCHES" | tr -d ' ')" ;;
      *) diag "name '$NAME' matches multiple pids ($MATCHES); use --pid"; exit 1 ;;
    esac
  fi
  case "$PID" in ''|*[!0-9]*) diag "--pid must be numeric on the host"; exit 2 ;; esac
  if ! kill -0 "$PID" 2>/dev/null; then diag "no such process: $PID"; exit 1; fi
  ATTACH="$PID"
  PROC_NAME="$(ps -p "$PID" -o comm= 2>/dev/null | sed -e 's#.*/##' -e 's/ *$//')"
fi

export TMPDIR="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "$TMPDIR/sp12-measure.XXXXXX")" || exit 1
cleanup() { if [ "$KEEP_TRACE" != 1 ]; then rm -rf "${WORK:?}"; else diag "kept trace: $WORK/probe.trace"; fi; }
trap cleanup EXIT
TRACE="$WORK/probe.trace"

RECORD=(xctrace record --template 'Activity Monitor' --attach "$ATTACH"
        --time-limit "${DURATION}s" --output "$TRACE" --no-prompt)
[ -n "$DEVICE" ] && RECORD+=(--device "$DEVICE")
diag "recording ${PROC_NAME:-$ATTACH} (attach=$ATTACH${DEVICE:+, device=$DEVICE}) for ${DURATION}s, timeout ${TIMEOUT}s"

run_bounded() {
  if command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT" nice -n 10 "$@"
  elif command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT" nice -n 10 "$@"
  else
    nice -n 10 "$@"
  fi
}

run_bounded "${RECORD[@]}" >"$WORK/record.log" 2>&1; rc=$?
if [ "$rc" -ne 0 ]; then
  diag "xctrace record failed (exit $rc):"; tail -5 "$WORK/record.log" >&2
  exit "$rc"
fi
[ -d "$TRACE" ] || { diag "xctrace produced no trace bundle"; exit 1; }

run_bounded xctrace export --input "$TRACE" --output "$WORK/live.xml" \
      --xpath '/trace-toc/run[@number="1"]/data/table[@schema="activity-monitor-process-live"]' \
      >"$WORK/export.log" 2>&1; rc=$?
if [ "$rc" -ne 0 ]; then
  diag "xctrace export failed (exit $rc):"; tail -5 "$WORK/export.log" >&2
  exit "$rc"
fi

JSON="$(python3 - "$WORK/live.xml" "$ATTACH" "$PROC_NAME" "$DURATION" <<'PY'
import json, statistics, sys
from datetime import datetime, timezone
import xml.etree.ElementTree as ET

path, attach, proc_name, duration_s = sys.argv[1], sys.argv[2], sys.argv[3], float(sys.argv[4])
tree = ET.parse(path)
schema = tree.find(".//schema")
mnemonics = [c.findtext("mnemonic") for c in schema.findall("col")] if schema is not None else []

foot_bytes, cpu_col, rows = [], [], []  # (start_ns, cpu_total_ns)
for row in tree.getroot().iter("row"):
    cells = {}
    for mnemonic, cell in zip(mnemonics, list(row)):
        if cell.tag in ("sentinel",): continue
        text = (cell.text or "").strip()
        if text: cells[mnemonic] = text
    if cells.get("memory-physical-footprint"):
        try: foot_bytes.append(float(cells["memory-physical-footprint"]))
        except ValueError: pass
    if cells.get("cpu-percent"):
        try: cpu_col.append(float(cells["cpu-percent"]))
        except ValueError: pass
    try:
        rows.append((float(cells.get("start", 0)), float(cells.get("cpu-total", 0))))
    except ValueError:
        pass

if not foot_bytes:
    print("no activity-monitor-process-live rows with a memory sample", file=sys.stderr)
    sys.exit(1)

def stats(values, scale=1.0):
    vals = sorted(v * scale for v in values)
    return {"mean": round(statistics.mean(vals), 3), "median": round(statistics.median(vals), 3),
            "min": round(vals[0], 3), "max": round(vals[-1], 3)}

cpu_values, cpu_source = cpu_col, "column"
if len(cpu_col) < len(foot_bytes) // 2:
    derived = []
    for (s0, t0), (s1, t1) in zip(rows, rows[1:]):
        if s1 > s0 and t1 >= t0:
            derived.append((t1 - t0) / (s1 - s0) * 100.0)
    if derived:
        cpu_values, cpu_source = derived, "cpu-total-delta"

out = {
    "schema": "shinphony.measure-process.v1",
    "recorded_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "method": "xctrace-activity-monitor",
    "target": attach,
    "pid": int(attach) if attach.isdigit() else None,
    "process_name": proc_name or None,
    "duration_s": duration_s,
    "samples": len(foot_bytes),
    "phys_footprint_mb": stats(foot_bytes, 1.0 / 1048576.0),
    "cpu_percent": stats(cpu_values) if cpu_values else None,
    "cpu_source": cpu_source if cpu_values else None,
}
print(json.dumps(out))
PY
)" || exit 1

printf '%s\n' "$JSON"
if [ -n "$OUTPUT" ]; then printf '%s\n' "$JSON" >"$OUTPUT"; fi
