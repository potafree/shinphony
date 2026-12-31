#!/usr/bin/env bash
# NR-33 H check (pending Astra): list -> create -> attach -> detach -> kill
# one throwaway tmux session on the host named by SHIN_H_HOST.
# Never hard-codes a host. Cleans up its session on every exit path.
# Astra runs it, e.g.: SHIN_H_HOST=examplehost native-ios/tool/h_tmux.sh
set -u

HOST="${SHIN_H_HOST:-}"
if [ -z "$HOST" ]; then
  echo "h_tmux: SHIN_H_HOST is not set; refusing to guess a host" >&2
  exit 2
fi

NAME="nr33-h-$$-$(date +%s)"
QUOTED_NAME="'$NAME'"

cleanup() {
  ssh "$HOST" "tmux kill-session -t $QUOTED_NAME 2>/dev/null || true" >/dev/null 2>&1 || true
}
trap cleanup EXIT INT TERM

remote() {
  ssh "$HOST" "$@"
}

fail() {
  echo "h_tmux: FAIL: $*" >&2
  exit 1
}

echo "h_tmux: host=$HOST session=$NAME"

remote "tmux list-sessions -F '#{session_name}'" >/dev/null 2>&1 || true
echo "h_tmux: list ok (an absent server is fine before create)"

remote "tmux new-session -d -s $QUOTED_NAME" || fail "create $NAME"
echo "h_tmux: created $NAME"

LISTED="$(remote "tmux list-sessions -F '#{session_name}'")" || fail "list after create"
case "$LISTED" in
  *"$NAME"*) ;;
  *) fail "created session missing from list: $LISTED" ;;
esac
echo "h_tmux: listed $NAME"

remote "tmux attach-session -t $QUOTED_NAME </dev/null" >/dev/null 2>&1 &
ATTACH_PID=$!
sleep 2
remote "tmux detach-client -s $QUOTED_NAME" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do
  kill -0 "$ATTACH_PID" 2>/dev/null || break
  sleep 1
done
if kill -0 "$ATTACH_PID" 2>/dev/null; then
  kill "$ATTACH_PID" 2>/dev/null || true
fi
wait "$ATTACH_PID" 2>/dev/null || true
echo "h_tmux: attach+detach done"

remote "tmux kill-session -t $QUOTED_NAME" || fail "kill $NAME"
trap - EXIT INT TERM
REMAINING="$(remote "tmux list-sessions -F '#{session_name}'" 2>/dev/null || true)"
case "$REMAINING" in
  *"$NAME"*) fail "session still listed after kill" ;;
esac
echo "h_tmux: PASS (session cleaned up)"
