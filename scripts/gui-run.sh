#!/bin/bash
# Runs a command inside the logged-in GUI (Aqua) session and waits for it — for UI tests on a remote Mac.
#
# tmux servers and ssh shells live in the "Background" launchd session, where XCUITest can't reach the
# window server. A `.command` file opened in Terminal runs in the Aqua session instead (no sudo, no Apple
# Events permission needed). Output goes to a log; this script waits, then prints the tail and exits with
# the command's status.
#
# Usage: scripts/gui-run.sh [-l LOG] [-t TIMEOUT_SECONDS] [-w LOCK_WAIT_SECONDS] -- command [args...]
#   e.g. scripts/gui-run.sh -l /tmp/ui.log -- make test-ui
#
# Desktop lock: with SMP_UI_LOCK set (mbp2-env.sh does), only one GUI run at a time on the machine, since
# XCUITest runs fight for focus. The lock file is created atomically and names its owner (SMP_UI_OWNER); a
# second run waits up to LOCK_WAIT seconds (default 1800), then exits 75. The lock is released when the
# command finishes (not on a timeout, when the command may still be running). SMP_UI_OWNER=lead has priority.
set -euo pipefail

LOG=""
TIMEOUT=3600
LOCK_WAIT=1800
while [ $# -gt 0 ]; do
  case "$1" in
    -l) LOG="$2"; shift 2 ;;
    -t) TIMEOUT="$2"; shift 2 ;;
    -w) LOCK_WAIT="$2"; shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done
[ $# -gt 0 ] || { echo "usage: $0 [-l LOG] [-t TIMEOUT] -- command [args...]" >&2; exit 2; }

REPO="$(cd "$(dirname "$0")/.." && pwd)"
ID="$(date +%Y%m%d-%H%M%S)-$$"
LOG="${LOG:-/tmp/smp-gui-$ID.log}"
STATUS="/tmp/smp-gui-$ID.status"
SCRIPT="/tmp/smp-gui-$ID.command"
PIDFILE="/tmp/smp-gui-$ID.pid"

LOCK="${SMP_UI_LOCK:-}"
if [ -n "$LOCK" ]; then
  # The lead's gate runs have priority (smp-team/DESKTOP-RULES.md): while a lead run waits it leaves LEAD-WAITING next
  # to the lock, and other owners don't take the desktop until it's gone (one older than LOCK_WAIT counts as stale).
  NEXT="$(dirname "$LOCK")/LEAD-WAITING"
  # Several lead runs can wait at once (the lead's subagents): each leaves its own marker in LEAD-WAITING.d, and
  # LEAD-WAITING itself goes only when no live lead run is waiting any more.
  lead_wait_start() { mkdir -p "$NEXT.d"; : > "$NEXT.d/$$"; echo "$$" > "$NEXT"; }
  lead_wait_end() {
    rm -f "$NEXT.d/$$"
    local marker alive=""
    for marker in "$NEXT.d"/*; do
      [ -e "$marker" ] || continue
      if kill -0 "${marker##*/}" 2>/dev/null; then alive=1; else rm -f "$marker"; fi
    done
    [ -n "$alive" ] || rm -f "$NEXT"
  }
  if [ "${SMP_UI_OWNER:-}" = lead ]; then lead_wait_start; trap lead_wait_end EXIT; fi
  waited=0
  until { [ "${SMP_UI_OWNER:-}" = lead ] || [ ! -f "$NEXT" ] || [ -n "$(find "$NEXT" -mmin +$((LOCK_WAIT / 60)) 2>/dev/null)" ]; } \
    && ( set -o noclobber; echo "${SMP_UI_OWNER:-$(whoami)} (pid $$, $(date +%H:%M:%S)): $*" > "$LOCK" ) 2>/dev/null; do
    # A lock whose owner process is gone (a killed gui-run) is stale: remove it and try again. The lock can vanish
    # between the attempt above and this read (its owner just released it): that's not an error under pipefail.
    owner="$( { sed -n 's/.*(pid \([0-9]*\),.*/\1/p' "$LOCK" 2>/dev/null || true; } | head -1)"
    if [ -n "$owner" ] && ! kill -0 "$owner" 2>/dev/null; then
      echo "gui-run: removing a stale lock: $(cat "$LOCK" 2>/dev/null)"
      rm -f "$LOCK"
      continue
    fi
    if [ "$waited" -ge "$LOCK_WAIT" ]; then
      echo "gui-run: the desktop is still busy after ${LOCK_WAIT}s: $(cat "$LOCK" 2>/dev/null)" >&2
      exit 75
    fi
    [ "$waited" -eq 0 ] && echo "gui-run: waiting for the desktop: $(cat "$LOCK" 2>/dev/null)"
    sleep 10; waited=$((waited + 10))
  done
  [ "${SMP_UI_OWNER:-}" = lead ] && lead_wait_end
  trap '[ -n "${DONE:-}" ] && rm -f "$LOCK"' EXIT
fi

{
  echo '#!/bin/zsh -l'
  echo "cd $(printf %q "$REPO")"
  echo '[ -f scripts/mbp2-env.sh ] && source scripts/mbp2-env.sh'
  echo "echo \$\$ > $(printf %q "$PIDFILE")"
  echo "echo \"session: \$(launchctl managername)\" > $(printf %q "$LOG")"
  printf '%q ' "$@"; echo ">> $(printf %q "$LOG") 2>&1"
  echo "echo \$? > $(printf %q "$STATUS")"
  echo 'exit'
} > "$SCRIPT"
chmod +x "$SCRIPT"
rm -f "$STATUS" "$LOG" "$PIDFILE" # the script recreates the log first thing; its appearance means it started

open -g -a Terminal "$SCRIPT" # -g: don't bring Terminal to the front
# Terminal refuses documents opened from a sandboxed process (an agent sandbox, for one): it shows an alert and
# runs nothing, so fail fast when the script hasn't started instead of waiting for the timeout.
SECONDS=0
until [ -f "$LOG" ]; do
  if [ "$SECONDS" -ge 30 ]; then
    echo "gui-run: Terminal didn't start the script within 30 s (see Terminal's alert; opening documents from a sandboxed process is refused)" >&2
    DONE=1
    rm -f "$SCRIPT"
    exit 69
  fi
  sleep 1
done
echo "gui-run: started in Terminal (Aqua session); log: $LOG"

SECONDS=0
until [ -f "$STATUS" ]; do
  if [ "$SECONDS" -ge "$TIMEOUT" ]; then
    # Stop the command before giving the desktop back: a run left going in Terminal would share the desktop with the
    # next owner (the lock would name this script's pid, gone, so it counts as stale). Interrupt first, like ^C, so
    # xcodebuild tears down its test runner and app; then escalate.
    echo "gui-run: timed out after ${TIMEOUT}s; stopping the command (log: $LOG)" >&2
    pid="$(cat "$PIDFILE" 2>/dev/null || true)"
    if [ -n "$pid" ]; then
      # The whole tree under the Terminal script: the command may be a wrapper around xcodebuild.
      descendants() { local child; for child in $(pgrep -P "$1" 2>/dev/null); do echo "$child"; descendants "$child"; done; }
      for signal in INT TERM KILL; do
        tree="$(descendants "$pid")"
        [ -n "$tree" ] || break
        # shellcheck disable=SC2086 # one pid per word
        kill "-$signal" $tree 2>/dev/null || true
        waited=0
        while [ ! -f "$STATUS" ] && [ -n "$(descendants "$pid")" ] && [ "$waited" -lt 30 ]; do sleep 2; waited=$((waited + 2)); done
      done
    fi
    DONE=1
    rm -f "$SCRIPT" "$STATUS" "$PIDFILE"
    exit 124
  fi
  sleep 5
done

CODE="$(cat "$STATUS")"
DONE=1
rm -f "$SCRIPT" "$STATUS" "$PIDFILE"
tail -40 "$LOG"
echo "gui-run: exit $CODE (log: $LOG)"
exit "$CODE"
