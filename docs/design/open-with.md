# Opening files from Finder

Status: C5 (v1.0.0) and G1 (v1.1.0) implemented on `feature/parity`. Rows M-8 and M-9 in
`docs/review/android-parity.md`. Several files, mixed sets and Repeat One: deep-pass theme T-P4 (gap rows OUR-SYS-5 and
SYS-8; Android behavior SYS-8 in `docs/research/android-full-app-behavior.md`).

- **The rule.** Files arrive in Finder's order (Open With, or dropped on the Dock icon). Open With never replaces a
  queue. `PlayerController.playFromFinder` decides:
  - every file is a library song: they play next (C5, below);
  - any file isn't in the library: **all** of them play on their own, in Finder's order, library songs included
    (T-P4). Nothing is dropped and no queue changes.
  - Until T-P4, several outside files played only the first, and outside files mixed with library songs were
    ignored silently.
  - A mixed set isn't split (library songs into the queue, the others on their own): that would make two things to
    play and no single order. Playing the whole set as Finder files keeps one rule: what you opened plays in the order
    you opened it, then your queue comes back.
- **Library files (C5, P0).**
  - Open With (or dropping on the Dock icon) used to **replace the whole queue** with no undo, playing several
    files in dictionary order.
  - Now the files are inserted after the current song, in Finder's order, and the first one plays
    (`PlayerController.insertAndPlay`). That matches what `AppDelegate` documented.
  - The rest of the queue, and any other saved queues, stay as they were.
- **Files outside the library (G1, v1.1.0; several files T-P4).**
  - Android plays one file in a separate "external" session that never touches the library queue (its Open With
    sheet). We do the same with `PlayerController.playTransient`: the files play on their own, and every queue
    (including the active one's current song and position) stays as it was. Android opens one file at a time; on the
    Mac a selection of several plays as a sequence.
  - The player bar shows the file's title and "From Finder · Artist" ("From Finder · 2 of 3 · Artist" for several
    files), with ✕ (Back to the Queue). Its context menu offers Add Folder to Library… and Show in Finder. There's no
    song menu, favorite heart or Get Info, because they play as files, not library songs (also a library song in a
    mixed set).
  - Moving through them:
    - Next plays the next file; Previous the one before, or restarts a file played for more than 15 s (the queue's
      rule). Next on the last file and Previous on the first bring the queue's song back, keeping the play state.
    - When a file ends, the next one follows gaplessly. After the last one the queue's song comes back, paused where
      it was.
  - Repeat. Android's sheet has a repeat button of its own that only toggles "repeat this file" (NONE ↔
    REPEAT_COMPOSITION). The Mac has one Repeat control, mapped like this:
    - Repeat One loops the file playing, gaplessly (Android's toggle).
    - Repeat All repeats the queue, so the Finder files end as with Off and the queue comes back. A Repeat All left on
      for the queue doesn't trap a Finder file in a loop.
    - Stop After Each Song, and Stop After Current Song (also the sleep timer's Finish Current Song): when the file
      ends, the queue's song comes back, paused. Opening files clears a pending Stop After Current Song.
  - These also bring the queue's song back: ✕; playing anything from a list or the queue; switching queues.
  - Seek, pause and speed work as usual. Shuffle doesn't apply: the files keep Finder's order. Closing the window
    keeps playing (Android's "Keep playing after window closing", on by default). It isn't persisted: a relaunch shows
    the queue.
- **Edge cases.**
  - A file that can't be played is skipped (its error is logged); when none can, nothing changes.
  - Tags are read like a scan, six files at a time with a 6 s limit each (`LibraryScanner.tracksOutsideLibrary`), so a
    hung network volume can't hold up the open. A file whose tags can't be read shows its file name.
  - Each open numbers its files -1, -2, …, so they never match a library song. Now Playing keys artwork by file.
  - A library song hidden by an excluded folder counts as outside the library.
  - Opening files while Finder files play: library songs only go into the queue as usual (which ends the Finder files);
    otherwise the new set replaces the old one.
  - On a cold launch the files wait until the library and the queue have loaded.
  - macOS normally sends a selection as one open event. If it ever split one into several events, the later batch
    would replace the earlier one.
- **Tests.** PlayerCore `TransientPlaybackTests` (order, gapless, Next/Previous, repeat modes, Stop After, unplayable
  files, routing of outside, mixed and library-only sets, queues untouched). UI: `OpenWithTests` opens a mixed set at
  launch through the Debug-only `-SMPOpenFiles path:path` argument (XCUITest can't hand several files to the app as
  Finder does) and checks the order and the "n of 3" subtitle. QA.md step 45 covers the real Finder path.
