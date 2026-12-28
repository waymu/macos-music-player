# v2 tests: every test maps to a behavior

The rule (user, amendment 2): keep only tests that check a behavior in `docs/design/v2-simple.md` or a robustness
case. Delete the rest: redundant tests, brittle UI-detail tests and tests for removed features. The goal is fewer,
stronger tests. Each behavior is tested once, at the lowest level that can check it. The UI suite only runs the
end-to-end flows.

Levels: **core** = PlayerCore unit tests · **app** = app unit tests · **UI** = XCUITest · **perf** = opt-in perf test or
gate measurement · **QA** = the gate's manual checklist (when automating would be brittle). Core and app test names
are proposals; their owners fill in the final names.

## Before and after

| Suite | Before (archive/v1.1-full) | After (v2.0.0) |
|---|---|---|
| UI (XCUITest) | 178 tests (about 166 in a gate run), about 75 min on the desktop | 8, plus 1 opt-in perf test: 100 s of test time in the VM, 8/8 green (0596dff) |
| App unit | 110 | 45, 0.2 s (reviewer, ef1fb46) |
| Core (PlayerCore + DownloadCore) | 762 (678 + 84), about 9 s | 239, 3.1 s (reviewer, ef1fb46; youtube's loop tests to add) |

## Behaviors and robustness cases → tests

| # | Behavior (spec §) or robustness case | Test | Level | Owner |
|---|---|---|---|---|
| 1 | Natural order ("2" before "10", Japanese names), subfolders first, only audio files, hidden files left out (§1.2) | `FolderListingTests` | core | reviewer |
| 2 | Browse a subfolder; Back, the path and ⌘[; nothing above the opened folder (§1.1) | `PracticeTests.testBrowseASubfolderAndGoBack` | UI | helper |
| 3 | A file plays the rest of its folder in order; stops after the last; Previous restarts after 3 s, else goes back; Next dimmed on the last (§1.2) | `PlayerControllerTests` (advance, end of folder, Previous at 3 s) | core | reviewer |
| | …the same, end to end through the bar | `PracticeTests.testNextAndPreviousGoThroughTheFolder` | UI | helper |
| 4 | **Unreadable file:** greyed, "Can't play this file", skipped when chosen or reached (§1.2, §3) | `PlayerControllerTests` (unreadable skipped; a rendering failure moves on) and test 3's UI flow ("broken") | core, UI | reviewer, helper |
| 5 | **File moved or deleted while playing or queued:** a note, the next file plays, no crash (§3) | `PlayerControllerTests.aFileThatIsGoneIsReportedAsGoneAndSkipped`, `.filesDeletedWhilePlayingOrQueuedDontStopPlayback` (real engine, real files); the bar shows `lastFailure.isMissing` | core | reviewer |
| 6 | **A sidebar folder gone, unreadable or moved:** gone (moved away, deleted, its drive unplugged) or not readable: its row dimmed "Folder not found", "Can't find …"/"Add … again" with Locate… and Remove from Sidebar; a drive isn't mounted for it, and missing folders are looked for again when the app is active; a folder renamed in Finder is followed with everything inside it; a selected subfolder that's gone selects its sidebar folder (§3) | `FolderAccessTests` (a bookmark that doesn't resolve, a deleted folder, a renamed folder followed, a selected subfolder that's gone); `StateStoreTests.aMovedFolderTakesWhatsRememberedInsideItAlong` | app, core | reviewer, youtube |
| 7 | Loop rule: repeats or forever, pause between plays, pause between loops, start order, off loops skipped with no pause, the file plays on after the last loop (§2.1). The user's X/Y/Z: order and total timeline | `LoopScheduleTests` (3 plays, 1 s between, 2 s after; steps; zero pauses); `LoopPlaybackTests` (the user's X/Y/Z: `threeLoopsThreePlaysOneSecondTwoSeconds`; in order, then the rest of the file; jumps the gap; skips an off loop; turning on follows the position); `TrackLoopsTests` (sorted by start; only non-last loops pause after; off loops kept but not played; active needs on and loops) | core | youtube |
| 8 | Loop region and pauses are sample-accurate (§2.1) | `AudioEngineLoopTests` (repeats sample-accurate and seamless; pauses silent and counted down; forever; lead-in seamless). The reviewer's v2/loop-sequence adapts this list | core | youtube |
| 9 | **Timing stays exact after a speed change or a seek** (§2.1) | `aSpeedChangeMidLoopKeepsTheCountAndPauses`, `pausesAreWallClockAtAnyRate`, `seekingWithARegion`, `aDeferredPauseChangeSurvivesASeek`, `seekWithinActiveLoopKeepsCount`, `seekingIntoLoopsAndFreePlay`, `aJumpStartsTheLoopAtPlayOneFromThere`, `aSpeedChangeDuringAPauseKeepsItsLength` (a pause keeps its length when the speed changes during it) | core | youtube |
| 10 | A drag makes a loop at once (at least 0.5 s; shorter = a click), Loops turns on, ⌘Z removes it (§2.2) | `PracticeTests.testALoopIsMadeByDraggingAndEditedOnItsLine`; core underneath: `addLoopFromTo`, `markLoopEndRejectsTooShortLoops`, `aNewLoopMadeWhilePausedStaysPaused` | UI, core | helper, youtube |
| 11 | A loop's line edits it in place: plays, forever, pause between plays, on/off, delete and undo; the band follows (§1.3, §2.2) | the same UI test; core: `editingActiveSectionKeepsItActive`, `deletingActiveSectionMovesToNextSection`, `playSectionJumpsAndEnablesLoops`, `playingALoopThatIsOffTurnsItOn`, `newLoopsCopyTheLastChangedValues`, `anUpdateAsPlaybackGoesOnAppliesFromWherePlaybackIs` (an edit as playback reaches the next loop doesn't send it back) | UI, core | helper, youtube |
| 12 | Status line words and rounding ("Loop 2 · 1 of 3 · next in 1 s", "Loop 3 next in 2 s", "Loops done"…) (§2.3) | `LoopStatusTextTests` (the spec's words; seconds round up; loops named by position, off loops skipped; switched off or nothing to say) | app | youtube |
| 13 | The per-file pause between loops and the countdown, end to end with the user's values (§2.1, §2.3) | `PracticeTests.testTheUsersExampleCountsDownThePauses` | UI | helper |
| 14 | Marking a loop with the keyboard (⌥⌘[ then ⌥⌘]); Next and Previous Loop (§4) | `markingSuspendsLoopsThenCreatesAndPlaysTheLoop`, `cancellingMarkingRestoresLoops`, `nextAndPreviousSection`, `previousWithLoopsRestartsFirstLoopUnlessInItsFirstPlay`, `disablingLoopsReturnsToNormalPlayback` | core | youtube |
| 15 | Waveform zoom around the pointer, limits, pan (§2.2) | `WaveformViewportTests` (starts fitted; zoom keeps the time under the anchor; clamped between fit and the maximum; scrolling stops at both ends) | core | youtube |
| 16 | Speed: the steps, ⌘−/⌘0, the 1.5× limit; pitch kept (§1.3, §4) | `PracticeTests.testSpeedStepsAndShortcuts`; speed steps and clamp in `PlayerControllerTests` | UI, core | helper, reviewer |
| 17 | Remembered: the folder, the file and its place (reopens paused), loops per file, speed (§6) | `PracticeRelaunchTests.testARelaunchRestoresTheFolderTheFileItsLoopsAndTheSpeed` | UI | helper |
| 18 | The store's round trip: loops (with per-loop on/off), the Loops switch, place, speed, volume (§6) | `StateStoreTests` (round trip, missing fields); `loopsAreSavedPerFile`, `savedLoopsWithoutTheSwitchAreOn` (per-loop on/off defaults to on) | core | reviewer, youtube |
| 19 | Loops follow a moved folder, matched by file name and size (§6) | `StateStoreTests` (moved folder by name and size; an existing path isn't taken over) | core | reviewer |
| 20 | **JSON store:** atomic writes, at most one a second; a damaged file is set aside (never overwritten) and the app starts clean, with a one-time message (§3, §6) | `StateStoreTests` (debounce and flush, corrupt file set aside); the alert is `StateStore.recoveredFromDamage` | core | reviewer |
| 21 | First launch: the big Open Folder button and the drag hint, no bar (§3) | `PracticeFirstLaunchTests.testTheFirstLaunchShowsTheEmptyState` | UI | helper |
| 22 | Every control has a VoiceOver description (§5) | `PracticeTests.testEveryControlIsLabelled` (accessibility audit) | UI | helper |
| 23 | Headphones unplugged → pause (§4) | `OutputDeviceMonitorTests`, `PlayerControllerTests.pausesWhenHeadphonesGoAway` | core | reviewer |
| 24 | Check for Updates… and the daily check (kept) | `UpdateCheckTests`; app `UpdateCheckerTests` | core, app | reviewer |
| 25 | Cold launch < 0.5 s (§8) | `PracticePerfTests.testColdLaunch` (`SMP_PERF=1`) | perf | helper |
| 26 | 1,000 files listed < 100 ms, off the main thread; lengths only for visible rows (§1.2, §8) | `FolderListingTests.aThousandFilesAreListedInUnder100Milliseconds` (`SMP_PERF=1`) + gate step (the `Big` fixture, the log line "Listed N files in N ms (N folders)") | perf | reviewer, lead |
| 27 | Idle CPU 0%, playing ≤ 2%, memory < 60 MB (§8) | Gate steps (`top`, `footprint`); waveform memory and cache in core: `WaveformAnalyzerTests` (sine peaks match; an hour-long file stays small), `WaveformPeaksTests` (a 3-hour file under 5 MB), `WaveformCacheTests` (round trip and compact; a changed file misses and its entry is deleted; damaged entries are deleted) | perf, core | lead, youtube |
| 28 | No main-thread stall > 16 ms from the first idle after launch (§8) | Hang watchdog log (`-SMPHangWatchdog 16`) on the Release app at the gate: zero lines; the Debug soak and the UI suite log them too. Core: `everyJumpIsOneReschedule` (a jump to a loop, Next/Previous Loop, a seek into or past the loops, a new loop: one stop and start of the player each), `preparedGraphIsMadeOnceWithTheSmallIOBuffer` (the graph made off the main thread, the 256-frame I/O buffer) | perf, core | lead |
| 29 | The engine plays files, reports the position, goes gapless from one file to the next, ignores stale completions and follows device changes (§1.2) | the `AudioEngine` playback, position, gapless, stale-completion and device tests (19) | core | reviewer |
| 30 | **Random sequences of user actions** never crash or wedge the player or the engine | `PlayerControllerFuzzTests`, the engine fuzz test | core | reviewer |
| 31 | The bar's title line (name, then the folder, dimmed) and plain playback slider: a click or drag seeks (never a loop), the arrow keys and VoiceOver move 5 s, VoiceOver reads "Position, 0:42 of 2:10", it moves twice a second while playing (§1.4) | `PlaybackPositionTests` (VoiceOver's words; steps stay within the file); `PracticeTests.testNextAndPreviousGoThroughTheFolder` (a click on the slider moves the place); `LoopPlaybackTests.aJumpWhilePausedTellsTheBarThePlaceMoved` (a loop jump while paused moves the times and slider) | app, UI | youtube |
| 32 | **2.0 → 2.1 loses nothing:** 2.0's folder becomes the first sidebar folder, its subfolder the selection (open down to it), the last file's folder the queue; the file and its place, loops, speed and volume carry over; 2.0's State.json is read once and never written; a damaged 2.1 file is set aside as State-2.1-unreadable.json, never touching 2.0's files; paths outside the folder don't reopen; the restore model brings back the sidebar, what's open, the selection, the list's place and the queue (§6) | `StateStoreTests` (`version2StateCarriesOver`, `version2sFileIsReadButNeverWritten`, `version2EdgeCases`, `damagedFilesNeverTouchVersion2sFiles`); `FolderAccessTests.aRelaunchRestoresTheSidebarSelectionAndQueue`; the gate's real 2.0.0 container run | core, app, gate | reviewer, youtube, lead |

## Manual checks (QA, at the gate)

For a person at the Mac, on the Release build, before the tag: these need system panels, hardware or a listener, or
a test would be brittle. Fixtures: `scripts/make-fixtures.sh` (Course, Big) and `scripts/make-waveform-fixtures.sh`
(long and damaged files). Open them with Open Folder… (a Release build reads only what you choose). "X/Y/Z" means three
loops on a file, each 3 plays with 1 s between plays, and 2 s between loops (§2.1).

1. **Open Folder and Open Recent (§1.1, §4).** Course: Open Folder… (⌘O), choose Course; quit; File › Open Recent ›
   Course. → Lesson 1 first, then 1 Greetings, 2 Numbers, 10 Shopping, broken (greyed, "Can't play this file"),
   さくら; the window is named Course; Open Recent reopens it.
2. **Drops (§3).** Drag Course onto the window, then onto the Dock icon; then drag two of its files onto the window.
   → An accent outline and "Drop to open this folder"; both open Course; the files show "Drop the folder that holds
   your files, not the files themselves." for a few seconds, and nothing else changes.
3. **First launch over 1.0.0 (§6).** The steps in RELEASING.md › First launch over an older version: a clean VM with
   1.0.0 used, then 2.0.0 installed over it. → The empty state, no crash, the same certificate leaf.
4. **The folder goes away (§3, §6).** Course on a USB drive or disk image, playing. Eject it. Then plug it back, quit,
   move Course on the drive, relaunch. → No crash; the window says what happened ("“1 Greetings” isn't in the folder
   any more", "Can't find “Course”" with "It may have been moved or renamed, or its drive isn't connected.", or "Open
   “Course” again to keep using it"), with Open Folder…. Reopening the moved folder brings its loops back (matched by
   file name and size).
5. **Typing in a loop's line (§1.3, §2.2).** Course, a loop on 1 Greetings and on 2 Numbers, 1 Greetings playing.
   Click the Plays value, ⌘A, type 5, Return; ⌘A, type abc, Return. Click Pause between plays, ⌘A, type 9, Esc; ⌘A,
   type 3, then click ⏭ in the bar before pressing Return. → 5 plays; "abc" beeps and 5 stays; Esc puts the old
   pause back; the 3 s lands on 1 Greetings' loop (go back to check), not on 2 Numbers'.
6. **Media keys, AirPods and Now Playing (§4).** Course with X/Y/Z on 1 Greetings, playing. → Play/pause, next and
   previous (by file) from the keyboard's media keys and AirPods; Control Center's Now Playing shows the file name and
   the folder, and its elapsed time stays right while loops jump back.
7. **Headphones and output changes (§4).** The same, playing in a loop. Switch the output from the speakers to
   AirPods or headphones in Control Center, then unplug them (or take the AirPods out). → The switch doesn't stop
   playback or reset the play count or countdown; unplugging pauses.
8. **Listening (§1.3, §2.1).** X/Y/Z on 1 Greetings. Listen at 0.5×, 1× and 1.5×, and change the speed during a pause.
   → The voice keeps its pitch; no click or gap at a loop's edges or between loops; every pause lasts as set at every
   speed, also when the speed changes during it; the status line counts down in whole seconds (§2.3).
9. **VoiceOver (§5).** VoiceOver on (⌘F5). Make a loop with ⌥⌘[ then ⌥⌘], untick its On, delete it (⌫); then play a
   file with X/Y/Z. → "Loop 1 made", "Loop 1 off", "Loop 1 deleted", and the loop's number when playback moves to the
   next loop (not every countdown tick); a loop's line reads "Loop 1, 0:02 to 0:04" (its times), then each control
   by name.
10. **Check for Updates… (§4).** Online: App menu › Check for Updates…. → "You're up to date." (or the newer release's
    notes and Download, after a later release); no error.
11. **The divider (§1.3).** A file with five loops. Drag the divider up as far as it goes, then down; relaunch;
    double-click the divider. → The folder list always keeps three rows; past four lines the loop list scrolls; the
    height you set is kept after the relaunch; the double-click fits the bar to its loops again.
12. **The look (§1.3).** Light and dark mode, Increase Contrast and Reduce Motion (System Settings › Accessibility ›
    Display), the window at its minimum size (720 × 640). → Nothing clipped ("Pause between plays", "Forever",
    "88:88.8 – 88:88.8", "1.25×"); the Loops switch stands alone; bands, loops that are off (hatched) and the playhead
    are easy to tell apart in every mode; with Reduce Motion, the zoomed waveform jumps to a selected loop instead of
   sliding.
13. **The bar's file name (§1.2).** Course: play 1 Greetings, open Lesson 1, click the file name in the bar. → Back in
    Course with 1 Greetings selected; playback never stopped.
14. **Menus and keys the UI suite doesn't press (§4).** Course with X/Y/Z, playing: ⌥⌘← and ⌥⌘→, ⌘← and ⌘→, ⌃⌘L,
    ⇧⌘→ and ⇧⌘←, ⌫ with a loop selected, Controls › Zoom In, Zoom Out and Zoom to Fit, Controls › Speed, the Help
    menu, ⌘W. → Each does what §4 says; ⌘−, ⌘= and ⌘0 change the speed only (never the zoom), and the Speed menu
    checks the current step; ⌘W quits after saving (the next launch reopens there, paused).
15. **Big and long files (§1.2, §2.2, §8).** Open Big (1,000 files) and scroll to the end and back; open the waveform
     fixtures, play sixty.m4a, zoom in (pinch or ⌘-scroll) and move with a two-finger scroll; choose damaged.m4a and
    not-audio.mp3. → Big lists at once and lengths appear as rows come into view; the zoomed waveform follows the
    playhead and shows the overview strip; the damaged files never hang or crash the app: each is greyed ("Can't play
    this file") and skipped, or plays up to the damage and then the next file plays.

## What was deleted, and why

- **YouTube, library, playlists, queues, favorites, lyrics, equalizer, sleep timer, tag editing:** every test for a
  removed feature (DownloadCore's 84, and the library, queue and playlist suites in PlayerCore and the app).
- **All 178 v1 UI tests:** they drove the removed library UI. The 8 flows above replace them.
- **Redundant core tests:** where several tests checked the same behavior, one per behavior stays. For example: one
  natural-sort test with a table of names, not one test per name. The owners list their cuts when they land.
