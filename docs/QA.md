# Manual QA script

End-to-end check of every feature before a release. Each step has an expected result; anything else is a bug
(note the step number). Takes about 40–50 minutes.

## Setup

1. `scripts/make-fixtures.sh` (writes `/private/tmp/SimpleMusicPlayerFixtures`: 25 fictional songs in mp3, m4a,
   flac and wav, plus covers, lyrics, a multi-disc album, a compilation, untagged files and `notes.txt`).
2. Build, then launch with a throwaway library and state:
   `"…/Simple Music Player.app/Contents/MacOS/Simple Music Player" -SMPInMemoryDatabase YES -SMPEphemeralDefaults YES -SMPLibraryFolder /private/tmp/SimpleMusicPlayerFixtures -ApplePersistenceIgnoreState YES`
3. Use headphones or low volume; several steps need to hear audio.

## Library and navigation

1. **First launch.** Wait for the scan.
   *Expected:* Songs lists 25 songs (not `notes.txt`); the sidebar status row disappears when scanning ends; nothing autoplays; the player bar reads "Not Playing" with all transport disabled.
2. **Untagged files.** In Songs, find "voice memo 2024-03-02" and "untitled jam".
   *Expected:* shown by file name, artist "Unknown Artist".
3. **Sorting and search.** Click the Title column header twice, then type `été` in the search field.
   *Expected:* ascending, then descending sort; the search finds "Été Indien" (also when typing `ete`); clearing the field restores all songs.
4. **Albums.** Press ⌘3, open "Desert Bloom".
   *Expected:* grid with covers; the album shows Disc 1 and Disc 2 sections in track order; "Summer Mix" is under "Various Artists".
5. **Artists / Genres.** ⌘2, select "Glass Harbor"; ⌘4, select "Latin".
   *Expected:* artist detail lists its songs and the "Tidal" album; "Cactus Flower" appears under both Jazz and Latin.
6. **Folders.** ⌘5, open "Mira Solano › Desert Bloom › Disc 2".
   *Expected:* folders before songs; Back returns to the parent; right-click a song: the menu has no "Show in Folders".

## Playback

7. **Play.** Double-click "Morning Light" in Songs.
   *Expected:* plays from 0:00; the bar shows its artwork, "Morning Light", "Aurora Fields — Northern Lights"; the elapsed time advances; Play becomes Pause.
8. **Transport.** Space (pause), Space (play), → (next), ← within 15 s (previous song), wait > 15 s then ← (restarts the song).
   *Expected:* as described; Space doesn't trigger while typing in a search field.
9. **Seek.** Drag the seek slider to the middle and release; press ⌥⌘→ and ⌥⌘←; click the total time.
   *Expected:* audio jumps on release (not while dragging); ±10 s skips; the label toggles to "-m:ss" remaining and stays that way after relaunching.
10. **Gapless.** Play "Mirage", seek to ~3 s before its end, and listen into "Sandglass".
    *Expected:* no gap or click between the tracks; the bar switches to "Sandglass" as it starts.
11. **Repeat / shuffle.** Click Repeat three times; right-click it and choose "Stop After Each Song"; toggle Shuffle.
    *Expected:* Off → All (accent) → One (`repeat.1`) → Off; Stop After Each Song shows `arrow.right.to.line` and stops at the end of every song, staying on that song at 0:00 (it stays on until changed); Shuffle turns accent and the queue reorders.
12. **Speed.** Click "1.00×", drag to 1.50×, press −/+ (hold to repeat), then Reset.
    *Expected:* tempo changes with pitch preserved; the button shows "1.50×" in accent; Reset returns to 1.00× (secondary). Pause and resume at 1.50×: playback continues and moves on to the next song at the end.
13. **Volume.** Drag the volume slider, press ↑/↓, click the speaker icon twice.
    *Expected:* the icon reflects the level; the speaker mutes (slash icon) and unmutes to the previous level.
14. **Unplayable file.** Rename one fixture mp3 to `.mp3.bak` in Finder while it is queued after the current song, then let playback reach it. Then double-click its queue row. Then drag it to the end of the queue and double-click it again.
    *Expected:* it is skipped, the queue row shows a yellow warning and the next song plays; no crash. Double-clicked, it is skipped the same way and the song after it plays, with no dialog. As the last song, it stays current with playback stopped and its error in red under the title in the player bar (no wrap to the first song); Play tries it again.

## Queue

15. **Queue view.** Press ⌥⌘U.
    *Expected:* inspector shows "Play Queue", "N songs · duration"; the current row is tinted with a speaker glyph and scrolled into view.
16. **Edit the queue.** Drag a row to a new position; select a row and press ⌫; press ⌘Z, then ⇧⌘Z; drag a song from Songs into the queue.
    *Expected:* order changes; removal is undone and redone ("Undo Remove from Queue"); the dropped song lands where it was dropped.
17. **Play next / add.** Right-click songs in Songs: "Play Next", then "Add to Queue".
    *Expected:* inserted right after the current song / appended at the end.
18. **Clear and save.** Queue `…` › "Save as Playlist…", then "Clear Queue", then ⌘Z.
    *Expected:* a new playlist with the queue's songs starts renaming in the sidebar; the queue empties ("Queue Is Empty") and comes back on undo.

## Lyrics

19. **Synced lyrics.** Play "Morning Light", press ⌥⌘L.
    *Expected:* lines highlight in time and follow at ~40 % from the top; `[ti:]`/`[ar:]` tags are not shown; clicking "Every shadow softly fading" seeks to 0:16.
20. **Plain lyrics.** Play "Paper Boats".
    *Expected:* plain selectable text, no highlight. A song without lyrics shows "No Lyrics" with "Add Lyrics…" (opens Get Info on the Lyrics tab).

## Loops (A-B repeat)

21. **Create.** Play "Snowfield" from 0:00. At ~0:05 press ⌥⌘[; at ~0:10 press ⌥⌘].
    *Expected:* a loop is created and plays from its start; the subtitle reads "· 1 of 3"; the seek bar shows its band; the Loops panel opens with the loop selected.
22. **Repeats and pauses.** In the loop editor set Plays to 2 and the pause to 2 s; listen.
    *Expected:* the section plays twice with 2 s of silence between ("again in 2 sec" counts down), then the next song plays, as the panel's footer says ("After the last loop, the next song plays.").
23. **Forever and toggle.** Set Plays to ∞, then turn Loops off (⌃⌘L) and on again.
    *Expected:* "· n of ∞"; with Loops off the song plays normally from the current position; turning them on jumps back into the loop.
24. **Second loop and navigation.** Add another loop with "+" later in the song; press ⇧⌘→ and ⇧⌘←.
    *Expected:* loops are listed in time order; ⇧⌘→ jumps to the next loop at play 1; ⇧⌘← restarts / goes back. Seeking before a loop plays through to it ("Next: … at m:ss").
25. **Delete and undo; persistence.** Delete a loop, press ⌘Z; quit and relaunch with the same library.
    *Expected:* the loop returns with identical values. (Persistence needs a non-ephemeral run.)

## Playlists

26. **Create and add.** ⌘N, name it "Road Trip"; drag 3 songs onto it in the sidebar; right-click a song › Add to Playlist › Road Trip. Then add one of those songs again (Settings › General › "Warn before adding duplicate songs" is on by default).
    *Expected:* the playlist shows 4 songs; the second add shows the duplicates alert ("Add Anyway" / "Skip Duplicates" / "Cancel").
27. **Edit.** In "Road Trip", drag to reorder, press ⌫ on a song, then ⌘Z.
    *Expected:* order persists; removal undoes.
28. **Export / import.** File › Export Playlist… then File › Import Playlist… with the exported file.
    *Expected:* an `.m3u8` is written; importing a same-named playlist offers Replace / Keep Both; the imported playlist has the same songs.
29. **Delete.** Right-click the playlist › Delete Playlist….
    *Expected:* confirmation "Delete the playlist “Road Trip”?"; the songs stay in the library.

## Get Info and batch edits

30. **Single song.** Select "Lighthouse", ⌘I; change the title, set a new artwork image, edit lyrics; Save.
    *Expected:* the table, player bar, queue and album tile show the new title and artwork; the File tab shows format, bit rate, sample rate and path.
31. **Batch edits.** Right-click the "Tidal" album › Edit Album Info…; right-click artist "Night Owls" › Rename Artist…; right-click genre "Ambient" › Rename Genre….
    *Expected:* every affected song is updated; the album and artist lists regroup; a summary reports any file that couldn't be written.

## Equalizer

32. **EQ.** ⌥⌘E. Choose preset "Rock", drag the 64 Hz band, double-click a band, move Balance fully left, double-click Balance.
    *Expected:* audible change with "Rock"; dragging switches the preset to "Custom" and turns On; double-click resets a band to 0 dB and centres balance; the right channel goes silent at full left; settings survive relaunch.

## Sleep timer

33. **Timer.** While playing, choose Controls › Sleep Timer › 15 Minutes. Click the "⏲ 15:00" chip › "Change…" (or Controls › Sleep Timer › Custom…), set 0 hr 1 min, Start.
    *Expected:* the chip shows "Playback stops in", "Turn Off" and "Change…"; after the change it counts down from 1:00, only while playing (pause freezes it); at zero playback pauses and the chip disappears; the menu then shows "Off" checked.

## Settings and missing files

34. **Settings.** ⌘, › General: turn "Show artwork in song lists" off; Library: raise "minimum song duration" above 30 s.
    *Expected:* thumbnails disappear from tables and the queue; songs shorter than the minimum disappear right away (nothing is deleted); lowering it again brings them back.
35. **Missing files.** Move "Polar Drift.mp3" out of the library folder in Finder.
    *Expected:* after a few seconds the sidebar status row shows 1 missing file; "Review…" opens Missing Files listing it. Move the file back: it reappears with its playlists intact. (Repeat and choose "Remove from Library…" to delete it from the library after confirming.)
36. **Headphones.** With "Pause when headphones are disconnected" on, play through headphones, then unplug them / disconnect Bluetooth. Repeat with AirPods while a display or USB speaker is connected.
    *Expected:* playback pauses in both cases (whatever device takes over); with the setting off it continues. Switching from speakers to headphones keeps playing.

## Media keys and Now Playing

37. **Now Playing.** Play a song, open Control Center › Now Playing (or the menu bar widget).
    *Expected:* title, artist, album, artwork and a progressing elapsed time; scrubbing there seeks the app.
38. **Media keys.** Press the keyboard's play/pause, next and previous keys (or AirPods/headset buttons).
    *Expected:* they control the app even when it isn't frontmost; after a seek or speed change Now Playing's time stays in sync.

## Parity additions (docs/review/android-parity.md)

39. **Stop After Current Song.** While a song plays, choose Controls › Stop After Current Song (also in the Dock menu).
    *Expected:* the player-bar chip shows "⏹ m:ss" (time left in the song); at the end playback stops on the *same* song at 0:00 (also on the last song of the queue) and the chip disappears; Play plays it again. "Turn Off" in the chip's popover cancels it.
40. **Finish Current Song.** Controls › Sleep Timer › check "Finish Current Song" (also a checkbox in Custom…), start a 1-minute timer.
    *Expected:* at zero the current song keeps playing (the chip switches to "⏹ m:ss") and playback stops when it ends, on that song at 0:00. With a loop set to repeat forever, the timer pauses at zero instead.
41. **⌘I on the selection.** Play "Morning Light", click "Polar Drift" in Songs, press ⌘I; then ⇧⌘R.
    *Expected:* Get Info opens for Polar Drift (not the playing song); Finder reveals Polar Drift.
42. **Exclude and undo.** Folders › right-click a folder › Exclude from Library, then ⌘Z.
    *Expected:* its songs disappear, then come back right away (no relaunch), with their playlists and loops.
43. **Sort with hidden songs.** Put songs from two folders in a playlist, exclude one folder, Sort Playlist By › Title, then include the folder again (Settings › Library › Excluded Folders "−").
    *Expected:* the hidden songs are still in the playlist afterwards (after the sorted ones).
44. **Artwork formats.** Get Info › Artwork: paste a screenshot (TIFF) or drop a HEIC/GIF, OK.
    *Expected:* saves; the cover shows everywhere; large pictures are stored at most 1400 px.
45. **Open With.** With a queue playing, open two library songs from Finder (Open With › Simple Music Player). Copy "01 Insomnia.mp3" and "03 Afterglow.mp3" (Night Owls) to the Desktop and open them with a library song between them, in one go: `open -a "…/Simple Music Player.app" ~/Desktop/"01 Insomnia.mp3" "/private/tmp/SimpleMusicPlayerFixtures/Aurora Fields/Northern Lights (2019)/02 Polar Drift.mp3" ~/Desktop/"03 Afterglow.mp3"`. Press Next, choose Controls › Repeat › One and drag the seek slider near the end; then choose Repeat › Off and press Next until the queue's song comes back. Finally select both Desktop files in Finder, Open With › Simple Music Player, and let the last one end.
    *Expected:* the library songs are inserted after the current song in Finder's order and the first plays; the rest of the queue is kept. The three files play in that order, the player bar reading "From Finder · 1 of 3 · Night Owls", then "From Finder · 2 of 3 · Aurora Fields" for Polar Drift; the Queue inspector doesn't change. Repeat One plays the same file again at its end. Next on the last file brings the queue's song back, still playing. The Finder selection plays both Desktop files; after the last one ends, the queue's song is back, paused where it was.
46. **Rename the file.** Get Info › File: change the name (the extension stays), OK. Try a name that already exists, and one with "/".
    *Expected:* the file is renamed in Finder; the song keeps its playlists and loops; the clashes show an alert. (Needs a writable library, not the read-only fixtures.)
47. **Autocomplete and merge.** Get Info › Details: type "Mi" in Artist; then Rename Artist… "Night Owls" to "Glass Harbor".
    *Expected:* library names are suggested; the rename sheet says "Songs will be combined with “Glass Harbor”." and the button reads Merge; afterwards one artist remains.
48. **Queues: play from lists.** Double-click "Morning Light" in Songs; open the album "Desert Bloom" and press Play; click Show All Queues (the list button beside "…") in the Queue panel's header. Then switch back to "Desert Bloom", right-click a song › Play Next, and press Play on the album's page again.
    *Expected:* two queues, "Desert Bloom" (speaker glyph) and "Songs", each with its song count and length. Double-click "Songs": it resumes where it was. Playing "Desert Bloom" again from its page switches back to that queue instead of making a new one. After Play Next its header says "· Edited", and Play on the page leaves it as it is and starts a new "Desert Bloom" queue. A song's menu › "Play" plays just that song in the list's queue: on an album page while the album plays, the album's queue becomes that one song, and the album's Play refills it (Android QM-15).
49. **Queues: delete, merge, undo.** In the queue list, select a queue and press ⌫, then ⌘Z; select two queues (⌘-click) › Merge Queues; drag one queue onto another.
    *Expected:* deleting the playing queue stops playback and selects the most recent queue; undo restores it exactly; a merge keeps the first-selected queue (its name, current song and position) and appends the other songs without duplicates; every edit undoes.
50. **Playlist backup.** (Non-ephemeral run.) Quit, move `Library.sqlite` out of `~/Library/Containers/dev.simplemusicplayer.mac/Data/Library/Application Support/dev.simplemusicplayer.mac/`, relaunch and wait for the scan.
    *Expected:* every playlist comes back from the `Playlists` folder next to the database, with its songs.

## YouTube downloads (docs/design/youtube-download.md)

51. **First use.** Settings › Downloads shows "Not set up". ⇧⌘D, paste `https://youtu.be/dQw4w9WgXcQ?si=test`, Continue.
    *Expected:* "Set Up YouTube Downloads" with the size; Set Up shows progress (about 40 MB) and Cancel; afterwards
    "Getting info…" and the review step. Settings › Downloads then shows the yt-dlp and QuickJS versions.
52. **Review and save.** Check the inferred fields (Title "Never Gonna Give You Up", Artist "Rick Astley"), the source
    line (original title, channel, duration, "AAC … kbps", size, Open on YouTube) and the artwork; change the year;
    pick a folder in Save to; Download.
    *Expected:* the sheet closes at once; a Downloads row appears in the sidebar with progress, then "Saved to …";
    the song appears in Songs with the edited year and artwork; Get Info edits round-trip.
53. **YouTube Music and albums.** Download a music.youtube.com song link, then an album link
    (`https://music.youtube.com/browse/MPREb_dcYZhAh5urI`); uncheck one song.
    *Expected:* the song has album and year from YouTube Music and square album art; the album shows the checklist,
    album fields and artwork; tracks get their album positions as track numbers.
54. **Entry points.** Copy a YouTube link in Safari; in the app click a song row (no text field focused) and press ⌘V;
    then drag a link from Safari onto the window; also try the toolbar's Download button.
    *Expected:* each opens the sheet prefilled. ⌘V in the search field still pastes text. The sheet never reads the
    pasteboard by itself: "Paste Link" only appears when a link is on the pasteboard.
55. **Errors.** Try `https://www.youtube.com/watch?v=aaaaaaaaaaa`, `https://www.youtube.com/@apple` and a download
    into a folder you delete before it finishes.
    *Expected:* "Video Unavailable"; "This Isn't a YouTube Link"; "Folder Unavailable" with Choose Folder…. Show
    Details lists the URL, versions, arguments and output; Copy Details copies it. No raw "ERROR: [youtube]" headline.
56. **Cancel and quit.** Start a playlist download, cancel one row, then quit (⌘Q) with downloads running.
    *Expected:* the row shows "Cancelled" (not an error); quitting asks "Cancel N downloads and quit?"; afterwards
    `pgrep -fl 'yt-dlp|qjs'` prints nothing and no temporary files are left in the destination folder.
57. **Remove components.** Settings › Downloads › Remove Downloader Components….
    *Expected:* confirmation; the size goes to 0 and the next download offers Set Up again.

## Loop editor (docs/design/loop-waveform-editor.md)

58. **Make a loop by dragging.** Play a song, show Loops (⌥⌘O). Drag across the waveform, then click Add Loop.
    *Expected:* the waveform loads progressively (no spinner-only wait); the draft shows a dashed outline and Add Loop
    (red outline and a disabled button under half a second); the new loop plays at once and appears in the list.
59. **Trackpad.** On a real trackpad: pinch over the waveform, scroll sideways (with momentum, past both ends), double-tap
    with two fingers, ⌘-scroll with the trackpad and with a mouse wheel; scroll vertically over the waveform.
    *Expected:* pinch keeps the time under the pointer in place; the view rubber-bands at the ends; smart zoom toggles fit
    and the previous zoom; ⌘-scroll zooms; plain vertical scrolling scrolls the list, never zooms.
60. **Edit and follow.** Drag a loop's edges and body, then ⌘Z; with a loop playing zoomed in, pan away, then click Follow.
    *Expected:* one undo step per drag; the view holds still while a loop that fits repeats, pages for long loops, stops
    following when you pan and comes back with Follow.
61. **Edit Loops… window.** Loops › Edit Loops…, make a loop there, close and reopen the window.
    *Expected:* the panel shows the loop at once; the window reopens with the same size; the main window stays usable.
62. **Formats, long files, appearance.** Add `/private/tmp/SimpleMusicPlayerWaveformFixtures`
    (`scripts/make-waveform-fixtures.sh`) as a library folder: open each five.* song, sixty.m4a, damaged.m4a and
    not-audio.mp3; try Dark Mode, Increase Contrast, Reduce Motion, VoiceOver (VO-→ through the loops; VO-↑/↓ on an edge)
    and the keys (A, B, ←/→ with ⌥/⇧, ⇥, Return, ⌫, F, Esc).
    *Expected:* every format draws (the 60-minute song stays smooth at full zoom); the damaged file shows its waveform up
    to the damage and a message, and editing still works; Activity Monitor shows ~0% CPU while paused with the editor open.

## Now Playing, folders, row states, the Song menu, updates and reopening (v1.1.0)

63. **Now Playing.** Play "Morning Light" and press ⌥⌘P. Click the artwork twice, click the heart, then open Sleep
    Timer, the Equalizer and the song menu from the tab's buttons.
    *Expected:* the tab shows the artwork, title and artist; the artwork click pauses, then plays; the heart matches the
    player bar's; each button opens its popover, window or menu. ⌥⌘P again hides the inspector.
64. **Folders play what you see.** ⌘5, open "Mira Solano", sort by Title descending, then press Play in the toolbar;
    right-click a subfolder › Play Next.
    *Expected:* songs play in the order shown, and Play Next queues the subfolder in that order too.
65. **Unreadable files.** Add `/private/tmp/SimpleMusicPlayerFixtures/.rowstates` as a library folder (type the path
    with ⇧⌘G in the Open panel; it holds `broken.mp3` and `lone song.mp3`).
    *Expected:* `broken.mp3` is listed, dimmed, as "Unreadable file", next to the playable song.

66. **Song menu.** Select two songs in Songs and open the Song menu: Play Next, then Add to Queue; select one and use
    Get Info and Show in Finder from it; then deselect (click below the last row) and open the menu again.
    *Expected:* the songs are queued next and last; Get Info and Finder act on the selection; with nothing selected the
    items are disabled.

67. **Check for Updates.** Simple Music Player › Check for Updates…; then Settings › General › Updates.
    *Expected:* "Checking for Updates…", then the answer from GitHub: "You're up to date." on the latest release, or the
    update window (what's new; Download opens the release's DMG; Skip This Version; Remind Me Later). Offline: "Couldn't
    check for updates." with a reason. Settings shows both toggles (automatic on, pre-releases off), Check Now and "Last
    checked". (In test runs, launched with `-SMPEphemeralDefaults`, the automatic check never runs.)

68. **Reopen where you left off.** (Non-ephemeral run.) Open Albums › "Desert Bloom", quit and relaunch.
    *Expected:* the app opens on Albums with "Desert Bloom" open, once the library has loaded. Clicking another section
    while it loads wins over the reopen.

## Stability spot checks (any step)

- Rapidly double-click songs, skip, seek and toggle Loops for 30 seconds: no crash, no stuck "playing" without sound.
- Resize the window down to its minimum with the inspector open on each tab: no layout jitter or crash.
- Quit and relaunch: the previous queue, position (paused), shuffle, repeat, speed, volume and EQ are restored; nothing autoplays.
