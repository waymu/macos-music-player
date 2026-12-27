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
| 6 | **Stale bookmark, folder gone or drive unplugged:** "Can't find …" or "Open … again" with Open Folder… (§3) | `FolderAccessTests` (3 tests: missing folder, stale bookmark, reopen) | app | reviewer |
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

## Manual checks (QA, at the gate)

These are kept out of automation because they need system panels or hardware, or because the test would be brittle:
- the Open Folder panel and Open Recent;
- dropping a folder on the window and on the Dock icon;
- the line for dropped files;
- media keys, AirPods and Now Playing;
- clicking the bar's file name while browsing elsewhere;
- the menu items and their shortcuts that the UI suite doesn't press;
- the look: nothing clipped, the Loops switch standing alone, a bar with five loops.

## What was deleted, and why

- **YouTube, library, playlists, queues, favorites, lyrics, equalizer, sleep timer, tag editing:** every test for a
  removed feature (DownloadCore's 84, and the library, queue and playlist suites in PlayerCore and the app).
- **All 178 v1 UI tests:** they drove the removed library UI. The 8 flows above replace them.
- **Redundant core tests:** where several tests checked the same behavior, one per behavior stays. For example: one
  natural-sort test with a table of names, not one test per name. The owners list their cuts when they land.
