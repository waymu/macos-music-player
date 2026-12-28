#!/usr/bin/env bash
# Generates a small, fully tagged demo/test music library with ffmpeg.
# Usage: scripts/make-fixtures.sh [output-dir]   (default: /private/tmp/SimpleMusicPlayerFixtures)
# All artists, albums and titles are fictional.
set -euo pipefail

OUT="${1:-/private/tmp/SimpleMusicPlayerFixtures}"
DURATION="${FIXTURE_DURATION:-24}"   # seconds per track; keep small
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }

# cover <name> <color0> <color1>
cover() {
  ff -f lavfi -i "gradients=s=600x600:c0=$2:c1=$3:x0=0:y0=0:x1=600:y1=600:d=1" -frames:v 1 "$WORK/$1.png"
}

# track <path> <freq> <cover|-> <title> <artist> <album> <album_artist> <genre> <track> <disc> <year> [lyrics]
track() {
  local path="$OUT/$1" freq="$2" art="$3" title="$4" artist="$5" album="$6" aartist="$7" genre="$8" trk="$9" disc="${10}" year="${11}" lyrics="${12:-}"
  local dur=$(( DURATION + (freq % 7) ))
  mkdir -p "$(dirname "$path")"
  local ext="${path##*.}"
  local -a inputs=(-f lavfi -i "sine=frequency=$freq:duration=$dur:sample_rate=44100")
  local -a maps=(-map 0:a)
  local -a codec
  case "$ext" in
    mp3)  codec=(-c:a libmp3lame -b:a 96k -id3v2_version 3) ;;
    m4a)  codec=(-c:a aac -b:a 96k) ;;
    flac) codec=(-c:a flac) ;;
    wav)  codec=(-c:a pcm_s16le) ;;
  esac
  if [[ "$art" != "-" && "$ext" != "wav" ]]; then
    inputs+=(-i "$WORK/$art.png")
    maps+=(-map 1:v)
    codec+=(-c:v mjpeg -disposition:v:0 attached_pic -metadata:s:v title="Album cover" -metadata:s:v comment="Cover (front)")
  fi
  local -a meta=()
  [[ -n "$title"   ]] && meta+=(-metadata "title=$title")
  [[ -n "$artist"  ]] && meta+=(-metadata "artist=$artist")
  [[ -n "$album"   ]] && meta+=(-metadata "album=$album")
  [[ -n "$aartist" ]] && meta+=(-metadata "album_artist=$aartist")
  [[ -n "$genre"   ]] && meta+=(-metadata "genre=$genre")
  [[ -n "$trk"     ]] && meta+=(-metadata "track=$trk")
  [[ -n "$disc"    ]] && meta+=(-metadata "disc=$disc")
  [[ -n "$year"    ]] && meta+=(-metadata "date=$year")
  [[ -n "$lyrics"  ]] && meta+=(-metadata "lyrics=$lyrics")
  ff "${inputs[@]}" "${maps[@]}" "${codec[@]}" ${meta[@]+"${meta[@]}"} "$path"
}

cover north   0x1e3c72 0x2a9d8f
cover tidal   0x0f2027 0x2c5364
cover bloom   0xf4a261 0xe76f51
cover summer  0xffb703 0xfb8500
cover night   0x232526 0x7f00ff
cover etude   0xd9d9d9 0x6c757d

SYNCED=$'[ti:Morning Light]\n[ar:Aurora Fields]\n[00:00.50]First light over the water\n[00:04.00]Colors waking one by one\n[00:08.00]Hold the quiet, hold the morning\n[00:12.00][00:20.00]Here comes the sun\n[00:16.00]Every shadow softly fading'
PLAIN=$'Paper boats on a silver river\nCarry wishes out to sea\nIf the tide comes back tomorrow\nBring them home to me'

A="Aurora Fields/Northern Lights (2019)"
track "$A/01 Morning Light.mp3"     330 north "Morning Light"      "Aurora Fields" "Northern Lights" "Aurora Fields" "Ambient"   "1/5" "1/1" 2019 "$SYNCED"
track "$A/02 Polar Drift.mp3"       349 north "Polar Drift"        "Aurora Fields" "Northern Lights" "Aurora Fields" "Ambient"   "2/5" "1/1" 2019
track "$A/03 Glacier Song.mp3"      392 north "Glacier Song"       "Aurora Fields" "Northern Lights" "Aurora Fields" "Ambient"   "3/5" "1/1" 2019
track "$A/04 Snowfield.mp3"         440 north "Snowfield"          "Aurora Fields" "Northern Lights" "Aurora Fields" "Ambient"   "4/5" "1/1" 2019
track "$A/05 Long Night.mp3"        494 north "Long Night"         "Aurora Fields" "Northern Lights" "Aurora Fields" "Ambient"   "5/5" "1/1" 2019

B="Glass Harbor/Tidal"
track "$B/01 Undertow.m4a"          262 tidal "Undertow"           "Glass Harbor" "Tidal" "Glass Harbor" "Indie Rock" "1/4" "1/1" 2021
track "$B/02 Paper Boats.m4a"       294 tidal "Paper Boats"        "Glass Harbor" "Tidal" "Glass Harbor" "Indie Rock" "2/4" "1/1" 2021 "$PLAIN"
track "$B/03 Lighthouse.m4a"        311 tidal "Lighthouse"         "Glass Harbor" "Tidal" "Glass Harbor" "Indie Rock" "3/4" "1/1" 2021
track "$B/04 Salt and Static.m4a"   370 tidal "Salt and Static"    "Glass Harbor feat. Mira Solano" "Tidal" "Glass Harbor" "Indie Rock" "4/4" "1/1" 2021

C="Mira Solano/Desert Bloom"
track "$C/Disc 1/01 Mirage.flac"    523 bloom "Mirage"             "Mira Solano" "Desert Bloom" "Mira Solano" "Jazz"  "1/3" "1/2" 2018
track "$C/Disc 1/02 Sandglass.flac" 587 bloom "Sandglass"          "Mira Solano" "Desert Bloom" "Mira Solano" "Jazz"  "2/3" "1/2" 2018
track "$C/Disc 1/03 Oasis.flac"     659 bloom "Oasis"              "Mira Solano" "Desert Bloom" "Mira Solano" "Jazz"  "3/3" "1/2" 2018
track "$C/Disc 2/01 Dune Sea.flac"  698 bloom "Dune Sea"           "Mira Solano" "Desert Bloom" "Mira Solano" "Jazz"  "1/2" "2/2" 2018
track "$C/Disc 2/02 Cactus Flower.flac" 784 bloom "Cactus Flower"  "Mira Solano" "Desert Bloom" "Mira Solano" "Jazz;Latin" "2/2" "2/2" 2018

D="Compilations/Summer Mix"
track "$D/01 Heatwave.mp3"          220 summer "Heatwave"          "Sunset Club"   "Summer Mix" "Various Artists" "Electronic" "1/4" "" 2022
track "$D/02 Boardwalk.mp3"         247 summer "Boardwalk"         "Neon Coast"    "Summer Mix" "Various Artists" "Pop"        "2/4" "" 2022
track "$D/03 Été Indien.mp3"        277 summer "Été Indien"        "Zoë Laurent"   "Summer Mix" "Various Artists" "Pop"        "3/4" "" 2022
track "$D/04 Lemonade.mp3"          415 summer "Lemonade"          "Aurora Fields" "Summer Mix" "Various Artists" "Ambient"    "4/4" "" 2022

E="Night Owls/Midnight Sessions"
track "$E/01 Insomnia.mp3"          185 night "Insomnia"           "Night Owls" "Midnight Sessions" "" "Electronic" "1" "" 2023
track "$E/02 City at 3AM.mp3"       208 night "City at 3AM"        "Night Owls" "Midnight Sessions" "" "Electronic" "2" "" 2023
track "$E/03 Afterglow.mp3"         233 night "Afterglow"          "Night Owls" "Midnight Sessions" "" "Electronic" "3" "" 2023

F="Classical/Études"
track "$F/Étude No. 1.flac"         262 etude "Étude No. 1 in C"   "Clara Weiss"  "Études" "Clara Weiss" "Classical" "1" "" 1998
track "$F/Étude No. 2.flac"         330 etude "Étude No. 2 in E"   "Clara Weiss"  "Études" "Clara Weiss" "Classical" "2" "" 1998

# Untagged files: the app must fall back to file names.
track "Unsorted/voice memo 2024-03-02.wav"  300 - "" "" "" "" "" "" "" ""
track "Unsorted/untitled jam.mp3"           360 - "" "" "" "" "" "" "" ""

# Row states (AppUITests/RowStatesTests): in a hidden folder, so the main library skips them; the tests copy them into
# a library of their own (-SMPWritableLibrary). A song with only an album artist, and a file that isn't audio.
track ".rowstates/lone song.mp3"            370 - "Lone Song" "" "Solo" "Only Album Artist" "" "" "" ""
printf 'not audio %.0s' $(seq 500) > "$OUT/.rowstates/broken.mp3"

# Not audio: must be ignored by the scanner.
echo "not audio" > "$OUT/Unsorted/notes.txt"
cp "$WORK/north.png" "$OUT/$A/cover.png"

# The v2 practice course (AppUITests/Practice*, opened with -SMPTestFolder): names that only sort right naturally
# (1, 2, 10), a Japanese name, a subfolder with one of its own (the recursive list, spec §1.3), a file that isn't audio
# and a text file. No tags: v2 shows file names.
C="Course"
track "$C/1 Greetings.mp3"          262 - "" "" "" "" "" "" "" ""   # 27 s
track "$C/2 Numbers.mp3"            294 - "" "" "" "" "" "" "" ""   # 24 s
track "$C/10 Shopping.mp3"          330 - "" "" "" "" "" "" "" ""   # 25 s
track "$C/さくら.m4a"                392 - "" "" "" "" "" "" "" ""   # 24 s
track "$C/Lesson 1/1 Dialogue.mp3"  440 - "" "" "" "" "" "" "" ""   # 30 s
track "$C/Lesson 1/2 Review.mp3"    494 - "" "" "" "" "" "" "" ""   # 28 s
track "$C/Lesson 1/Extra/1 Bonus.mp3" 524 - "" "" "" "" "" "" "" "" # 30 s
printf 'not audio %.0s' $(seq 500) > "$OUT/$C/broken.mp3"
echo "not audio" > "$OUT/$C/notes.txt"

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
