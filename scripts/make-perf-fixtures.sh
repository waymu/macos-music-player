#!/usr/bin/env bash
# Generates a large synthetic library for performance testing (tiny 12-second files, varied tags).
# Usage: scripts/make-perf-fixtures.sh [count] [output-dir]
#   count defaults to 10000; output defaults to /private/tmp/SimpleMusicPlayerPerfFixtures (the Debug build may
#   read it; it's kept apart from the UI-test fixture library). Delete it when done: rm -rf <output-dir>
set -euo pipefail

COUNT="${1:-10000}"
OUT="${2:-/private/tmp/SimpleMusicPlayerPerfFixtures}"
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
SEEDS="$(mktemp -d)"
trap 'rm -rf "$SEEDS"' EXIT

# 100 distinct seed files: 20 artists × 5 albums, 12 s each (above the default 10 s minimum), 16 kbps mono.
for a in $(seq 1 20); do
  for b in $(seq 1 5); do
    ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=$((200 + a * 10 + b)):duration=12" \
      -ac 1 -c:a libmp3lame -b:a 16k -id3v2_version 3 \
      -metadata "artist=Perf Artist $a" -metadata "album=Perf Album $a-$b" -metadata "genre=Genre $((a % 7))" \
      -metadata "date=$((1990 + a))" "$SEEDS/seed-$a-$b.mp3"
  done
done

# Copy seeds into artist/album folders with unique titles in the file names (tags are shared per seed).
i=0
while [ "$i" -lt "$COUNT" ]; do
  a=$(( (i % 20) + 1 )); b=$(( (i / 20 % 5) + 1 ))
  dir="$OUT/Perf Artist $a/Perf Album $a-$b"
  mkdir -p "$dir"
  cp "$SEEDS/seed-$a-$b.mp3" "$dir/Track $(printf '%05d' "$i").mp3"
  i=$((i + 1))
done
echo "Wrote $COUNT files to $OUT ($(du -sh "$OUT" | cut -f1))"
