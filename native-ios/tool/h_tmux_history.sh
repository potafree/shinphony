#!/usr/bin/env bash
# NR-35 H check: the tmux local-history sync protocol against a real tmux.
# Mirrors TmuxHistory.syncCommand / pageCommand (same guards, markers and
# capture flags) and checks a cold (full, gzip), incremental (incr) and page
# round trip, that SGR survives, and that a capture never enters copy-mode or
# changes the pane.
#
# Remote (planner): SHIN_H_HOST=examplehost native-ios/tool/h_tmux_history.sh
#   Never hard-codes a host and never assumes a base-index: the window index
#   and pane id are read back from tmux. The host needs history_size >= 3000
#   (raise `history-limit` there) to prove the page.
# Local, host-free: SHIN_H_LOCAL=1 [SHIN_H_BASE_INDEX=0|1] native-ios/tool/h_tmux_history.sh
#   Runs a private server (`tmux -L <name>`, history-limit 5000, no ssh) with a
#   short socket dir (unix socket paths are ~104 bytes). The private server is
#   killed on every exit path.
# Cleans up its session/server and temp files on every exit path.
set -u

LOCAL="${SHIN_H_LOCAL:-}"
HOST="${SHIN_H_HOST:-}"
SOCK=""
CONF=""
OUT=""

fail() {
  echo "h_tmux_history: FAIL: $*" >&2
  exit 1
}

# POSIX single-quote one argument for the remote shell.
q() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

if [ -n "$LOCAL" ]; then
  command -v tmux >/dev/null 2>&1 || { echo "h_tmux_history: tmux not found" >&2; exit 2; }
  BASE="${TMPDIR:-/tmp}"
  # A unix socket path has to stay short; fall back to /tmp when TMPDIR is deep.
  [ "${#BASE}" -lt 60 ] || BASE=/tmp
  SOCK="nr35h-$$"
  CONF="$BASE/nr35h-$$.conf"
  {
    # No history-limit here on purpose: the session-scoped option below is the
    # one the check proves, and it is what makes this work on a bench host
    # whose default is 2000.
    case "${SHIN_H_BASE_INDEX:-}" in
      "") ;;
      0|1)
        printf 'set -g base-index %s\nset -g pane-base-index %s\n' \
          "$SHIN_H_BASE_INDEX" "$SHIN_H_BASE_INDEX"
        ;;
      *) echo "h_tmux_history: SHIN_H_BASE_INDEX must be 0 or 1" >&2; exit 2 ;;
    esac
  } >"$CONF"
  tm() {
    tmux -L "$SOCK" -f "$CONF" "$@"
  }
  TMUX_CMD="tmux -L $SOCK -f $CONF"
  WHERE="local socket=$SOCK base-index=${SHIN_H_BASE_INDEX:-default}"
else
  if [ -z "$HOST" ]; then
    echo "h_tmux_history: SHIN_H_HOST is not set (or set SHIN_H_LOCAL=1); refusing to guess a host" >&2
    exit 2
  fi
  case "$HOST" in
    -*)
      echo "h_tmux_history: SHIN_H_HOST must not start with '-': refusing" >&2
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
  TMUX_CMD="tmux"
  WHERE="host=$HOST"
fi

NAME="nr35h-$$-$(date +%s)"
OUT="${TMPDIR:-/tmp}/nr35h-$NAME.out"

cleanup() {
  if [ -n "$LOCAL" ]; then
    tm kill-server >/dev/null 2>&1 || true
    rm -f "$CONF"
  else
    tm kill-session -t "=$NAME" >/dev/null 2>&1 || true
  fi
  rm -f "$OUT" "$OUT.plain"
}
trap cleanup EXIT INT TERM

echo "h_tmux_history: $WHERE session=$NAME"

# A bench host's default history-limit is 2000, which cannot prove a 1000-row
# page above a 2000-row snapshot. Raise it on this session only (never -g, so
# nothing on the host changes), then create the window we use: its pane
# inherits the session's limit. Nothing assumes a base-index: the window index
# and pane id are read back from tmux.
tm new-session -d -s "$NAME" -n first -x 80 -y 24 || fail "create $NAME"
tm set-option -t "=$NAME:" history-limit 5000 || fail "set session history-limit"
tm show-options -t "=$NAME:" history-limit 2>/dev/null | grep -q '5000' \
  || fail "session history-limit did not take"
FIRST="$(tm new-window -d -P -F '#{window_index}|#{window_name}|#{pane_id}' -t "=$NAME:" -n pane)" \
  || fail "create window in $NAME"
W0="$(printf '%s' "$FIRST" | cut -d'|' -f1)"
WNAME="$(printf '%s' "$FIRST" | cut -d'|' -f2)"
PANE="$(printf '%s' "$FIRST" | cut -d'|' -f3)"
case "$W0" in ''|*[!0-9]*) fail "bad window index '$W0'" ;; esac
case "$PANE" in %[0-9]*) ;; *) fail "bad pane id '$PANE'" ;; esac
[ "$WNAME" = "pane" ] || fail "unexpected window name '$WNAME'"
echo "h_tmux_history: window=$W0 pane=$PANE session history-limit=5000"

# Fill the scrollback: 4000 rows so cold (2000) and page (1000) both fit.
tm send-keys -t "$PANE" "clear; i=0; while [ \$i -lt 4000 ]; do printf '\033[32mrow %d\033[0m a history line\n' \$i; i=\$((i+1)); done; sleep 60" Enter \
  || fail "emit history"
HSIZE=0
for _ in $(seq 1 15); do
  sleep 0.4
  HSIZE="$(tm display-message -p -t "$PANE" '#{history_size}')"
  case "$HSIZE" in ''|*[!0-9]*) HSIZE=0 ;; esac
  [ "$HSIZE" -ge 3000 ] && break
done
[ "$HSIZE" -ge 3000 ] || fail "pane history did not fill (history_size=$HSIZE; the page needs >= 3000, raise history-limit on the host)"
echo "h_tmux_history: history_size=$HSIZE"

pane_mode() {
  local state
  state="$(tm display-message -p -t "$PANE" '#{pane_in_mode}|#{window_index}|#{window_name}')"
  [ "${state#*|}" = "$W0|pane" ] || fail "pane/status context moved: $state"
  case "$state" in 1\|*) return 1 ;; *) return 0 ;; esac
}

# The same cold/incremental body TmuxHistory.syncCommand builds.
sync_body() { # $1 = since (-1 for cold)
  sed -e "s/@SINCE@/$1/g" <<'BODY'
pane_id=$(@TMUX@ display-message -p -t @PANE@ '#{pane_id}' 2>/dev/null); if [ -z "$pane_id" ]; then exit 1; fi;
since=@SINCE@; overlap=8; page=2000;
info=$(@TMUX@ display-message -p -t "$pane_id" "#{window_panes} #{window_zoomed_flag} #{pane_in_mode} #{history_size} #{pane_height}" 2>/dev/null);
printf '__SHINPHONY_HISTORY_INFO__%s\n' "$info";
panes=${info%% *}; rest=${info#* }; zoomed=${rest%% *}; rest=${rest#* };
mode=${rest%% *}; rest=${rest#* }; hsize=${rest%% *};
if [ -z "$info" ]; then exit 1; fi;
if [ "$panes" != "1" ] && [ "$zoomed" != "1" ]; then printf '__SHINPHONY_HISTORY_SKIP__ panes\n'; exit 0; fi;
if [ "$mode" != "0" ]; then printf '__SHINPHONY_HISTORY_SKIP__ copy-mode\n'; exit 0; fi;
if [ "$hsize" = "0" ]; then printf '__SHINPHONY_HISTORY_SKIP__ no-history\n'; exit 0; fi;
if [ "$since" -lt 0 ] || [ "$since" -gt "$hsize" ] || [ $((hsize - since)) -gt "$page" ]; then start=$page; kind=full;
else start=$((hsize - since + overlap)); kind=incr; fi;
if [ "$start" -gt "$hsize" ]; then start=$hsize; fi;
printf '__SHINPHONY_HISTORY_ROWS__ %s %s\n' "$start" "$kind";
if [ "$start" -gt 0 ]; then @TMUX@ capture-pane -p -e -J -t "$pane_id" -S -$start -E -1; fi;
printf '__SHINPHONY_HISTORY_SCREEN__\n';
@TMUX@ capture-pane -p -e -J -t "$pane_id" -S 0;
BODY
}

# The same page body TmuxHistory.pageCommand builds.
page_body() { # $1 = since, $2 = covered
  sed -e "s/@SINCE@/$1/g" -e "s/@COVERED@/$2/g" <<'BODY'
pane_id=$(@TMUX@ display-message -p -t @PANE@ '#{pane_id}' 2>/dev/null); if [ -z "$pane_id" ]; then exit 1; fi;
since=@SINCE@; covered=@COVERED@; page=1000;
info=$(@TMUX@ display-message -p -t "$pane_id" "#{window_panes} #{window_zoomed_flag} #{pane_in_mode} #{history_size} #{pane_height}" 2>/dev/null);
printf '__SHINPHONY_HISTORY_INFO__%s\n' "$info";
panes=${info%% *}; rest=${info#* }; zoomed=${rest%% *}; rest=${rest#* };
mode=${rest%% *}; rest=${rest#* }; hsize=${rest%% *};
if [ -z "$info" ]; then exit 1; fi;
if [ "$hsize" -lt "$since" ]; then printf '__SHINPHONY_HISTORY_ROWS__ 0 page\n'; exit 0; fi;
moved=$((hsize - since));
start=$((moved + covered + page)); end=$((moved + covered + 1));
if [ "$start" -gt "$hsize" ]; then start=$hsize; fi;
if [ "$end" -gt "$hsize" ]; then printf '__SHINPHONY_HISTORY_ROWS__ 0 page\n'; exit 0; fi;
printf '__SHINPHONY_HISTORY_ROWS__ %s page\n' $((start - end + 1));
@TMUX@ capture-pane -p -e -J -t "$pane_id" -S -$start -E -$end;
BODY
}

# The client the body uses: the private server locally, plain tmux remotely.
fill() {
  sed -e "s|@TMUX@|$TMUX_CMD|g" -e "s|@PANE@|$PANE|g"
}

run_body() { # $1 = body, writes $OUT through the same gzip+base64 wire
  local body
  body="if command -v gzip >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1; then printf '__SHINPHONY_HISTORY_GZ__\n'; ( $1) 2>/dev/null | gzip -c | base64; else ( $1); fi"
  if [ -n "$LOCAL" ]; then
    sh -c "$body" >"$OUT" || fail "history command failed"
  else
    ssh "$HOST" "$body" >"$OUT" || fail "history command failed on $HOST"
  fi
}

decode() { # rewrites $OUT in place when it is a gzip answer
  head -1 "$OUT" | grep -qx '__SHINPHONY_HISTORY_GZ__' || return 0
  tail -n +2 "$OUT" | tr -d '\n' | base64 -d | gzip -d >"$OUT.plain" 2>/dev/null \
    || fail "gzip answer did not decode"
  mv "$OUT.plain" "$OUT"
}

count_between() { # $1 = start marker, $2 = stop marker
  awk -v a="$1" -v b="$2" '$0 ~ a {inblock=1; next} $0 ~ b {inblock=0} inblock' "$OUT" \
    | wc -l | tr -d ' '
}

# --- cold sync: full, gzip, SGR kept, no copy-mode -------------------------
run_body "$(sync_body -1 | fill)"
decode
head -1 "$OUT" | grep -q "^__SHINPHONY_HISTORY_INFO__ *1 0 0 $HSIZE " \
  || fail "cold info line: $(head -1 "$OUT")"
grep -qx '__SHINPHONY_HISTORY_SKIP__ panes' "$OUT" && fail "cold answer said panes"
grep -q '^__SHINPHONY_HISTORY_ROWS__ 2000 full$' "$OUT" \
  || fail "cold answer did not ask for 2000 full rows"
ROWS="$(count_between '^__SHINPHONY_HISTORY_ROWS__' '^__SHINPHONY_HISTORY_SCREEN__$')"
[ "$ROWS" -eq 2000 ] || fail "cold history rows = $ROWS (want 2000)"
[ "$(count_between '^__SHINPHONY_HISTORY_SCREEN__$' '^$')" -ge 20 ] \
  || fail "cold screen rows missing"
grep -q "$(printf '\033')\[" "$OUT" || fail "SGR did not survive the capture"
echo "h_tmux_history: cold sync ok (2000 rows + screen, gzip, SGR)"

# --- incremental: nothing new is only the overlap -------------------------
run_body "$(sync_body "$HSIZE" | fill)"
decode
grep -q '^__SHINPHONY_HISTORY_ROWS__ 8 incr$' "$OUT" \
  || fail "incremental answer: $(grep '^__SHINPHONY_HISTORY_ROWS__' "$OUT" | head -1)"
echo "h_tmux_history: incremental sync ok (8 incr rows)"

# --- page: 1000 rows above a 2000-row snapshot ----------------------------
run_body "$(page_body "$HSIZE" 2000 | fill)"
decode
grep -q '^__SHINPHONY_HISTORY_ROWS__ 1000 page$' "$OUT" \
  || fail "page answer: $(grep '^__SHINPHONY_HISTORY_ROWS__' "$OUT" | head -1)"
PAGE_ROWS="$(grep -vc '^__' "$OUT")"
[ "$PAGE_ROWS" -eq 1000 ] || fail "page rows = $PAGE_ROWS (want 1000)"
PAGE_OLDEST=$((HSIZE - 3000))
grep -q "row $PAGE_OLDEST$(printf '\033')" "$OUT" \
  || fail "page does not reach row $PAGE_OLDEST (the row above the snapshot)"
echo "h_tmux_history: page ok (1000 rows above the snapshot)"

# --- the capture itself never touched copy-mode or the pane ---------------
pane_mode || fail "capture left the pane in copy-mode"
[ "$(tm display-message -p -t "$PANE" '#{history_size}')" = "$HSIZE" ] \
  || fail "capture changed history_size"
[ "$(tm display-message -p -t "$PANE" '#{window_index}|#{window_name}')" = "$W0|pane" ] \
  || fail "capture moved the active pane"

tm kill-session -t "=$NAME" || fail "kill $NAME"
REMAINING="$(tm list-sessions -F '#{session_name}' 2>/dev/null || true)"
case "$REMAINING" in
  *"$NAME"*) fail "session still listed after kill" ;;
esac
echo "h_tmux_history: PASS (session cleaned up)"
