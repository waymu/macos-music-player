# v2 tests: every test maps to a behavior

The rule (user, amendment 2): keep only tests that check a behavior in `docs/design/v2-simple.md` or a robustness
case. Delete the rest: redundant tests, brittle UI-detail tests and tests for removed features. The goal is fewer,
stronger tests. Each behavior is tested once, at the lowest level that can check it. The UI suite only runs the
end-to-end flows.

Levels: **core** = PlayerCore unit tests · **app** = app unit tests · **UI** = XCUITest · **perf** = opt-in perf test or
gate measurement · **QA** = the gate's manual checklist (when automating would be brittle). Core and app test names
are proposals; their owners fill in the final names.

## Before and after

| Suite | Before (archive/v1.1-full) | After (v2.0.0) | 2.1 (v2.1/tests 39bb6ee on next/2.1 3542b65) |
|---|---|---|---|
| UI (XCUITest) | 178 tests (about 166 in a gate run), about 75 min on the desktop | 8, plus 1 opt-in perf test: 100 s of test time in the VM, 8/8 green (0596dff) | 8, plus 1 opt-in perf test: 104 s in the VM, 8/8 green |
| App unit | 110 | 45, 0.2 s (reviewer, ef1fb46) | 24, 0.1 s |
| Core (PlayerCore + DownloadCore) | 762 (678 + 84), about 9 s | 239, 3.1 s (reviewer, ef1fb46; youtube's loop tests to add) | 144, 3.7 s (both pools) |

## Behaviors and robustness cases → tests

| # | Behavior (spec §) or robustness case | Test | Level | Owner |
|---|---|---|---|---|
| 1 | **The recursive list:** every audio file below the folder, in Finder's order walked depth-first, files and subfolders sorted together (loose files before the folders they sort before, "2" before "10", Japanese and NFD names, any depth); a subfolder's own part; only subfolders with audio below; hidden items, packages and other files left out (§1.2, §1.3) | `FolderListingTests.everythingBelowInFindersOrderDepthFirst`, `.hiddenItemsPackagesAndOtherFilesAreLeftOut` | core | reviewer |
| 1a | **A symlink cycle** isn't followed; **an unreadable subfolder** is skipped (§1.2, §3) | `FolderListingTests.symlinkCyclesAndUnreadableSubfolders` | core | reviewer |
| 1b | The list fills in as files are found, in list order; a cancelled read (another folder selected) stops early (§1.3, §8) | `FolderListingTests.progressComesInListOrderAndCancellingStops` | core | reviewer |
| 2 | **The sidebar:** the course as a tree; selecting a subfolder shows its own list with the Folder column and the title; the bar's path; adding a folder inside one that's there selects it; Remove from Sidebar forgets it, the files stay (§1.1, §1.2, §1.3) | `FolderAccessTests.aFolderListsEveryTrackBelowItAndASubfolderItsOwn` | app | reviewer |
| | …end to end: the tree, the recursive list in its order, a subfolder's list, playing across subfolders to the list's end, browsing elsewhere doesn't change what plays (flow 2) | `PracticeTests.testTheSidebarTreeAndTheRecursiveListPlayAcrossSubfolders` | UI | reviewer |
| 3 | A track plays the rest of its list in order, across subfolders; stops after the last; Previous restarts after 3 s, else goes back; Next dimmed on the last (§1.3) | `PlayerControllerTests` (advance, end of the list, Previous at 3 s) | core | reviewer |
| | …the same, end to end through the bar, on into Lesson 1 (flow 3) | `PracticeTests.testNextAndPreviousGoThroughTheFolder` | UI | reviewer |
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
| 17 | Remembered, end to end: the sidebar folder and what's open in it, the selection, the queue (Lesson 1's list, not the selected course's), the track and its place (reopens paused), its loops and Loops switch, the speed (flow 8) | `PracticeRelaunchTests.testARelaunchRestoresTheSidebarTheQueueTheTrackItsLoopsAndTheSpeed` | UI | tests |
| 18 | The store's round trip: loops (with per-loop on/off), the Loops switch, place, speed, volume, the 2.1 fields (§6) | `StateStoreTests` (`savesAfterADelayAndFlushesAtOnce`, `loopsRoundTripPerFile`, `missingFieldsTakeTheirDefaults`) | core | reviewer, youtube |
| 19 | Loops follow a moved folder, matched by file name and size (§6) | `StateStoreTests.loopsFollowAMovedFolderByNameAndSize`, `.loopsAtAPathThatStillExistsStayThere` | core | reviewer |
| 20 | **JSON store:** atomic writes, at most one a second; a damaged file is set aside (never overwritten) and the app starts clean, with a one-time message (§3, §6) | `StateStoreTests` (debounce and flush, corrupt file set aside); the alert is `StateStore.recoveredFromDamage` | core | reviewer |
| 21 | First launch: the big Add a Folder button and the drag hint, no bar (§3) (flow 1) | `PracticeFirstLaunchTests.testTheFirstLaunchShowsTheEmptyState` | UI | reviewer |
| 22 | Every control has a VoiceOver description (§5) | `PracticeTests.testEveryControlIsLabelled` (accessibility audit) | UI | helper |
| 23 | Headphones unplugged → pause (§4) | `OutputDeviceMonitorTests`, `PlayerControllerTests.pausesWhenHeadphonesGoAway` | core | reviewer |
| 24 | Check for Updates… and the daily check (kept) | `UpdateCheckTests`; app `UpdateCheckerTests` | core, app | reviewer |
| 25 | Cold launch < 0.5 s (§8) | `PracticePerfTests.testColdLaunch` (`SMP_PERF=1`) | perf | helper |
| 26 | 1,000 files nested in about 100 folders listed < 100 ms (warm), 10,000 within 1 s with rows as they're found, off the main thread; lengths only for visible rows (§1.3, §8) | `FolderListingTests.scanningBudgets` (`SMP_PERF=1`: 1,000 in 100 ms, 10,000 in 1 s) + gate step (add `Big` and `Huge`, `FIXTURE_BIG=1 FIXTURE_HUGE=1 scripts/make-fixtures.sh`; the log line "Listed N files in N ms (N folders at the top)") | perf | reviewer, lead |
| 27 | Idle CPU 0%, playing ≤ 2%, memory < 60 MB (§8) | Gate steps (`top`, `footprint`); waveform memory and cache in core: `WaveformAnalyzerTests` (sine peaks match; an hour-long file stays small), `WaveformPeaksTests` (a 3-hour file under 5 MB), `WaveformCacheTests` (round trip and compact; a changed file misses and its entry is deleted; damaged entries are deleted) | perf, core | lead, youtube |
| 28 | No main-thread stall > 16 ms from the first idle after launch: loop jumps, double-clicks on a loop's line and selecting a folder ≤ 16 ms at p90; the Loops switch and file changes reported (§8) | The action probe on the Release build at the gate (`smp-team/review/tools`); hang watchdog log (`-SMPHangWatchdog 16`) on the Release app at the gate: zero lines; the Debug soak and the UI suite log them too. App: `ControlShortcutTests` (the Controls keys run before AppKit's menu search, the same keys as the menus, §4). Core: `everyJumpIsOneReschedule` (a jump to a loop, Next/Previous Loop, a seek into or past the loops, a new loop: one stop and start of the player each), `preparedGraphIsMadeOnceWithTheSmallIOBuffer` (the graph made off the main thread, the 128-frame I/O buffer) | perf, core | lead |
| 29 | The engine plays files, reports the position, goes gapless from one file to the next, ignores stale completions and follows device changes (§1.2) | the `AudioEngine` playback, position, gapless, stale-completion and device tests (19) | core | reviewer |
| 30 | **Random sequences of user actions** never crash or wedge the player or the engine | `PlayerControllerFuzzTests`, the engine fuzz test | core | reviewer |
| 31 | The bar's title line (name, then the folder, dimmed) and plain playback slider: a click or drag seeks (never a loop), the arrow keys and VoiceOver move 5 s, VoiceOver reads "Position, 0:42 of 2:10", it moves twice a second while playing (§1.4) | `PlaybackPositionTests` (VoiceOver's words; steps stay within the file; it moves only by whole points); `PlaybackClockScheduleTests` (the times tick on a shared grid, nothing while paused, at most once a second when slow); `FormattingTests` (the times' text); `PracticeTests.testNextAndPreviousGoThroughTheFolder` (a click on the slider moves the place, never a loop); `LoopPlaybackTests.aJumpWhilePausedTellsTheBarThePlaceMoved` (a loop jump while paused moves the times and slider) | app, core, UI | youtube |
| 32 | **2.0 → 2.1 loses nothing** (gate: `smp-team/lead/UpgradeSeed20.swift`, then `UpgradeCheck21.swift` in smp-ui-2): 2.0's folder becomes the first sidebar folder, its subfolder the selection (open down to it), the last file's folder the queue; the file and its place, loops, speed and volume carry over; 2.0's State.json is read once and never written; a damaged 2.1 file is set aside as State-2.1-unreadable.json, never touching 2.0's files; paths outside the folder don't reopen; the restore model brings back the sidebar, what's open, the selection, the list's place and the queue (§6) | `StateStoreTests` (`version2StateCarriesOver`, `version2sFileIsReadButNeverWritten`, `version2EdgeCases`, `damagedFilesNeverTouchVersion2sFiles`); `FolderAccessTests.aRelaunchRestoresTheSidebarSelectionAndQueue`; the gate's real 2.0.0 container run | core, app, gate | reviewer, youtube, lead |
| 33 | The loop playing now stands out on the waveform, also in its pauses: its own colour, a solid outline, a ▶ label, and the list's ▶ in the same colour; VoiceOver's value "playing" (§1.4, §5) | `PracticeTests.testTheUsersExampleCountsDownThePauses` (loop 1's band is "playing" in its pause, loop 2's isn't; then loop 2's is) | UI | youtube |

## Manual checks (QA, at the gate)

For a person at the Mac, on the Release build, before the tag: these need system panels, hardware or a listener, or
a test would be brittle. Fixtures: `scripts/make-fixtures.sh` (Course; Big and Huge with `FIXTURE_BIG=1` and
`FIXTURE_HUGE=1`) and `scripts/make-waveform-fixtures.sh` (long and damaged files). Add them with Add Folder… (a
Release build reads only what you choose). "X/Y/Z" means three
loops on a file, each 3 plays with 1 s between plays, and 2 s between loops (§2.1).

1. **Adding folders (§1.2, §4).** The sidebar's **+**, choose Course; File › Add Folder… (⌘O), choose the waveform
   fixtures; then add Course › Lesson 1 again. → Course's list: 1 Greetings, 2 Numbers, 10 Shopping, broken (greyed,
   "Can't play this file"), 1 Dialogue, 2 Review, 1 Bonus, さくら, with Lesson 1 and Lesson 1 › Extra in the Folder
   column; the window is named Course; adding Lesson 1 again selects it instead of adding it; File has no Open Recent
   and there's no Back.
2. **Drops (§3).** Drag Course onto the sidebar, then the waveform fixtures onto the window, then Big onto the Dock
   icon; then drag two of Course's files onto the window. → An accent outline and "Drop to add this folder"; each
   folder is added and selected (Course, already there, is selected, not added twice); the files show "Drop the
   folder that holds your files, not the files themselves." for a few seconds, and nothing else changes.
3. **First launch over an older version (§6).** The steps in RELEASING.md › First launch over an older version: 1.x
   used, then 2.1 installed over it. → The empty state, no crash, the same certificate leaf. (2.0.0 → 2.1 is the
   gate's upgrade check, row 18a.)
4. **The folder goes away (§3, §6).** Course on a USB drive or disk image, playing. Eject it; quit and relaunch with
   it still ejected; plug it back and come back to the app; then quit, rename Course on the drive, relaunch; finally
   move it somewhere the bookmark can't follow and relaunch. → No crash; "“1 Greetings” isn't in the folder any
   more" while playing; with the drive out, the sidebar row is dimmed with "Folder not found", and selecting it shows
   "Can't find “Course”" · "It may have been moved or renamed, or its drive isn't connected." with Locate… and
   Remove from Sidebar; plugged back, it comes back by itself; renamed, it's followed with its selection and loops;
   Locate… on the moved folder brings back its loops (matched by file name and size). Remove from Sidebar never
   touches the files.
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
    Display), the window at its minimum size (900 × 640), the sidebar at 180 and 320 pt. → Nothing clipped ("Pause between plays", "Forever",
    "88:88.8 – 88:88.8", "1.25×"); the Loops switch stands alone; bands, loops that are off (hatched) and the playhead
    are easy to tell apart in every mode; with Reduce Motion, the zoomed waveform jumps to a selected loop instead of
   sliding.
13. **The bar's title and the speaker marks (§1.2, §1.3).** Course: play 1 Greetings, select Lesson 1 in the sidebar,
    then click the title in the bar. Then open Lesson 1 (→), play 1 Bonus, and close Lesson 1, then Course. → The
    title selects Course in the sidebar and scrolls to 1 Greetings; playback never stops; the speaker is on Course
    while 1 Greetings plays, then on Extra, then on the nearest closed folder (Lesson 1, then Course) as they close.
14. **Menus and keys the UI suite doesn't press (§4).** Course with X/Y/Z, playing: ⌥⌘← and ⌥⌘→, ⌘← and ⌘→, ⌃⌘L,
    ⇧⌘→ and ⇧⌘←, ⌫ with a loop selected, Controls › Zoom In, Zoom Out and Zoom to Fit, Controls › Speed, the Help
    menu, ⌘W. → Each does what §4 says; ⌘−, ⌘= and ⌘0 change the speed only (never the zoom), and the Speed menu
    checks the current step; ⌘W quits after saving (the next launch reopens there, paused). In the sidebar: ↑/↓, → and
    ←, ⌥-click on a triangle, ⌫ and Remove from Sidebar (the files stay; ⌫ with a loop selected in the bar deletes the
    loop instead), View › Hide Sidebar (⌃⌘S), and a dragged sidebar width kept after a relaunch.
15. **Big and long files (§1.3, §2.2, §8).** Add Big (1,000 files in 100 folders) and Huge (10,000 in 1,000); scroll
    Big to the end and back; select another folder while Huge is still reading; open the waveform fixtures, play sixty.m4a, zoom in (pinch or ⌘-scroll) and move with a two-finger scroll; choose damaged.m4a and
    not-audio.mp3. → Big lists at once and Huge fills in with "Reading… N files" until it's done, and selecting
    another folder meanwhile shows that folder at once; lengths appear as rows come into view; the zoomed waveform follows the
    playhead and shows the overview strip; the damaged files never hang or crash the app: each is greyed ("Can't play
    this file") and skipped, or plays up to the damage and then the next file plays.

## What was deleted, and why

- **YouTube, library, playlists, queues, favorites, lyrics, equalizer, sleep timer, tag editing:** every test for a
  removed feature (DownloadCore's 84, and the library, queue and playlist suites in PlayerCore and the app).
- **All 178 v1 UI tests:** they drove the removed library UI. The 8 flows above replace them.
- **2.1:** 2.0's header flow (`testBrowseASubfolderAndGoBack`: Back, the path and ⌘[) became the sidebar flow (flow
  2), and 2.0's relaunch flow became flow 8; 2.0's folder-list and Open Recent tests went with them. The UI suite stays
  at 8 flows.
- **Redundant core tests:** where several tests checked the same behavior, one per behavior stays. For example: one
  natural-sort test with a table of names, not one test per name. The owners list their cuts when they land.
