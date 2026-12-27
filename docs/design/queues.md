# Multiple queues

Status: implemented on `feature/parity` (v1.1.0); the queue lifecycle (Edited mark, replay rules, shuffle carry)
on `theme/queues` (deep pass T2, T3, T-L8). Owner: parity.
Spec: the user's rules in `~/Developer/smp-team/parity-queues-requirements.md` (2026-12-26); defaults accepted.
Updated after the Play app deep pass (`docs/research/android-full-app-behavior.md` QM-1…QM-28) and user decisions
12–14 (2026-12-27): Android's replay rule for edited queues; no cap; new queues inherit shuffle.
Related: `docs/research/android-features.md` §4; `docs/review/android-parity.md` rows Q-2, L-34.

## Decisions (skim this)

| # | Rule | Decision |
|---|---|---|
| 1 | **Playing from a list creates a queue** | Playing from Songs, an album, artist, genre, folder, playlist or Songs search results plays in **that list's queue**. The queue is created the first time and named after the list ("Desert Bloom", "Jazz", "Songs", "Search: “rain”"). |
| 1a | Replaying a list | Its **unedited** queue becomes active again (the playing one first, then the most recent). If it holds exactly the list as shown now, playback jumps to the row you picked and the queue keeps its order, shuffled or not. Otherwise it's refilled from the list, keeping its shuffle mode. *(Changed 2026-12-27: before, an edited queue was reused and kept; QM-5.)* |
| 1a′ | **Edited queues** | Play Next, Add to Queue, dragging songs in, reordering, removing, Clear Queue and merging into a queue mark it **Edited** ("11 songs · 48 min · Edited" in its header and row). Shuffle, renaming and library changes don't. Replaying the list of an edited queue **leaves it untouched and creates a new queue** for the list, named after it (user decision 12; Android QM-6). The edited queue keeps its source, so Show in Library still works. A list that takes over an emptied queue clears the mark. |
| 1b | Several selected rows | They always get a new queue of their own ("Desert Bloom (3 songs)"). They aren't reused (Android SO-14). |
| 1b′ | Context-menu Play on **one** song | It plays just that song in **the list's queue** (Android QM-15), through rule 1a: an unedited list queue becomes that one song, an edited one is left alone. Several songs: rule 1b. |
| 1c | Empty active queue | It's filled instead of creating another queue. It takes the list's name, unless you gave it a name yourself. |
| 1d | Play Next, Add to Queue, dragging songs into the queue, Open With | These act on the current queue (and mark it Edited). Controls › **Play Selection Next** ⌥↩ and **Add Selection to Queue** ⇧⌥↩ act on the focused list's selected songs, in list order (T-L8); song tables handle the keys themselves so Return's play action doesn't fire too. |
| 1e | **Shuffle in new queues** | A new queue starts with the playing queue's shuffle mode; a list played into it shuffled starts with the song you picked (user decision 14; Android QM-17 starts it wherever it lands). A queue that already exists keeps its own mode. |
| 2 | **Delete** | From the queue list's context menu, the ⌫ key (with several selected too), or Controls › Queues › Delete Queue. There's no confirmation dialog because it's undoable with ⌘Z / ⇧⌘Z, like the rest of the app. |
| 2a | Deleting the playing queue | Playback stops. The most recently used remaining queue becomes active, paused (no autoplay). |
| 2b | The last queue | It can be emptied but not deleted. Deleting every queue keeps the active one, emptied. |
| 3 | **Merge** | Select two or more queues and choose **Merge Queues**, or drag one queue onto another. |
| 3a | Result | One queue: the first-selected queue, or the one dropped onto. It keeps its name, current song, position and shuffle. The others' songs are appended in their play order, **skipping songs already in it**, and the merged queues are removed. Undoable. |
| 3b | Merging away the playing queue | Same as deleting it: playback stops and the target becomes active, paused. Merging into the playing queue keeps playing. |
| 4 | **Per-queue state** | Each queue keeps its songs, both orders (original and shuffled), current song, resume points (the usual 7) and shuffle on/off. Switching resumes where that queue was left. |
| 4a | Global state | **Repeat mode and speed stay global**, as on Android, where both are player settings (`repeat_mode`, `playback_speed`). Volume, EQ and the sleep timer are global too. |
| 5 | **UI** | A **Queues list inside the Queue inspector**, opened with the stack button in its header, or with Controls › Queues › Show All Queues. A sidebar section would need multi-selection in the sidebar, which isn't how the current window works. (Details below.) |
| 6 | **Data** | One GRDB migration, `v3: multiple queues`, which only adds tables: `queue`, plus `savedQueueItem` for inactive queues. `queueItem` stays the active queue, so older builds and downgrades are safe. The existing queue becomes queue 1 ("Play Queue"), with no data loss. Resume points are stored per queue. Tested from the v1 and v2 schemas, and against an older build's save. No parallel system: it extends `QueueStore`, and `PlayQueue` is unchanged. Migration `v5: queue edits` adds `queue.dateModified` (NULL = unedited), also additive; tested from a v4 database. |
| 7 | Limits | **No cap** on the number of queues (user decision 13, 2026-12-27): the Play app keeps the 10 most recent (QM-4), but queues here are only ever deleted by hand. The list is ordered by recent use. **Each queue holds up to 100,000 songs**, twice the library size we design for. Playing a longer list queues 100,000 of them around the chosen song, with an alert; adding over the limit changes nothing, with an alert (see [Song limit](#song-limit-our-qm-11)). |

## UI

**Queue inspector header**

```
[⧉]  Desert Bloom                       (…)
     11 songs · 48 min
```

- **⧉** (`square.stack`) toggles between the active queue's songs and the list of all queues.
- The **…** menu holds:
  - Save as Playlist…;
  - Rename Queue…;
  - Show in Library (opens the album, folder, playlist, … the queue came from);
  - Clear Queue.

**Queues list**

```
[⧉]  Queues                              (+)
     4 queues
🔊 Desert Bloom          11 songs · 48 min
   Songs              1,204 songs · 80 hr
   Search: “rain”         6 songs · 21 min
   Jazz                  97 songs · 6 hr 2 min
```

- The playing queue is first and has a speaker glyph. The rest follow by most recent use. Each row shows its song
  count and total length.
- Double-click or Return plays the queue from where it was left and shows its songs.
- ⌫ deletes the selection. The context menu offers:
  - one queue selected: Play, Rename…, Save as Playlist…, Show in Library, Delete Queue;
  - several: Merge Queues, Delete Queues.
- Drag one queue onto another to merge it in.
- (+) creates an empty queue.

**Controls › Queues**

- The 10 most recent queues, with a checkmark on the active one. Picking one switches and keeps the play state.
- New Queue ⌥⌘N, Show All Queues, Rename Queue…, Delete Queue.

**Go to Current Song (⌘L) and Show in Library** use the queue's source: album detail, folder, playlist, artists,
genres or Songs.

## Data model

Migration **`v3: multiple queues`** adds tables only. Following the reviewer's suggestion, **`queueItem` is left
exactly as it was**: it holds the **active** queue. A build from before multiple queues (v1.0, or another build
sharing the container on this Mac) keeps working on the same database and never sees, or wipes, the other
queues.

```sql
CREATE TABLE queue (
  id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL,
  dateCreated DATETIME NOT NULL, dateUsed DATETIME NOT NULL,   -- dateUsed: last active (list order, fallback)
  isActive BOOLEAN NOT NULL DEFAULT 0,                          -- the queue whose items are in queueItem
  currentItemId INTEGER, isShuffled BOOLEAN NOT NULL DEFAULT 0, resumePositions BLOB,  -- inactive queues' state
  source TEXT,                                                   -- the list's key; NULL for one-off queues
  dateModified DATETIME                                          -- v5: last user edit; NULL = unedited (rule 1a′)
);
CREATE UNIQUE INDEX queue_active ON queue(isActive) WHERE isActive;
INSERT INTO queue (id, name, …, isActive) VALUES (1, 'Play Queue', …, 1);
CREATE TABLE savedQueueItem (                                    -- items of inactive queues
  queueId REFERENCES queue ON DELETE CASCADE, id INTEGER, trackId REFERENCES track ON DELETE CASCADE,
  position INTEGER, shuffledPosition INTEGER, PRIMARY KEY (queueId, id)
);
```

- **Source keys** are opaque to PlayerCore. The app defines them in `QueueSource` (`App/Sources/Features/Queue/QueueSources.swift`):
  - `songs`;
  - `search:<query>`;
  - `album:<artist>␟<name>`;
  - `artist:<name>`;
  - `genre:<name>`;
  - `folder:<path>`;
  - `playlist:<id>`;
  - `folder-search:<query>`.
- **The active queue's live state** is `queueItem` plus `PlayerStateStore` (UserDefaults), as before.
  `PlayerStateStore.activeQueueID` records which queue that saved state belongs to. After a database swap (e.g.
  damaged-library recovery) it doesn't match, so the queue's own row state is used instead.
- **Saves route themselves.** Every queue save carries its queue id. The store writes `queueItem` while that queue
  is active and `savedQueueItem` otherwise, so a save that lands after a switch can't touch the wrong queue.
- **Switch** (`PlayerController.switchQueue(to:autoplay:)` → `AppDatabase.switchQueue(parking:state:to:)`):
  1. pending saves are flushed;
  2. **one transaction** parks the outgoing queue (items from memory into `savedQueueItem`; current item, shuffle,
     resume points and `dateUsed` into its row), moves the incoming queue's items into `queueItem` and flips
     `isActive`;
  3. the incoming queue is installed in memory and its current song is prepared at its resume point.

  Switches are serialized.
- **The Edited mark** (`queue.dateModified`, `QueueSummary.isEdited`). `PlayerController.markQueueEdited()` sets
  it in memory for the user's own edits; the next queue save writes it **in the same transaction** as the items, so
  the two can't get out of order. `retargetQueue` (an emptied queue taken over by a list) clears it. Undo
  snapshots carry it.
- **Replay** (`play(_:startingAt:in:shuffled:)`): the list's queue is the first **unedited** queue with its source
  key in `recentQueues` (the active one first). An equal track sequence (original order) means a jump to the
  chosen *row* (by position, so a list with a song twice plays the right copy); a different one means a refill.
  Several queues can share a key (edited ones plus the list's current queue); Show in Library and ⌘L use the
  queue's own key, so they keep working.
- **Item ids** are unique per queue. That's all that's needed: resume points are stored per queue, and undo
  restores each queue's own ids.
- **Undo** (`QueueEditUndo`). A delete or merge first snapshots every queue it touches (`QueueSnapshot`): items,
  orders, state, name, source. `undoQueueEdit` writes them back with the same ids, restores the active queue in
  memory, and reselects the queue that was active (paused).
- **Library changes:**
  - deleted tracks cascade out of every queue (both tables);
  - hidden tracks (excluded folders) drop out of a queue when it's loaded;
  - merges skip songs that aren't in the library.

## Song limit (OUR-QM-11)

- A queue holds up to `PlayQueue.maxItems` songs: **100,000**.
- **Playing a longer list isn't an error.** `PlayQueue.replace` queues `PlayQueue.window(count:startingAt:)`:
  - the limit's worth of songs from the chosen song on;
  - moved back when the chosen song is near the end, so the queue is still full;
  - from the top for a list's Play and Shuffle All.

  `PlayerController.queueNotice` becomes `.listShortened`, and the main window shows the alert "Not All Songs Were
  Added to the Queue" ("…so songs 3 to 100,002 of these 100,004 were added, including the one you chose.").
- **Why a window, not an error.** The error came from `replace`, after `play(_:in:)` had already created or switched
  to the list's queue. So playback stopped, an empty "Songs" queue was left behind, and the error was only logged.
  Now nothing about the list can fail once a queue is touched: an empty list returns before any change, and a long
  list is cut to fit.
- **Adding over the limit** (Add to Queue, Play Next, dropping songs in, Open With, Merge) changes nothing. The
  alert "Couldn’t Change the Queue" says "A queue can hold up to 100,000 songs."
- The same alert shows any queue action that fails with no song to show it on: a queue that couldn't be created,
  switched or saved. Song errors stay in the player bar.
- **Why 100,000.** We design for libraries of about 50,000 songs (OUR-EDG-1), so Songs › Play has to fit whole, with
  room to spare. It was 30,000, like Android's source (`TooManyPlayQueueItemsException`, android-features.md §4.1);
  the Play app tests never got near that. Costs at the limit, from `LibraryPerformanceTests.queueAtTheLimit` and
  `playerQueueAndPlaylists` (`SMP_PERF=1`, release, in-memory database unless noted):

  | | 100,000 songs | 50,000 songs |
  |---|---|---|
  | Build the queue and load the song (main actor, once per play) | 52 ms | 18 ms |
  | Check the queue on a library change (main actor) | 28 ms | 14 ms |
  | Restore at launch | 0.1–0.12 s | 0.06 s |
  | Save, after each edit (GRDB's writer, debounced 250 ms) | 0.19 s; 0.4 s on disk | 0.09 s |
  | Switch to another queue / back (parks the rows / restores them) | 0.27 s / 0.38 s | |
  | Memory (`QueueItem`s, both orders) | 3.1 MB | 1.6 MB |
  | Database (`queueItem` rows) | 3.1 MB | |

  Saves insert each row with one cached statement that skips songs deleted meanwhile, so they don't bind one SQL
  variable per song. The Queue inspector's `List` wasn't measured at 100,000 rows; the Songs table already shows
  50,000.

## Tests

- **`QueueStoreTests`:**
  - migration from v1 and v2: queue 1, items, orders and FKs intact; cascades still work;
  - per-queue saves;
  - list counts, durations, sources and recency;
  - snapshot round trip;
  - reserved ids after a delete.
- **`QueueStoreTests`:** migration from a v4 database (the Edited mark starts NULL).
- **`QueueEditedStateTests`:** each edit marks the queue (Play Next, Add to Queue, insert-and-play, remove, move,
  clear); shuffle, rename and library changes don't; the mark survives relaunch; a take-over clears it; delete and
  merge undo restore it; merges mark their target, active or not.
- **`QueueReplayTests`:** unedited queue refreshed (a song added, the list reordered, shuffle mode kept); unchanged
  shuffled queue jumps and keeps its order; a song twice; edited queue kept plus a new queue (also for the playing
  queue, and after every kind of edit); the new queue is reused next time; no cap.
- **`ShuffleCarryTests`:** a new queue takes the playing queue's shuffle mode, with the chosen song first; Play
  without a chosen song starts a fresh shuffled order; New Queue too; existing queues keep their mode.
- **`MultipleQueuesTests`:**
  - play from a list (create, reuse plus jump, refresh, fill an empty queue, one-off sources, shuffle);
  - switching (full state, play state, A → B → A, relaunch);
  - delete (playing queue, several, last queue) plus undo;
  - merge (dedupe, target keeps its song and position, merging the playing queue, merging into the playing
    queue, inactive target) plus undo;
  - names;
  - library deletions.
- **`QueueLimitTests`:** a list over the limit (synthetic in-memory tracks) queues the window around the chosen
  song, keeps the other queue and leaves nothing empty; near the end; Play and Shuffle All; adding and merging at
  the limit change nothing and set the notice. **`PlayQueueTests`:** the window.
- **Performance (opt-in, `SMP_PERF=1`):** `queueAtTheLimit` (the table above).
- **AppTests (`ParityRegressionTests.queueSourceKeysRoundTripToTheirLists`):** source keys map back to their lists.
- **UI (`QueueLifecycleTests`):** "Edited" in the header after Add to Queue; replaying an edited album makes a
  second queue; a playlist's new song is in its queue on replay; the song menu's Play uses the Songs queue; shuffle
  stays on for a new album queue; ⌥↩ / ⇧⌥↩ on a selection.
- **UI (`ParityTests`):**
  - an album gets its own queue and the Songs queue stays (switch back by double-click);
  - delete plus ⌘Z;
  - Merge Queues;
  - rename.
