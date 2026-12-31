#!/usr/bin/env bash
# Tier A: run a package's *UIKitTests targets on the Mac host through Mac
# Catalyst (no simulator). Usage:
#   host_ui_test.sh <Package> [--only-testing <Target[/Class[/test]]>]... [--print-command]
#   host_ui_test.sh <Package> --print-derived   # the DerivedData dir this checkout uses (M121)
# HOSTRENDER_OUT=<dir> is forwarded to the tests (TEST_RUNNER_ prefix).
# Exits non-zero when a test fails, no *UIKitTests target exists, or the
# number of booted simulators changed during the run.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
case "${TMPDIR:-}" in
  ""|/var/folders/*/*/T|/var/folders/*/*/T/) [ -d /tmp ] && TMPDIR=/tmp ;;
esac
export TMPDIR="${TMPDIR:-/tmp}"
[ -d "$TMPDIR" ] || { TMPDIR="$(mktemp -d)"; export TMPDIR; }
TIMEOUT="${TIMEOUT:-900}"

usage() {
  echo "usage: $(basename "$0") <Package> [--only-testing <Target[/Class[/test]]>]... [--print-command | --print-derived]" >&2
  exit 2
}

[ $# -ge 1 ] || usage
PKG="$1"; shift
case "$PKG" in ""|-*|*/*|*..*) usage ;; esac
PRINT=0
PRINT_DERIVED=0
ONLY=()
while [ $# -gt 0 ]; do
  case "$1" in
    --print-command) PRINT=1 ;;
    --print-derived) PRINT_DERIVED=1 ;;
    --only-testing) [ $# -ge 2 ] || usage; ONLY+=("$2"); shift ;;
    *) usage ;;
  esac
  shift
done

PKG_DIR="$ROOT/Packages/$PKG"
[ -f "$PKG_DIR/Package.swift" ] || { echo "host_ui_test: no package $PKG_DIR" >&2; exit 2; }

uikit_targets() {
  local dir="$1"
  grep -oE 'testTarget\([[:space:]]*name:[[:space:]]*"[A-Za-z0-9_]+UIKitTests"' "$dir/Package.swift" \
    | sed -E 's/.*"([A-Za-z0-9_]+)"/\1/' | sort -u
}

TARGETS=()
while IFS= read -r t; do [ -n "$t" ] && TARGETS+=("$t"); done < <(uikit_targets "$PKG_DIR")
if [ ${#TARGETS[@]} -eq 0 ]; then
  echo "host_ui_test: $PKG has no *UIKitTests test target" >&2
  exit 3
fi
[ ${#ONLY[@]} -gt 0 ] || ONLY=("${TARGETS[@]}")

# M121: one DerivedData per checkout, so parallel worktrees never overwrite each other's build or results.
DERIVED="$TMPDIR/host-ui-test/$(printf %s "$ROOT" | shasum | cut -c1-8)/$PKG"
if [ "$PRINT_DERIVED" -eq 1 ]; then echo "$DERIVED"; exit 0; fi
CMD=(xcodebuild test -scheme "$PKG" -destination 'platform=macOS,variant=Mac Catalyst'
  -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO -quiet)
for o in "${ONLY[@]}"; do CMD+=("-only-testing:$o"); done

if [ "$PRINT" -eq 1 ]; then
  printf 'cd %q &&' "$PKG_DIR"
  [ -z "${HOSTRENDER_OUT:-}" ] || printf ' env %q' "TEST_RUNNER_HOSTRENDER_OUT=$HOSTRENDER_OUT"
  printf ' %q' "${CMD[@]}"
  printf '\n'
  exit 0
fi

if [ -n "${HOSTRENDER_OUT:-}" ]; then
  mkdir -p "$HOSTRENDER_OUT"
  export TEST_RUNNER_HOSTRENDER_OUT="$HOSTRENDER_OUT"
fi

booted() { xcrun simctl list devices 2>/dev/null | grep -c Booted || true; }
before="$(booted)"

run_heavy() {
  if [ "$TIMEOUT" != "0" ] && command -v timeout >/dev/null 2>&1; then
    timeout "$TIMEOUT" nice -n 10 "$@"
  elif [ "$TIMEOUT" != "0" ] && command -v gtimeout >/dev/null 2>&1; then
    gtimeout "$TIMEOUT" nice -n 10 "$@"
  else
    nice -n 10 "$@"
  fi
}

echo "== $PKG: Mac Catalyst UIKit tests (${ONLY[*]})"
status=0
(cd "$PKG_DIR" && run_heavy "${CMD[@]}") || status=$?

after="$(booted)"
echo "host_ui_test: booted simulators before=$before after=$after"
if [ "$before" != "$after" ]; then
  echo "host_ui_test: booted simulator count changed" >&2
  [ "$status" -ne 0 ] || status=4
fi
if [ "$status" -ne 0 ]; then
  echo "host_ui_test: $PKG FAILED (exit $status)" >&2
  exit "$status"
fi
echo "host_ui_test: $PKG passed"
