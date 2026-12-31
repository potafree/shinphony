#!/usr/bin/env bash
# Tier H for NR-26: two loopback test servers in a chain (jump -> target), 3 cases in ChainLoopbackTests.
# Loopback only, example user and passwords; needs a Go toolchain to build ShinSSH's TestServer.
# usage: tool/h_chain.sh [--print-command]
set -euo pipefail

PKG="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_SRC="$PKG/../ShinSSH/TestServer"
export TMPDIR="${TMPDIR:-/tmp}"
TIMEOUT="${TIMEOUT:-900}"
BIN="$TMPDIR/shinconnect-h-sshd"

build=(go build -o "$BIN" .)
run=(env SHINCONNECT_H_SSHD="$BIN" timeout "$TIMEOUT" nice -n 10 swift test --package-path "$PKG" --filter ChainLoopbackTests)

if [ "${1:-}" = "--print-command" ]; then
  printf '(cd %q &&' "$SERVER_SRC"; printf ' %q' "${build[@]}"; printf ')\n'
  printf '%q ' "${run[@]}"; printf '\n'
  exit 0
fi

(cd "$SERVER_SRC" && timeout "$TIMEOUT" nice -n 10 "${build[@]}")
log="$(mktemp "$TMPDIR/shinconnect-h.XXXXXX")"
rc=0
"${run[@]}" >"$log" 2>&1 || rc=$?
grep -E "Test Case .*ChainLoopbackTests|Executed [0-9]+ tests" "$log" || true
if grep -q "skipped" "$log"; then
  echo "FAIL: H cases were skipped" >&2
  rc=1
fi
rm -f "$log" "$BIN"
exit "$rc"
