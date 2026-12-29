# v2 tests: every test maps to a behavior

The rule: keep only tests that check a behavior in `docs/design/v2-simple.md` or a robustness
case. Delete the rest: redundant tests, brittle UI-detail tests and tests for removed features. The goal is fewer,
stronger tests. Each behavior is tested once, at the lowest level that can check it. The UI suite only runs the
end-to-end flows.

Levels: **core** = PlayerCore unit tests · **app** = app unit tests · **UI** = XCUITest · **perf** = opt-in perf test or
gate measurement · **QA** = the gate's manual checklist (when automating would be brittle).

## Counts (2.1.2)

| Suite | Tests | Time |
|---|---|---|
| UI (XCUITest) | 8 flows, plus 1 opt-in perf test | 101 s in the VM (2.1.1) |
| App unit | 47 | 1 s |
| Core (PlayerCore) | 168 | ~23 s a pool, both pools (2.1.1 on the desktop: 22.7 s and 23.2 s) |

Version 1.1 had 178 UI, 110 app and 762 core tests (tag archive/v1.1-full).

## Behaviors and robustness cases → tests

| # | Behavior (spec §) or robustness case | Test | Level |
|---|---|---|---|
| 1 | **The recursive list:** every audio file below the folder, in Finder's order walked depth-first, files and subfolders sorted together (loose files before the folders they sort before, "2" before "10", Japanese and NFD names, any depth); a subfolder's own part; only subfolders with audio below; hidden items (dot names and Finder-hidden), packages and bundles, node_modules folders and other files left out (§1.2, §1.3) | `FolderListingTests.everythingBelowInFindersOrderDepthFirst`, `.hiddenItemsPackagesAndOtherFilesAreLeftOut` | core |
| 1a | **A symlink cycle** isn't followed; **an unreadable subfolder** is skipped (§1.2, §3) | `FolderListingTests.symlinkCyclesAndUnreadableSubfolders` | core |
| 1b | The list fills in as files are found, in list order; a cancelled read (its folder read again) stops early (§1.3, §8) | `FolderListingTests.progressComesInListOrderAndCancellingStops` | core |
| 2 | **The sidebar:** the course as a tree; selecting a subfolder shows its own list (names only) and the title; the bar's path; adding a folder inside one that's there selects it; Remove from Sidebar forgets it, the files stay (§1.1, §1.2, §1.3) | `FolderAccessTests.aFolderListsEveryTrackBelowItAndASubfolderItsOwn` | app |
| | …end to end: the tree, the recursive list in its order, a subfolder's list, playing across subfolders to the list's end, browsing elsewhere doesn't change what plays; the toolbar holds one sidebar toggle and nothing else, in the same place shown and hidden (flow 2) | `PracticeTests.testTheSidebarTreeAndTheRecursiveListPlayAcrossSubfolders` | UI |
| 3 | A track plays the rest of its list in order, across subfolders; stops after the last; Previous restarts after 3 s, else goes back; Next dimmed on the last; a file with a loop on never advances by itself, one with every loop off does (§1.3, §2.1) | `PlayerControllerTests` (advance, end of the list, Previous at 3 s); `LoopPlaybackTests.sectionsRepeatAsASetAndTheFileAdvancesOnlyWithEveryLoopOff` | core |
| | …the same, end to end through the bar, on into Lesson 1 (flow 3) | `PracticeTests.testNextAndPreviousGoThroughTheFolder` | UI |
| 4 | **Unreadable file:** greyed, "Can't play this file", skipped when chosen or reached (§1.3, §3) | `PlayerControllerTests` (unreadable skipped), `AudioEngineTests.loadThrowsForCorruptFile`, `.failedLoadKeepsCurrentItem`, and test 3's UI flow ("broken") | core, UI |
| 5 | **File moved or deleted while playing or queued:** a note, the next file plays, no crash (§3) | `AudioEngineTests.loadThrowsForMissingFileOrDirectory`, `PlayerControllerTests.aFileThatIsGoneIsReportedAsGoneAndSkipped`, `.filesDeletedWhilePlayingOrQueuedDontStopPlayback` (real engine, real files); the list refreshes on `lastFailure.isMissing` | core |
| 6 | **A sidebar folder gone, unreadable or moved:** gone (moved away, deleted, its drive unplugged) or not readable: its row dimmed "Folder not found", "Can't find …"/"Add … again" with Locate… and Remove from Sidebar; a drive isn't mounted for it, and missing folders are looked for again when the app is active; a folder renamed in Finder is followed with everything inside it; a selected subfolder that's gone selects its sidebar folder; a folder added again gets a new bookmark that lasts past a relaunch; Locate… elsewhere takes the selection, queue and open folders along, and Locate… on a folder already in the sidebar keeps one copy; a folder that goes away while the app is open loses its tree (§3) | `FolderAccessTests` (a bookmark that doesn't resolve, a deleted folder, a renamed folder followed, a selected subfolder that's gone; `aSidebarFolderAddedAgainGetsANewBookmark`, `aFolderLocatedElsewhereTakesItsPlaceAlong`, `locatingAFolderThatsInTheSidebarAlreadyKeepsOneCopy`, `aFolderThatGoesAwayLosesItsTree`); `StateStoreTests.aMovedFolderTakesWhatsRememberedInsideItAlong` | app, core |
| 7 | Loop rule: repeats or forever, pause between plays, pause between loops, start order, off loops skipped with no pause; after the last loop it starts over at the first, never plays on (§2.1). The user's X/Y/Z: order and total timeline into a second cycle | `LoopScheduleTests` (3 plays, 1 s between, 2 s after; steps; zero pauses); `AudioEngineLoopTests.theUsersExampleIsOneSampleAccurateSchedule` (X/Y/Z sample by sample into the second cycle's X; a single loop starts over; Forever never wraps); `LoopPlaybackTests` (the user's X/Y/Z: `threeLoopsThreePlaysOneSecondTwoSeconds`; in order, then X again; Next Loop and a seek after the last go to the first; jumps the gap; skips an off loop; turning on follows the position); `TrackLoopsTests` (sorted by start; every loop pauses after, the last before the first; off loops kept but not played; active needs on and loops) | core |
| 8 | Loop region and pauses are sample-accurate (§2.1) | `AudioEngineLoopTests` (repeats sample-accurate and seamless; pauses silent and counted down; forever; lead-in seamless) | core |
| 9 | **Timing stays exact after a speed change or a seek** (§2.1) | `aSpeedChangeMidLoopKeepsTheCountAndPauses`, `pausesAreWallClockAtAnyRate`, `seekingWithARegion`, `aDeferredPauseChangeSurvivesASeek`, `seekWithinActiveLoopKeepsCount`, `seekingIntoLoopsAndFreePlay`, `aJumpStartsTheLoopAtPlayOneFromThere`, `aSpeedChangeDuringAPauseKeepsItsLength` (a pause keeps its length when the speed changes during it) | core |
| 10 | A drag makes a loop at once (at least 0.5 s; shorter = a click), Loops turns on, ⌘Z removes it (§2.2) | `PracticeTests.testALoopIsMadeByDraggingAndEditedOnItsLine`; core underneath: `addLoopFromTo`, `markLoopEndRejectsTooShortLoops`, `aNewLoopMadeWhilePausedStaysPaused` | UI, core |
| 11 | A loop's line edits it in place: plays, forever, pause between plays, on/off, delete and undo; the band follows (§1.4, §2.2) | the same UI test; core: `editingActiveSectionKeepsItActive`, `deletingActiveSectionMovesToNextSection`, `playSectionJumpsAndEnablesLoops`, `playingALoopThatIsOffTurnsItOn`, `newLoopsCopyTheLastChangedValues`, `anUpdateAsPlaybackGoesOnAppliesFromWherePlaybackIs` (an edit as playback reaches the next loop doesn't send it back) | UI, core |
| 12 | Status line words and rounding ("Loop 2 · 1 of 3 · next in 1 s", "Loop 3 next in 2 s", after the last loop "Loop 1 next in 2 s"…) (§2.3) | `LoopStatusTextTests` (the spec's words; seconds round up; loops named by position, off loops skipped; switched off or nothing to say) | app |
| 13 | The per-file pause between loops and the countdown, end to end with the user's values (§2.1, §2.3) | `PracticeTests.testTheUsersExampleCountsDownThePauses` | UI |
| 14 | Marking a loop with the keyboard (⌥⌘[ then ⌥⌘]); Next and Previous Loop (§4) | `markingSuspendsLoopsThenCreatesAndPlaysTheLoop`, `cancellingMarkingRestoresLoops`, `everyJumpIsOneReschedule`, `previousWithLoopsRestartsFirstLoopUnlessInItsFirstPlay`, `disablingLoopsReturnsToNormalPlayback` | core |
| 15 | Waveform zoom around the pointer, limits, pan (§2.2) | `WaveformViewportTests` (starts fitted; zoom keeps the time under the anchor; clamped between fit and the maximum; scrolling stops at both ends) | core |
| 16 | Speed: the steps, ⌘−/⌘0, the 1.5× limit; pitch kept (§1.4, §4) | `PracticeTests.testSpeedStepsAndShortcuts`; speed steps and clamp in `PlayerControllerTests` | UI, core |
| 17 | Remembered, end to end: the sidebar folder and what's open in it, the selection, the queue (Lesson 1's list, not the selected course's), the track and its place (reopens paused), its loops and Loops switch, the speed (flow 8) | `PracticeRelaunchTests.testARelaunchRestoresTheSidebarTheQueueTheTrackItsLoopsAndTheSpeed` | UI |
| 17a | **Restore first:** the last track comes back, paused at its place, before its sidebar folder is read; the queue's list joins it (the cached one, then the one read) without touching the track or its place; Next and Previous pressed before then, and the track's end, wait for a list that holds the track (or the final one), then happen; Next isn't dimmed meanwhile; a track that's gone isn't restored (§6, §8) | `PlayerControllerTests.aRestoredFileWaitsForItsListToMove`, `.playBeforeTheRestoreLandsPlaysOnceItDoes` (the bar shows the track from the first frame; Play before it's loaded plays it once it is); `FolderAccessTests.theLastFileIsRestoredBeforeTheListingFinishes`, `.readsHeldAtLaunchStartWhenReleased`, `.aMissingSavedReadDoesntHoldTheWindow` (the read held back); the probe row with the Documents-like fixture (tests session) | core, app, probe |
| 17b | **The listing cache:** a sidebar folder's saved list comes back as it was (paths, sizes, order); the next read re-reads only the folders whose date changed and finds what was added, removed, renamed, resized or shown in Finder while the app was closed; a damaged, missing or other version's cache means a full read (§6, §8) | `FolderListingTests.theCacheKeepsTheListAndTheNextReadFindsWhatChanged`; the relaunch probe row with the Documents-like fixture (the cached list ≤ 0.5 s) | core, probe |
| 18 | The store's round trip: loops (with per-loop on/off), the Loops switch, place, speed, volume, the 2.1 fields (§6) | `StateStoreTests` (`savesAfterADelayAndFlushesAtOnce`, `loopsRoundTripPerFile`, `missingFieldsTakeTheirDefaults`) | core |
| 19 | Loops follow a moved folder, matched by file name and size (§6) | `StateStoreTests.loopsFollowAMovedFolderByNameAndSize`, `.loopsAtAPathThatStillExistsStayThere` | core |
| 20 | **JSON store:** atomic writes, at most one a second; a file that's there but can't be read is set aside (never replaced by the next save; a second one takes an unused name, -unreadable-2.json…, so the first is kept; one that can't be moved stays, and nothing is written that session) and the app starts clean, with a one-time message (§3, §6) | `StateStoreTests` (debounce and flush, corrupt file set aside, `aFileThatCantBeReadIsSetAsideNotReplaced`, `aSecondDamagedFileKeepsTheFirstAndOneThatCantBeMovedIsNotWritten`); the alert's flag, `StateStore.recoveredFromDamage`, is set once and clear on the next launch: `anUnreadableFileIsSetAsideAndTheAppStartsFresh` | core |
| 21 | First launch: the big Add a Folder button and the drag hint, no bar (§3) (flow 1) | `PracticeFirstLaunchTests.testTheFirstLaunchShowsTheEmptyState` | UI |
| 22 | Every control has a VoiceOver description (§5) | `PracticeTests.testEveryControlIsLabelled` (accessibility audit) | UI |
| 23 | Headphones unplugged → pause (§4); an output that won't start again (slow AirPods) pauses on the file, which isn't marked "Can't play this file" | `OutputDeviceMonitorTests`, `PlayerControllerTests.pausesWhenHeadphonesGoAway`, `.anOutputThatWontStartPausesOnTheFileWithoutMarkingIt` | core |
| 24 | Check for Updates… and the daily check (kept) | `UpdateCheckTests`; app `UpdateCheckerTests` | core, app |
| 25 | Cold launch < 0.5 s (§8) | `PracticePerfTests.testColdLaunch` (`SMP_PERF=1`) | perf |
| 26 | 1,000 files nested in about 100 folders listed < 100 ms (warm), 10,000 within 1 s with rows as they're found, off the main thread (§1.3, §8) | `FolderListingTests.scanningBudgets` (`SMP_PERF=1`: 1,000 in 100 ms, 10,000 in 1 s) + gate step (add `Big` and `Huge`, `FIXTURE_BIG=1 FIXTURE_HUGE=1 scripts/make-fixtures.sh`; the log line "Listed N files in N ms (N folders at the top)") | perf |
| 27 | Idle CPU 0%, playing ≤ 2%, memory < 60 MB (§8) | Gate steps (`top`, `footprint`); waveform memory and cache in core: `WaveformAnalyzerTests` (sine peaks match; an hour-long file stays small), `WaveformPeaksTests` (a 3-hour file under 5 MB), `WaveformCacheTests` (round trip and compact; a changed file misses and its entry is deleted; damaged entries are deleted) | perf, core |
| 28 | No main-thread stall > 16 ms from the first idle after launch: every action ≤ 16 ms at p90 and max, with no exceptions (loop jumps, double-clicks on a loop's line, the Loops switch, file changes, selecting a folder) (§8) | The action probe on the Release build at the gate (`smp-team/review/tools`); hang watchdog log (`-SMPHangWatchdog 16`) on the Release app at the gate: zero lines; the Debug soak and the UI suite log them too. App: `ControlShortcutTests` (the Controls keys run before AppKit's menu search, the same keys as the menus, §4). Core: `everyJumpIsOneReschedule` (a jump to a loop, Next/Previous Loop, a seek into or past the loops, a new loop: one stop and start of the player each), `preparedGraphIsMadeOnceWithTheSmallIOBuffer` (the graph made off the main thread, the 128-frame I/O buffer; needs an output device, so it's off on CI), `AfterFrameTests.runsAfterTheCommitInALaterPass` (slow work waits for the pass after the frame) | perf, core |
| 29 | The engine plays files, reports the position, goes gapless from one file to the next, ignores stale completions and follows device changes (§1.3) | `AudioEngineTests` (playback, position at every speed, the pitch unit spliced in and out, gapless, stale completions, devices, positions across sample rates); `AudioEngineLoopTests.realTimeLoopStartsOverOnTime` on a real device | core |
| 30 | **Random sequences of user actions** never crash or wedge the player or the engine | `PlayerControllerFuzzTests`, the engine fuzz test | core |
| 31 | The bar's title line (name, then the folder, dimmed) and plain playback slider: a click or drag seeks (never a loop), the arrow keys and VoiceOver move 5 s, VoiceOver reads "Position, 0:42 of 2:10", it moves twice a second while playing (§1.4) | `PlaybackPositionTests` (VoiceOver's words; steps stay within the file; it moves only by whole points); `FormattingTests` (the times' text); `PracticeTests.testNextAndPreviousGoThroughTheFolder` (a click on the slider moves the place, never a loop); `LoopPlaybackTests.aJumpWhilePausedTellsTheBarThePlaceMoved` (a loop jump while paused moves the times and slider) | app, core, UI |
| 32 | **2.0 and 2.1 side by side** (gate): with 2.0.0 (the old name) installed and its data present, AB Loop Player 2.1.0 starts fresh (the empty state), doesn't touch the old app's container, and doesn't crash; 2.0.0's Check for Updates still finds and opens the 2.1.0 DMG (its matcher takes any `.dmg` asset); the restore model brings back the sidebar, what's open, the selection, the list's place and the queue (§6) | The gate's side-by-side run (a real 2.0.0 container); `FolderAccessTests.aRelaunchRestoresTheSidebarSelectionAndQueue`. | app, gate |
| 33 | The loop playing now stands out on the waveform, also in its pauses: its own colour, a solid outline, a ▶ label, and the list's ▶ in the same colour; VoiceOver's value "playing" (§1.4, §5) | `PracticeTests.testTheUsersExampleCountsDownThePauses` (loop 1's band is "playing" in its pause, loop 2's isn't; then loop 2's is) | UI |
| 34 | The player's stops and starts are coalesced, in order, with the graph and output work off the main actor: speeds in one frame make one change, seeks in a row make one, play after the I/O paused starts it off the main actor; a loop jump after a seek, during a speed restart or with a load at another sample rate is where playback goes on (§8, §2.1) | `AudioEngineDeferralTests` | core |
| 35 | The bar's height (§1.4): the loop list fits its loops, a dragged divider's height is remembered, a double-click fits again, and the track list keeps three rows | `BarLayoutTests` | app |
| 36 | The window's first size (§1): 692 pt high, less on a smaller screen, never below the 600 pt minimum | `WindowSizeTests` | app |
| 37 | **The track list never asks for a row it lacks** (preview 7's crash): a short folder after a long list scrolled down, a subfolder without audio, a list that shrinks in place or empties, a relaunch onto a short subfolder | `TrackTableTests` | app |
| 38 | **Hostile inputs:** damaged saved files (the state, the listing cache, the waveform cache) never crash and are set aside or read again; empty and non-audio files with audio names don't open; odd names, deep folders and empty files are listed as they are; a save that can't be written leaves the state, and the next one works; a state file that 2.1.1 wrote loads the same | `SavedFilesFuzzTests`, `HostileInputsTests`, `StateCompatibilityTests` | core |

## Manual checks (QA, at the gate)

For a person at the Mac, on the Release build, before the tag: these need system panels, hardware or a listener, or
a test would be brittle. Fixtures: `scripts/make-fixtures.sh` (Course; Big and Huge with `FIXTURE_BIG=1` and
`FIXTURE_HUGE=1`) and `scripts/make-waveform-fixtures.sh` (long and damaged files). Add them with Add Folder… (a
Release build reads only what you choose). "X/Y/Z" means three
loops on a file, each 3 plays with 1 s between plays, and 2 s between loops (§2.1).

1. **Adding folders (§1.2, §4).** The sidebar's **+**, choose Course; File › Add Folder… (⌘O), choose the waveform
   fixtures; then add Course › Lesson 1 again. → Course's list, names only and no column titles: 1 Greetings, 2
   Numbers, 10 Shopping, broken (greyed, "Can't play this file", once playback has skipped it), 1 Dialogue, 2 Review,
   1 Bonus, さくら; the window is named Course; adding Lesson 1 again selects it instead of adding it; File has no Open
   Recent and there's no Back.
2. **Drops (§3).** Drag Course onto the sidebar, then the waveform fixtures onto the window, then Big onto the Dock
   icon; then drag two of Course's files onto the window. → An accent outline and "Drop to add this folder"; each
   folder is added and selected (Course, already there, is selected, not added twice); the files show "Drop the
   folder that holds your files, not the files themselves." for a few seconds, and nothing else changes.
3. **First launch beside an older version (§6).** With 1.x or 2.0 (the old name) installed and used, install AB Loop
   Player 2.1. → The empty state, no crash; the old app and its files are untouched. (2.0.0 beside 2.1 is the
   gate's side-by-side check, row 32.)
4. **The folder goes away (§3, §6).** Course on a USB drive or disk image, playing. Eject it; quit and relaunch with
   it still ejected; plug it back and come back to the app; then quit, rename Course on the drive, relaunch; finally
   move it somewhere the bookmark can't follow and relaunch. → No crash, and the next track plays; with the drive out,
   the sidebar row is dimmed with "Folder not found", and selecting it shows "Can't find “Course”" · "It may have been
   moved or renamed, or its drive isn't connected." with Locate… and Remove from Sidebar; plugged back, it comes back
   by itself; renamed, it's followed with its selection and loops; Locate… on the moved folder brings back its loops
   (matched by file name and size). Remove from Sidebar never touches the files.
5. **Typing in a loop's line (§1.4, §2.2).** Course, a loop on 1 Greetings and on 2 Numbers, 1 Greetings playing.
   Click the Plays value, ⌘A, type 5, Return; ⌘A, type abc, Return. Click Pause between plays, ⌘A, type 9, Esc; ⌘A,
   type 3, then click ⏭ in the bar before pressing Return. → 5 plays; "abc" beeps and 5 stays; Esc puts the old
   pause back; the 3 s lands on 1 Greetings' loop (go back to check), not on 2 Numbers'.
6. **Media keys, AirPods and Now Playing (§4).** Course with X/Y/Z on 1 Greetings, playing. → Play/pause, next and
   previous (by file) from the keyboard's media keys and AirPods; Control Center's Now Playing shows the file name and
   the folder, and its elapsed time stays right while loops jump back.
7. **Headphones and output changes (§4).** The same, playing in a loop. Switch the output from the speakers to
   AirPods or headphones in Control Center, then unplug them (or take the AirPods out). → The switch doesn't stop
   playback or reset the play count or countdown; unplugging pauses.
8. **Listening (§1.4, §2.1).** X/Y/Z on 1 Greetings. Listen at 0.5×, 1× and 1.5×, and change the speed during a pause.
   → The voice keeps its pitch; no click or gap at a loop's edges or between loops; every pause lasts as set at every
   speed, also when the speed changes during it; the status line counts down in whole seconds (§2.3).
9. **VoiceOver (§5).** VoiceOver on (⌘F5). Make a loop with ⌥⌘[ then ⌥⌘], untick its On, delete it (⌫); then play a
   file with X/Y/Z, and move to Pause between loops and a loop's Pause between plays. → "Loop 1 made", "Loop 1 off",
   "Loop 1 deleted", and "Loop 2" when playback moves to the next loop (not every countdown tick); the pauses are
   read as "2 seconds" and "1 second"; a loop's line reads "Loop 1, 0:02 to 0:04" (its times), then each control
   by name.
10. **Check for Updates… (§4).** Online: App menu › Check for Updates…. → "You're up to date." (or the newer release's
    notes and Download, after a later release); no error.
11. **The divider (§1.4).** A file with five loops. Drag the divider up as far as it goes, then down; relaunch;
    double-click the divider. → The folder list always keeps three rows; past four lines the loop list scrolls; the
    height you set is kept after the relaunch; the double-click fits the bar to its loops again.
12. **The look (§1.4).** Light and dark mode, Increase Contrast and Reduce Motion (System Settings › Accessibility ›
    Display), the window at its minimum size (900 × 600), the sidebar at 180 and 320 pt. → Nothing clipped ("Pause
    between plays", "Forever", "88:88.8 – 88:88.8", "1.25×"); the Loops switch stands alone; bands, the playing loop,
    loops that are off (grey) and the playhead are easy to tell apart in every mode; with Reduce Motion, the zoomed
    waveform jumps to a selected loop instead of sliding.
13. **The bar's title and the speaker marks (§1.2, §1.3).** Course: play 1 Greetings, select Lesson 1 in the sidebar,
    then click the title in the bar. Then open Lesson 1 (→), play 1 Bonus, and close Lesson 1, then Course. → The
    title selects Course in the sidebar and scrolls to 1 Greetings; playback never stops; the speaker is on Course
    while 1 Greetings plays, then on Extra, then on the nearest closed folder (Lesson 1, then Course) as they close.
14. **Menus and keys the UI suite doesn't press (§4).** Course with X/Y/Z, playing: ⌥⌘← and ⌥⌘→, ⌘← and ⌘→, ⌃⌘L, ⇧⌘→
    and ⇧⌘←, ⌥⌘[ then ⌥⌘] at once ("Too short · press ⌥⌘] a bit later" for 3 s, the start still marked), ⌫ with a loop
    selected, Controls › Zoom In, Zoom Out and Zoom to Fit, Controls › Speed, the Help menu, ⌘W. → Each does what §4
    says; ⌘−, ⌘= and ⌘0 change the speed only (never the zoom), and the Speed menu checks the current step; ⌘W quits
    after saving (the next launch reopens there, paused). In the sidebar: ↑/↓, → and ←, ⌥-click on a triangle, ⌫ and
    Remove from Sidebar (the files stay; ⌫ with a loop selected in the bar deletes the loop instead), View › Hide
    Sidebar (⌃⌘S), and a dragged sidebar width kept after a relaunch.
15. **Big and long files (§1.3, §2.2, §8).** Add Big (1,000 files in 100 folders) and Huge (10,000 in 1,000); scroll
    Big to the end and back; select another folder while Huge is still reading; open the waveform fixtures, play
    sixty.m4a, zoom in (pinch or ⌘-scroll) and move with a two-finger scroll; choose damaged.m4a and not-audio.mp3. →
    Big lists at once and Huge fills in with "Reading… N files" until it's done, and selecting another folder
    meanwhile shows that folder at once; the zoomed waveform follows the playhead and shows the overview strip; the
    damaged files never hang or crash the app: each is greyed ("Can't play this file") and skipped, or plays up to the
    damage and then the next file plays.

## What was deleted

Tests for removed features (the library, playlists, queues, YouTube, lyrics, the equalizer, the sleep timer, tag
editing, and in 2.1 the header's Back and Open Recent) and redundant tests: one test per behavior stays, such as one
natural-sort test with a table of names. The commits that deleted them say which.
