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
| UI (XCUITest) | 178 tests (about 166 in a gate run), about 75 min on the desktop | 8, plus 1 opt-in perf test. Runtime: measured at the gate (target under 6 min) |
| App unit | 110 | to fill in at the gate |
| PlayerCore | 678 | to fill in at the gate |
| DownloadCore | 84 | 0 (YouTube removed) |

## Behaviors and robustness cases → tests

| # | Behavior (spec §) or robustness case | Test | Level | Owner |
|---|---|---|---|---|
| 1 | Natural order ("2" before "10", Japanese names), subfolders first, only audio files, hidden files left out (§1.2) | `FolderListerTests` | core | reviewer |
| 2 | Browse a subfolder; Back, the path and ⌘[; nothing above the opened folder (§1.1) | `PracticeTests.testBrowseASubfolderAndGoBack` | UI | helper |
| 3 | A file plays the rest of its folder in order; stops after the last; Previous restarts after 3 s, else goes back; Next dimmed on the last (§1.2) | `PlayerQueueTests` (advance, end of folder, Previous rule) | core | reviewer |
| | …the same, end to end through the bar | `PracticeTests.testNextAndPreviousGoThroughTheFolder` | UI | helper |
| 4 | **Unreadable file:** greyed, "Can't play this file", skipped when chosen or reached (§1.2, §3) | `PlayerQueueTests` (skips unreadable files) and test 3's UI flow ("broken") | core, UI | reviewer, helper |
| 5 | **File moved or deleted while playing or queued:** a note, the next file plays, no crash (§3) | `PlayerQueueTests` (a file that vanishes is skipped; temporary folder) | core | reviewer |
| 6 | **Stale bookmark, folder gone or drive unplugged:** "Can't find …" or "Open … again" with Open Folder… (§3) | `FolderAccessTests` (missing folder → not found, with its name; unresolvable bookmark → reopen) | app | reviewer |
| 7 | Loop rule: repeats or forever, pause between plays, pause between loops, start order, off loops skipped with no pause, the file plays on after the last loop (§2.1). The user's X/Y/Z: order and total timeline | `LoopScheduleTests` | core | youtube |
| 8 | Loop region and pauses are sample-accurate (§2.1) | `AudioEngine` loop-region tests (adapted) | core | youtube |
| 9 | **Timing stays exact after a speed change or a seek** (§2.1) | `LoopScheduleTests` (speed and seek) | core | youtube |
| 10 | A drag makes a loop at once (at least 0.5 s; shorter = a click), Loops turns on, ⌘Z removes it (§2.2) | `PracticeTests.testALoopIsMadeByDraggingAndEditedOnItsLine` | UI | helper |
| 11 | A loop's line edits it in place: plays, forever, pause between plays, on/off, delete and undo; the band follows (§1.3, §2.2) | same test | UI | helper |
| 12 | Status line words and rounding ("Loop 2 · 1 of 3 · next in 1 s", "Loop 3 next in 2 s", "Loops done"…) (§2.3) | `LoopStatusTextTests` | app | youtube |
| 13 | The per-file pause between loops and the countdown, end to end with the user's values (§2.1, §2.3) | `PracticeTests.testTheUsersExampleCountsDownThePauses` | UI | helper |
| 14 | Marking a loop with the keyboard (⌥⌘[ then ⌥⌘]); Next and Previous Loop (§4) | `PlayerController+Loops` tests (mark, next, previous; kept from v1) | core | youtube |
| 15 | Waveform zoom around the pointer, limits, pan (§2.2) | `WaveformViewportTests` (trimmed to these) | core | youtube |
| 16 | Speed: the steps, ⌘−/⌘0, the 1.5× limit; pitch kept (§1.3, §4) | `PracticeTests.testSpeedStepsAndShortcuts`; the rate clamp in `PlayerQueueTests` | UI, core | helper, reviewer |
| 17 | Remembered: the folder, the file and its place (reopens paused), loops per file, speed (§6) | `PracticeRelaunchTests.testARelaunchRestoresTheFolderTheFileItsLoopsAndTheSpeed` | UI | helper |
| 18 | The store's round trip: loops (with per-loop on/off), the Loops switch, place, speed, volume (§6) | `PracticeStoreTests` (round trip) | core | reviewer |
| 19 | Loops follow a moved folder, matched by file name and size (§6) | `PracticeStoreTests` (moved file) | core | reviewer |
| 20 | **JSON store:** atomic writes, at most one a second; a damaged file is set aside (never overwritten) and the app starts clean, with a one-time message (§3, §6) | `PracticeStoreTests` (atomic write, debounce, corrupt file set aside) | core | reviewer |
| 21 | First launch: the big Open Folder button and the drag hint, no bar (§3) | `PracticeFirstLaunchTests.testTheFirstLaunchShowsTheEmptyState` | UI | helper |
| 22 | Every control has a VoiceOver description (§5) | `PracticeTests.testEveryControlIsLabelled` (accessibility audit) | UI | helper |
| 23 | Headphones unplugged → pause (§4) | the output-device monitor test (kept from v1) | core | reviewer |
| 24 | Check for Updates… and the daily check (kept) | `UpdateCheckTests` (kept from v1) | core | reviewer |
| 25 | Cold launch < 0.5 s (§8) | `PracticePerfTests.testColdLaunch` (`SMP_PERF=1`) | perf | helper |
| 26 | 1,000 files listed < 100 ms, off the main thread; lengths only for visible rows (§1.2, §8) | `FolderListerTests` perf case (`SMP_PERF=1`) + gate step (the `Big` fixture, the "Listed … in N ms" log line) | perf | reviewer, lead |
| 27 | Idle CPU 0%, playing ≤ 2%, memory < 60 MB (§8) | Gate steps (`top`, `footprint`) | perf | lead |
| 28 | No main-thread stall > 16 ms (§8) | Hang watchdog log (`-SMPHangWatchdog 16`) during the UI suite and the soak: zero lines | perf | lead |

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
