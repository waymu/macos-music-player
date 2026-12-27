# Opening files from Finder

Status: C5 (v1.0.0) and G1 (v1.1.0) implemented on `feature/parity`. Rows M-8 and M-9 in
`docs/review/android-parity.md`.

- **Library files (C5, P0).**
  - Open With (or dropping on the Dock icon) used to **replace the whole queue** with no undo, playing several
    files in dictionary order.
  - Now the files are inserted after the current song, in Finder's order, and the first one plays
    (`PlayerController.insertAndPlay`). That matches what `AppDelegate` documented.
  - The rest of the queue, and any other saved queues, stay as they were.
- **Files outside the library (G1, v1.1.0, implemented).**
  - Android plays them in a separate "external" session that never touches the library queue. We do the same
    with `PlayerController.playTransient`: the file plays on its own, and every queue (including the active one's
    current song and position) stays as it was.
  - The player bar shows the file's title and "From Finder · Artist", with ✕ (Back to the Queue). Its context
    menu offers Add Folder to Library… and Show in Finder. There's no song menu, favorite heart or Get Info,
    because it isn't a library song.
  - These bring the queue's song back:
    - Next / Previous (keeping the play state);
    - playing anything from a list or the queue;
    - switching queues;
    - the file's end (paused there).
  - Seek, pause and speed work as usual. It isn't persisted: a relaunch shows the queue.
  - Mixed opens (some files in the library, some not) play the library ones next; only a lone outside file plays
    on its own.
