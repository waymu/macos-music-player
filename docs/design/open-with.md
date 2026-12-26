# Opening files from Finder

Status: C5 implemented on `feature/parity`; G1 waits for a user decision. Rows M-8 and M-9 in
`docs/review/android-parity.md`.

- **Library files (C5, P0).**
  - Open With (or dropping on the Dock icon) used to **replace the whole queue** with no undo, playing several
    files in dictionary order.
  - Now the files are inserted after the current song, in Finder's order, and the first one plays
    (`PlayerController.insertAndPlay`). That matches what `AppDelegate` documented.
  - The rest of the queue, and any other saved queues, stay as they were.
- **Files outside the library (G1, proposed for v1.1.0).**
  - Android plays them in a separate "external" session that never touches the library queue.
  - The macOS version would be a transient "From Finder" item: the player bar shows a small badge and ✕;
    next, previous and shuffle are disabled; speed is 1×; at the end it returns to the queue's current song,
    paused.
  - It breaks the player's "every item is a library track" assumption. That's about a day of work with tests,
    so it waits for the user's call.
  - Until then, the existing "Add its folder?" prompt stays.
