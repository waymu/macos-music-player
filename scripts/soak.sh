#!/usr/bin/env bash
# Unattended soak: AppUITests/SoakTests on the performance library for MINUTES, with the hang watchdog on, while
# this script samples the app's memory footprint and CPU every 30 s. Writes samples.csv and summary.txt and
# exits non-zero if a pass criterion fails. Run from a terminal on the Mac under test (it takes over the GUI
# through scripts/gui-run.sh, so build first: xcodebuild … build-for-testing).
#
#   scripts/soak.sh [MINUTES]          default 60
#
# Environment: PERF_LIBRARY (default /private/tmp/SimpleMusicPlayerPerfFixtures, generated with
# scripts/make-perf-fixtures.sh if missing), OUT (default build/soak/<stamp>), DERIVED, IDLE_MINUTES (3),
# HANG_MS (1000), MAX_GROWTH_MB (50), MAX_IDLE_CPU (5).
# Pass criteria: no crash report, no main-thread hang over HANG_MS, footprint growth after a 5-minute warm-up
# under MAX_GROWTH_MB, median CPU in the idle-playback stretch under MAX_IDLE_CPU percent, and the test passed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MINUTES="${1:-60}"
IDLE_MINUTES="${IDLE_MINUTES:-3}"
HANG_MS="${HANG_MS:-1000}"
MAX_GROWTH_MB="${MAX_GROWTH_MB:-50}"
MAX_IDLE_CPU="${MAX_IDLE_CPU:-5}"
PERF_LIBRARY="${PERF_LIBRARY:-/private/tmp/SimpleMusicPlayerPerfFixtures}"
DERIVED="${DERIVED:-$ROOT/build/DerivedData}"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${OUT:-$ROOT/build/soak/$STAMP}"
mkdir -p "$OUT"
# Only this build's app: other sessions may run their own builds of the same app on this Mac.
APP_PATTERN="^$DERIVED/Build/Products/Debug/Simple Music Player.app/Contents/MacOS/Simple Music Player"

[[ -d "$PERF_LIBRARY" ]] || scripts/make-perf-fixtures.sh 10000 "$PERF_LIBRARY"
crash_stamp="$(date +%Y-%m-%d-%H%M%S)"
log_start="$(date '+%Y-%m-%d %H:%M:%S')"

echo "soak: ${MINUTES} min (last ${IDLE_MINUTES} idle) on $PERF_LIBRARY; output $OUT"
scripts/gui-run.sh -t $(( (MINUTES + 20) * 60 )) -l "$OUT/test.log" -- env \
  TEST_RUNNER_SMP_SOAK_MINUTES="$MINUTES" TEST_RUNNER_SMP_SOAK_IDLE_MINUTES="$IDLE_MINUTES" \
  TEST_RUNNER_SMP_SOAK_LIBRARY="$PERF_LIBRARY" TEST_RUNNER_SMP_SOAK_HANG_MS="$HANG_MS" \
  xcodebuild test-without-building -project SimpleMusicPlayer.xcodeproj -scheme SimpleMusicPlayer \
  -derivedDataPath "$DERIVED" -resultBundlePath "$OUT/soak.xcresult" \
  -only-testing:SimpleMusicPlayerUITests/SoakTests > "$OUT/gui-run.out" 2>&1 &
runner=$!

echo "time,elapsed_s,pid,footprint_mb,rss_mb,cpu_percent" > "$OUT/samples.csv"
# gui-run may wait for the desktop first: the soak's clock starts when its app appears.
until pgrep -f "$APP_PATTERN" >/dev/null || ! kill -0 "$runner" 2>/dev/null; do sleep 5; done
started=$(date +%s)
while kill -0 "$runner" 2>/dev/null; do
  pid="$(pgrep -f "$APP_PATTERN" | head -1 || true)"
  if [[ -n "$pid" ]]; then
    footprint_bytes="$(footprint -p "$pid" -f bytes 2>/dev/null | sed -n 's/.*Footprint: \([0-9]*\) B.*/\1/p' | head -1)"
    read -r rss cpu < <(ps -o rss=,%cpu= -p "$pid" 2>/dev/null || echo "0 0")
    printf '%s,%s,%s,%s,%s,%s\n' "$(date +%H:%M:%S)" $(( $(date +%s) - started )) "$pid" \
      "$(awk -v b="${footprint_bytes:-0}" 'BEGIN { printf "%.1f", b / 1048576 }')" \
      "$(awk -v k="${rss:-0}" 'BEGIN { printf "%.1f", k / 1024 }')" "${cpu:-0}" >> "$OUT/samples.csv"
  fi
  sleep 30
done
test_status=0
wait "$runner" || test_status=$?

/usr/bin/log show --start "$log_start" --style compact \
  --predicate 'subsystem == "dev.simplemusicplayer" AND eventMessage BEGINSWITH "Main thread hang"' 2>/dev/null \
  | grep 'Main thread hang' > "$OUT/hangs.txt" || true
crashes="$(python3 scripts/crash-summary.py --since "$crash_stamp" --count 2>/dev/null || echo "?")"

python3 -I - "$OUT" "$MINUTES" "$IDLE_MINUTES" "$MAX_GROWTH_MB" "$MAX_IDLE_CPU" "$test_status" "$crashes" <<'PY'
import csv, re, statistics, sys
out, minutes, idle, max_growth, max_cpu, status, crashes = sys.argv[1:]
minutes, idle, max_growth, max_cpu = float(minutes), float(idle), float(max_growth), float(max_cpu)
rows = [r for r in csv.DictReader(open(f"{out}/samples.csv")) if float(r["footprint_mb"]) > 0]
hangs = [int(m) for m in re.findall(r"Main thread hang: (\d+) ms", open(f"{out}/hangs.txt").read())]
warm = [float(r["footprint_mb"]) for r in rows if 300 <= int(r["elapsed_s"]) < 600]
late = [float(r["footprint_mb"]) for r in rows if int(r["elapsed_s"]) >= (minutes - idle) * 60 - 300]
idle_cpu = [float(r["cpu_percent"]) for r in rows if int(r["elapsed_s"]) >= (minutes - idle) * 60 + 60]
growth = statistics.median(late) - statistics.median(warm) if warm and late else float("nan")
cpu = statistics.median(idle_cpu) if idle_cpu else float("nan")
checks = {
    "test passed": status == "0",
    "no crash reports": crashes == "0",
    "no main-thread hangs": not hangs,
    f"footprint growth after warm-up < {max_growth:g} MB": growth == growth and growth < max_growth,
    f"idle-playback CPU < {max_cpu:g}%": cpu == cpu and cpu < max_cpu,
}
lines = [
    f"Soak {minutes:g} min ({idle:g} idle), {len(rows)} samples",
    f"footprint MB: start {rows[0]['footprint_mb'] if rows else '?'}, warm-up median {statistics.median(warm) if warm else float('nan'):.1f}, "
    f"late median {statistics.median(late) if late else float('nan'):.1f}, max {max((float(r['footprint_mb']) for r in rows), default=0):.1f}, growth {growth:.1f}",
    f"idle CPU median {cpu:.2f}% ({len(idle_cpu)} samples)",
    f"main-thread hangs: {len(hangs)} (max {max(hangs, default=0)} ms)",
    f"crash reports: {crashes}; test exit status: {status}",
] + [f"{'PASS' if ok else 'FAIL'}  {name}" for name, ok in checks.items()]
open(f"{out}/summary.txt", "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
sys.exit(0 if all(checks.values()) else 1)
PY
