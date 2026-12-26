# Manual QA script

End-to-end check of every feature before a release. Each step has an expected result; anything else is a bug
(note the step number). Takes about 30–40 minutes.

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
    *Expected:* Off → All (accent) → One (`repeat.1`) → Off; Stop After Each Song shows `arrow.right.to.line` and stops at the end of every song (it stays on until changed); Shuffle turns accent and the queue reorders.
12. **Speed.** Click "1.00×", drag to 1.50×, press −/+ (hold to repeat), then Reset.
    *Expected:* tempo changes with pitch preserved; the button shows "1.50×" in accent; Reset returns to 1.00× (secondary). Pause and resume at 1.50×: playback continues and moves on to the next song at the end.
13. **Volume.** Drag the volume slider, press ↑/↓, click the speaker icon twice.
    *Expected:* the icon reflects the level; the speaker mutes (slash icon) and unmutes to the previous level.
14. **Unplayable file.** Rename one fixture mp3 to `.mp3.bak` in Finder while it is queued after the current song, then let playback reach it.
    *Expected:* it is skipped, the queue row shows a yellow warning and the next song plays; no crash.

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

33. **Timer.** While playing, choose Controls › Sleep Timer › 15 Minutes. Click the "⏲ 15:00" chip › "Change…" (or Controls › Custom Sleep Timer…), set 0 hr 1 min, Start.
    *Expected:* the chip shows "Playback stops in", "Turn Off" and "Change…"; after the change it counts down from 1:00, only while playing (pause freezes it); at zero playback pauses and the chip disappears; the menu then shows "Off" checked.

## Settings and missing files

34. **Settings.** ⌘, › General: turn "Show artwork in song lists" off; Library: raise "minimum song duration" above 30 s.
    *Expected:* thumbnails disappear from tables and the queue; songs shorter than the minimum disappear right away (nothing is deleted); lowering it again brings them back.
35. **Missing files.** Move "Polar Drift.mp3" out of the library folder in Finder.
    *Expected:* after a few seconds the sidebar status row shows 1 missing file; "Review…" opens Missing Files listing it. Move the file back: it reappears with its playlists intact. (Repeat and choose "Remove from Library…" to delete it from the library after confirming.)
36. **Headphones.** With "Pause when headphones are disconnected" on, play through headphones, then unplug them / disconnect Bluetooth.
    *Expected:* playback pauses; with the setting off it continues on the speakers.

## Media keys and Now Playing

37. **Now Playing.** Play a song, open Control Center › Now Playing (or the menu bar widget).
    *Expected:* title, artist, album, artwork and a progressing elapsed time; scrubbing there seeks the app.
38. **Media keys.** Press the keyboard's play/pause, next and previous keys (or AirPods/headset buttons).
    *Expected:* they control the app even when it isn't frontmost; after a seek or speed change Now Playing's time stays in sync.

## YouTube downloads (docs/design/youtube-download.md)

39. **First use.** Settings › Downloads shows "Not set up". ⇧⌘D, paste `https://youtu.be/dQw4w9WgXcQ?si=test`, Continue.
    *Expected:* "Set Up YouTube Downloads" with the size; Set Up shows progress (about 40 MB) and Cancel; afterwards
    "Getting info…" and the review step. Settings › Downloads then shows the yt-dlp and QuickJS versions.
40. **Review and save.** Check the inferred fields (Title "Never Gonna Give You Up", Artist "Rick Astley"), the source
    line (original title, channel, duration, "AAC … kbps", size, Open on YouTube) and the artwork; change the year;
    pick a folder in Save to; Download.
    *Expected:* the sheet closes at once; a Downloads row appears in the sidebar with progress, then "Saved to …";
    the song appears in Songs with the edited year and artwork; Get Info edits round-trip.
41. **YouTube Music and albums.** Download a music.youtube.com song link, then an album link
    (`https://music.youtube.com/browse/MPREb_dcYZhAh5urI`); uncheck one song.
    *Expected:* the song has album and year from YouTube Music and square album art; the album shows the checklist,
    album fields and artwork; tracks get their album positions as track numbers.
42. **Entry points.** Copy a YouTube link in Safari; in the app click a song row (no text field focused) and press ⌘V;
    then drag a link from Safari onto the window; also try the toolbar's Download button.
    *Expected:* each opens the sheet prefilled. ⌘V in the search field still pastes text. The sheet never reads the
    pasteboard by itself: "Paste Link" only appears when a link is on the pasteboard.
43. **Errors.** Try `https://www.youtube.com/watch?v=aaaaaaaaaaa`, `https://www.youtube.com/@apple` and a download
    into a folder you delete before it finishes.
    *Expected:* "Video Unavailable"; "This Isn't a YouTube Link"; "Folder Unavailable" with Choose Folder…. Show
    Details lists the URL, versions, arguments and output; Copy Details copies it. No raw "ERROR: [youtube]" headline.
44. **Cancel and quit.** Start a playlist download, cancel one row, then quit (⌘Q) with downloads running.
    *Expected:* the row shows "Cancelled" (not an error); quitting asks "Cancel N downloads and quit?"; afterwards
    `pgrep -fl 'yt-dlp|qjs'` prints nothing and no temporary files are left in the destination folder.
45. **Remove components.** Settings › Downloads › Remove Downloader Components….
    *Expected:* confirmation; the size goes to 0 and the next download offers Set Up again.

## Stability spot checks (any step)

- Rapidly double-click songs, skip, seek and toggle Loops for 30 seconds: no crash, no stuck "playing" without sound.
- Resize the window down to its minimum with the inspector open on each tab: no layout jitter or crash.
- Quit and relaunch: the previous queue, position (paused), shuffle, repeat, speed, volume and EQ are restored; nothing autoplays.
