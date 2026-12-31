#!/usr/bin/env bash
# Astra only (tier B): render the HostRender trust set on the Mac host and on one dedicated simulator,
# then compare text baselines and control frames (trust_compare.py prints the verdict).
#   trust_check.sh --udid <UDID> [--out <dir>] [--print-command]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NATIVE="$(cd "$HERE/../../.." && pwd)"
export TMPDIR="${TMPDIR:-/tmp}"
UDID=""
OUT=""
PRINT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --udid) [ $# -ge 2 ] || exit 2; UDID="$2"; shift ;;
    --out) [ $# -ge 2 ] || exit 2; OUT="$2"; shift ;;
    --print-command) PRINT=1 ;;
    *) echo "usage: $(basename "$0") --udid <UDID> [--out <dir>] [--print-command]" >&2; exit 2 ;;
  esac
  shift
done
[ -n "$UDID" ] || { echo "trust_check: --udid is required" >&2; exit 2; }
[ -n "$OUT" ] || OUT="$TMPDIR/hostrender-trust-$(date +%Y%m%d-%H%M%S)"
ONLY=(--only-testing HostRenderUIKitTests/TrustExportTests)
COMPARE=(python3 "$HERE/trust_compare.py" "$OUT/catalyst" "$OUT/simulator" --json "$OUT/report.json")

if [ "$PRINT" -eq 1 ]; then
  HOSTRENDER_OUT="$OUT" "$NATIVE/tool/host_ui_test.sh" HostRender "${ONLY[@]}" --print-command
  HOSTRENDER_OUT="$OUT" "$NATIVE/tool/sim_test.sh" HostRender --udid "$UDID" "${ONLY[@]}" --print-command
  printf '%q ' "${COMPARE[@]}" | sed 's/ $//'
  printf '\n'
  exit 0
fi

"$NATIVE/tool/sim_test.sh" HostRender --udid "$UDID" "${ONLY[@]}" --print-command >/dev/null
HOSTRENDER_OUT="$OUT" "$NATIVE/tool/host_ui_test.sh" HostRender "${ONLY[@]}"
HOSTRENDER_OUT="$OUT" "$NATIVE/tool/sim_test.sh" HostRender --udid "$UDID" "${ONLY[@]}"
"${COMPARE[@]}"
