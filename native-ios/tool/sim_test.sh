#!/usr/bin/env bash
# Fallback for host_ui_test.sh, Astra only (implementers never run simulators):
# runs a package's *UIKitTests targets on one dedicated simulator.
#   sim_test.sh <Package> --udid <UDID> [--only-testing <Target[/Class[/test]]>]... [--print-command]
# A real run needs SIM_TEST_ASTRA=1. "booted" and non-UUID destinations are refused.
# Prepare the device first: simslim on <UDID> --except widgets,store; shut it down afterwards.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${TMPDIR:-}" in
  ""|/var/folders/*/*/T|/var/folders/*/*/T/) [ -d /tmp ] && TMPDIR=/tmp ;;
esac
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || { TMPDIR="$(mktemp -d)"; export TMPDIR; }
TIMEOUT="${TIMEOUT:-1200}"

usage() {
  echo "usage: $(basename "$0") <Package> --udid <UDID> [--only-testing <Target[/Class[/test]]>]... [--print-command]" >&2
  exit 2
}

[ $# -ge 1 ] || usage
PKG="$1"; shift
case "$PKG" in ""|-*|*/*|*..*) usage ;; esac
PRINT=0
UDID=""
ONLY=()
while [ $# -gt 0 ]; do
  case "$1" in
    --print-command) PRINT=1 ;;
    --udid) [ $# -ge 2 ] || usage; UDID="$2"; shift ;;
    --only-testing) [ $# -ge 2 ] || usage; ONLY+=("$2"); shift ;;
    *) usage ;;
  esac
  shift
done

if [ -z "$UDID" ]; then
  echo "sim_test: --udid is required (a dedicated simulator)" >&2
  exit 2
fi
if [ "$(printf '%s' "$UDID" | tr '[:upper:]' '[:lower:]')" = "booted" ]; then
  echo "sim_test: refusing 'booted'; pass the dedicated simulator's UDID" >&2
  exit 2
fi
if ! printf '%s' "$UDID" | grep -Eq '^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$'; then
  echo "sim_test: --udid '$UDID' is not a simulator UDID" >&2
  exit 2
fi

PKG_DIR="$ROOT/Packages/$PKG"
[ -f "$PKG_DIR/Package.swift" ] || { echo "sim_test: no package $PKG_DIR" >&2; exit 2; }

TARGETS=()
while IFS= read -r t; do [ -n "$t" ] && TARGETS+=("$t"); done < <(
  grep -oE 'testTarget\([[:space:]]*name:[[:space:]]*"[A-Za-z0-9_]+UIKitTests"' "$PKG_DIR/Package.swift" \
    | sed -E 's/.*"([A-Za-z0-9_]+)"/\1/' | sort -u)
if [ ${#TARGETS[@]} -eq 0 ]; then
  echo "sim_test: $PKG has no *UIKitTests test target" >&2
  exit 3
fi
[ ${#ONLY[@]} -gt 0 ] || ONLY=("${TARGETS[@]}")

DERIVED="$TMPDIR/sim-test/$PKG"
CMD=(xcodebuild test -scheme "$PKG" -destination "id=$UDID"
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO -quiet)
for o in "${ONLY[@]}"; do CMD+=("-only-testing:$o"); done

ENVS=()
[ -z "${HOSTRENDER_OUT:-}" ] || ENVS+=("TEST_RUNNER_HOSTRENDER_OUT=$HOSTRENDER_OUT")

if [ "$PRINT" -eq 1 ]; then
  printf 'cd %q &&' "$PKG_DIR"
  [ ${#ENVS[@]} -eq 0 ] || printf ' env'
  [ ${#ENVS[@]} -eq 0 ] || printf ' %q' "${ENVS[@]}"
  printf ' %q' "${CMD[@]}"
  printf '\n'
  exit 0
fi

if [ "${SIM_TEST_ASTRA:-}" != "1" ]; then
  echo "sim_test: simulator runs are Astra-only; set SIM_TEST_ASTRA=1 (or use --print-command)" >&2
  exit 5
fi

[ -z "${HOSTRENDER_OUT:-}" ] || mkdir -p "$HOSTRENDER_OUT"
echo "== $PKG: UIKit tests on simulator $UDID (${ONLY[*]})"
if command -v timeout >/dev/null 2>&1; then
  (cd "$PKG_DIR" && env ${ENVS[@]+"${ENVS[@]}"} timeout "$TIMEOUT" nice -n 10 "${CMD[@]}")
else
  (cd "$PKG_DIR" && env ${ENVS[@]+"${ENVS[@]}"} nice -n 10 "${CMD[@]}")
fi
echo "sim_test: $PKG passed on $UDID"
