#!/usr/bin/env bash
# NR-36 H check (pending Astra): 20 framed commands over ONE ssh channel
# against the host named by SHIN_H_HOST; counts SSH handshakes via -v
# output and requires exactly 1. Never hard-codes a host; never run by
# the implementing worker.
# Astra runs it, e.g.: SHIN_H_HOST=examplehost native-ios/tool/h_sideband.sh
set -u

HOST="${SHIN_H_HOST:-}"
if [ -z "$HOST" ]; then
  echo "h_sideband: SHIN_H_HOST is not set; refusing to guess a host" >&2
  exit 2
fi

fail() { echo "h_sideband: FAIL: $*" >&2; exit 1; }

LOG="$(mktemp "${TMPDIR:-/tmp}/h_sideband.XXXXXX")"
trap 'rm -f "$LOG"' EXIT INT TERM

# One channel: /bin/sh on the host reads framed commands from stdin, each
# closed by a random-token marker line carrying $? (the PersistentCommandRunner
# framing). `-v` logs authentication to stderr, separate from the output.
{
  for i in $(seq 1 20); do
    printf '( echo cmd-%s ); shinphony_status=$?; printf "\\n\\036NR36TOKEN%s:%%s\\037\\n" "$shinphony_status"\n' "$i" "$i"
  done
} | ssh -v -o BatchMode=yes "$HOST" /bin/sh 2>"$LOG" | {
  seen=0
  while IFS= read -r line; do
    case "$line" in
      cmd-*) seen=$((seen + 1)) ;;
      *NR36TOKEN*) ;;
    esac
  done
  echo "h_sideband: answered commands=$seen"
  [ "$seen" -eq 20 ] || { echo "h_sideband: FAIL: expected 20 answers, got $seen" >&2; exit 1; }
} || fail "ssh channel failed"

HANDSHAKES="$(grep -c 'Authenticated to' "$LOG" || true)"
echo "h_sideband: host=$HOST handshakes=$HANDSHAKES"
[ "$HANDSHAKES" -eq 1 ] || fail "expected exactly 1 handshake, got $HANDSHAKES"
echo "h_sideband: PASS (20 commands, 1 handshake)"
