#!/usr/bin/env bash
# Generates the behavior-matching fixture library: the same files go on the Android emulator (adb push to
# /sdcard/Music) and into our app, so both apps are compared on identical data (docs/research/android-full-app-behavior.md).
#
#   scripts/make-behavior-fixtures.sh [output-dir]   (default: /private/tmp/SimpleMusicPlayerBehaviorFixtures)
#
# Contents (all names fictional):
#   Demo/         the UI-test library (scripts/make-fixtures.sh): multi-disc, "Jazz;Latin", compilation, feat.,
#                 accents, untagged files, embedded synced and plain lyrics, cover.png, a non-audio file
#   Edge Cases/   long and non-Latin names, sort traps, artist and genre separators, partial tags, same album name by
#                 two artists, very short and very long songs, empty/corrupt/truncated/mislabeled files, more formats
#   Lyrics/       sidecar .lrc (synced, offset, both sources, long), embedded only
#   Covers/       folder.jpg only, huge embedded, wide embedded, none
#   Folders/      six levels deep, a hidden folder, a .nomedia folder, a duplicate file
#   Playlists/    an .m3u8 with relative paths
#   Scale/        1000 songs: 50 artists x 4 albums x 5 songs, distinct titles, 15 genres, some 2-disc albums
# Needs ffmpeg (libmp3lame, aac, flac, libopus). Takes about two minutes.
set -euo pipefail

OUT="${1:-/private/tmp/SimpleMusicPlayerBehaviorFixtures}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v ffmpeg >/dev/null || { echo "ffmpeg is required (brew install ffmpeg)" >&2; exit 1; }

rm -rf "$OUT"
mkdir -p "$OUT"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

ff() { ffmpeg -hide_banner -loglevel error -y "$@"; }

# cover <name> <width> <height> <color0> <color1>
cover() {
  ff -f lavfi -i "gradients=s=$2x$3:c0=$4:c1=$5:x0=0:y0=0:x1=$2:y1=$3:d=1" -frames:v 1 "$WORK/$1.jpg"
}

# song <path> <frequency> <seconds> <cover|-> [key=value ...]   (tags as ffmpeg metadata keys; format from the extension)
song() {
  local path="$OUT/$1" freq="$2" dur="$3" art="$4"
  shift 4
  mkdir -p "$(dirname "$path")"
  local -a inputs=(-f lavfi -i "sine=frequency=$freq:duration=$dur:sample_rate=44100") maps=(-map 0:a) codec meta=()
  case "${path##*.}" in
    mp3)  codec=(-c:a libmp3lame -b:a 64k -id3v2_version 3) ;;
    m4a)  codec=(-c:a aac -b:a 64k) ;;
    flac) codec=(-c:a flac) ;;
    ogg)  codec=(-c:a vorbis -strict -2 -ac 2) ;;
    opus) codec=(-c:a libopus -b:a 48k) ;;
    wav)  codec=(-c:a pcm_s16le) ;;
  esac
  if [[ "$art" != "-" ]]; then
    inputs+=(-i "$WORK/$art.jpg")
    maps+=(-map 1:v)
    codec+=(-c:v mjpeg -disposition:v:0 attached_pic)
  fi
  local kv
  for kv in "$@"; do meta+=(-metadata "$kv"); done
  ff "${inputs[@]}" "${maps[@]}" "${codec[@]}" ${meta[@]+"${meta[@]}"} "$path"
}

# --- Demo: the UI-test library --------------------------------------------------------------------------------------
"$ROOT/scripts/make-fixtures.sh" "$OUT/Demo" >/dev/null

cover edge 600 600 0x3a0ca3 0x4cc9f0
cover huge 3000 3000 0x606c38 0xdda15e
cover wide 1200 600 0x9d0208 0xffba08
cover folder 600 600 0x264653 0xe9c46a

# --- Edge Cases ----------------------------------------------------------------------------------------------------
E="Edge Cases"
LONG_TITLE="An Extraordinarily Long Song Title That Keeps Going Well Past Any Reasonable Column Width To Test Truncation, Wrapping And Tooltips In Every List"
LONG_ARTIST="The Exceptionally Verbose Orchestra And Choir Of The Very Long Names Society"
LONG_ALBUM="A Collection Of Pieces Whose Album Title Is Deliberately Much Too Long For A Grid Tile Caption"
song "$E/Long Names/$LONG_TITLE.mp3" 300 20 edge "title=$LONG_TITLE" "artist=$LONG_ARTIST" "album=$LONG_ALBUM" "album_artist=$LONG_ARTIST" "genre=Orchestral" "track=1" "date=2020"
song "$E/Long Names/Short Title.mp3" 320 20 edge "title=Short Title" "artist=$LONG_ARTIST" "album=$LONG_ALBUM" "album_artist=$LONG_ARTIST" "genre=Orchestral" "track=2" "date=2020"

# Non-Latin scripts and emoji (titles, artists, albums and folder names)
song "$E/日本語/青い鳥.mp3"             340 20 edge "title=青い鳥" "artist=山田 花子" "album=夏の空" "genre=J-Pop" "track=1" "date=2015"
song "$E/日本語/夜明け.mp3"             360 20 edge "title=夜明け" "artist=山田 花子" "album=夏の空" "genre=J-Pop" "track=2" "date=2015"
song "$E/中文/月光.mp3"                 380 20 -    "title=月光" "artist=王 小明" "album=城市之夜" "genre=Mandopop" "track=1" "date=2017"
song "$E/한국어/별빛.mp3"               400 20 -    "title=별빛" "artist=김 하늘" "album=밤하늘" "genre=K-Pop" "track=1" "date=2019"
song "$E/Русский/Ночной город.mp3"      420 20 -    "title=Ночной город" "artist=Ирина Волкова" "album=Огни" "genre=Рок" "track=1" "date=2012"
song "$E/العربية/ضوء القمر.mp3"         440 20 -    "title=ضوء القمر" "artist=ليلى حسن" "album=ليالي" "genre=Arabic" "track=1" "date=2010"
song "$E/עברית/שיר ערש.mp3"             460 20 -    "title=שיר ערש" "artist=נועה לוי" "album=לילה" "genre=Folk" "track=1" "date=2011"
song "$E/Ελληνικά/Θάλασσα.mp3"          480 20 -    "title=Θάλασσα" "artist=Νίκος Παππάς" "album=Καλοκαίρι" "genre=Laïko" "track=1" "date=2009"
song "$E/हिन्दी/बारिश.mp3"                 500 20 -    "title=बारिश" "artist=अनन्या शर्मा" "album=मानसून" "genre=Filmi" "track=1" "date=2018"
song "$E/Emoji/Sunrise 🌅.mp3"          520 20 -    "title=Sunrise 🌅" "artist=DJ ☀️" "album=Moods 🎧" "genre=Electronic" "track=1" "date=2024"

# Sort traps: articles, case, numbers, punctuation, accents, digits first, same title by different artists
ST="$E/Sort Traps"
song "$ST/The Beatniks - Road.mp3"       262 15 - "title=Road" "artist=The Beatniks" "album=Roads" "genre=Rock" "track=1" "date=1966"
song "$ST/Beatniks Revival - Road.mp3"   277 15 - "title=Road" "artist=Beatniks Revival" "album=Roads Again" "genre=Rock" "track=1" "date=1999"
song "$ST/abba tribute - Waterloo.mp3"   294 15 - "title=waterloo" "artist=abba tribute" "album=tribute" "genre=Pop" "track=1" "date=2001"
song "$ST/ABBA Tribute - Fernando.mp3"   311 15 - "title=Fernando" "artist=ABBA Tribute" "album=Tribute" "genre=Pop" "track=2" "date=2001"
song "$ST/Track 2.mp3"                   330 15 - "title=Track 2" "artist=Numbers" "album=Counting" "genre=Test" "track=2" "date=2005"
song "$ST/Track 10.mp3"                  349 15 - "title=Track 10" "artist=Numbers" "album=Counting" "genre=Test" "track=10" "date=2005"
song "$ST/Track 1.mp3"                   370 15 - "title=Track 1" "artist=Numbers" "album=Counting" "genre=Test" "track=1" "date=2005"
song "$ST/(Interlude).mp3"               392 15 - "title=(Interlude)" "artist=Émile Durand" "album=Pauses" "genre=Ambient" "track=1" "date=2003"
song "$ST/'Til Dawn.mp3"                 415 15 - "title='Til Dawn" "artist=Emile Durand" "album=Pauses" "genre=Ambient" "track=2" "date=2003"
song "$ST/99 Balloons.mp3"               440 15 - "title=99 Balloons" "artist=4 Seasons Band" "album=Numbers First" "genre=Pop" "track=1" "date=1984"
song "$ST/zebra.mp3"                     466 15 - "title=zebra" "artist=Zoo" "album=Animals" "genre=Pop" "track=1" "date=1990"
song "$ST/Zebra (Remix).mp3"             494 15 - "title=Zebra (Remix)" "artist=Zoo" "album=Animals" "genre=Pop" "track=2" "date=1990"

# Artist separators and multi-genre spellings
SEP="$E/Separators"
song "$SEP/Ampersand.mp3"  523 15 - "title=Ampersand" "artist=Alpha & Beta" "album=Duets" "album_artist=Various Artists" "genre=Rock/Pop" "track=1"
song "$SEP/Semicolon.mp3"  554 15 - "title=Semicolon" "artist=Alpha; Beta" "album=Duets" "album_artist=Various Artists" "genre=Rock; Pop" "track=2"
song "$SEP/Slash.mp3"      587 15 - "title=Slash" "artist=Alpha / Beta" "album=Duets" "album_artist=Various Artists" "genre=Rock, Pop" "track=3"
song "$SEP/Featuring.mp3"  622 15 - "title=Featuring" "artist=Alpha feat. Beta" "album=Duets" "album_artist=Various Artists" "genre=Rock" "track=4"
song "$SEP/Comma.mp3"      659 15 - "title=Comma" "artist=Alpha, Beta" "album=Duets" "album_artist=Various Artists" "genre=Pop" "track=5"
song "$SEP/Alpha Solo.mp3" 698 15 - "title=Alpha Solo" "artist=Alpha" "album=Solo" "genre=Rock" "track=1"

# Partial and odd tags
PT="$E/Partial Tags"
song "$PT/title only.mp3"        300 15 - "title=Only A Title"
song "$PT/artist only.mp3"       310 15 - "artist=Only An Artist"
song "$PT/album no artist.mp3"   320 15 - "title=Album Without Artist" "album=Orphan Album"
song "$PT/no track number.mp3"   330 15 - "title=No Track Number" "artist=Partial" "album=Partial Album"
song "$PT/track 3.mp3"           340 15 - "title=Third" "artist=Partial" "album=Partial Album" "track=3"
song "$PT/disc without total.mp3" 350 15 - "title=Disc Two Song" "artist=Partial" "album=Partial Album" "track=1" "disc=2"
song "$PT/album artist only.mp3" 360 15 - "title=Album Artist Only" "album_artist=Only Album Artist" "album=AA Album"
song "$PT/composer and comment.flac" 370 15 - "title=Composer And Comment" "artist=Partial" "album=Partial Album" "composer=Clara Weiss" "comment=A comment on this song" "track=4" "date=2001"
song "$PT/Greatest Hits A.mp3"   380 15 - "title=Hit One" "artist=Band A" "album=Greatest Hits" "album_artist=Band A" "track=1"
song "$PT/Greatest Hits B.mp3"   390 15 - "title=Hit Two" "artist=Band B" "album=Greatest Hits" "album_artist=Band B" "track=1"
song "$PT/Mixed 1.mp3"           400 15 - "title=Mixed One" "artist=Singer One" "album=Mixed Bag" "track=1"
song "$PT/Mixed 2.mp3"           410 15 - "title=Mixed Two" "artist=Singer Two" "album=Mixed Bag" "track=2"

# Durations: around a minimum-duration filter, and one long song for seeking
DU="$E/Durations"
song "$DU/half second.mp3"  440 0.5 - "title=Half Second" "artist=Durations" "album=Lengths" "track=1"
song "$DU/3 seconds.mp3"    440 3   - "title=Three Seconds" "artist=Durations" "album=Lengths" "track=2"
song "$DU/9 seconds.mp3"    440 9   - "title=Nine Seconds" "artist=Durations" "album=Lengths" "track=3"
song "$DU/11 seconds.mp3"   440 11  - "title=Eleven Seconds" "artist=Durations" "album=Lengths" "track=4"
song "$DU/31 seconds.mp3"   440 31  - "title=Thirty-One Seconds" "artist=Durations" "album=Lengths" "track=5"
ff -f lavfi -i "sine=frequency=220:duration=1200:sample_rate=22050" -ac 1 -c:a libmp3lame -b:a 8k -id3v2_version 3 \
  -metadata "title=Twenty Minutes" -metadata "artist=Durations" -metadata "album=Lengths" -metadata "track=6" "$OUT/$DU/20 minutes.mp3"

# Formats, and files that aren't playable
FM="$E/Formats"
song "$FM/AAC.m4a"    523 15 - "title=AAC File" "artist=Formats" "album=Containers" "track=1"
song "$FM/FLAC.flac"  587 15 - "title=FLAC File" "artist=Formats" "album=Containers" "track=2"
song "$FM/Vorbis.ogg" 659 15 - "title=Vorbis File" "artist=Formats" "album=Containers" "track=3"
song "$FM/Opus.opus"  698 15 - "title=Opus File" "artist=Formats" "album=Containers" "track=4"
song "$FM/WAV.wav"    784 15 - "title=WAV File" "artist=Formats" "album=Containers" "track=5"
song "$FM/MP3.mp3"    880 15 - "title=MP3 File" "artist=Formats" "album=Containers" "track=6"
: > "$OUT/$FM/empty.mp3"
head -c 65536 < <(yes "not an mp3 frame") > "$OUT/$FM/corrupt.mp3"
head -c 4096 "$OUT/$FM/MP3.mp3" > "$OUT/$FM/truncated.mp3"
cp "$OUT/$FM/AAC.m4a" "$OUT/$FM/mislabeled (AAC data).mp3"

# --- Lyrics ---------------------------------------------------------------------------------------------------------
LY="Lyrics"
SYNCED=$'[ti:Sidecar Synced]\n[00:01.00]First line from the sidecar file\n[00:05.00]Second line, four seconds later\n[00:09.00]Third line\n[00:13.00]Last line'
song "$LY/Sidecar Synced.mp3" 330 20 - "title=Sidecar Synced" "artist=Lyricist" "album=Words" "track=1"
printf '%s\n' "$SYNCED" > "$OUT/$LY/Sidecar Synced.lrc"
song "$LY/Sidecar Offset.mp3" 349 20 - "title=Sidecar Offset" "artist=Lyricist" "album=Words" "track=2"
printf '[offset:+1500]\n%s\n' "${SYNCED#*$'\n'}" > "$OUT/$LY/Sidecar Offset.lrc"
song "$LY/Both Sources.mp3" 370 20 - "title=Both Sources" "artist=Lyricist" "album=Words" "track=3" "lyrics=Embedded plain lyrics (the sidecar has synced ones)"
printf '%s\n' "$SYNCED" > "$OUT/$LY/Both Sources.lrc"
LONG_LRC=""
for i in $(seq 0 79); do LONG_LRC+="$(printf '[%02d:%02d.00]Line %d of a long synced lyric' $((i * 3 / 60)) $((i * 3 % 60)) $((i + 1)))"$'\n'; done
song "$LY/Long Synced.mp3" 392 240 - "title=Long Synced" "artist=Lyricist" "album=Words" "track=4"
printf '%s' "$LONG_LRC" > "$OUT/$LY/Long Synced.lrc"
song "$LY/Embedded Only.mp3" 415 20 - "title=Embedded Only" "artist=Lyricist" "album=Words" "track=5" "lyrics=[00:01.00]Embedded synced line one
[00:06.00]Embedded synced line two"
song "$LY/No Lyrics.mp3" 440 20 - "title=No Lyrics" "artist=Lyricist" "album=Words" "track=6"

# --- Covers ---------------------------------------------------------------------------------------------------------
song "Covers/Folder Cover/Folder Art.mp3" 300 15 - "title=Folder Art" "artist=Painter" "album=Folder Cover" "track=1"
cp "$WORK/folder.jpg" "$OUT/Covers/Folder Cover/folder.jpg"
song "Covers/Huge Embedded/Huge Art.mp3"  320 15 huge "title=Huge Art" "artist=Painter" "album=Huge Embedded" "track=1"
song "Covers/Wide Embedded/Wide Art.mp3"  340 15 wide "title=Wide Art" "artist=Painter" "album=Wide Embedded" "track=1"
song "Covers/No Cover/No Art.mp3"         360 15 -    "title=No Art" "artist=Painter" "album=No Cover" "track=1"

# --- Folders --------------------------------------------------------------------------------------------------------
D="Folders/Level 1/Level 2/Level 3/Level 4/Level 5"
song "Folders/Level 1/Top Song.mp3"       400 15 - "title=Top Song" "artist=Deep" "album=Depth" "track=1"
song "Folders/Level 1/Level 2/Middle Song.mp3" 420 15 - "title=Middle Song" "artist=Deep" "album=Depth" "track=2"
song "$D/Deepest Song.mp3"                440 15 - "title=Deepest Song" "artist=Deep" "album=Depth" "track=3"
song "Folders/.Hidden Folder/Hidden Song.mp3" 460 15 - "title=Hidden Song" "artist=Deep" "album=Depth" "track=4"
song "Folders/No Media/Nomedia Song.mp3"  480 15 - "title=Nomedia Song" "artist=Deep" "album=Depth" "track=5"
: > "$OUT/Folders/No Media/.nomedia"
mkdir -p "$OUT/Folders/Copy"
cp "$OUT/Folders/Level 1/Top Song.mp3" "$OUT/Folders/Copy/Top Song.mp3"

# --- Playlists ------------------------------------------------------------------------------------------------------
mkdir -p "$OUT/Playlists"
cat > "$OUT/Playlists/Road Trip.m3u8" <<'M3U'
#EXTM3U
#EXTINF:24,Aurora Fields - Morning Light
../Demo/Aurora Fields/Northern Lights (2019)/01 Morning Light.mp3
#EXTINF:24,Glass Harbor - Undertow
../Demo/Glass Harbor/Tidal/01 Undertow.m4a
#EXTINF:24,Mira Solano - Mirage
../Demo/Mira Solano/Desert Bloom/Disc 1/01 Mirage.flac
#EXTINF:15,Missing - Not There
../Demo/Missing/Not There.mp3
M3U

# --- Scale: 1000 songs ----------------------------------------------------------------------------------------------
ADJ=(Silver Golden Quiet Electric Hollow Burning Velvet Paper Crystal Wild Distant Neon Broken Gentle Midnight Scarlet Frozen Hidden Lonely Bright)
NOUN=(River Window Engine Garden Signal Harbor Mirror Lantern Canyon Orbit Meadow Station Ember Feather Tide Compass Valley Thunder Shadow Ocean)
FIRST=(Ada Ben Cleo Dmitri Elena Farah Gus Hana Ivo Juno)
LAST=(Marsh Okafor Lindqvist Reyes Tanaka)
GENRES=(Rock Pop Jazz Blues Folk Electronic Ambient Classical Soul Funk Reggae Metal Country Hip-Hop Latin)
SUFFIX=("" " II" " (Live)")
for s in $(seq 0 19); do
  ff -f lavfi -i "sine=frequency=$((180 + s * 23)):duration=$((8 + s % 5))" -ac 1 -c:a libmp3lame -b:a 16k "$WORK/seed-$s.mp3"
done
n=0
for a in $(seq 0 49); do
  artist="${FIRST[$((a % 10))]} ${LAST[$((a / 10))]}"
  (( a % 7 == 3 )) && artist="The ${NOUN[$((a % 20))]}s"
  for b in $(seq 0 3); do
    album="${ADJ[$(((a + b * 3) % 20))]} ${NOUN[$(((a * 3 + b) % 20))]}"
    genre="${GENRES[$(((a + b) % 15))]}"
    year=$((1975 + (a * 4 + b * 3) % 50))
    discs=1; (( (a * 4 + b) % 10 == 7 )) && discs=2
    dir="$OUT/Scale/$artist/$album"
    mkdir -p "$dir"
    for t in $(seq 1 5); do
      title="${ADJ[$((n % 20))]} ${NOUN[$((n / 20 % 20))]}${SUFFIX[$((n / 400))]}"
      disc=1; track=$t
      if (( discs == 2 )); then disc=$(( t <= 3 ? 1 : 2 )); track=$(( t <= 3 ? t : t - 3 )); fi
      ff -i "$WORK/seed-$((n % 20)).mp3" -c copy -id3v2_version 3 \
        -metadata "title=$title" -metadata "artist=$artist" -metadata "album=$album" -metadata "album_artist=$artist" \
        -metadata "genre=$genre" -metadata "date=$year" -metadata "track=$track/$(( discs == 2 ? (disc == 1 ? 3 : 2) : 5 ))" \
        -metadata "disc=$disc/$discs" "$dir/$(printf '%d-%02d' "$disc" "$track") $title.mp3"
      n=$((n + 1))
    done
  done
done

echo "Behavior fixtures written to $OUT: $(find "$OUT" -type f | wc -l | tr -d ' ') files, $(du -sh "$OUT" | cut -f1)"
