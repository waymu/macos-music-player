#!/usr/bin/env bash
# The v2 soak (docs/design/v2-simple.md §8): the Debug app plays the Course fixture with the user's loops for MINUTES,
# with the hang watchdog at 16 ms, while this script samples CPU and memory every 30 s. Then it checks the budgets and
# exits non-zero if one fails. Stalls count from the first idle after launch: the first layout belongs to the cold-launch
# budget. Debug (and the VM) overstate stalls; the gate measures them on the Release app on the desktop. No XCTest: the
# app is launched directly, so run it in the GUI session, on mbp2 through the desktop lock:
#
#   scripts/gui-run.sh -t 1800 -- scripts/soak.sh 20
#
# The app opens a copy of Course (-SMPTestFolder) on scratch state seeded here: every file has loops X, Y and Z
# (3 plays, 1 s between plays, 2 s between loops), and the last file's Z plays forever, so playback goes through the
# folder (including its unreadable file) and then keeps looping. Volume 0 unless SOAK_VOLUME is set (0...1).
#
# Environment: APP (default build/DerivedData/Build/Products/Debug/Simple Music Player.app), FIXTURES
# (/private/tmp/SimpleMusicPlayerFixtures), OUT (build/soak/<stamp>), WARMUP_MINUTES (2), MAX_CPU (2, percent, median
# while playing), MAX_MB (60), MAX_GROWTH_MB (5, after the warm-up).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MINUTES="${1:-20}"
APP="${APP:-$ROOT/build/DerivedData/Build/Products/Debug/Simple Music Player.app}"
COURSE="${FIXTURES:-/private/tmp/SimpleMusicPlayerFixtures}/Course"
OUT="${OUT:-$ROOT/build/soak/$(date +%Y%m%d-%H%M%S)}"
WARMUP_MINUTES="${WARMUP_MINUTES:-2}"
MAX_CPU="${MAX_CPU:-2}"
MAX_MB="${MAX_MB:-60}"
MAX_GROWTH_MB="${MAX_GROWTH_MB:-5}"
STATE="$HOME/Library/Containers/dev.simplemusicplayer.mac/Data/Library/Application Support/dev.simplemusicplayer.mac/Scratch/Soak.json"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
[[ -x "$APP/Contents/MacOS/Simple Music Player" ]] || die "no app at $APP (make build)"
[[ -d "$COURSE" ]] || die "no Course fixture at $COURSE (scripts/make-fixtures.sh)"
mkdir -p "$OUT"
# The sandbox container is the system's to create: launch once on throwaway state if there's none yet.
if [[ ! -d "$HOME/Library/Containers/dev.simplemusicplayer.mac" ]]; then
  "$APP/Contents/MacOS/Simple Music Player" -SMPEphemeralDefaults YES >/dev/null 2>&1 & sleep 5; kill $! 2>/dev/null || true
fi
mkdir -p "$(dirname "$STATE")"

# Seed the loops under paths that don't exist: the app finds them by file name and size (spec §6) in its copy.
python3 -I - "$COURSE" "$STATE" "${SOAK_VOLUME:-0}" <<'PY'
import json, os, sys, uuid
course, state, volume = sys.argv[1], sys.argv[2], float(sys.argv[3])
files = sorted(f for f in os.listdir(course) if f.lower().endswith((".mp3", ".m4a")))
def loop(start, forever=False):
    section = {"id": str(uuid.uuid4()), "start": start, "end": start + 4, "pauseBetweenRepeats": 1, "isEnabled": True}
    if not forever: section["repeatCount"] = 3
    return section
loops = {}
for index, name in enumerate(files):
    last = index == len(files) - 1
    loops[f"/soak-seed/{name}"] = {"fileName": name, "size": os.path.getsize(os.path.join(course, name)),
        "loops": {"isEnabled": True, "pauseBetweenSections": 2, "sections": [loop(2), loop(9), loop(16, forever=last)]}}
json.dump({"volume": volume, "rate": 1, "loops": loops}, open(state, "w"))
PY

START="$(date '+%Y-%m-%d %H:%M:%S')"
touch "$OUT/started"
"$APP/Contents/MacOS/Simple Music Player" -SMPScratchState Soak -SMPTestFolder "$COURSE" -SMPPlayOnLaunch "1 Greetings.mp3" \
  -SMPHangWatchdog 16 -ApplePersistenceIgnoreState YES >/dev/null 2>&1 &
PID=$!
trap 'kill "$PID" 2>/dev/null || true' EXIT
echo "Soak: pid $PID, $MINUTES min, output in $OUT"

# Samples: CPU over 1 s (top's second sample) and the memory footprint, every 30 s.
echo "seconds,cpu_percent,footprint_mb" > "$OUT/samples.csv"
footprint_mb() { footprint "$1" 2>/dev/null | sed -nE 's/.*Footprint: ([0-9.]+) (KB|MB|GB).*/\1 \2/p' | head -1 |
  awk '{ print ($2 == "KB" ? $1 / 1024 : ($2 == "GB" ? $1 * 1024 : $1)) }'; }
for (( elapsed = 30; elapsed <= MINUTES * 60; elapsed += 30 )); do
  sleep 29
  kill -0 "$PID" 2>/dev/null || { echo "the app quit after $elapsed s" | tee "$OUT/summary.txt"; break; }
  cpu="$(top -l 2 -s 1 -pid "$PID" -stats cpu | tail -1 | tr -d ' ')"
  echo "$elapsed,$cpu,$(footprint_mb "$PID")" | tee -a "$OUT/samples.csv"
done

# The budgets.
log show --start "$START" --style compact --predicate 'subsystem == "dev.simplemusicplayer"' > "$OUT/app.log" 2>/dev/null || true
stalls="$(grep -c 'Main thread hang' "$OUT/app.log" || true)"
watching="$(grep -c 'Hang watchdog on' "$OUT/app.log" || true)"
loaded="$(grep -c 'Loaded ' "$OUT/app.log" || true)"
crashes="$(find "$HOME/Library/Logs/DiagnosticReports" -name 'Simple Music Player*' -newer "$OUT/started" 2>/dev/null | wc -l | tr -d ' ')"
alive=$(kill -0 "$PID" 2>/dev/null && echo yes || echo no)
python3 -I - "$OUT" "$WARMUP_MINUTES" "$MAX_CPU" "$MAX_MB" "$MAX_GROWTH_MB" "$stalls" "$crashes" "$alive" "$loaded" "$watching" <<'PY' | tee -a "$OUT/summary.txt"
import csv, statistics, sys
out, warmup, max_cpu, max_mb, max_growth = sys.argv[1], float(sys.argv[2]) * 60, *map(float, sys.argv[3:6])
stalls, crashes, alive, loaded, watching = int(sys.argv[6]), int(sys.argv[7]), sys.argv[8] == "yes", int(sys.argv[9]), int(sys.argv[10])
rows = [(float(r["seconds"]), float(r["cpu_percent"] or 0), float(r["footprint_mb"] or 0)) for r in csv.DictReader(open(f"{out}/samples.csv"))]
steady = [r for r in rows if r[0] > warmup] or rows
cpu = statistics.median(r[1] for r in steady) if steady else float("nan")
peak = max((r[2] for r in rows), default=float("nan"))
growth = steady[-1][2] - steady[0][2] if steady else float("nan")
checks = [
    ("still running, no crash report", alive and crashes == 0, f"running: {alive}, crash reports: {crashes}"),
    ("files loaded (it played)", loaded >= 2, f"{loaded} files loaded"),
    ("no main-thread stall over 16 ms, from the first idle after launch", watching > 0 and stalls == 0,
     f"{stalls} stalls" if watching else "the watchdog never started"),
    (f"CPU median ≤ {max_cpu:g}% after the warm-up", cpu <= max_cpu, f"{cpu:.1f}%"),
    (f"footprint < {max_mb:g} MB", peak < max_mb, f"peak {peak:.1f} MB"),
    (f"memory flat (growth ≤ {max_growth:g} MB after the warm-up)", growth <= max_growth, f"{growth:+.1f} MB"),
]
for name, ok, detail in checks:
    print(f"{'PASS' if ok else 'FAIL'}  {name}: {detail}")
sys.exit(0 if all(ok for _, ok, _ in checks) else 1)
PY
