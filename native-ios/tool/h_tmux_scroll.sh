#!/usr/bin/env bash
# NR-34 H check: create a throwaway tmux session with history, verify the
# sideband scroll shape (copy-mode + line scroll-up/down) moves the scroll
# position, leaves copy-mode at the bottom, and that select-window changes the
# active window. Window and pane targets are read back from tmux
# (`-P -F`), never assumed, so the check holds for any base-index.
#
# Remote (Astra): SHIN_H_HOST=examplehost native-ios/tool/h_tmux_scroll.sh
#   Never hard-codes a host; uses the host's own tmux config.
# Local, host-free: SHIN_H_LOCAL=1 [SHIN_H_BASE_INDEX=0|1] native-ios/tool/h_tmux_scroll.sh
#   Runs a private server (`tmux -L <name>`, no ssh). SHIN_H_BASE_INDEX sets
#   base-index and pane-base-index through a temp config (default: no config).
#   The private server is killed on every exit path.
# Cleans up its session on every exit path.
set -u

LOCAL="${SHIN_H_LOCAL:-}"
HOST="${SHIN_H_HOST:-}"
SOCK=""
CONF=""

fail() {
  echo "h_tmux_scroll: FAIL: $*" >&2
  exit 1
}

# POSIX single-quote one argument for the remote shell.
q() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

if [ -n "$LOCAL" ]; then
  command -v tmux >/dev/null 2>&1 || { echo "h_tmux_scroll: tmux not found" >&2; exit 2; }
  SOCK="nr34-h-local-$$"
  CONF="${TMPDIR:-/tmp}/nr34-h-$$.conf"
  : >"$CONF"
  case "${SHIN_H_BASE_INDEX:-}" in
    "") ;;
    0|1)
      printf 'set -g base-index %s\nset -g pane-base-index %s\n' \
        "$SHIN_H_BASE_INDEX" "$SHIN_H_BASE_INDEX" >"$CONF"
      ;;
    *) echo "h_tmux_scroll: SHIN_H_BASE_INDEX must be 0 or 1" >&2; exit 2 ;;
  esac
  tm() {
    tmux -L "$SOCK" -f "$CONF" "$@"
  }
  WHERE="local socket=$SOCK base-index=${SHIN_H_BASE_INDEX:-default}"
else
  if [ -z "$HOST" ]; then
    echo "h_tmux_scroll: SHIN_H_HOST is not set (or set SHIN_H_LOCAL=1); refusing to guess a host" >&2
    exit 2
  fi
  case "$HOST" in
    -*)
      echo "h_tmux_scroll: SHIN_H_HOST must not start with '-': refusing" >&2
      exit 2
      ;;
  esac
  tm() {
    local cmd="tmux" arg
    for arg in "$@"; do
      cmd="$cmd $(q "$arg")"
    done
    ssh "$HOST" "$cmd"
  }
  WHERE="host=$HOST"
fi

NAME="nr34-h-$$-$(date +%s)"

cleanup() {
  if [ -n "$LOCAL" ]; then
    tm kill-server >/dev/null 2>&1 || true
    rm -f "$CONF"
  else
    tm kill-session -t "=$NAME" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT INT TERM

echo "h_tmux_scroll: $WHERE session=$NAME"

# First window and pane: indexes come from tmux, whatever base-index is.
FIRST="$(tm new-session -d -P -F '#{window_index}|#{pane_id}' -s "$NAME" -x 80 -y 24)" \
  || fail "create $NAME"
W0="${FIRST%%|*}"
PANE="${FIRST#*|}"
case "$W0" in ''|*[!0-9]*) fail "bad first window index '$W0'" ;; esac
case "$PANE" in %[0-9]*) ;; *) fail "bad first pane id '$PANE'" ;; esac

# Poll instead of a fixed sleep: a slow shell start can swallow early keys.
HISTORY=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  tm send-keys -t "$PANE" 'clear; seq 1 220' Enter || fail "emit history"
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.3
    HISTORY="$(tm display-message -p -t "$PANE" '#{history_size}')"
    case "$HISTORY" in ''|*[!0-9]*) HISTORY=0 ;; esac
    [ "$HISTORY" -ge 100 ] && break 2
  done
done
[ "$HISTORY" -ge 100 ] || fail "pane history did not fill (history_size=$HISTORY)"
# -d keeps the first window active so the select below is a real change.
W1="$(tm new-window -d -P -F '#{window_index}' -t "$NAME:" -n second)" \
  || fail "create second window"
case "$W1" in ''|*[!0-9]*) fail "bad second window index '$W1'" ;; esac
[ "$W1" != "$W0" ] || fail "second window reused index $W0"
echo "h_tmux_scroll: windows first=$W0 second=$W1 pane=$PANE"

pane_state() {
  tm display-message -p -t "$PANE" '#{pane_in_mode}|#{scroll_position}'
}

# Enter copy-mode and scroll up by lines, mirroring TmuxSideband.scrollCommand.
tm copy-mode -t "$PANE" >/dev/null 2>&1 || true
sleep 1
tm send-keys -t "$PANE" -X -N 5 scroll-up >/dev/null 2>&1 || true
sleep 1
STATE="$(pane_state)"
case "$STATE" in
  1\|[1-9]*) ;;
  *) fail "expected copy-mode with scroll_position > 0, got $STATE" ;;
esac
echo "h_tmux_scroll: scroll-up ok ($STATE)"

# Scroll back to the bottom: copy-mode may exit there; cancel finishes it.
tm send-keys -t "$PANE" -X -N 50 scroll-down >/dev/null 2>&1 || true
sleep 1
tm send-keys -t "$PANE" -X cancel >/dev/null 2>&1 || true
sleep 1
STATE="$(pane_state)"
case "$STATE" in
  0\|*) ;;
  *) fail "expected copy-mode cancelled at bottom, got $STATE" ;;
esac
echo "h_tmux_scroll: back at bottom ok ($STATE)"

# Status-bar tap equivalent: select the second window by its tmux index.
ACTIVE="$(tm display-message -p -t "$NAME:" '#{window_index}')"
[ "$ACTIVE" = "$W0" ] || fail "expected active window $W0 before select, got $ACTIVE"
tm select-window -t "$NAME:$W1" || fail "select-window $W1"
sleep 1
ACTIVE="$(tm display-message -p -t "$NAME:" '#{window_index}')"
[ "$ACTIVE" = "$W1" ] || fail "expected active window $W1 after select, got $ACTIVE"
echo "h_tmux_scroll: window select ok (active=$ACTIVE)"

tm kill-session -t "=$NAME" || fail "kill $NAME"
REMAINING="$(tm list-sessions -F '#{session_name}' 2>/dev/null || true)"
case "$REMAINING" in
  *"$NAME"*) fail "session still listed after kill" ;;
esac
echo "h_tmux_scroll: PASS (session cleaned up)"
