# Android full app: observed behavior spec

The behavior of the Play Store **Simple Music Player** (`com.github.anrimian.musicplayer`, version 1.1.1, versionCode
240), observed on an Android emulator (AVD `smp-play`, Pixel 8 profile, Play image) for the deep behavior-matching pass
(user request, 2026-12-27). This spec is the reference for matching our app's behavior and functionality, expressed
natively on macOS. The gap matrix keyed on these IDs is in `docs/review/android-parity.md`.

- **Method:** observe only, through the UI (adb `input`, `uiautomator dump`, `screencap`). No decompiling. The public
  Offline source (github.com/Anrimian/music-player) and our research (`docs/research/android-ui.md`,
  `docs/research/android-features.md`, written from that source) are cross-checked: each entry says whether it
  confirms the research, differs from it, or isn't in it.
- **Library:** `scripts/make-behavior-fixtures.sh` (identical files on the emulator, in `/sdcard/Music`, and in our app).
  The first half of the pass (before 10:50 on 2026-12-27) used an equivalent parity set (1,046 files: two tagged
  albums with covers, a multi-disc album, a compilation, "Rock;Pop;Jazz" / "Hip-Hop/Rap" / "Pop, Soul" genres,
  plain/synced/sidecar lyrics, untagged files, long and non-Latin names, nested folders, five formats, short,
  zero-length and corrupt files, 1,000 scale songs). The behaviors recorded don't depend on which set was used.
- **Lanes:** two emulators (`smp-play` and its clone `smp-play-2`), explored in parallel by area. Screenshots named
  `L2 …` are in `~/Developer/smp-team/android-shots-lane2/`; the rest are in `~/Developer/smp-team/android-shots/`.
- **Screenshots** are kept locally on mbp2 only and are never committed. `[shot ID]` refers to one.
- **Out of scope** (user decisions): cloud sync; the confirmed drop list in `docs/review/android-parity.md`.

## Entry format

One bullet per behavior. IDs are stable: never renumbered or reused; a wrong entry becomes `withdrawn: reason`.

```
- **QM-12** Queue › swipe an item left → removed at once; snackbar "<exact text>" with Undo for ~N s; Undo restores it at
  the same position. Not offered when <…>. Persists across relaunch: yes. [shot QM-12] [research A6.3: confirmed]
```

Each entry gives the trigger (where › action) and the observed result, with exact UI strings in quotes. Where they
apply, it also records:
- the default;
- the ordering;
- when the item is enabled, disabled or hidden;
- confirmation or undo, and how long the undo lasts;
- the effect on playback, the queue and the selection;
- persistence across a relaunch.

`not reproduced: <what was tried>` is a valid entry. A guess is not.

## Areas

| Code | Area | Status |
|---|---|---|
| ON | First run, permissions, empty library | done |
| NAV | Navigation and global patterns | done |
| SO | Songs list | done |
| FD | Folders | done |
| AR | Artists (list and detail) | done |
| AL | Albums (list and detail) | done |
| GE | Genres (list and detail) | done |
| SRC | Search | done |
| SRT | Sorting and list display | done |
| MP | Mini player and Now Playing | done |
| QM | Queues | done |
| PM | Playback modes (repeat, shuffle, stop-after, A-B, resume) | done (no A-B repeat in the app) |
| SLP | Sleep timer | done |
| SPD | Speed, pitch and playback options | done |
| EQZ | Equalizer and effects | done |
| PLS | Playlists | done |
| FAV | Favorites | done |
| LYR | Lyrics | done |
| TAG | Tag editor | done |
| FIL | Files and library changes | done |
| SET | Settings | done |
| SYS | System integration (each mapped to a Mac equivalent or dropped) | done (mapping in the gap matrix) |
| PER | Persistence across relaunch | done |
| EDG | Edge cases and stress | done |
| ABT | About, help, misc | done |

<!-- One "## CODE — Area" section per area below, in the order above. -->


## ON — First run, permissions, empty library

- **ON-1** First launch → the system prompt "Allow Music Player to access music and audio on this device?" appears at
  once. There's no welcome screen, onboarding or folder picker. [shot fr-01] [research: not in it]
- **ON-2** Deny → the whole content area shows "Application can not work without file permission" and a "Try again"
  button. Try again asks again; on the second ask the system's deny button is the "don't ask again" variant.
  [shot fr-02-denied] [research: not in it]
- **ON-3** Allow → Library › Tracks opens filled. The 1,046-file library appeared within seconds, with no progress UI.
  [shot fr-03-allowed]
  [research ui §A4.1: differs — research: a centered loading spinner; drawer shows "Scanning file tags: …"]
- **ON-4** There is no "add folder" step. The library is every audio file the system media index knows on the device,
  minus excluded folders and minus files shorter than 10 s (SET).
  [research §2.1: confirmed; research also filters by an extension allow-list]
- **ON-5** Empty states (exact text):
  - Tracks: "No tracks found on the device".
  - Playlists: "No playlists found on the device".
  - Play queue: "Play queue is empty".
  - Search: "No matching search results found".
  - An empty playlist: "Playlist is empty. Tracks can be added to playlists on library screens."
  [research §3.4: differs — research says "songs" where the app says "tracks"; other strings match]
- **ON-6** The library takes **every audio file on shared storage**, whatever the system's category: a file in
  Ringtones, one in Podcasts and one in Download were all listed (Folders root: "Ringtones", "Podcasts",
  "Download", "Music"). Hidden (dot) folders and folders with a .nomedia file are not included (FD-1).
  [research §2.1: confirmed]
- **ON-7** The 17 default extensions: .mp4a, .fmp4, .webm, .matroska, .mp3, .m4a, .ogg, .wav, .wma, .aac, .flac, .opus,
  .vorbis, .mkv, .mp4, .ts, .3gp.

## NAV — Navigation and global patterns

- **NAV-1** Drawer (☰):
  - the header shows the cloud-sync state ("No connected cloud storages", plus a disabled "Run sync"; out of scope);
  - items: Library, Playlists, Cloud storages, Settings, About; the current one is checked.
  [research ui §A1: differs — research: no "Cloud storages" item; header shows scan/missing-files status]
- **NAV-2** Library toolbar:
  - the title is "Library", with the current tab as the subtitle and a ▾;
  - tapping it opens the tab picker: Tracks, Folders, Artists, Albums, Genres;
  - the actions are Search 🔍 and ⋮. [research ui §A1: differs — research names the first tab "Songs", not "Tracks"]
- **NAV-3** List ⋮ menus:
  - Tracks: Sorting, Sleep timer, Equalizer.
  - Folders: Sorting, Excluded folders, Sleep timer, Equalizer.
  - Artists / Albums / Genres: Sorting, Sleep timer, Equalizer.
  - Playlists: Import playlist, Sleep timer, Equalizer.
  - Album / artist / genre detail screens: only Sleep timer and Equalizer. Their own action is a toolbar button: Edit
    (album) or Rename (artist, genre). [research ui §A5.3: confirmed]
- **NAV-4** Rows: the cover (embedded art, else a tinted placeholder) with a ▶ overlay; the title in bold; a subtitle
  "Artist • mm:ss"; and a ⋮ ("Open track menu: <title>").
  - **Long titles wrap onto as many lines as needed.** Nothing is truncated with an ellipsis. [shot tracks-az]
  - A favorite song shows ★ after its title in every list (FAV).
  [research ui §A3: confirmed; title wrapping, the ★ and the menu label not in it]
- **NAV-5** Floating button: on Tracks, Folders (inside a folder), album detail, artist detail and playlist detail, it
  plays the whole list.
  - It honors the current shuffle mode: the icon is ▶ when shuffle is off and 🔀 when it's on.
  - **Long-pressing it toggles shuffle** without starting playback.
  - On Playlists it is + (create playlist).
  [shot album-fab] [shot fab-long] [research ui §A2: confirmed (re-checked: album detail FAB, long-press = shuffle)]
- **NAV-6** Undo: destructive list actions show a snackbar with "Undo" or "Cancel". There are no confirmation dialogs
  for queue or playlist-entry removal. File deletion and removing missing entries do confirm (FIL, lane 2).
  - Rough lifetimes: "Queue item removed" ~5 s; "Playlist sorted" ~9 s.
  [research ui §A4.10: differs — research: the playlist-entry snackbar lasts 10 s, the sort Undo 18 s]
- **NAV-7** When missing files exist, a small ⓘ badge sits on the toolbar's drawer/back icon (FIL-4).
  [shot file-not-found] [research §12.3: confirmed]
- **NAV-8** Restored at launch (also after a force-stop):
  - the last top-level section (Library or Playlists);
  - the last library tab;
  - the folder being browsed;
  - the expanded play queue screen, if it was open. [research §1.3: confirmed]
- **NAV-9** The play queue opens scrolled to the current song. Long lists show a fast-scroll thumb at the right edge
  while scrolling. There's no "scroll to current song" command in the library lists.
- **NAV-10** Selection mode per list (long-press; tap rows to toggle; ← or Back exits). The bar shows "←" and the count,
  then:
  - Tracks: Play all, Select all, Play next, ⋮ Add to queue / Add to playlist / Send / Delete.
  - Albums / Artists / Genres: Play all, Select all, Play next, ⋮ Add to queue / Add to playlist / Send (no Delete, no
    Edit).
  - Folders (folders and/or songs): the Tracks set plus the Move button (FD-9).
  - Playlists: Select all, 🗑 Delete, ⋮ Save as .m3u file (no play actions).
  [shot L2 202-204]
- **NAV-11** A short right-to-left swipe = Play next on every kind of row, with a count:
  - album → "7 tracks will be played next";
  - artist → "12 tracks will be played next";
  - genre → "51 tracks will be played next";
  - folder → "2 tracks will be played next";
  - playlist → "3 tracks will be played next" (on an **empty** playlist the swipe just opens it);
  - song → 'Track "X" will be played next'.
  A left-to-right swipe counts as a tap. [shot L2 b024] [shot L2 b047]
- **NAV-12** In selection mode:
  - selected rows get a light accent tint; the bar's exit control is "←" (there's no ✕);
  - tapping a row's cover **toggles its selection** instead of playing;
  - **the floating ▶ stays visible and plays the whole list** ("All tracks" from the first row), not the selection,
    and selection mode stays on.
  [shot L2 b042]
- **NAV-13** Snackbar lifetimes vary: Hide and playlist-entry removal ~10–13 s; "Queue item removed" ~5 s;
  "Playlist sorted" ~9 s.
- **NAV-14** Quirks:
  - the list's floating ▶ has no accessibility label;
  - going Back from an album detail to its artist leaves the album's name in the toolbar;
  - "Show covers" off still shows art in the Albums list.

## SO — Songs list (Library › Tracks)

- **SO-1** Tapping a row or its cover plays the list from that song, in the queue "All tracks" (QM-1). The row is
  highlighted and its cover shows ❚❚. Tapping the current song again toggles play/pause. [shot after-tap-aurora]
  [research §3.5: confirmed; the "All tracks" queue not in it]
- **SO-2** The track menu (⋮) is a popup with two pages.
  - The header shows the title, then "artist • mm:ss • size" (e.g. "83 kB"), then a ☆ favorite toggle.
  - Page 1, in order: Play, Play next, Add to queue, Add to playlist, Edit tags, Show in folders, Send, Delete.
  - Swiping the popup left shows page 2: "Back" and "Configure menu" (customizable menus; confirmed dropped,
    FA-14).
  [shot track-menu] [shot track-menu2] [research §3.6: confirmed; the ☆ toggle not in it]
- **SO-3** Track menu › Play → the queue "All tracks" containing **only that song** (QM-15). [research: not in it]
- **SO-4** Track menu › Show in folders → switches to Library › Folders inside the song's folder, with the song's row
  highlighted. [shot show-in-folders] [research ui §A4.2: confirmed]
- **SO-5** An unreadable file stays listed, greyed:
  - the title is the file name, and the subtitle reads "Unknown author • 00:00 • Unknown file play error" (error part
    in red);
  - after a playback attempt the subtitle reads "… • Unsupported format".
  [shot tracks-az] [research §13.4: confirmed]
- **SO-6** Files shorter than 10 s and zero-length files are not listed (the Settings › Library default).
  [research §2.1: confirmed]
- **SO-7** Long-press a row → selection mode:
  - The toolbar is tinted and shows the count, then Play all, Select all, Play next, and ⋮ (Add to queue, Add to
    playlist, Send, Delete).
  - Tapping rows toggles them.
  - Add to playlist ends selection mode.
  [shot multiselect] [research ui §A5.2: confirmed]
- **SO-8** Newly added files can show "00:00" as their duration until the app has read them (seen right after 1,000
  files reappeared). [research §2.6: confirmed; research also shows "Unknown file play error" until then]

- **SO-9** Swiping a song row sideways (short or long) in Tracks = **Play next**, with the snackbar 'Track "'Til Dawn"
  will be played next'. Into an empty queue, the song becomes the queue and is current. (The research says the same
  for album, artist, genre, folder and playlist rows; only song rows were tested.) [shot swipe-row]
  [research ui §A2: confirmed]
- **SO-10** Missing tags:
  - no artist → "Unknown author";
  - no artist but an album artist → the album artist is shown as the artist ("Album Artist Only" / "Only Album
    Artist");
  - no title → the file name.
- **SO-11** Odd files:
  - a truncated MP3 with intact tags is listed normally (its duration comes from the tags);
  - AAC data in a ".mp3" file is read and played as AAC;
  - zero-length files and files shorter than 10 s are not listed (0.5 s, 3 s and 9 s absent; 11 s present).
- **SO-12** Cover art comes only from tags. A "folder.jpg" next to an untagged song is **not** used (placeholder
  shown). A 3000×3000 embedded cover displays normally. [shot covers-folder] [shot covers-huge]
- **SO-13** Selection mode, in detail:
  - long-press a row to start it with that row selected;
  - long-press or tap more rows to add them; tapping a selected row deselects it;
  - deselecting the last selected row exits the mode, and so does Back;
  - "Select all" selects every row in the list ("698"); pressing it again keeps them all selected (it isn't a toggle).
- **SO-14** Selection › Play all → a **new** queue named "**Created HH:MM**" ("Created 11:37"), the time it was
  created, holding the selected songs. A single song's menu › Play uses the list's queue instead (QM-15).
  [shot sel-play] [research: not in it]
- **SO-15** The "Unsupported format" mark survives a force-stop and relaunch, and Settings › Rescan media storage.
- **SO-16** Album-artist fallback: a song with only an album-artist tag ("Album Artist Only" / "Only Album Artist")
  uses that name as its artist everywhere. It shows in rows, sorts by it under By artist, and is **counted under
  that artist in Artists**, appearing in the artist detail's Tracks section. With no title tag, the row title is the
  file name **without** its extension ("untitled jam"). [shot L2 b061] [shot L2 b062] [shot L2 b048]
- **SO-17** Batch actions (Play next, Add to queue) insert the selected songs in **list order**, not selection order.
  Selection mode closes afterwards.
- **SO-18** By name sorts on the title, or the file name when there's no title (in place, code-point order). By artist
  puts songs with no artist ("Unknown author") first.

## FD — Folders

- **FD-1** Root: one row, "Internal shared storage" / "storage/emulated/0 • N tracks".
  - Inside a folder, the first row is a path header: a folder icon, the path ("storage/emulated/0/Music/Singles"),
    and an icon at the right end.
  - **Tapping the header goes up one level.** **The icon jumps to the storage root.** Back also goes up one level.
  - Rows: subfolders first (with their recursive track count), then the songs.
  - Hidden (dot) folders and folders with a .nomedia file don't appear.
  [shot folders-music] [shot fd-mixed] [research ui §A4.2: confirmed (re-checked)]
- **FD-2** Folder row menu: Play, Play next, Add to queue, Add to playlist, Rename folder, Send, Hide, Delete folder.
  [shot folder-menu] [research ui §A5.1: confirmed]
- **FD-3** Play (menu or floating button) → the queue "Folder: <folder name>", containing every song below the folder
  (recursive) in the folder sort order. [research §3.5: confirmed; the "Folder:" queue name not in it]
- **FD-4** Folders ⋮ › Sorting:
  - options: By name, By file name, By date of addition (default), By duration, By size;
  - a direction checkbox ("Later first" by default, checked);
  - the "Display track file name instead of title" checkbox.
  [research §3.2: differs — the checkbox reads "Display song file name…" in research; rest matches]
- **FD-5** A folder renamed or moved outside the app is followed: the same entries appear under the new name, and
  playlists and queues keep them (FIL-2). If the folder you were browsing disappears, Folders falls back to the root.
  [research §2.5: confirmed; the fall-back to the root not in it]
- **FD-6** Folder row › **Hide** (no confirmation):
  - the folder disappears at once, and a snackbar says "Folder '<full path>' added to excluded folder list", with
    "Cancel";
  - hidden folders are listed in Settings › Library › Excluded folders, and in Folders ⋮ › Excluded folders (SET-4).
  [shot L2 174-176]
- **FD-7** Folder row › **Rename folder**: dialog "Rename folder" (prefilled; hint "Folder name"; Cancel / Change,
  disabled when empty or unchanged).
  - The files are moved into a new directory with that name, and the old empty directory stays on disk.
  - The list updates in place.
  [shot L2 171-173]
- **FD-8** Folder row › **Delete folder**: dialog "Deleting" — 'Delete 1 track from folder "Aurora Moved"? This action
  cannot be undone.' — with the checkbox "Don't show application confirm delete dialog", and Cancel / Delete. Then the
  system delete prompt (FIL-9). Only audio files are deleted; empty directories remain. [shot L2 178-179]
- **FD-9** **Move** (Folders only): in selection mode, a "Move" (✂) button appears bottom-left.
  - Move greys the cut rows and shows a floating pill with ✕, "Paste" and "Paste in new folder".
  - Browse to the target folder, then Paste moves the files there. "Paste in new folder" asks for a name ("New
    folder", hint "Folder name", Cancel / Create).
  - The files really move on disk, and counts update.
  [shot L2 188-191]
- **FD-10** The path header text is ellipsized at the **start** ("…lated/0/Music/Aurora Lane/Northern Lights (2019)").
  The icon's label is "Go to root folder".
- **FD-11** Tapping a song inside a folder → queue "Folder: <folder>" holding **everything below the folder**
  (subfolders expanded), starting at the tapped song (Level 1: Deepest Song, Middle Song, Top Song, with Top Song
  current).
- **FD-12** Play order for a folder: **subfolders' songs first** (each depth-first, in the list's sort order), then
  the folder's own songs in the folder list's order. Changing Folders › Sorting reorders the own songs, and an
  unmodified queue is reused and reordered on the next Play; the subfolder still comes first. Under By duration,
  folder rows sort by their summed duration.
- **FD-13** A folder with nothing listable is **not listed**: only a 3 s song, only a .txt, hidden by a dot or
  .nomedia, or emptied by deletes or moves. It never shows as "0 tracks". A parent whose only subfolder gets hidden
  disappears too, and the view jumps up to its parent.
- **FD-14** The song menu inside Folders has no "Show in folders": Play, Play next, Add to queue, Add to playlist, Edit
  tags, Send, Delete. [shot L2 b033]
- **FD-15** The "Go to root folder" icon appears only at depth ≥ 2 below the volume root (not on "storage/emulated/0"
  or ".../Music").
- **FD-16** The volumes screen ("Internal shared storage"):
  - a ▶ floating button that plays all, and no search;
  - ⋮ = Excluded folders, Sleep timer, Equalizer;
  - volume row ⋮ = Play, Play next, Add to queue, Add to playlist, Send, Hide.
  [shot L2 b007] [shot L2 b008]
- **FD-17** Move details:
  - Paste into the source folder → snackbar "Target and source folder matches" (the pill stays);
  - a name clash at the target → the moved file becomes "Top Song (1).mp3";
  - the emptied source directory stays on disk;
  - selection inside Folders **search** results has no Move.
  [shot L2 b055-b057]
- **FD-18** Deleting a folder's last song (or the whole folder) leaves the empty directory on disk; the app no longer
  lists it.

## AR — Artists

- **AR-1** Row: name, then "N tracks • M albums". The albums part is omitted when 0.
  - An album artist with no tracks of their own is listed with only "1 album" (e.g. "Various Artists" for a
    compilation).
  - Artist strings are not split: "Kai Tanaka feat. Mira Sol" and "Mira Sol & Kai Tanaka" are separate artists.
  [research §3.4: differs — research says "N songs", not "N tracks"; the rules match]
- **AR-2** Sorting: By name, or By track count (the default, with "More first" checked). The name order is
  code-point order, case-sensitive (SRT-3).
  - Artist identity is case-sensitive: "abba tribute" and "ABBA Tribute" are two artists.
  - No separator splits an artist: "Alpha & Beta", "Alpha; Beta", "Alpha / Beta", "Alpha feat. Beta" and
    "Alpha, Beta" are five separate artists.
  [research §3.2: confirmed (BINARY collation; "By song count" wording)]
- **AR-3** Artist detail:
  - the toolbar shows the name and "N tracks • M albums", a Rename button, and ⋮;
  - an "Albums" section is a horizontal carousel (cover, name, "N tracks");
  - a "Tracks" section lists all the artist's songs;
  - the floating button plays all → "Artist: <name>".
  [shot artist-detail] [research ui §A4.4: differs — research: section "Songs" and "N songs", not "Tracks" / "N tracks"]
- **AR-4** Artist row menu: Play, Play next, Add to queue, Add to playlist, Rename, Send. [research ui §A5.1: confirmed]
- **AR-5** Artist rows have no picture, just the name and the counts. An artist that exists only as an album artist
  ("Various Artists") opens to the Albums carousel ("2 albums": Duets, Summer Mix), with no Tracks section.
  [shot va-artist]
- **AR-6** An artist's Albums carousel lists only albums where the artist is the **album artist**. "Sunset Club", with
  one song on the Various Artists compilation, shows "1 track", no album count, and no Albums strip.
  [shot L2 b065]
- **AR-7** Play on an album-artist-only artist ("Various Artists", "2 albums") → "Artist: Various Artists" with all 9
  songs of their albums, in date-added-like order.

## AL — Albums

- **AL-1** Row: the cover, then "Artist • N tracks". [shot albums]
  [research §3.4: differs — research says "N songs", not "N tracks"]
- **AL-2** One album = album name + album artist (or the artist, when there's no album artist).
  - A multi-disc album (CD1/CD2 folders) is one album.
  - A stray copy in another folder with the same tags joins the album ("6 tracks").
  - "Greatest Hits" by Band A and by Band B are two albums. "Mixed Bag" with two different artists and no album
    artist is also **two** albums. A compilation with album artist "Various Artists" is one.
  - An album with no artist shows only "N tracks".
  [research §1.1: confirmed]
- **AL-3** Album detail:
  - the toolbar shows the album name, "Artist • N tracks", an Edit button, ⋮ (Sleep timer, Equalizer), and the
    floating play button;
  - rows are ordered by disc, then track number, with songs lacking a number first;
  - the row subtitle is "Track N • Artist • mm:ss", or "Disc 2 • Track 1 • Artist • mm:ss" when a disc number is
    tagged.
  [shot album-detail] [shot album-fab] [research ui §A4.6: confirmed except wording ("N songs" in research)]
- **AL-4** Album row menu: Play, Play next, Add to queue, Add to playlist, Edit, Send. [shot album-menu]
  [research ui §A5.1: confirmed]
- **AL-5** Playing an album → the queue "Album: <album>". [research: not in it]
- **AL-6** A compilation's rows show each song's own artist ("Track 1 • Sunset Club • 00:27"). Multi-disc rows read
  "Disc 1 • Track 1 • Mira Solano • 00:29" … "Disc 2 • Track 1 …", with no disc headers. [shot compilation]
  [shot desert-bloom]
- **AL-7** A track tag "3/12" uses the number before the slash ("Track 3").

## GE — Genres

- **GE-1** Row: name, then "N tracks • total mm:ss".
  - Sorting: By name, or By track count (the default, with "More first").
  [research §3.4: differs — research says "N songs" and "By song count"; the rules match]
- **GE-2** Several genres in one tag are split on **commas**, and each part is trimmed. "Pop, Soul", "Funk,Disco"
  and "Swing ,Bebop" each give two genres. "Electronic;Ambient", "Rock; Pop", "Rock/Pop", "Jazz;Latin" and
  "Hip-Hop/Rap" each stay one genre.
  [research §2.7: differs — research splits on ", " only; the app also splits "Funk,Disco"]
- **GE-3** Genre detail: the name and "N tracks" in the toolbar, a Rename button, and ⋮ (Sleep timer, Equalizer).
  - Genre row menu: Play, Play next, Add to queue, Add to playlist, Rename, Send.
  - Playing a genre → "Genre: <name>". [shot genre-queue]
  [research ui §A4.8: differs — research subtitle "N songs"; menu matches; the "Genre:" queue not in it]
- **GE-4** Genre identity is **case-sensitive**: "Rock" and "rock" are two genres ("Rock / 44 tracks", "rock / 1
  track"). [shot L2 b066]
- **GE-5** An empty genre detail shows "No tracks in selected genre". A 0-track genre row omits the duration
  ("Orchestral" / "0 tracks").

## SRC — Search

- **SRC-1** 🔍 turns the toolbar into a text field that filters the current list as you type.
  - In Tracks it matches title and artist, **not file names**: "aurora" found the song "Aurora" and every Aurora Lane
    song; "truncated" found nothing.
  - Matching is case-insensitive ("abba" finds "ABBA Tribute") but **accent-sensitive** ("emile" doesn't find
    "Émile").
  - Results keep the list's sort.
  [shot search] [research §3.3: confirmed]
- **SRC-2** Playing from results → the queue "Search: <query>", containing the results.
  [research §3.5: confirmed; the "Search:" queue name not in it]
- **SRC-3** No results: "No matching search results found". (Other tabs and the matching details: lane 2.)
  [research §3.3: confirmed]
- **SRC-4** Albums search also matches the album artist: "Various" found Duets and Summer Mix.
- **SRC-5** Search scope per list (all case-insensitive substring, live, ← closes):
  - Folders: **recursive below the current folder**, as a flat list of matching folders (by name) and songs
    (title/artist). Empty: "Tracks and folders matching search results not found".
  - Albums: name + album artist.
  - Artists: name.
  - Genres: name.
  - Playlists: playlist name (not the songs).
  - Playlist detail: its entries, by title/artist.
  - Album, artist and genre detail have no search.
  [shot L2 200-folder-search]
- **SRC-6** Cyrillic: "ёлка" finds "Ёлка" (case folding works), but "елка" doesn't (no е/ё folding). Together with
  SRC-1 ("emile" ≠ "Émile"), search folds case but not diacritics.
- **SRC-7** Opening an artist from filtered Artists results carries the search bar and query into the artist detail,
  filtering its songs. Opening a playlist from filtered results doesn't.
- **SRC-8** **Folders search is global**: from inside Music/Demo, "zebra" found songs in Edge Cases/Sort Traps, and
  "level" found the folders Level 1…5. Matching folders come first, then songs; the path header is hidden while
  searching. Opening a subfolder from the results keeps the search field visible but disabled, and doesn't filter the
  subfolder. [shot L2 b015]
- **SRC-9** Closing search (←, Back) clears the query; switching Library tabs closes search, so the query isn't kept.
  "_" and "%" act as **wildcards** ("_" lists everything; "a_t" finds "No Art", "Wide Art"). Cyrillic matching is
  case-insensitive ("ирина" finds "Ирина Волкова"). [shot L2 b034] [shot L2 b035]
- **SRC-10** With "Display track file name instead of title" on, Tracks search matches file names, extension included
  ("truncated" → "truncated.mp3"; ".opus" → "Opus.opus"). [shot L2 b067]
- **SRC-11** Playing from filtered results:
  - playlist detail search → "Playlist: <name>" holding **only the filtered entries**, with the tapped one current;
  - Folders search → "Folder: <current folder>" holding only the results.
  Only Library › Tracks search makes a "Search: q" queue.

## SRT — Sorting and list display

- **SRT-1** Tracks › Sorting:
  - options: By name, By file name, By date of addition (default), By duration, By size, By artist;
  - one direction checkbox whose label depends on the option: date "Later first" (default, checked); name, file name
    and artist "Z - A"; duration "Longest first"; size "Largest first";
  - the checkbox state carries over when you change the option;
  - below it, the checkbox "Display track file name instead of title" (the same setting as Settings › Display);
  - Cancel / Ok.
  [shot tracks-sorting] [research ui §A5.3b: differs — research lists By artist third; the checkbox says "song file name"]
- **SRT-2** Playlist detail › Sorting is a **one-time reorder** of the playlist's entries: By name, By file name,
  By artist or By duration. It has no direction option.
  - Afterwards a snackbar "Playlist sorted" offers "Undo".
  [shot pl-sorting] [shot pl-sorted] [research §8.2: differs — research: no By file name; has a reverse checkbox]
- **SRT-3** **Name sorting is plain code-point order, case-sensitive:**
  - punctuation and digits come first ("'Til Dawn", "(Interlude)", "99 Balloons"), then A–Z, then a–z ("Zebra (Remix)"
    sorts before "zebra"; the artist "abba tribute" comes after "Zoë Laurent"), then accented Latin ("Émile",
    "Été"), Greek, Cyrillic, Hebrew, Arabic, Devanagari, CJK and Hangul;
  - there's no natural number order ("Track 1", "Track 10", "Track 2");
  - leading "The" is not ignored.
  - Artists, genres and albums sort the same way.
  - Every list keeps its own sort, and it survives relaunch. Scroll position is kept per list while navigating.
  [research §11.2: confirmed; research §3.2 (BINARY collation): confirmed]
- **SRT-4** Album, artist and genre detail have no Sorting. Album detail is always disc → track (untagged first).
  Genre detail looked like newest-added first.
- **SRT-5** Albums › Sorting: By name, By artist, By track count (the default, with "More first"). The direction label
  follows the option ("Z - A" for name and artist), as in Tracks.
- **SRT-6** Albums By artist sorts on the **album artist** ("Duets" sorts under Various Artists), in code-point
  order. With "Display track file name…" on, rows show the full file name with its extension ("UPPER.MP3", "No
  Art.mp3 ★").

## MP — Mini player and Now Playing

- **MP-1** Collapsed mini player: title, ⏮, ▶/❚❚ and ⏭ (disabled with no song).
  - Tapping it (or dragging it up) opens the play queue screen, with the full player panel at the bottom.
  [research ui §A6.2: confirmed; research also lists a cover]
- **MP-2** Player panel:
  - the cover, title, artist, and ⋮ (current-track menu);
  - a seek bar, with the elapsed time on the left and the total on the right;
  - a volume chip ("🔈 33%");
  - a sleep-timer chip ("⏱ mm:ss"), shown only while a timer is set;
  - a speed chip ("1.00x", disabled with no song);
  - the buttons shuffle, ⏮, ▶/❚❚, ⏭ and repeat.
  [shot q-tracks] [research ui §A6.1: confirmed]
- **MP-3** The queue screen's toolbar title "Play queue ▾" switches between "Lyrics" and "Play queue" ("Now playing"
  is added when enabled; lane 2). The subtitle is "N tracks".
  [research ui §A6.3: differs — research subtitle "N songs"; no "Now playing" page]
- **MP-4** Current-track menu (⋮ in the player panel):
  - the header shows the name, "artist   mm:ss   size", and ☆;
  - the items are Add to playlist, Edit tags, Show in folders, Send, Delete.
  - There's no A-B repeat or loop control here, or anywhere else in the app (PM-10). [shot current-track-menu]
- **MP-5** The time labels are fixed, elapsed on the left and total on the right. Tapping them does nothing (there's
  no remaining-time toggle).
- **MP-6** Volume chip ("🔈 33%") = the **system** media volume as a percentage. It follows the hardware keys live,
  and shows "0%" with a muted icon. Tapping it opens a small vertical popup above the chip: "Volume up" (+), a
  vertical slider, "Volume down" (−). Steps are the system's (1/15 ≈ 7%). [shot L2 01-volume]
- **MP-7** Tapping anywhere on the seek bar jumps there; dragging works too. Accessibility label: "Current play
  time: 00:13".
- **MP-8** The panel's cover isn't tappable, and horizontal swipes on the panel do nothing (there's no
  swipe-to-skip).
- **MP-9** **Now playing screen** (Settings › Display › Show “Now playing” screen, off by default):
  - Enabling it adds a page: **Lyrics | Now playing | Play queue**. The title dropdown lists all three; the toolbar
    reads "Now playing ▾", with ⋮ = Sleep timer, Equalizer. It doesn't become the default page: the last page used
    is reopened.
  - Layout:
    - a large square cover with rounded corners, about 90% of the width (placeholder: a big music note);
    - under it, an action row: ☆/★ favorite (toggles silently), ⏱ Sleep timer, and Equalizer;
    - then the usual panel without the small cover.
  - **Tapping (or long-pressing) the big cover plays or pauses.** A fling pages between screens; there's no
    swipe-to-skip.
  [shot L2 57-np-screen] [shot L2 58-np-dropdown]
- **MP-10** With an unplayable song current, the panel shows its name, "Unknown author" and 00:00 / 00:00, with
  playback stopped. **No error text appears in the panel**; the row says "Unsupported format". [shot corrupt-panel]
- **MP-11** The mini player and the panel show the title and artist on **one line, ellipsized** ("An Extraordinarily
  Long Song Ti…"), unlike lists (NAV-4). [shot mini-long] [shot panel-long]
- **MP-12** Show in folders from the panel's menu collapses the panel and opens Library › Folders at the song.
- **MP-13** Back collapses the expanded panel. With nothing loaded, it shows "No current track", "Unknown author",
  00:00 / 00:00, and disabled controls.
- **MP-14** Now playing with a broken song current: a placeholder cover, and the ☆, ⏱ and Equalizer buttons are
  enabled. Tapping the cover does nothing (it stays stopped). `not reproduced:` the page with no song loaded; that
  state can't be reached without emptying every queue. [shot np-broken]
- **MP-15** "Display track file name instead of title" also applies to the notification and the media session
  (lock screen), e.g. "U6.mp3".

## QM — Queues (multiple play queues)

- **QM-1** Every "play from a list" plays in **that list's queue**:
  - Tracks → "All tracks";
  - an album → "Album: <album>";
  - an artist → "Artist: <name>";
  - a genre → "Genre: <name>";
  - a folder → "Folder: <folder name>";
  - a playlist → "Playlist: <name>" (Favorites too);
  - search results → "Search: <query>".
  [research §4.2: differs — research: one queue, replaced by every play from a list]
- **QM-2** Under the queue screen's toolbar is a header row: a queue icon and the queue's name, with " *" appended
  when the queue has been modified (QM-7). Tapping the header opens or closes the **"Play queues"** panel over the
  list. [shot queue-album] [shot recent-queues] [research: not in it]
- **QM-3** "Play queues" panel:
  - **Rows:** the name ("<name> • modified N minutes ago" when modified), then "N tracks • accessed N minutes ago",
    then ⋮ (Save as playlist, Delete play queue).
  - **Order:** the least recently accessed at the top, and the active queue last, highlighted. The panel opens scrolled
    to the bottom.
  [shot qlist-many] [shot qlist-modified] [research: not in it]
- **QM-4** **At most 10 queues.** Creating an 11th silently drops the least recently accessed queue, modified or not.
  There's no message. [research: not in it]
- **QM-5** **Replaying a list whose queue is unmodified** reuses that queue.
  - Its contents are brought up to date with the list (a song added to the playlist appeared: 3 → 4 tracks), and
    playback starts at the chosen song.
  - When the contents are unchanged and the queue is shuffled, the shuffled order is kept and playback jumps to the
    chosen song. [shot replay-shuf]
  [research §4.2: differs — research: every play rebuilds the queue with a fresh shuffle order]
- **QM-6** **Replaying a list whose queue is modified** leaves that queue as it is and creates a **new** queue for the
  list. Example: "All tracks" (1,043) appeared next to "All tracks • modified" (13). [research: not in it]
- **QM-7** Edits that mark a queue modified: Play next, Add to queue, drag reorder, and removing a song (by menu or by
  swipe). **Toggling shuffle does not.** [research: not in it]
- **QM-8** Tapping a queue in the panel switches to it. Its current song and position come back (e.g. FLAC Song at
  00:02). **Playback is paused after a switch, even if it was playing.** [shot ql3] [research: not in it]
- **QM-9** ⋮ › Delete play queue (in the panel, or the queue screen's ⋮ for the current queue):
  - **There's no confirmation.** A snackbar says "Play queue '<name>' deleted", with "Cancel".
  - Deleting the active queue makes the most recently accessed remaining queue active, with its song and position,
    **paused**.
  - Cancel restores the deleted queue in the list **but doesn't switch back to it**.
  [shot q-del-active] [research §4.7: differs — research: "Clear play queue" empties the only queue, with no undo]
- **QM-10** Queues can't be renamed or merged anywhere in the UI. [research: not in it]
- **QM-11** Queue item menu:
  - the header: title, "artist • mm:ss • size", and ☆;
  - the items: Add to playlist, Edit tags, Show in folders, Send, Delete from play queue, Delete.
  - Delete from play queue → snackbar "Queue item removed" with **"Undo"** (~5 s); Undo puts the song back at the same
    position.
  [shot queue-item-menu] [shot q-del] [research §4.7: differs — research's snackbar action is "Cancel", not "Undo"]
- **QM-12** In the queue:
  - long-press a song and drag it to reorder (there are no handles);
  - a long swipe sideways removes the song (same snackbar), while a short swipe does nothing;
  - there's no multi-select;
  - tapping another song plays it, even when paused, and tapping the current song toggles play/pause.
  [research ui §A6.3: differs — research: a row tap keeps the play state; the app starts playback]
- **QM-13** The queue screen's ⋮:
  - Save as playlist (disabled when empty) → the "Create playlist" dialog with an **empty** name (PLS-1);
  - Sleep timer;
  - Equalizer;
  - Delete play queue (disabled when empty).
  [research ui §A5.3: differs — research's last item is "Clear play queue", not "Delete play queue"]
- **QM-14** Play next inserts right after the current song (an album keeps its disc/track order). Add to queue
  appends at the end. Both act on the active queue. [research §4.3: confirmed]
- **QM-15** Track menu › Play on a single song → that list's queue ("All tracks"), containing just the song.
  [research: not in it]
- **QM-16** When songs are removed from the library, queues keep existing even when left empty ("0 tracks • accessed
  43 minutes ago"); the player shows "No current track".
  [research §5.7: differs — research says "No current song"; queues surviving empty not in it]
- **QM-17** Shuffle is per queue (PM-7). A newly created queue takes the shuffle mode of the queue that was active.
  [research §4.1: differs — research: one global shuffle flag; inheritance by new queues not in it]
- **QM-18** Removing the **playing** song from the queue makes the next song current, and it keeps playing.
- **QM-19** Removing a queue's **last** song leaves the queue in the list with "0 tracks" ("• modified"). The app
  **switches to the most recently accessed other queue**, stopped. The "Queue item removed" Undo is offered.
  [shot queue-emptied]
- **QM-20** In a **shuffled** queue, Play next lands right after the current song in both the shuffled and the
  original order, and Add to queue lands at the end of both (checked by turning shuffle off afterwards).
- **QM-21** Undo keeps **only the last** removal: after removing two songs, Undo brings back only the second.
- **QM-22** A song can be in a queue several times (Add to queue three times → three rows).
- **QM-23** Messages: 'Track "X" will be played next', 'Track "X" added to end of play queue', "2 tracks will be
  played next", "2 tracks added to end of play queue".
- **QM-24** Into an **empty** active queue, Add to queue makes the song current **without playing it**. A swipe /
  Play next with no queue at all creates a "Created HH:MM" queue (SO-14).
- **QM-25** Save as playlist keeps the queue's **displayed (shuffled) order** and its duplicates.
- **QM-26** The queue list follows the current song: after ⏭ it scrolls back to show the new current song, even after
  you scrolled it away by hand.
- **QM-27** Removing the playing song when it's the queue's **last** row behaves like reaching the end: the first song
  becomes current, playing under Repeat play queue and **paused** under Do not repeat.
- **QM-28** After a queue's only song is removed (QM-19 switches to another queue), **Undo puts the song back into the
  emptied queue but doesn't switch back to it**.

## PM — Playback modes

- **PM-1** The repeat button opens a popup rather than cycling. The options: Repeat play queue, Repeat track, Do not
  repeat (default), Play once.
  - The mode is **global**: it stays the same when switching queues, and survives relaunch.
  [shot repeat-menu]
  [research ui §A6.1: differs — research labels it "Repeat song", not "Repeat track"; the rest matches]
- **PM-2** Do not repeat, at the end of the last song → the first song of the queue, 00:00, paused. [shot end-of-queue]
  [research §4.5: confirmed]
- **PM-3** Repeat play queue, at the end of the last song → the first song, and playback continues.
  [research §4.5: confirmed]
- **PM-4** Repeat track, at the end → the same song restarts, and playback continues. [research §4.5: confirmed]
- **PM-5** **Play once**, at the end of any song → paused at **00:00 of the same song** (it doesn't advance). Persists
  as a mode. [research §4.5: confirmed]
- **PM-6** ⏭/⏮ wrap around in every mode: ⏭ on the last song → the first; ⏮ on the first song (at 0 s) → the last. ⏭
  under Repeat track moves on (Repeat track only applies at the natural end). [research §4.6: confirmed]
- **PM-7** Shuffle:
  - It's **per queue**: switching to another queue showed that queue's own setting.
  - Turning it on moves the current song to the top and shuffles the rest below; the queue list shows the shuffled
    order. Turning it off restores the original order.
  - A new queue created while shuffle is on is shuffled at random, and the chosen song stays wherever it landed.
  [shot shuffle-tap] [shot odyssey-new]
  [research §4.4: differs — research: shuffle is one global flag; the on/off and new-queue rules match]
- **PM-8** An unplayable song (corrupt or unsupported) is **skipped to the next song**, both when it's reached during
  playback and when it's started directly. Its row then says "Unsupported format". Re-checked three ways with
  "corrupt", followed by "untitled jam":
  - **Tracks › tap the row** (even while paused) → "untitled jam" becomes current and **plays**.
  - **Queue › tap the row:**
    - while playing → the next song plays;
    - **while paused** → the next song becomes current but **stays paused** (unlike a healthy row, QM-12);
    - tapping the row's cover ▶ → the next song plays.
  - **Track menu › Play** makes a one-song queue (QM-15), so this is the "only song" case: playback **stops** with
    the broken song current, with no dialog and no error text in the panel (MP-10).
  - When it's the last song, playback also stops. An all-broken queue under Repeat play queue stops too (PM-17).
  [shot corrupt-tap2] [shot corrupt-mid] [shot pm8-a] [research §4.9: confirmed (re-checked 13:00)]
- **PM-9** Resume:
  - each queue resumes at its own song and position when switched to (QM-8);
  - at launch, playback is paused at the saved song and position (PER-1).
  [research §4.8: confirmed; per-queue resume not in it]
- **PM-10** No A-B repeat exists in the app (not found in any menu). (Lane 2 covers seeking and long-pressing
  ⏮/⏭.) [research: not in it]
- **PM-11** **⏮ restarts the song when 15 s or more have played; under 15 s it goes to the previous song** (tested at 6,
  10, 11, 13 and 14.x s → previous; at 15 and 16 s → restart). The same applies paused or playing, and the play/pause
  state is kept.
- **PM-12** **Holding ⏮/⏭ rewinds or fast-forwards** in 10 s steps (playing or paused): the first step comes at the
  long-press threshold, then about two per second.
  - Rewind stops at 00:00 on the same song.
  - Fast-forward **never crosses the end**: a step that would pass it is ignored (stuck at 00:40 of 00:45; no skip).
- **PM-13** The sleep timer firing with "Play last track to the end" **off** pauses at once, mid-song (01:09 of the
  20-min song), and keeps the position. The chip disappears. [shot timer-off-fired]
- **PM-14** **Per-song resume:** a song you leave and come back to resumes at its saved position (the 20-min song
  resumed at 19.5 s). A position is saved only when **15 s or more** have played and it's **not within the last
  10 s**; otherwise the song restarts at 0 (6 s, 14.6 s and 20.7 s of a 26 s song all restarted).
- **PM-15** Every shuffle-on makes a **new random order**. The shuffled order survives relaunch.
- **PM-16** ⏮ from the song after an unplayable one tries the unplayable song, which is skipped forward again, so
  playback ends up back on the same song. ⏮ doesn't jump over error-marked songs.
- **PM-17** A queue of only unplayable songs under Repeat play queue **stops**; it doesn't loop endlessly.
- **PM-18** Under Repeat play queue, when the **last** song is broken and the song before it ends naturally,
  playback moves onto the broken song and **stops** there. It doesn't wrap to the first song.
- **PM-19** A selection whose **first** song is broken (corrupt, untitled jam, waterloo › Play all) skips to the next
  selected song and plays it.

## SLP — Sleep timer

- **SLP-1** Where it's started: ⋮ › Sleep timer, on the queue screen and every library/playlist screen.
  - While a timer is set, the player panel shows a chip "⏱ mm:ss" with the remaining time. Tapping the chip opens the
    dialog. There's no chip otherwise. [research ui §A6.1: confirmed]
- **SLP-2** The dialog, when no timer is set:
  - the title "Sleep timer";
  - chips "15 min", "30 min", "45 min", "1 hour";
  - an H : M : S picker with ▲/▼ and typing. Seconds step by 5; the default is 00:30:00;
  - live text "Stops around 10:17 AM";
  - a switch "**Play last track to the end**", off by default;
  - Close / Start.
  [shot sleep-timer] [research §7: differs — research: no preset chips, no "Stops around" text, no play-last switch]
- **SLP-3** The dialog while a timer runs:
  - chips "+5 min" and "+15 min";
  - the fields are disabled and show the remaining time;
  - the text "Stops around 9:49 AM, then finishes the track" when the switch is on;
  - the switch can still be changed;
  - Close / Stop.
  [shot st-started]
  [research ui §A7: differs — research: no +5/+15 chips; shows a "Playing will be stopped in:" countdown]
- **SLP-4** **The countdown runs only while playing.** While paused it holds (00:10 stayed 00:10). At the end of the
  queue it holds as well (14:59). [research §7: confirmed]
- **SLP-5** When the timer fires with "Play last track to the end" on, the current song plays to its end. Then
  playback pauses at **00:00 of that same song**, which stays current, and the chip disappears. [shot st-after]
  [research §7: differs — research: no play-last option (its stored flag is unused); the timer just pauses]
- **SLP-6** Stop → the timer is cancelled and the dialog stays open, back in its setup state.
  [research §7: confirmed; the dialog staying open not in it]
- **SLP-7** The dialog remembers the last duration and the switch setting. A running timer does **not** survive a
  relaunch (PER-2). [research §7: confirmed; the switch not in it (its stored flag has no UI)]
- **SLP-8** The dialog keeps a chosen value even without Start (45 min chip, Close, reopen → 00:45:00). The last
  duration survives relaunch (PER-3).
- **SLP-9** With 1 hour or more left, the chip shows H:MM:SS ("01:00:00"); otherwise mm:ss.
- **SLP-10** The hours field takes two digits (0–99; typing "100" leaves "10"). "Stops around" shows only a clock time,
  even when the end is days away (99 h → "Stops around 3:31 PM").
- **SLP-11** "+5 min" **adds** to the remaining time (00:30 → 05:30). It doesn't change the remembered duration: after
  Stop, the dialog shows the original value again.

## SPD — Speed, pitch and playback options

- **SPD-1** Speed chip ("1.00x") → dialog "Playback speed":
  - labels "0.25x" on the left, the current value in the middle, "2.00x" on the right;
  - a **linear** slider from 0.25 to 2.00 (1.00 sits at about 43%, not centred), adjustable in 0.01 steps;
  - ⊖ "Decrease playback speed" and ⊕ "Increase playback speed", 0.01 per tap; ⊖ is disabled at 0.25;
  - **no preset chips**;
  - changes apply live.
  [shot L2 04-speed] [shot speed-dialog]
- **SPD-2** The switch "Preserve pitch" / "Keep the original tone when changing speed" is **on** by default.
- **SPD-3** "Reset" is disabled at 1.00. It sets 1.00 **and closes the dialog**, and doesn't touch Preserve pitch. "Close"
  closes the dialog.
- **SPD-4** Speed is global: kept across songs and queues, and across relaunch. The chip shows the value ("1.11x"),
  and the media session reports it.
- **SPD-5** Settings › Player › Sound processing (SET-6): "Skip silence" (off) and "Sound balance". "Enabled media
  players" chooses the playback engines; "Android media player" notes "Does not support skipping silence".
- **SPD-6** ⊖/⊕ **repeat while held** (holding ⊕ for 2.5 s went from 1.00x to 1.16x).

## EQZ — Equalizer and effects

- **EQZ-1** Where it opens:
  - ⋮ › Equalizer on every list, the queue, Lyrics and Now playing;
  - the Now playing action row;
  - Settings › Player › "Equalizer", whose summary shows the mode ("None" / "App equalizer").
  It's a bottom sheet with ✕ "Close" and the title "Equalizer". [shot L2 63-eq-from-np]
- **EQZ-2** Mode radio group:
  - "System equalizer", with the note "System equalizer work depends on external equalizer application and may not
    work with some applications" and an outlined "Open" button;
  - "App equalizer";
  - "**None**" (the default).
  "Open" launches the system effects screen and also selects System equalizer.
- **EQZ-3** App equalizer:
  - a "Presets" button: Normal, Classical, Dance, Flat, Folk, Heavy Metal, Hip Hop, Jazz, Pop, Rock (e.g. Normal =
    +3/0/0/0/+3, Rock = +5/+3/−1/+3/+5);
  - **5 bands**: 60.00 Hz, 230.00 Hz, 910.00 Hz, 3.60 kHz, 14.00 kHz, each a slider from −15.00 to +15.00 dB, continuous,
    with its value label ("+3.00 dB");
  - picking a preset sets the sliders; no current-preset name is shown, and there's no "Custom" state after an edit;
  - outside App equalizer, the bands and Presets are disabled (greyed, showing the last values).
  [shot L2 64-eq-app] [shot L2 65-eq-presets]
- **EQZ-4** Band values persist across closing the sheet, mode switches and relaunch.
- **EQZ-5** With "App equalizer" selected, the system Equalizer effect is attached to the playback session (seen in
  `dumpsys media.audio_flinger`: "Effect Chains … name: Equalizer"), so the setting really acts on the sound.
  `not reproduced:` audible checks of balance, skip silence and pitch (the emulator runs with -no-audio).

## PLS — Playlists

- **PLS-1** Create: the + floating button on Playlists, the + in the "Select playlist" picker, or queue ⋮ › Save as
  playlist. All three open "Create playlist", with a "Name" field and Cancel / Create.
  - **Create is disabled** while the name is empty or blank.
  - An existing name gives the inline error "Can not create playlist: playlist with this name already exists", and
    the dialog stays open.
  - See PLS-12 for more rules.
  [shot new-playlist] [shot dup-name]
- **PLS-2** The Playlists list shows each name with "N tracks • mm:ss", **ordered by last modified, newest first**.
  Favorites is not pinned. [research §8.3: differs — research says "N songs"; the order matches; Favorites not in it]
- **PLS-3** Playlist row menu:
  - non-empty: Play, Play next, Add to queue, Add to playlist, Rename, Save as .m3u file, Send, Delete playlist;
  - empty: only Rename, Save as .m3u file, Delete playlist.
  [research ui §A4.9: differs — research adds "Configure menu" on a second page; other items match]
- **PLS-4** Playlist detail:
  - the toolbar shows the name, "N tracks • total", 🔍, and ⋮ (Sorting [SRT-2], Rename, Save as .m3u file, Sleep
    timer, Equalizer, Delete playlist);
  - the floating button plays all;
  - entry menu: ☆, Play, Play next, Add to queue, Add to playlist, Edit tags, Show in folders, Send, Delete from
    playlist, Delete, and a second page (swipe left) with Back and Configure menu (SO-2).
  [research ui §A4.10: confirmed except "N songs" wording; ☆ not in it]
- **PLS-5** Reorder: long-press an entry and drag it (no handles). [shot pl-reorder] [research ui §A4.10: confirmed]
- **PLS-6** Swiping a playlist entry sideways:
  - a **short swipe = Play next**, with 'Track "X" will be played next';
  - a **long swipe = remove**, with 'Track "Encore Berlin" deleted from playlist "Road Trip"' and "Cancel".
  [shot pl-swipe] [research ui §A4.10: confirmed except "Song"→"Track" wording]
- **PLS-7** Add to playlist (menus and selection) → the "Select playlist" sheet, with a + create button and the
  playlists with their counts. New songs are appended at the end (the "insert at the beginning" setting is off).
  [shot add-to-pl] [research §8.2: confirmed]
- **PLS-8** "Duplicates detected" dialog. It appears when some songs are already in the playlist (the setting is on by
  default).
  - Text: "Some tracks already are in the playlist 'Road Trip'. Add them anyway?", then "Tracks:" and their titles.
  - A checkbox "Check playlist for duplicates before adding new tracks" (checked).
  - Buttons: Add without duplicates / Cancel / Add.
  [shot dup] [research §8.2: differs — research says "songs" in the text and checkbox; no "Tracks:" label]
- **PLS-9** Import: Playlists ⋮ › Import playlist → the system document picker, which opens in the last-used folder.
  - The first line must be "#EXTM3U". Otherwise an error dialog says "Error: First line of the file should be #EXTM3U".
  - The name comes from the file name, without the extension.
  - If that name exists, a dialog asks "Playlist with this name already exists. Overwrite it?" (Cancel / Ok). Ok
    replaces its contents. [research §8.5: confirmed; the error text not in it]
- **PLS-10** How import resolves entries: an entry matches a library song when its path is a **suffix of the song's
  storage path**, at folder granularity.
  - These all matched: "Formats/MP3.mp3", "Edge Cases/Formats/FLAC.flac", "Music/Edge Cases/Formats/WAV.wav",
    "Music/Singles/Duet.mp3" and "storage/emulated/0/Music/…" (the app's own export format).
  - These don't: a bare file name, "/sdcard/…", "/storage/emulated/0/…" (with a leading slash), "file:///…", and
    "../" paths, such as those relative to the .m3u8's own folder (the fixture `Playlists/Road Trip.m3u8` matched 0 of
    4).
  - Unresolved entries are dropped, with "Playlist was imported successfully, but N file(s) were not found in library"
    (Ok). The playlist is created even when 0 songs match.
  [shot import-result] [research §8.5: confirmed (re-checked)]
- **PLS-11** Export: ⋮ › Save as .m3u file.
  - It opens the system **folder** picker ("USE THIS FOLDER", then "Allow Music Player to access folder?").
  - It writes "<name>.m3u" and confirms with a snackbar "… was saved to internal storage".
  - File content: "#EXTM3U", "#EXT-VERSION:1", "#EXT-CREATE-DATE:<epoch ms>", "#EXT-MODIFY-DATE:<epoch ms>", then one
    path per line, "storage/emulated/0/Music/…/file.mp3". There are no #EXTINF lines.
  - Re-importing the exported file matches every song.
  [shot save-m3u] [research §8.4: confirmed]
- **PLS-12** Create / rename rules:
  - "Create" is **disabled** while the name is empty or only spaces (no error text). Return inserts a newline, since
    the field is multi-line.
  - Rename: the dialog "Rename" is prefilled with the cursor at the end. Changing to the playlist's own name gives
    "Can not change playlist name: playlist with this name already exists".
  - Uniqueness is case-sensitive ("road trip" can sit next to "Road Trip").
  - \ / : * ? " < > | become "0" ("AC/DC: Live?" → "AC0DC0 Live0").
  - Over 255 bytes with ".m3u" → "Can not change playlist name: name is too long".
  [shot L2 b005] [shot L2 b025-b029]
- **PLS-13** A playlist created from the "Select playlist" sheet's + appears at the top of the sheet but **isn't
  selected**; tap it to add. New playlists go to the top of Playlists and aren't opened. Messages: '4 tracks added to
  playlist "P1"', 'Track "X" added to playlist "P1"'.
- **PLS-14** List order (PLS-2, refined):
  - **adding** songs, a **like**, or **undoing a removal** moves the playlist to the top;
  - removing an entry, renaming or un-liking does **not** move it.
- **PLS-15** Duplicates dialog details (PLS-8):
  - "Add" adds a second copy;
  - "Add without duplicates" appears only when some of the songs are new;
  - at most 5 titles are listed, then "…N more";
  - unticking the checkbox turns the check off for later adds (and in Settings).
  [shot L2 b049] [shot L2 b050]
- **PLS-16** "Insert new tracks at the beginning of the playlist" also applies to likes (a new like goes to the top
  of Favorites).
- **PLS-17** The playlist Sorting dialog opens with **no option selected**, and "Ok" stays disabled until you pick one.
  The re-sort is **case-insensitive** with ASCII-only folding (abba tribute next to ABBA Tribute; Émile after Z),
  unlike the library's case-sensitive order, and keeps ties in their previous order. [shot L2 b016] [shot L2 b017]
- **PLS-18** Undo of an entry removal restores it at its old index. Only the last removal is undoable, for ~10–13 s.

## FAV — Favorites

- **FAV-1** ☆ in the header of every song menu (library, queue, playlists) toggles favorite. Its accessibility label is
  "Add to favorites" / "Remove from favorites". [research: not in it]
- **FAV-2** The first like creates an ordinary playlist named "Favorites", with the message 'Track "Aurora" added to
  playlist "Favorites"'. Liked songs are appended to it. [shot fav-after]
  [research §13.5: differs — research's message starts "Song", not "Track"; Favorites not in it]
- **FAV-3** Favorites behaves as a normal playlist:
  - it can be renamed, deleted, sorted and exported;
  - it is ordered among the playlists by last modified;
  - playing it uses "Playlist: Favorites".
  [shot playlists-fav] [research: not in it]
- **FAV-4** Liked songs show ★ after their title in every list. [shot fav-detail] [research: not in it]
- **FAV-5** Liked songs are appended to Favorites in the order they were liked, the first at the top.
- **FAV-6** Un-liking from inside Favorites (☆ in the entry menu) removes the row at once. The message 'Track
  "Afterglow" deleted from playlist "Favorites"' has no Undo or Cancel action. [shot unfav]
- **FAV-7** ★ shows after the title in list and queue rows only. It doesn't appear in the mini-player or panel title,
  or in the "Play queues" panel.
- **FAV-8** A like moves Favorites to the top of Playlists; an un-like doesn't.

## LYR — Lyrics

- **LYR-1** Where: the queue screen's title dropdown → "Lyrics".
  - Lyrics is the page to the **left** of Play queue (Lyrics | [Now playing] | Play queue). Horizontal swipes switch
    pages when the swipe setting is on.
  - Reopening the expanded player shows the last page used.
  - Lyrics toolbar: "Lyrics ▾", with ⋮ = Edit lyrics, Sleep timer, Equalizer.
  [shot L2 11-title-dropdown] [shot L2 13-lyrics-menu]
- **LYR-2** Empty state: "No lyrics for current track", centred, with an "Edit lyrics" text button. [shot L2 12-lyrics-aurora]
- **LYR-3** Source: **only lyrics embedded in the file** (ID3 USLT and its equivalents). A sidecar .lrc next to the song
  is ignored, and .lrc files aren't listed as songs.
- **LYR-4** Display:
  - one centred line per row, with blank lines kept as gaps;
  - LRC time tags are hidden; a malformed tag ("[00:35.00", no "]") shows verbatim.
- **LYR-5** Synced (LRC) lyrics:
  - the current line gets a rounded tinted highlight, with no size or weight change (before the first stamp: see
    LYR-8);
  - **tapping a line seeks there**, keeping the play/pause state;
  - auto-scroll keeps the current line near the vertical middle, follows seeks (also while paused), and re-centres on
    the next line change after a manual scroll.
  - Plain lyrics are static: no highlight, and tapping does nothing.
  [shot L2 36-synced-playing-9s] [shot L2 37-synced-tap-line]
- **LYR-6** Editor "Edit lyrics" (from ⋮, the empty state, or Edit tags › Lyrics):
  - a full-screen, multi-line, centred text field (hint "Lyrics") and a floating "Change" button;
  - **no time-mark tools** (raw LRC is typed by hand);
  - **Back with unsaved edits discards them silently.**
  - Change writes an ID3v2.4 USLT frame (language "eng"), keeps the other frames, and returns. The first write to a
    file asks the system permission "Allow Music Player to modify this audio file?".
  [shot L2 26-edit-lyrics]
- **LYR-7** LRC details:
  - Header tags ("[ar:Artist X]", "[ti:Title Y]") and bracketed untimed lines ("[Chorus]") are shown as plain text
    lines.
  - A line with several time stamps ("[00:03.00][00:12.00]Chorus") appears once per stamp.
  - Lines are **re-sorted by time**; an untimed line stays attached under the timed line above it.
  - "[offset:+2000]" is applied (lines 2 s earlier) and isn't shown.
  - An empty time stamp ("[00:09.00]") shows as a blank gap row.
  [shot lyr-tags] [shot lyr-offset-3s]
- **LYR-8** Before the first time stamp, and inside a gap, the **next** line gets a **faint** tint; the current line
  gets the stronger tint (LYR-5). (Corrects lane 2's "nothing highlighted".) [shot lyr-tags] [shot lyr-tags-7s]
  [shot lyr-gap-11s]
- **LYR-9** Lyrics are read from MP3 (USLT), FLAC/OGG/Opus ("LYRICS") and M4A (©lyr).
- **LYR-10** Editor details:
  - It opens prefilled with the raw text, LRC stamps included.
  - Change with unchanged text just closes, without writing or asking permission.
  - After a save, the Lyrics page updates at once.
  - Whitespace-only lyrics show a **blank page**, not the empty state.
  - Long-pressing a lyrics line does nothing (no copy).
  [shot lyr-editor-prefilled] [shot lyr-whitespace]
- **LYR-11** Enhanced LRC: word time tags ("Alpha <00:03.00>Bravo <00:04.00>Charlie") are hidden, and the highlight
  moves **word by word** ("Alpha" alone at 0:02). Speaker prefixes ("M: Hi there", "F: Yo back") are kept in the text,
  and the line's highlight takes a **different tint** (warm beige instead of blue-grey). [shot lyr-words-3s]
  [shot lyr-words-7s] [research §9.3: confirmed]
- **LYR-12** Word-level LRC tints **only the current word**, with no karaoke fill of the earlier words ("Bravo" alone
  at 0:03). Each speaker prefix has its own tint: "M:" lines warm beige, "F:" lines teal. In a gap left by an empty
  stamp, the faint tint goes to the next **text** line, not the blank row. [shot lyr-words-35] [shot lyr-words-85]
  [shot lyr-gap-11s]

## TAG — Tag editor

- **TAG-1** Track menu › Edit tags → the screen "Edit tags". It has **no Save or Cancel**: every row opens its own small
  dialog, and the value is **written to the file at once** on "Change"/"Add". So there's no discard prompt.
  [shot L2 117-edit-tags-aurora]
- **TAG-2** Rows, in order:
  - "File name" (shown with its extension);
  - "Cover", beside "Title" and "Artist";
  - "Album";
  - "Album artist";
  - "Track number" | "Disc number";
  - "Genres" (chips with ⊗ "Remove genre", plus an "Add genre" chip);
  - "Comment";
  - "Lyrics" (opens LYR-6).
  **There's no Year field** (an existing year is kept but can't be edited), and no composer.
- **TAG-3** Field dialogs ("Change title", "Change artist", …):
  - one text field and Cancel / Change;
  - **Change stays disabled until the text differs**; an **empty value is allowed**;
  - Comment is multi-line;
  - Track and disc numbers accept digits only; a 15+-digit number is silently not saved.
- **TAG-4** Artist, album, album artist and genre fields suggest existing library values (case-insensitive, contains
  match: "Mi" → "Mira Sol", "Mira Sol & Kai Tanaka", "Kai Tanaka feat. Mira Sol"). [shot L2 131-artist-suggest]
- **TAG-5** Genres: "Add genre" → dialog "Add genre" (hint "Genre"; Cancel / Add).
  - Several genres are written as **one string joined with ", "** ("Electronic, Ambient"), and read back split on
    commas (GE-2).
  - ⊗ removes a chip at once, with the snackbar 'Genre "Ambient" was removed' and "Cancel".
  [shot L2 128-remove-genre]
- **TAG-6** Cover → "Change cover": "Pick from gallery" (the system photo picker) or "Remove cover" (instant, no
  confirmation).
  - A picked image is re-encoded as **PNG** ("Cover (front)") and **down-sampled by a whole-number factor
    ⌊min(w, h) ÷ 1000⌋**: a 3000×3000 pick was embedded at 1000×1000, while a 2400×1600 pick stayed at full size (the
    file grew from 83 KB to 345 KB).
  - Thumbnails show it centre-cropped.
  [shot L2 133-cover-menu] [shot cover-set] [research §10.3: confirmed]
- **TAG-7** File name: the dialog shows the name without its extension, which can't be changed. Empty → Change
  disabled.
  - A "/" is **not rejected**: it creates subfolders and moves the file ("04 Aurora/x").
  - ".." becomes a folder named "(invalid)".
  [shot L2 141] [shot L2 142]
- **TAG-8** The first write to a file asks the system "Allow Music Player to modify this audio file?" (Deny/Allow).
  - Deny shows the red inline error "From Android 11 editing and deleting files requires explicit system permission"
    in the field dialog, which stays open.
  - Later edits to the same file don't ask again.
  [shot L2 120-deny]
- **TAG-9** Formats: MP3 (the ID3 version is kept, as are unknown frames and "4/5" track numbers), FLAC, M4A, OGG,
  Opus (cover as METADATA_BLOCK_PICTURE) and WAV are all editable.
  - **When the album is empty**, the Album artist and Track/Disc number rows are hidden, for any format. Clearing the
    Album hides them at once. (The earlier "WAV shows fewer rows" note came from a WAV fixture with no album.)
  - The Album artist row shows the artist when the file has none, but writes nothing unless edited.
  [shot tag-noalbum] [research §10.1: confirmed]
- **TAG-10** Lists update immediately after an edit: titles everywhere; album order re-sorted after a disc/track change.
- **TAG-11** Album › Edit (album row menu or album detail ✎) → "Edit album tags" with only "Name" and "Album artist".
  - A change rewrites **every song of the album**, after one system prompt ("Allow Music Player to modify 6 audio
    files?").
  - Albums are keyed by name plus album artist, so renaming onto an existing album name of another album artist
    doesn't merge (two "Materials").
  [shot L2 153-album-edit] [shot L2 154]
- **TAG-12** Artist detail ✎ "Rename" (the dialog is prefilled; Cancel / Change) rewrites the artist of each of the
  artist's songs.
  - **Renaming onto an existing artist merges silently** ("Nameless Artist" → "Lyricist" gave Lyricist 4 tracks),
    with no warning.
  - The detail screen closes back to Artists.
  [shot L2 161-164]
- **TAG-13** Genre detail ✎ "Rename" works the same way and **merges silently** onto an existing genre ("Arabic" →
  "Electronic": 8 → 9 tracks). [shot L2 165]
- **TAG-14** There's no batch tag edit from a selection. Album, artist and genre renames are the only bulk edits.
- **TAG-15** RTL text in the editor is left-aligned. An Arabic file name wraps badly ("ليل.mp" + "3"; a bidi quirk).
- **TAG-16** Clearing **Album** takes the song out of its album ("Partial Album" 4 → 3 tracks). Clearing **Artist**
  shows "Unknown author" in the editor and in rows.
- **TAG-17** Values are **trimmed** on save ("  Trim Me  " → "Trim Me" in the file).
- **TAG-18** Genres:
  - Tapping a chip opens "Change track genre" to rename that genre on this song.
  - Adding one the song already has fails with "Genre with this name already exists".
  - A name containing "," fails with the raw inline error "Error: ,".
  - The tag is written as "Alpha, Beta".
  [shot genre-comma] [shot genre-chip-tap]
- **TAG-19** **An artist rename also rewrites the album artist** where it equalled the old name. Renaming "Band B" to
  "Band A" therefore merged the two "Greatest Hits" albums into one ("Band A • 2 tracks").
- **TAG-20** **A file-name clash is resolved automatically:** renaming "Track 2" to "Track 1" next to an existing
  "Track 1.mp3" produced "Track 1 (1).mp3", with no message. A renamed file keeps its playlist and queue entries (it
  stayed in Favorites).
- **TAG-21** WAV: a WAV with an album shows every row, including Album artist and Track/Disc (TAG-9). Editing its
  title writes **both** a LIST/INFO chunk (IART, INAM, IPRD, …) and an "id3 " chunk (ID3v2.3) after the audio data.

## FIL — Files and library changes

- **FIL-1** Songs are identified by their path (folder and file name). Moves and renames done outside the app are
  detected through the system media index and followed.
  [research §2.2: confirmed (re-checked; see FIL-7)]
- **FIL-2** A file or folder moved or renamed outside the app keeps its entry. Playlists, favorites and queues are
  unaffected (Music → MusicAway kept all 1,043 songs and "Road Trip" 4 tracks). [research §2.5: confirmed]
- **FIL-3** A file that disappears (deleted by another app, or hidden by .nomedia) is **not removed**.
  - Its rows everywhere (library, playlists, queues) turn grey, with "File not found" in red; title, artist and
    duration are kept.
  - It survives relaunch.
  - Deleting the file of the song that's playing doesn't stop playback: the song plays to its end, is marked right
    away, and then the next song plays.
  [shot file-not-found] [shot playing-deleted]
  [research §2.5: confirmed; a deleted playing file playing to its end not in it]
- **FIL-4** Three indicators: the ⓘ badge on the toolbar's navigation icon; "Missing audio files detected(N)" in the
  drawer header, under the sync status; and a first row in Settings, "ⓘ Missing audio files detected(N)".
  [shot settings-missing] [shot drawer-missing] [research §12.3: confirmed]
- **FIL-5** That row opens "Missing audio files detected" (Close / Remove). Its text, in order:
  - "The Android system reports that these files are no longer available at their original locations. They might
    have been moved, deleted by another app, or are on a disconnected SD card. You can remove these invalid entries
    from your library."
  - "Unavailable tracks (N):", then the first five paths as "• storage/emulated/0/…/file.mp3;", then "See more (N−5)".
  [shot missing-files]
  [research ui §A7: differs — research says "Unavailable songs (N):"; rest matches (5 shown when over 8)]
- **FIL-6** Remove → "Delete missing tracks?", with Cancel / Delete. The text: "This will remove the selected N tracks
  from your library. This may also delete the corresponding files from your cloud storage. This action cannot be
  undone."
  - After Delete, the entries are gone, and so are the indicators.
  - Playlists stay but lose those songs (4 → 0).
  - Queues stay with 0 tracks.
  [shot delete-missing]
  [research §12.3: differs — research: "Delete missing songs?" / "Delete N songs from your library? …"]
- **FIL-7** A missing file that comes back:
  - at the same path (e.g. put back, then a media scan): the old entry recovers, with the error cleared and still in
    playlists and queues;
  - at a different path (here: back in "Music" after the entries had been recorded under "MusicAway"): it's added as
    a new song next to the old "File not found" one.
  [research §12.3: confirmed]
- **FIL-8** Settings › Rescan media storage starts a scan at once (no dialog or progress bar) and ends with the
  snackbar "Scanning completed" (~1 s on this library). It also updates the missing count (FIL-4). (Corrected: the
  first observation missed the snackbar.) [research §2.5: confirmed]
- **FIL-9** Deleting songs (track menu › Delete):
  - First the app's dialog: "Deleting" — 'Delete track "Corrupt"? This action cannot be undone.' — with the checkbox
    "Don't show application confirm delete dialog", and Cancel / Delete.
  - Then **the system's own prompt**, "Allow Music Player to delete this audio file?" (Deny/Allow).
  - Afterwards the row is gone, with 'Track "Corrupt" deleted' and **no undo**.
  - Several at once: "Delete 2 tracks? This action cannot be undone." / "Allow Music Player to delete 2 audio files?".
  - If denied, nothing happens and selection mode stays.
  [shot L2 181-187]
- **FIL-10** Deleted songs leave every playlist and **every queue** (Favorites 1 → 0; "Search: aurora" 12 → 11). The
  playlists list re-sorts, because the modified one moves to the top.
- **FIL-11** Ticking the dialog's checkbox turns the Settings option on, even if the deletion is then denied. With the
  option on, the dialog **still appeared**, just without the checkbox (it didn't skip the dialog in this build).
- **FIL-12** A tag edit made outside the app (newer modification time, then a media scan) is picked up **live**:
  the row changed within ~3 s, even with the album open. When every tag was stripped outside, the title and artist
  stayed (the system index still had them), but album and genre were cleared, so the song left its album.
  [shot L2 b002] [shot L2 b003]
- **FIL-13** **Hide removes the folder's songs from every playlist and queue for good.**
  - The snackbar's Cancel, or ⊗ in Excluded folders, brings the folder back, but **not** the memberships: the songs
    return as new entries.
  - A queue emptied this way stays listed with "0 tracks", and playback switches to another queue ("No current
    track" if none).
  - When the hidden folder was its parent's only child, no snackbar or undo appears at all.
  [shot L2 b009] [shot L2 b063]
- **FIL-14** The same holds for filter changes. Raising the minimum duration, or removing an extension, asks first
  ("This will remove N tracks …"), then **deletes** those songs (not "missing"), which drops them from playlists and
  queues; an album left empty disappears. Lowering the minimum or "Restore default" brings the files back as new
  entries, with the memberships still lost. [shot L2 b020] [shot L2 b052]
- **FIL-15** The extension list matches case-insensitively ("UPPER.MP3" listed). Files with other extensions are not
  listed even though the system indexes them as audio (.aiff, .amr, .mid).
- **FIL-16** Missing-files details (FIL-4…6):
  - the drawer line is tappable and opens the dialog;
  - with **8 or fewer** missing files, all paths are listed; with more, the first 5 plus "See more (N)", which expands
    in place;
  - the confirmation text also appeared **without** the cloud-storage sentence ("This will remove the selected 9
    tracks from your library. This action cannot be undone.");
  - after Delete, **empty artists, albums and genres stay listed** ("0 tracks", "1 album", "… • 0 tracks"), while empty
    folders vanish;
  - a NOT_FOUND during playback marks the song missing at once (badge; current, paused at 00:00).
  [shot L2 b037-b040]
- **FIL-17** The "Don't show application confirm delete dialog" option skipped the app's dialog in this session (only
  the system prompt appeared). An earlier session saw the dialog still shown, so it's inconsistent (FIL-11).
  [shot L2 b044]

## SET — Settings

- **SET-1** Settings root:
  - Display, Library, Player, Headset, Theme;
  - then "Rescan media storage" with the explanation "Usually all changes with files on the device will appear
    automatically. But on some devices or system builds it won't work. This button runs files scan manually." Tapping
    it scans at once (no dialog), then shows "Scanning completed".
  - When files are missing, a first row "ⓘ Missing audio files detected(N)" appears (FIL-4).
  - Section pages title themselves "Settings" with the section as subtitle.
- **SET-2** Display:
  - "Language" opens the **system** per-app language screen.
  - Interface:
    - "Show “Now playing” screen": off;
    - "Enable swipe gesture for switching between lyrics, “Now playing”, and play queue screens": on (off → swipes do
      nothing; the title dropdown still works).
  - Tracks:
    - "Display track file name instead of title": off. On → every title becomes the file name **with its extension**
      ("Synced Lyrics.mp3") in lists, the queue, the panel and the mini player.
    - "Configure track details" (SET-3).
  - Covers:
    - "Show covers": on (off → placeholders everywhere, and the two below show unchecked and disabled);
    - "Show covers in notification": on;
    - "Show covers on lock screen and on android auto": on.
  [shot L2 92-filename-queue]
- **SET-3** "Configure track details" / "Album, comment, and genres in lists" opens a dialog:
  - a **live preview row** (▶, "Title", "Artist • 04:05", ⋮);
  - switches Album / Comment / Genres, all **off**;
  - Reset / Close; changes apply at once.
  Effects on the rows:
  - Album on → the second line reads "Artist • Album • mm:ss";
  - Comment on → an extra line with the comment;
  - Genres on → an extra line with the genres.
  These apply to song rows in lists and the queue. [shot trackdetails] [shot L2 93-96-td]
- **SET-4** Library:
  - "Excluded folders": a list of full paths, each with ⊗ "Remove excluded folder" (snackbar "Excluded folder removed" +
    Cancel). The empty state is "Folders excluded from scanning will appear here". There's **no add button**: folders
    are excluded only by Hide (FD-6).
  - "Don't show application confirm delete dialog": off.
  - "Exclude tracks from scanning" / "With duration less than 10 seconds": a 0…120 s wheel (wraps), Cancel / Ok.
    - Lowering it applies silently: the 3 s and 8 s songs appeared.
    - Raising it asks first: "Confirmation" / "This will remove 3 tracks from your library and may delete the
      corresponding files from your cloud storage. Continue?" (Cancel / Continue).
  - "Allowed file extensions" (the default list) opens an editable comma list, with the helper "Extensions are
    separated by the symbol ','" and the buttons Restore default / Cancel / Change.
    - Entries are normalized: dots added, lowercased, trimmed.
    - Removing one asks "This will remove N tracks …". An **empty list is accepted**, and offers to remove every song.
    - Adding only: no confirmation.
  - Playlists: "Insert new tracks at the beginning of the playlist" off (on → added songs go to the top); "Check
    playlist for duplicates before adding new tracks" on (PLS-8).
  [shot L2 98-104] [shot L2 110-excluded]
- **SET-5** Player › System interaction, all checkboxes **on**:
  - "Decrease volume when notification is received";
  - "Pause on calling, music/video playing, etc." (SYS-5);
  - "Pause when volume level reaches zero";
  - "Pause on audio output device disconnect".
- **SET-6** Player › Sound processing:
  - "Skip silence" / "Automatically skip silent parts longer than 2.0s": off; the 2.0 s is fixed.
  - "Sound balance" / "Left: 100%, Right: 100%" → one centred slider under "100%" / "100%" labels, with Reset (also
    closes) and Ok. **Moving the thumb right lowers the right channel**: far right = Left 100% / Right 0%. The summary
    updates ("Left: 100%, Right: 37%").
  - "Equalizer" (EQZ).
  [shot L2 73-74-balance]
- **SET-7** Player › Advanced:
  - "Prevent player notification from auto-closing after pause" / "For at least 0 minutes": a 0…15 wheel.
  - "Enabled media players" / "Google exo player, Android media player": a reorderable priority list (≡) with a switch
    each. The last enabled one can't be switched off. Reset / Close / Apply.
- **SET-8** Headset, all **off**:
  - "Start playing when bluetooth device is connected" / "With 1.5s delay", plus a ⏱ button for a 0.1-s-step delay
    picker;
  - "Ignore 'Play' commands for 3 seconds after a Bluetooth device connects" / "May prevent unexpected playback when
    connecting";
  - "Treat any unrecognized media event as a play/pause command" / "May cause unexpected play/pause".
  [shot L2 78-headset]
- **SET-9** Theme:
  - two rows of 9 colour cards, unlabelled: light, and dark (dark grey, AMOLED black, mid grey). The default is the
    first light card;
  - "Auto night mode": on;
  - "Follow system theme": on (dynamic wallpaper colours);
  - "Covers shape": rounded square (default) or circle, applied to all covers including the big Now playing cover;
  - changes apply instantly (the activity is recreated).
  [shot L2 83-follow-off] [shot L2 87-circle-covers]
- **SET-10** Adding "txt" to Allowed file extensions is accepted without confirmation, and appears in the summary, but a
  .txt file in the library folder is still **not listed**. Only files the system indexes as audio are considered, so
  the list is a filter, not a way to add file types. Restored to default afterwards.

## SYS — System integration (mapping for the Mac in the gap matrix)

- **SYS-1** The player notification:
  - MediaStyle, showing title and artist;
  - actions Previous, Play/Pause, Next;
  - it stays put while playing. [research §12.6: confirmed; research's Shuffle and Repeat actions correspond to SYS-2]
- **SYS-2** Media session custom actions shown by the system: "Play once" (the repeat mode), "Shuffle mode",
  "Rewind", "Fast forward".
  [research §12.6: differs — research's notification has Shuffle and cycling Repeat, no Rewind/Fast forward]
- **SYS-3** Import and export go through the system document and folder pickers (PLS-9, PLS-11).
  [research ui §A4.9: confirmed]

- **SYS-4** *(Android only)* Playlist files the system media index knows about (.m3u/.m3u8) are imported **once per
  install**: after a data reset, the fixture's "Road Trip.m3u8" showed up as a playlist. One added later did not
  appear. [research §8.6: confirmed]
- **SYS-5** An incoming call (emulator gsm call) pauses playback while it rings. When the call ends, playback resumes
  by itself.
- **SYS-6** Headset hook button: one press = play/pause; two quick presses = next track. `not reproduced:` three
  presses (an adb key sequence isn't a reliable triple press).
- **SYS-7** What the app registers with the system (`dumpsys package`):
  - 3 home-screen widget providers;
  - "Open with" for audio types;
  - voice "play …" (MEDIA_PLAY_FROM_SEARCH);
  - a media browser service (Android Auto);
  - media-button and Bluetooth-connect receivers (the auto-play-on-connect setting);
  - a boot receiver.
  It does **not** offer itself as a share target.
- **SYS-8** **Open with** (an audio file opened from another app) shows a **separate compact player sheet** over the
  app. It has:
  - the cover, title and artist;
  - a seek bar with elapsed and total time;
  - a volume chip and a speed chip;
  - ⏪, ▶/❚❚ and ⏩;
  - its own repeat button;
  - the checkbox "**Keep playing after window closing**", checked by default.
  The main queue is untouched. Closing the sheet keeps the file playing, while the main app still shows its own
  queue's song. Pressing ▶ in the main app goes back to the queue, and the external file stops. [shot open-with]
  [research §12.5: confirmed]
- **SYS-9** `not reproduced:` Open with on two files at once. adb's VIEW carries one file, and the Files app's
  multi-select "Open with" wasn't tried.
- **SYS-10** The media keys don't toggle:
  - PAUSE twice stays paused;
  - STOP stops and **resets the position to 0**, and STOP twice stays stopped;
  - PLAY after a stop starts from 0.
- **SYS-11** Transient audio-focus loss (another app's short audio preview) pauses playback, which resumes by itself
  afterwards. `not reproduced:` permanent focus loss, and output-device disconnect (no device emulation; the
  broadcast is protected).

## PER — Persistence across relaunch (force-stop, then launch)

- **PER-1** Restored:
  - the screen (NAV-8);
  - the active queue, its current song and position (00:06);
  - the repeat mode;
  - each queue's shuffle;
  - the queues list with access times;
  - playlists and favorites.
  Playback is not resumed automatically.
  [research §4.8: confirmed; the queues list not in it (shuffle is global there, PM-7)]
- **PER-2** Not restored: a running sleep timer, which is gone after relaunch. [research §7: confirmed]
- **PER-3** The sleep-timer dialog's last duration and the "Play last track to the end" switch are remembered.
  [research §7: confirmed; the switch not in it (its stored flag has no UI)]
- **PER-4** The sort of each list persists (Albums By name A–Z kept), and so do the playback speed (1.03x kept) and
  the repeat mode.
- **PER-5** Not restored:
  - the scroll position (lists open at the top);
  - search text;
  - the "Play queues" panel, which is closed after relaunch;
  - a running sleep timer (PER-2).
- **PER-6** Also restored after relaunch (lane 2): the EQ band values and mode, and the last player page (Lyrics / Now
  playing / Play queue).
- **PER-7** An open detail screen (album "Desert Bloom") is restored after a force-stop and relaunch.
- **PER-8** Restored after a force-stop: an open artist detail ("Band A"), an open genre detail ("Jazz"), and a folder
  three levels deep. Back then goes up one level, because the navigation stack is rebuilt.
- **PER-9** Scroll position is **kept while the app runs**: across Library tab switches, coming back from a detail
  screen, and even an activity restart. It's lost only after a force-stop (PER-5).

## EDG — Edge cases and stress

- **EDG-1** Ten rapid ⏭ taps are all applied in order, without a crash or a skipped tap. [research: not in it]
- **EDG-2** The sleep timer at the end of the queue: playback stops as usual (PM-2) while the timer stays set and
  frozen (SLP-4). [research §7: confirmed]
- **EDG-3** Deleting the playing file → FIL-3. Deleting a queued file → marked "File not found" and skipped when
  reached. [research §4.9: confirmed]
- **EDG-4** The library's 1,000+ songs: lists, the queue (1,043 songs) and the "Play queues" panel stay responsive. No
  pagination or loading states were seen. [research: not in it]
- **EDG-5** Undo after navigation: the "Queue item removed" snackbar survives collapsing and reopening the queue panel
  within its lifetime (~4–5 s). After that, the removal is final.
  [research §4.7: confirmed; survival across navigation not in it]
- **EDG-6** Hebrew and Arabic names are left-aligned like every other row, with no right alignment. CJK, Devanagari
  and Hangul render normally. [shot rtl-artists]

## ABT — About, help, misc

- **ABT-1** About:
  - the toolbar shows "Music Player" / "Version 1.1.1(Build 240)";
  - a checkbox "Show error report dialog on application start after app crashes", plus a log section ("Some non-fatal
    errors occurred and info about them recorded into log file. … Current log file size: 1 kB") with Delete file /
    View file / Send file;
  - then help prose: "What is this app?", "Is this app completely free?", "Does this app collect analytics or data?"
    (privacy link), "Translations" (Crowdin), "Source code", "Patch notes" (an external web page);
  - FAQ: "Where is the big album cover screen typical for music players?" (→ enable Now playing), "Where are the
    repeat/shuffle buttons?" ("The bottom player panel can be expanded by a click or a swipe gesture."), "Music pauses
    by itself for no apparent reason" (→ the audio-focus setting).
  [shot L2 19-20-about]
- **ABT-2** The drawer header (cloud sync, out of scope) shows "No connected cloud storages" with a disabled "Run sync"
  button. Tapping the header opens Cloud storages: "This is an early version of cloud sync", "About sync", and
  "Available storages: Dropbox, Google Drive (Premium)". Recorded for completeness only; dropped by the user.
