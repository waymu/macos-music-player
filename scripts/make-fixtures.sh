#!/usr/bin/env bash
# Generates the test audio with ffmpeg: the practice course the UI suite opens, one file of each format for the
# engine's tests, and (on request) the big folders for the scanning budgets. Sine tones, no tags: v2 shows file names.
# Usage: scripts/make-fixtures.sh [output-dir]   (default: /private/tmp/SimpleMusicPlayerFixtures)
set -euo pipefail

OUT="${1:-/private/tmp/SimpleMusicPlayerFixtures}"
DURATION="${FIXTURE_DURATION:-24}"   # seconds per track; keep small
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }

# track <path> <freq>: a sine tone of DURATION + (freq mod 7) seconds, encoded by the path's extension.
track() {
  local path="$OUT/$1" freq="$2"
  local -a codec
  case "${path##*.}" in
    mp3)  codec=(-c:a libmp3lame -b:a 96k) ;;
    m4a)  codec=(-c:a aac -b:a 96k) ;;
    flac) codec=(-c:a flac) ;;
    wav)  codec=(-c:a pcm_s16le) ;;
  esac
  mkdir -p "$(dirname "$path")"
  ff -f lavfi -i "sine=frequency=$freq:duration=$(( DURATION + freq % 7 )):sample_rate=44100" "${codec[@]}" "$path"
}

# The v2 practice course (AppUITests/Practice*, opened with -SMPTestFolder): names that only sort right naturally
# (1, 2, 10), a Japanese name, a subfolder with one of its own (the recursive list, spec §1.3), a file that isn't audio
# and a text file.
C="Course"
track "$C/1 Greetings.mp3"            262   # 27 s
track "$C/2 Numbers.mp3"              294   # 24 s
track "$C/10 Shopping.mp3"            330   # 25 s
track "$C/さくら.m4a"                  392   # 24 s
track "$C/Lesson 1/1 Dialogue.mp3"    440   # 30 s
track "$C/Lesson 1/2 Review.mp3"      494   # 28 s
track "$C/Lesson 1/Extra/1 Bonus.mp3" 524   # 30 s
printf 'not audio %.0s' $(seq 500) > "$OUT/$C/broken.mp3"
echo "not audio" > "$OUT/$C/notes.txt"

# One file of each format the engine plays (PlayerCore tests, Fixtures.swift).
for ext in mp3 m4a flac wav; do track "Formats/tone.$ext" 349; done   # 30 s

# The scanning budgets (docs/design/v2-simple.md §8): FIXTURE_BIG=1 makes Big, 1,000 files in 100 nested folders
# (listed within 100 ms); FIXTURE_HUGE=1 makes Huge, 10,000 files in 1,000 (within 1 s, rows appearing as they're
# found). One 1 s file, hard-linked: they take no room.
nested() { # nested <folder> <lessons per unit> <tracks per lesson>
  for unit in $(seq 1 10); do for lesson in $(seq 1 "$2"); do
    mkdir -p "$OUT/$1/Unit $unit/Lesson $lesson"
    for i in $(seq 1 "$3"); do ln -f "$WORK/one.m4a" "$OUT/$1/Unit $unit/Lesson $lesson/Track $i.m4a"; done
  done; done
}
if [[ "${FIXTURE_BIG:-0}" == 1 || "${FIXTURE_HUGE:-0}" == 1 ]]; then
  ff -f lavfi -i "sine=frequency=440:duration=1:sample_rate=44100" -c:a aac -b:a 64k "$WORK/one.m4a"
  [[ "${FIXTURE_BIG:-0}" == 1 ]] && nested Big 10 10
  [[ "${FIXTURE_HUGE:-0}" == 1 ]] && nested Huge 100 10
fi

echo "Fixtures written to $OUT ($(find "$OUT" -type f | wc -l | tr -d ' ') files)"
