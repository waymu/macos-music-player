#!/bin/bash
# Runs a command inside the logged-in GUI (Aqua) session and waits for it — for UI tests on a remote Mac.
#
# tmux servers and ssh shells live in the "Background" launchd session, where XCUITest can't reach the
# window server. A `.command` file opened in Terminal runs in the Aqua session instead (no sudo, no Apple
# Events permission needed). Output goes to a log; this script waits, then prints the tail and exits with
# the command's status.
#
# Usage: scripts/gui-run.sh [-l LOG] [-t TIMEOUT_SECONDS] -- command [args...]
#   e.g. scripts/gui-run.sh -l /tmp/ui.log -- make test-ui
set -euo pipefail

LOG=""
TIMEOUT=3600
while [ $# -gt 0 ]; do
  case "$1" in
    -l) LOG="$2"; shift 2 ;;
    -t) TIMEOUT="$2"; shift 2 ;;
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

{
  echo '#!/bin/zsh -l'
  echo "cd $(printf %q "$REPO")"
  echo '[ -f scripts/mbp2-env.sh ] && source scripts/mbp2-env.sh'
  echo "echo \"session: \$(launchctl managername)\" > $(printf %q "$LOG")"
  printf '%q ' "$@"; echo ">> $(printf %q "$LOG") 2>&1"
  echo "echo \$? > $(printf %q "$STATUS")"
  echo 'exit'
} > "$SCRIPT"
chmod +x "$SCRIPT"
rm -f "$STATUS"

open -a Terminal "$SCRIPT"
echo "gui-run: started in Terminal (Aqua session); log: $LOG"

SECONDS=0
until [ -f "$STATUS" ]; do
  if [ "$SECONDS" -ge "$TIMEOUT" ]; then
    echo "gui-run: timed out after ${TIMEOUT}s (command may still be running; log: $LOG)" >&2
    exit 124
  fi
  sleep 5
done

CODE="$(cat "$STATUS")"
rm -f "$SCRIPT" "$STATUS"
tail -40 "$LOG"
echo "gui-run: exit $CODE (log: $LOG)"
exit "$CODE"
