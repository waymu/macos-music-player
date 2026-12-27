#!/usr/bin/env bash
# Generates the loop editor's waveform fixtures: music-like songs whose loudness changes, so the waveform has
# structure to look at, in every format the waveform must draw (docs/design/loop-waveform-editor.md §8, §9.3, §9.4).
#
#   scripts/make-waveform-fixtures.sh [output-dir]   (default: /private/tmp/SimpleMusicPlayerWaveformFixtures,
#                                                     readable by Debug builds; open it with Open Folder… for the
#                                                     manual checks in docs/v2-tests.md)
#
# Contents (44.1 kHz stereo, fictional titles, album "Waveform Fixtures"):
#   five.mp3 · five.m4a · five.flac · five.ogg (Vorbis) · five.opus   the same 5-minute song in each format
#   sixty.m4a                                                         60 minutes, slowly changing loudness and gaps
#   short.m4a                                                         0.8 s (under the 1 s minimum for loops)
#   damaged.m4a                                                       five.m4a cut in half (decoding fails midway)
#   not-audio.mp3                                                     text with an audio extension
# The opt-in performance suite (SMP_PERF=1 swift test --filter WaveformPerformance) also times the files it finds
# here. Needs ffmpeg (libmp3lame, aac, flac, libopus, vorbis). Takes about a minute.
set -euo pipefail

OUT="${1:-/private/tmp/SimpleMusicPlayerWaveformFixtures}"
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }

# A 120 bpm pulse over a few partials (different per channel); `$1` scales it over time, e.g. verses and choruses.
music() {
  local envelope="$1"
  local left="0.4*($envelope)*(0.55+0.45*cos(2*PI*2*t))*(sin(2*PI*110*t)+0.5*sin(2*PI*220*t)+0.25*sin(2*PI*1320*t))"
  local right="0.4*($envelope)*(0.55+0.45*cos(2*PI*2*t))*(sin(2*PI*110*t)+0.5*sin(2*PI*224*t)+0.25*sin(2*PI*1320*t))"
  echo "aevalsrc='$left|$right':s=44100"
}

# 5 minutes: 30 s sections alternating quiet and loud, with a 2 s silence before the last minute.
FIVE="$(music 'if(between(t,238,240),0,0.35+0.65*mod(floor(t/30),2))'):d=300"
META=(-metadata "artist=Waveform Fixtures" -metadata "album=Waveform Fixtures")

ff -f lavfi -i "$FIVE" -c:a libmp3lame -b:a 192k -id3v2_version 3 -metadata "title=Five (MP3)" "${META[@]}" "$OUT/five.mp3"
ff -f lavfi -i "$FIVE" -c:a aac -b:a 256k -metadata "title=Five (AAC)" "${META[@]}" "$OUT/five.m4a"
ff -f lavfi -i "$FIVE" -c:a flac -metadata "title=Five (FLAC)" "${META[@]}" "$OUT/five.flac"
ff -f lavfi -i "$FIVE" -c:a vorbis -strict experimental -q:a 6 -metadata "title=Five (Vorbis)" "${META[@]}" "$OUT/five.ogg"
ff -f lavfi -i "$FIVE" -c:a libopus -b:a 160k -metadata "title=Five (Opus)" "${META[@]}" "$OUT/five.opus"

# 60 minutes: loudness drifts over a 97 s cycle, with 3 s gaps every 10 minutes (a long practice recording).
ff -f lavfi -i "$(music 'if(lt(mod(t,600),3),0,0.15+0.85*abs(sin(PI*t/97)))'):d=3600" -c:a aac -b:a 128k \
  -metadata "title=Sixty Minutes" "${META[@]}" "$OUT/sixty.m4a"

ff -f lavfi -i "$(music 1):d=0.8" -c:a aac -b:a 128k -metadata "title=Too Short" "${META[@]}" "$OUT/short.m4a"
head -c "$(( $(stat -f %z "$OUT/five.m4a") / 2 ))" "$OUT/five.m4a" > "$OUT/damaged.m4a"
printf 'This is not audio.\n' > "$OUT/not-audio.mp3"

ls -l "$OUT"
