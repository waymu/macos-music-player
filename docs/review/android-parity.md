# Android parity review: matrix and fix plan

Written 2026-12-26 on `feature/parity` by the parity lead, with two read-only audit passes (library and details;
playlists, editor, settings and media). Design notes: `docs/design/sleep-timer.md`, `docs/design/queues.md`.

## 1. Scope and method

- **Upstream:** `github.com/Anrimian/music-player`, cloned read-only to `~/Developer/anrimian-music-player`.
  - **There is no upstream diff to review.** The default branch `master` is at `20811003` (2026-10-15). That's the
    exact commit `docs/research/android-features.md` was written from.
  - `develop` and `release` are one commit *behind* master (`08e0d914d`, a privacy-policy edit).
  - The newest tag is `v1.0.3` (2026-09-05).
  - So this review re-checks the spec, the release notes (v0.9.6.1 to v1.0.3 on GitHub), `values/strings.xml`, the
    menu XML and the settings screens against **our code**.
- **Re-verified on current upstream:**
  - `sleep_timer_play_last` is dead code. The setter `SleepTimerInteractor.setPlayLastSong` is never called and the
    getter `SettingsRepository.isSleepTimerPlayLastSong` is never read
    (`D/interactors/sleep_timer/SleepTimerInteractor.kt:63`).
  - Upstream has **one queue**: a single `play_queue` table with no queue id (DB v20).
  - Both of the user's explicit asks are therefore new features, not ports.
- **Status values:**
  - **done**;
  - **partial**;
  - **missing**;
  - **better**: done, and deliberately improved over Android;
  - **by design**: deliberately different, with the reason given;
  - **N/A**: no macOS equivalent.
- **Priority:**
  - **P0:** an existing feature is wrong or broken in a way a user notices;
  - **P1:** a missing Android feature users would expect;
  - **P2:** polish.
- **Effort:** S (< 2 h), M (½–1 day), L (> 1 day).
- **Path prefixes:**
  - upstream: `D/` domain, `DA/` data, `UI/` app ui, `RES/` app res (as in android-features.md);
  - ours: `A/` = `App/Sources/`, `PC/` = `Packages/PlayerCore/Sources/PlayerCore/`.
- **"Branch"** in the status column means fixed on `feature/parity` (commit listed in §4).

## 2. Headline findings

**P0: existing features that are wrong**

| # | Finding | Fix (on branch) |
|---|---|---|
| P0-1 | Controls › Repeat › **"Stop After Current Song"** is Android's *persistent* "Play once" mode. It stops after **every** song, replays the same song on the next Play, and survives a relaunch. The label promises a one-shot it doesn't do. | Rename it **Stop After Each Song**. Add a real one-shot **Stop After Current Song** (explicit ask, §3.3). |
| P0-2 | **Undoing "Exclude from Library"**, or removing an excluded folder in Settings, doesn't bring the songs back until relaunch. `include()` relies on a scan, which finds no change (`A/Library/LibraryModel.swift:233-238`). The same applies when re-adding a folder that held excluded songs. | Reload tracks right after un-hiding. App test added. |
| P0-3 | **⌘I / ⇧⌘R act on the playing song, not the selected row**, though song context menus show those shortcuts for the selection (`A/App/AppCommands.swift:33-38`). A user can edit the wrong song's tags. | File › Get Info and Show in Finder act on the focused list's selection (`FocusedValues.selectedSongs`) and fall back to the current song. UI test added. |
| P0-4 | Removing a library folder nested in another one deleted tracks the other folder still covers, with their playlist entries and loops (`PC/Persistence/FolderStore.swift:71`). | **Already fixed by the reviewer** (`93ed418` on `review/simplify`, in for-lead). Not duplicated here. |

**The user's explicit asks**
- **Sleep timer: wait until the last song finishes.**
  - Built as **Controls › Sleep Timer › Finish Current Song**, a remembered toggle that's also in the Custom sheet.
  - When time is up, the song plays to its end, then playback stops.
  - Shipped together with a standalone **Controls › Stop After Current Song** (also in the Dock menu), which uses
    the same mechanism and the same player-bar chip.
  - See `docs/design/sleep-timer.md`.
- **Multiple queues.**
  - Named queues, each with its own songs, order, shuffle and position. One is active.
  - Switch from the Queue inspector's title menu or **Controls › Queues**; create with **New Queue ⌥⌘N**.
  - Hold ⌥ on **Play** in any context menu for **Play in New Queue**.
  - GRDB migration `v3`, tested from the v1 and v2 schemas. See `docs/design/queues.md`.

**Totals** (counted from the rows below): see §5.

## 3. Parity matrix

### 3.1 Queue (Q)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| Q-1 | Model | One persistent queue; two orders (`position`, `shuffledPosition`); current item by id; max 30,000; duplicates allowed (`DA/database/entities/play_queue/PlayQueueEntity.kt`, `D/interactors/player/LibraryPlayerInteractor.kt`) | done | `PC/Playback/PlayQueue.swift`. Our limit is 100,000, and a longer list plays a window around the chosen song (OUR-QM-11, `docs/design/queues.md`). | — | — | — |
| Q-2 | **Multiple queues** | **None in the public source** (single table, DB v20). The full Play app "keeps recent queues by source" (§3.14 FA-1). | **branch** (new) | User ask, with the user's rules (`parity-queues-requirements.md`) | Playing from a list plays in that list's queue (created the first time, reused after); a Queues list in the Queue inspector (play, rename, Save as Playlist, Show in Library); delete and merge, both undoable; migration v3 (`docs/design/queues.md` › Decisions) | ask | L |
| Q-3 | Play now | Replace the queue with the visible list, start at the tapped row; shuffle leaves the tapped item at a random index (quirk) (§4.2) | better | Shuffle moves the started item to the front (`PlayQueue.replace`) | — | — | — |
| Q-4 | Play next | Insert after the current item in **both** orders; on an empty queue the first item becomes current, prepared but not played (§4.3) | done | `PlayQueue.insertNext`, `PlayerController.queueDidChange` | — | — | — |
| Q-5 | Add to queue | Append to both orders (§4.3) | done | `PlayQueue.append` | — | — | — |
| Q-6 | Feedback toast | "Song X will be played next" / "N songs added to end of play queue" (§4.3) | by design | No toast, per B0.4 (the queue updates in view) | Optional VoiceOver announcement (X-9) | P2 | S |
| Q-7 | Shuffle on/off | On: reshuffle everything, current item first. Off: keep playing in original order. Persisted (§4.4) | done | `PlayQueue.setShuffled`; shuffle is now per queue (Q-2) | — | — | — |
| Q-8 | Repeat modes | Do not repeat / Repeat queue / Repeat song / **Play once** (stays on the song) (§4.5, `RES/values/strings.xml` `play_once`) | done, **P0 label** | Mode 3 was labelled "Stop After Current Song" (P0-1) | **branch:** "Stop After Each Song" | P0 | S |
| Q-9 | Repeat button cycle | Notification cycles NONE → ONCE → QUEUE → SONG | by design | Player-bar click cycles Off → All → One; right-click shows all modes (B7) | — | — | — |
| Q-10 | Next | Always wraps last → first; keeps play state (§4.6) | done | `PlayerController.next` | — | — | — |
| Q-11 | Previous | > 15 s restarts the song; otherwise goes to the previous **playable** item, wrapping to the last (§4.6) | done | `PlayerController.previous` | — | — | — |
| Q-12 | Skip to item | Tap = select, play state kept; tapping the cover plays (§4.6) | by design | Double-click or Return jumps and plays; on the current row it toggles (B8.1, Finder model) | — | — | — |
| Q-13 | Remove + undo | Swipe or menu; single-slot snackbar Cancel restores the exact place; removing the current item makes the next one current (§4.7) | better | ⌫, swipe, menu; multi-step ⌘Z/⇧⌘Z (`A/Features/Queue/QueueView.swift`) | — | — | — |
| Q-14 | Reorder | Drag; adjacent swaps in the active order only (§4.7) | done | Multi-row `.onMove` in the active order | — | — | — |
| Q-15 | Clear queue | No confirmation, no undo (§4.7) | better | Undoable "Clear Queue" | — | — | — |
| Q-16 | Save as playlist | Creates a playlist from the queue in active order (§4.7) | done | Queue `…` › Save as Playlist… | — | — | — |
| Q-17 | Resume points | Per item, 7 kept; < 15 s or > end−10 s saved as 0 when skipping (§4.8) | done | `PC/Playback/ResumePositions.swift`; kept per queue (Q-2) | — | — | — |
| Q-18 | Launch | Prepare the current item at its saved position, paused; never autoplay (§4.8) | done | `PlayerController.restore` | — | — | — |
| Q-19 | Unplayable files | Skip to next (stop at the end, no wrap), mark `corruptionType` in the DB, NOT_FOUND → missing (§4.9) | partial | Skip and stop behaviour done. The mark is session-only (`unplayableTrackIDs`); not-found isn't fed to Missing Files. | Set `missingSince` on a not-found error; keep the error kind per track for the row hint (X-7) | P2 | S |
| Q-20 | Library changes | Cascades remove items; a changed current file is re-prepared at the same position (§4.7) | done | `PlayerController.setLibrary`; cascades into inactive queues (FK) | — | — | — |
| Q-21 | Queue rows | Cover · title · artist ● duration; current item highlighted; auto-scroll that doesn't always snap to the top (v0.9.8.2) | done | 3 s user-scroll grace (B8.1) | — | — | — |
| Q-22 | Queue row title | Honours "show file name" (`DA/database/dao/play_queue/PlayQueueDao.kt`) | partial | The queue always shows titles (`QueueView.swift:237`) | Use one `Track.title(showsFileName:)` helper everywhere (X-3) | P2 | S |
| Q-23 | Queue count | Header "N songs" | done | "N songs · total duration" | — | — | — |

### 3.2 Player and transport (P)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| P-1 | Player bar | Cover, title, artist, seek bar with times, prev/play/next, repeat, shuffle, speed chip, timer chip, volume chip, song menu (§5.7) | done | `A/Features/Player/*` (B7) | — | — | — |
| P-2 | No current song | "No current song" / "Unknown author" / 00:00; controls disabled | done | "Not Playing"; transport disabled | — | — | — |
| P-3 | Error display | Error text under the controls (§4.9) | done | Red subtitle with the error (`PlayerBar.swift` subtitle) | — | — | — |
| P-4 | Seek | Preview while dragging, commit on release, save the resume point (§5.2) | done | `PlayerSeekRow` | — | — | — |
| P-5 | ±10 s | Fast-forward/rewind; ignored past the end (§5.2) | done | ⌥⌘→ / ⌥⌘←; `skipForward` guard | — | — | — |
| P-6 | Hold prev/next | Repeat-seek: 500 ms, then 400 ms, then 200 ms after 5 repeats (`SH/.../RepeatListener.java`) | partial | Fixed 400 ms (`PlayerHoldButton`) | Speed up after 5 repeats | P2 | S |
| P-7 | Media keys | PAUSE/STOP also toggle (quirk); FF/RW keys ±10 s (§5.2) | better | Pause pauses. ±15 s Control Center buttons are disabled on purpose so next/previous show (B17). | — | — | — |
| P-8 | Speed | 0.25–2.00×, step 0.01, −/+ with hold, Reset, live, pitch kept, persisted (§5.3) | done | Popover step 0.05 plus the Controls › Playback Speed menu (B11) | — | — | — |
| P-9 | Balance | L/R gain 0–100 % each, Reset (§5.4) | done | Equalizer window balance slider, snaps to centre, "Left/Right %" text (`EqualizerView.swift:128-148`) | — | — | — |
| P-10 | Skip silence | Off by default; skip silences > 2 s (§5.5, v1.0.2) | missing | — | Settings › Playback toggle; a silence-detecting tap in the engine graph | P2 | L |
| P-11 | Audio focus and ducking | Duck to 50 % on notifications; pause on calls; resume after a transient loss (§5.6) | N/A | macOS has no audio-focus arbitration between apps | — (documented drop) | — | — |
| P-12 | Device removed | Pause when headphones/BT disconnect (`pause_on_audio_device_remove`, default on, v1.0.2) | done | Settings › "Pause when headphones are disconnected" (`PlayerController.audioOutputDeviceDidChange`) | — | — | — |
| P-13 | Zero volume | Pause when system media volume reaches 0 (`pause_on_zero_volume_level`, default on) | by design | On a Mac, muting the system doesn't mean "stop the music" (Music.app doesn't pause) | — (documented drop) | — | — |
| P-14 | Bluetooth auto-play | Play on BT connect after a delay; ignore Play for 3 s after connect; treat unknown events as play/pause (all off by default) | N/A | AirPods connecting to a Mac shouldn't start music; HID events go through MPRemoteCommandCenter | — (documented drop) | — | — |
| P-15 | Output device | System route only | by design | System Sound settings / Control Center; the engine follows the default device (`AudioDevices`) | — | — | — |
| P-16 | Volume | Chip shows **system** volume with a slider (v0.9.8) | by design | App volume slider and mute (B7); system volume through the keyboard | — | — | — |
| P-17 | Resume on launch | Paused at the saved position | done | Q-18 | — | — | — |
| P-18 | External player | Opening a file outside the library plays it in a separate "Play File" session that doesn't touch the queue; repeat toggle; keep-in-background option (§12.5) | by design | Open With queues the file after the current song and plays it; it offers to add the folder (`AppModel.open`) | Optional: open into a new queue named after the file (Q-2) instead of editing the current queue | P2 | S |

### 3.3 Sleep timer and stopping (ST)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| ST-1 | Duration input | Free HH:MM:SS (0–99 h), default 30 min, remembered; no presets (`UI/sleep_timer/**`) | better | Presets 15/30/45/60/120 min plus a Custom sheet (h/min), remembered (B10) | — | — | — |
| ST-2 | Counts only while playing | Ticks only in PLAY (v1.0.2 "Sleep timer will no longer run if playback is paused") (`SleepTimerInteractor.kt:79-94`) | done | `SleepTimer.advance` | — | — | — |
| ST-3 | At zero | Pause, no fade; timer off (`onTimerFinished`) | done | Pause; timer off | — | — | — |
| ST-4 | Remaining time | Chip `[HH:]MM:SS` while running; dialog "Playing will be stopped in" | done | Player-bar chip plus popover "Playback stops in" | — | — | — |
| ST-5 | Persistence | Not restored after restart | done | Same | — | — | — |
| ST-6 | **Finish the last song** | `sleep_timer_play_last` stored, **never used** (dead code, re-verified) | **branch** (new) | User ask | Sleep Timer › **Finish Current Song** (remembered; also in the sheet). At zero: let the song end, then stop. A forever loop never ends, so the timer pauses then. | ask | M |
| ST-7 | **Stop After Current Song** (one-shot) | Not in Android (only the persistent "Play once" mode, Q-8) | **branch** (new) | User ask | Controls › Stop After Current Song (Dock menu too). Stops at the end and moves to the next song, paused. Clears itself. The chip shows "⏹ m:ss" until the song ends. | ask | S |
| ST-8 | Fade-out | None | by design | Not requested; with Finish Current Song nothing gets cut off | — | — | — |
| ST-9 | Pause/Resume states | PAUSED state exists but is unreachable | N/A | — | — | — | — |

### 3.4 Library browsing (L)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| L-1 | Categories | Songs, Folders, Artists, Albums, Genres via a title popup (`RES/menu/library_categories_menu.xml`) | done | Sidebar plus ⌘1–⌘5 | — | — | — |
| L-2 | Restore the open category | `selected_library_screen` | done | `A/Views/MainWindow.swift:12` | — | — | — |
| L-3 | Restore detail screen and folder chain | Restored on launch (§1.3) | missing | `Navigator.path` isn't persisted | `@SceneStorage` of `[Route]`, dropping routes that no longer resolve | P2 | S |
| L-4 | Restore scroll positions | Per list (§1.3) | missing | — | Persist the top row id per view | P2 | M |
| L-5 | Detail closes when its entity disappears | §3.4 | by design | Shows "Not Found"; renames are followed | Pop the route automatically | P2 | S |
| L-6 | Song rows | Cover · title · artist ● duration [● hint] | better | Table columns, customisable (B4.1) | — | — | — |
| L-7 | Empty states | "No songs found on the device", etc. | done | `ContentUnavailableView`s, "Add Your Music" | — | — | — |
| L-8 | Play-all FAB | Plays the visible list; long-press toggles shuffle | partial | Songs has only "Shuffle All" (`SongsView.swift:40-48`); folders too | Toolbar **Play** next to Shuffle | P2 | S |
| L-9 | Artists | name · N songs ● N albums; album-only artists listed (§1.2) | done | `ArtistsView.swift:88-95` | — | — | — |
| L-10 | Artist detail | Albums strip, songs, Play all, Rename in the toolbar (`RES/menu/library_artist_items_menu.xml`) | partial | No header `…` menu (Rename is in the list row's menu only) | Header `…` menu like album detail | P2 | S |
| L-11 | Albums | cover · name · [artist] ● N songs | done | Grid; shows "Unknown Artist" where Android omits it | Omit the artist line when nil | P2 | S |
| L-12 | Album detail | Order disc, track (nil first), file name; Edit; Play all | done | `AlbumDetailView.swift`, disc sections | — | — | — |
| L-13 | Genres and genre detail | name · N songs ● duration; empty message | done | `GenresView.swift` | — | — | — |
| L-14 | Genre detail Rename | Toolbar menu | partial | List row only | Header `…` menu | P2 | S |
| L-15 | Songs sort | Name, File name, Artist, Date added, Duration, Size; default Date added desc | by design | Header sort on any column; Date/Size/File-name columns are hidden by default | View › Sort By ▸ with every key plus Ascending/Descending (B16) | P2 | M |
| L-16 | Folders sort | Name, File name, Date added, Duration, Size; recursive keys | partial | Recursive keys exist but the table has no Date Added/Size columns (`FolderTable.swift:209-220`) | Add hidden Date Added/Size columns | P2 | S |
| L-17 | Artists/Genres sort default | Song count desc | by design | Name asc; switching to Song Count starts ascending | Song Count should default to descending | P2 | S |
| L-18 | Collation | BINARY, case-sensitive (quirk) | better | Folded, numeric-aware (`SortKey.swift`) | — | — | — |
| L-19 | "Show file name" in the sort dialog | Checkbox in the Songs/Folders sort dialog | partial | Settings only | Also a View-menu toggle | P2 | S |
| L-20 | Title column sorting with file names shown | — | issue | With "show file names" on, the Title column shows file names but sorts by title (`SongTableModel.swift:22`); the folder Name column shows titles but sorts by file name | Sort by what is shown | P2 | S |
| L-21 | Search | Live; songs match title/file name or artist; albums name or album artist (§3.3) | better | Debounced 150 ms, off main, multi-token, diacritic-insensitive; also matches album | — | — | — |
| L-22 | Folder search scope | **Global** from any folder | by design | Scoped to the current subtree (§14.4 #5) | — | — | — |
| L-23 | Folder search fields | Honour show-file-name | partial | Ignore the setting (`LibraryIndex+Queries.swift:136`) | Reuse `searchTracks` matching | P2 | S |
| L-24 | Tap-to-play | Replace the queue with the visible list (§3.5) | done | `SongListLogic.playRequest` | — | — | — |
| L-25 | Multi-select order | Selection order (quirk) | by design | Table order (§14.4 #13) | — | — | — |
| L-26 | Tap a song inside Folders | Queue = visible items **with subfolders expanded** (`LibraryFoldersInteractor.kt:171-181`) | by design | Plays the folder's own songs; android-ui B4.6 wrongly calls this "matching Android" | Keep (Finder-like); doc corrected here | — | — | — |
| L-27 | Folder Play / Next / Queue order | Recursive, subfolders first, **in the current sort** | partial | Always file-name order (`ContainerMenus.swift:68`) | Pass the view's sort through | P2 | S |
| L-28 | Multi-select actions | Play · Select all · Play next · Queue · Playlist · Send · Delete | done except Share | Native table multi-select, ⌘A, menu, ⌘⌫ | Share (X-8) | P2 | S |
| L-29 | Multi-select in Artists/Albums/Genres/roots | Play · Next · Queue · Playlist · Send | missing | Single-selection lists; no grid selection | `Set` selection; menus act on all in list order | P2 | M |
| L-30 | Swipe = Play next | Short swipe on rows | N/A | No swipe on Mac tables | Menu-bar **Play Next ⌥↩ / Add to Queue ⇧⌥↩** on the focused selection (reuses `selectedSongs`) | P2 | S |
| L-31 | Song menu | Play, Next, Queue, Playlist, Edit tags, Show in folders, Send, Delete (`RES/menu/composition_actions_menu.xml`) | done except Share | `SongContextMenu.swift` plus Show in Finder | Share… | P2 | S |
| L-32 | Folder / root / album / artist / genre menus | §3.6 | done (by design: no in-app rename/move/delete of folders) | `ContainerMenus.swift` | Share… | P2 | S |
| L-33 | ⌘I / ⇧⌘R shortcuts | — | **P0, branch** | P0-3 | Focused selection | P0 | S |
| L-34 | Play from a list | Replaces the single queue | **branch** (new) | Q-2 | Every Play / double-click / Shuffle passes its list as the queue source (album, artist, genre, folder, playlist, Songs, search results); selections get a queue of their own | ask | M |

### 3.5 Folders and file operations (F)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| F-1 | Roots, drill-down, path header, go to root | §3.7 | done | `FoldersView.swift`; title menu lists ancestors | Back with ⌘[ | P2 | S |
| F-2 | Show in folders | Opens the chain and highlights the row (§3.6) | done | `AppModel.showInFolders` | — | — | — |
| F-3 | Rename **file** | Base name editable, extension kept, " (n)" on conflict (§10.4) | **branch** (v1.1) | Get Info's File tab is read-only (`GetInfoView.swift:291`) | Editable name in Get Info › File with a fixed ".ext"; alert if the name exists; move detection keeps the track id | P1 | M |
| F-4 | Rename/move/cut/paste/delete **folders** | §3.7, §10.4 | by design | Finder does these. FSEvents plus file-id move detection keep ids, playlists and loops (B21 "not planned"). | — | — | — |
| F-5 | Delete files | Confirm; no undo | better | Move to Trash with a confirmation; failure alert | Move off the main actor for big selections | P2 | S |
| F-6 | Hide/exclude folder with undo | Snackbar Cancel | **P0, branch** | P0-2 (undo didn't reload) | Edit › Undo Exclude Folder | P0 | S |
| F-7 | Excluded-folders list | Sorted by add time; remove with undo | partial | Sorted by path; "−" has no undo (`SettingsView.swift:88-109`) | Undo on the Settings window | P2 | S |

### 3.6 Scanning and missing files (S)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| S-1 | Minimum duration | Default 10 s, 0–120 s; filtered rows deleted | better | Hides instead of deleting. The text field isn't clamped and every stepper click triggers a full scan (`SettingsView.swift:115-122`). | Clamp in the setter; debounce ~1 s | P2 | S |
| S-2 | Allowed extensions | Setting with 17 defaults; Change/Restore (v1.0.2) | missing | Fixed set (`AudioFileTypes.swift:6-8`) | Settings › Library field plus "Restore Default" | P2 | M |
| S-3 | Manual rescan | "Rescan media storage" → "Scanning completed". (It does **not** re-read all tags; spec §2.4 corrected.) | done | Settings, File menu, root "Rescan Folder"; no completion feedback | Show scan progress in the sidebar status row | P2 | S |
| S-4 | Change detection | Content observer, 500 ms | done | FSEvents, 1.5 s debounce | — | — | — |
| S-5 | Move detection | Catalog `_ID` | done | file id plus size | — | — | — |
| S-6 | Missing files | Banner (N), dialog, Remove with confirmation, 90-day purge (§12.3) | done | Sidebar row, Settings row, sheet. The purge only runs when a scan has changes. | Purge at launch too | P2 | S |
| S-7 | Unmounted drives | Treated as missing | by design | Left untouched (safer); rows look playable | Dim rows under unavailable roots | P2 | S |
| S-8 | Date added | Catalog DATE_ADDED | issue | First-scan time, so the whole first import shares one timestamp (`LibraryStore.swift:128`) | Use the file's added/creation date on first insert | P2 | S |
| S-9 | "3/12" track numbers | null (quirk) | better | Leading integer | — | — | — |

### 3.7 Small details (X)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| X-1 | Durations | `mm:ss` / `hh:mm:ss` | by design | `m:ss` / `h:mm:ss` (B0.5). Get Info rounds instead of truncating (`GetInfoView.swift:301`). | Use `Formatting.duration` in Get Info | P2 | S |
| X-2 | Unknown placeholder | "Unknown author" | done | "Unknown Artist" | — | — | — |
| X-3 | "Show file name" scope | Everywhere (queue, playlists, notification) | partial | Song and folder tables only | One helper used everywhere | P2 | S |
| X-4 | Plurals | one/other | mostly | "Remove 1 songs" (`MissingFilesView.swift:39`); hand-rolled plurals in Settings | Use `Formatting.songCount` | P2 | S |
| X-5 | Confirmations | Delete songs/folder/playlist; missing-files remove | done | Remove-root copy differs between Folders and Settings | One message | P2 | S |
| X-6 | Undo | Snackbars (§12.7) | better | ⌘Z for queue, playlist, loops, exclude (P0-2 fixed); not for Settings' excluded-folder removal (F-7) | — | — | — |
| X-7 | Corruption hints | 8 reasons, row at 50 % alpha (§13.4) | partial | "File not found" or generic, session-only (`SongTableCells.swift:17-21`) | Keep the error kind per track | P2 | S |
| X-8 | Share ("Send") | Every menu and selection (§12.2) | missing | — | `ShareLink` "Share…" in song and container menus | P2 | S |
| X-9 | Feedback for Play Next / Add to Queue / Add to Playlist | Snackbars | by design | Silent; B0.4's playlist-row flash isn't implemented | VoiceOver announcement plus the flash | P2 | S |
| X-10 | Accessibility | Content descriptions for menus, position, now playing | mostly | Album tiles: the label omits the artist and the hover Play is unreachable; folder rows don't say "folder" | `.accessibilityAction(named:)`, better labels | P2 | S |

### 3.8 Playlists (PL)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| PL-1 | Create | Dialog; forbidden characters become `0`; empty, too long (> 255 B) and duplicate names rejected (v1.0.3 "Prevented creating playlists with duplicate names") (`D/interactors/playlists/validators/*`) | done (by design) | ⌘N creates a unique "Untitled Playlist" and starts inline rename; duplicate check is case-insensitive. Two fast ⌘N can race (the uniqueness check reads the observed list). | Check uniqueness inside the DB write | P2 | S |
| PL-2 | Rename | Same validation; renaming to its own name errors (quirk) | done | Inline. DB errors are swallowed (`PlaylistsModel.swift:74`). | Surface the error in the alert | P2 | S |
| PL-3 | Delete | Confirm; no undo | done | ⌫, menu, header | — | — | — |
| PL-4 | List order and search | modifiedTime desc; searchable | by design | Sidebar sorted by name; no filter | — | — | — |
| PL-5 | Playlist menu | Play · Next · Queue · Add to playlist · Rename · Save as .m3u · Send · Delete | partial | No "Add to Playlist ▸" and no Share (`SidebarView.swift:58-74`) | Add `AddToPlaylistMenu(resolve:)` | P2 | S |
| PL-6 | Configurable menus | `menu_playlist`, `menu_playlist_entry` (v1.0.2) | N/A | Native menus aren't user-configurable (B21) | — | — | — |
| PL-7 | Add | Picker from every menu; insert-at-start setting; duplicate dialog with Add / Add without duplicates / Cancel plus a "don't check" checkbox | done | `AppModel.addToPlaylist`. Drops into the playlist table skip the duplicate check. | Route table drops through the same check | P2 | S |
| PL-8 | Add feedback and undo | Snackbar "N songs added to playlist" | missing | No feedback; menu adds aren't undoable | Register "Undo Add to Playlist" in `AppModel.addToPlaylist` | P2 | S |
| PL-9 | Remove entry | Snackbar Cancel | better | ⌫, multi-row, ⌘Z | — | — | — |
| PL-10 | Reorder | Drag; disabled while searching | **branch** (v1.1) | Visible-row offsets are applied to the full entry list (`SongTable.swift:229-232`, `PlaylistStore.swift:165-174`). With hidden entries (excluded folder, below minimum length) **the wrong entry moves**. | Move by entry id | P1 | S |
| PL-11 | Sort command | One-time sort (name/artist/duration, reverse), Undo for 18 s (v1.0.2) | partial, **P0 data loss** | `sortedTrackIDs` drops ids not in the index, so entries for hidden songs are **deleted for good** (`PlaylistDetailView.swift:122-127`). | Keep unknown entries after the sorted ones; add Descending | P0 | S |
| PL-12 | Play | Tap plays the filtered list from the row | done | — | — | — | — |
| PL-13 | M3U import | Header required; suffix match; overwrite prompt; partial-match message | better | Lenient parser, Keep Both / Replace / Cancel. Ties between same-named files break non-deterministically; Replace isn't atomic. | Deterministic tie-break; replace entries in place | P2 | S |
| PL-14 | Open .m3u from Finder | Opening an m3u imports it | missing | Only `public.audio` is declared (`project.yml:47-52`) | Declare m3u/m3u8 and route them to the importer | P2 | S |
| PL-15 | M3U export | "Save as .m3u file", one or many | done (by design) | `.m3u8` with `#EXTINF` and absolute paths, one at a time | — | — | — |
| PL-16 | Playlist backup | Each playlist mirrored to `files/playlists/<name>.m3u` and reconciled on the first scan, so playlists survive a DB wipe (`PlaylistFilesStorage.kt`, `StoragePlaylistsAnalyzer.kt`) | **branch** (v1.1) | Playlists live only in the DB. They're lost on damaged-DB recovery (`AppModel.swift:36-45`). | Mirror to `Application Support/…/Playlists/*.m3u8` on change (debounced). At launch, re-import files with no DB row, via the M3U matcher. | P1 | M |
| PL-17 | Missing files | Dialog; Remove confirms | done | "Remove 1 songs" plural slip | Fix the plural (X-4) | P2 | S |
| PL-18 | New Playlist from Selection | (B16 ⇧⌘N) | missing | — | ⇧⌘N on `selectedSongs` | P2 | S |

### 3.9 Tag editor / Get Info (T)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| T-1 | Shell | One dialog per field, written at once (`UI/editor/composition/**`) | by design | Get Info sheet with tabs; OK writes once; MP3/FLAC/M4A editable | — | — | — |
| T-2 | Title, track, disc, comment, lyrics | §10.1 | done | `GetInfoView.swift`, `TagEdit.swift` | — | — | — |
| T-3 | Autocomplete artist/album/album artist | Autocomplete from the library | **branch** (v1.1) | Only Edit Album Info suggests artists | `.textInputSuggestions` from the library index | P1 | S |
| T-4 | Genres | Chips: add, rename, reorder, remove with undo; autocomplete | partial | Comma-separated field; no completion | Token field with completion | P2 | M |
| T-5 | Cover set | Picked image downscaled (~1000 px) and stored as one picture | partial, **P0** | Pasting or dropping TIFF/HEIC/GIF previews fine, then saving fails with "must be a JPEG or PNG". Chosen JPEG/PNG files are embedded at full size (`GetInfoView.swift:230-257` vs `ArtworkImage.swift:25-32`). | One normalizer for drop, paste and Choose: decode, downscale to ≤ 1400 px, JPEG (PNG when there's alpha) | P0 | S |
| T-6 | Cover remove | ✓ | done | — | — | — | — |
| T-7 | **File rename** | Base name editable, extension kept, `name (n)` on conflict (`EditorInteractor.editCompositionFileName`) | **branch** (v1.1) | Read-only in Get Info › File | Editable name with a fixed ".ext". Rename inside the folder's security scope; the track id, playlists and loops are kept. | P1 | M |
| T-8 | Rename file on tag change | Not upstream | done (parity) | — | — | — | — |
| T-9 | Year / composer | Not editable or shown upstream | done (parity) | Year stored | — | — | — |
| T-10 | Re-read tags on open | Editor syncs from the file on open | partial | Re-read only after saving | Re-read on open when the stamp differs | P2 | S |
| T-11 | Batch album edit | Name and album artist; progress | done | `TagEditSheets.swift`, `BatchTagEdit.swift` | — | — | — |
| T-12 | Batch artist / genre rename | Renaming onto an **existing** name **merges** (`ArtistsDaoWrapper.kt:76-100`) | **branch** (v1.1) | Blocked as a duplicate (`BatchTagEdit.swift:76-82`). "Beatles" can't be merged into "The Beatles". | Allow it; the button reads "Merge" with "Songs will be combined with “X”." | P1 | S |
| T-13 | Batch cancel | Cancel during progress | by design | Cancel is disabled while writing | Stop after the current file | P2 | S |

### 3.10 Lyrics (LY)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| LY-1 | Storage and parser | Embedded tag; LRC incl. enhanced words and roles (v1.0.2 "synced lyrics") | done | `LyricsParser*.swift` with ported tests | — | — | — |
| LY-2 | States and edit entry | No song / No lyrics + Edit / content | done | `LyricsView.swift` | — | — | — |
| LY-3 | LRC ID tags | Shown (upstream bug) | better | Stripped | — | — | — |
| LY-4 | Highlight | Word-level, focused/anticipated alpha, role hue | partial | Line-level, focused only (B8.2 makes word level P2) | Word background via `AttributedString` | P2 | M |
| LY-5 | Tap to seek | Word time | partial | Line start | With LY-4 | P2 | M |
| LY-6 | Copy, auto-scroll, plain lyrics | §9.5 | done (by design) | 40 % anchor, Reduce Motion, 3 s pause | — | — | — |

### 3.11 Equalizer (EQ)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| EQ-1 | On/off | NONE / EXTERNAL / APP (`selected_equalizer_type`) | done (by design) | "On" checkbox; External dropped | — | — | — |
| EQ-2 | Bands, range | Device bands (typically 5, ±15 dB) | by design | 10 bands, ±15 dB, preamp | — | — | — |
| EQ-3 | Presets | Device presets; editing makes it custom | done | 10 presets, "Custom" | — | — | — |
| EQ-4 | Persistence | JSON, saved on release | done | Debounced 300 ms plus on quit | — | — | — |
| EQ-5 | Per device | **None upstream** (one global state, `DA/controllers/music/equalizer/**`) | done (parity) | Global | — | — | — |
| EQ-6 | Init failure | Retry UI | N/A | AVAudioUnitEQ can't fail to attach | — | — | — |
| EQ-7 | Headroom | — | — | Boosts can clip | Optional auto-preamp | P2 | S |

### 3.12 Settings (SE): every upstream preference mapped or dropped

| ID | Upstream key / item | macOS | Reason or gap | Pri | Eff |
|---|---|---|---|---|---|
| SE-1 | Rescan media storage | done | Settings › Library, File › Rescan Library | — | — |
| SE-2 | Missing songs row | partial | "Review…" opens the sheet on the main window, behind Settings or not at all if the window is closed. Should open/focus the main window first. | P2 | S |
| SE-3 | Language | N/A | System per-app language | — | — |
| SE-4 | `is_player_screens_swipe_enabled` | N/A | Inspector segmented control | — | — |
| SE-5 | `show_file_name` | partial | Tables only (X-3) | P2 | S |
| SE-6 | `show_covers` | done | "Show artwork in song lists" | — | — |
| SE-7 | `show_covers_in_notification`, `colored_notification`, `show_notification_cover_stub`, `keep_notification_time` | N/A | No notification player on macOS | — | — |
| SE-8 | `show_covers_on_lock_screen` | by design | Now Playing always gets artwork | — | — |
| SE-9 | Excluded folders | done | Sorted by path; removal has no undo (F-7) | P2 | S |
| SE-10 | `show_app_confirm_delete_dialog` | by design | Move to Trash always confirms | — | — |
| SE-11 | `audio_file_min_duration` | done | Clamp and debounce (S-1) | P2 | S |
| SE-12 | `allowed_file_extensions` | missing | S-2 | P2 | M |
| SE-13 | `play_list_insert_start`, `play_list_duplicate_check` | done | Settings › General › Playlists | — | — |
| SE-14 | `show_all_audio_files` | N/A | Dead upstream | — | — |
| SE-15 | `decrease_volume_on_audio_focus_loss`, `pause_on_audio_focus_loss` | N/A | No audio focus on macOS (P-11) | — | — |
| SE-16 | `pause_on_zero_volume_level` | by design | P-13 | — | — |
| SE-17 | `pause_on_audio_device_remove` | **branch** (v1.1) | The rule is "output is now the built-in speaker". AirPods removed with a display or USB fallback → **no pause**; a config change while already on speakers → **spurious pause** (`PlayerController.audioOutputDeviceDidChange`, `AudioDevices.swift:8-18`). Fix: pause on a transition *from* headphones/Bluetooth to anything else. | P1 | S |
| SE-18 | `is_skip_silence_enabled` | missing | P-10 | P2 | L |
| SE-19 | `volume_left/right` | done | EQ window balance | — | — |
| SE-20 | `selected_equalizer_type`, `equalizer_state` | done | EQ window | — | — |
| SE-21 | `enabled_media_players` | N/A | One AVAudioEngine path | — | — |
| SE-22 | `bluetooth_auto_play` (+ delay), `ignore_play_after_connection`, `bluetooth_process_unsupported_event` | N/A | P-14 | — | — |
| SE-23 | Themes (`theme_id`, `auto_dark_theme`, `follow_system_theme`, `latest_dark_theme_id`), `circle_shape` | by design | System appearance and accent colour (B0) | — | — |
| SE-24 | `random_playing_enabled`, `repeat_mode`, `playback_speed` | done | PlayerStateStore (shuffle is now per queue) | — | — |
| SE-25 | Sort orders (`*_order`) | by design | Persisted per view; defaults differ (L-15, L-17) | — | — |
| SE-26 | `sleep_timer_time` | done | Remembered | — | — |
| SE-27 | `sleep_timer_play_last` | **branch** | Implemented as Finish Current Song (ST-6) | ask | — |
| SE-28 | `external_player_repeat_mode`, `external_player_keep_in_background` | N/A | No separate external player (M-9) | — | — |
| SE-29 | `menu_playlist`, `menu_playlist_entry` | N/A | PL-6 | — | — |

### 3.13 Now Playing, media keys, Dock, Open With (M)

| ID | Area | Android behaviour (upstream refs) | macOS status | Gap / issue (our refs) | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| M-1 | Play/pause/toggle, next/prev, seek, repeat, shuffle, rate | `INF/.../MediaSessionHandler.kt` | done | `NowPlayingService.swift` | — | — | — |
| M-2 | Stop | `onStop` | missing | `stopCommand` isn't registered | `stopCommand`: pause and go to 0:00 | P2 | S |
| M-3 | Elapsed time | Pushed on every position jump | **branch** (v1.1) | Refreshed only on seek, play/pause and track change. Loop wraps and loop-path restarts don't refresh it, so the Control Center scrubber drifts (`NowPlayingService.swift:35-43`). | Bump `seekRevision` on every loop jump and restart | P1 | S |
| M-4 | Artwork | Bitmap | done (stale) | Cached by track id, so a cover edit doesn't show | Key the cache on (id, stamp) | P2 | S |
| M-5 | Queue index/count | AVRCP | missing | — | Playback queue index/count properties | P2 | S |
| M-6 | Dock menu | — (widget menu) | partial | Items enabled with an empty queue; no Shuffle/Repeat. **Branch:** Stop After Current Song. | Disable when empty; add Shuffle and Repeat ▸ | P2 | S |
| M-7 | Mute, Speed Custom… | (B16/B11) | missing | — | Controls › Mute ⌥⌘↓ | P2 | S |
| M-8 | **Open With: library file** | Plays in a separate session; the library queue is **never touched** (`ExternalPlayerInteractor.kt`) | **wrong, P0** | Replaces the whole queue with no undo; several files play in dictionary order (`AppModel.open`, against the `AppDelegate.swift:69` doc) | Insert after the current song and play it (Finder's order), as documented; the queue survives | P0 | S |
| M-9 | Open With: non-library file | Plays any file (title falls back to the file name) | **branch** (v1.1) | Only offers to add the folder | A transient "From Finder" session that doesn't touch the queue | P1 | M |

### 3.14 Full Play app (com.github.anrimian.musicplayer): delta vs. the public source (FA)

The user's parity target is the full Play app (last updated 2026-12-18), not the lite build the repo produces.

**Every upstream ref was checked: none holds the newer code.**
- Branches: master, develop and release.
- 41 tags; the newest is v1.0.3 (2026-09-05).
- PR heads: 107, 140, 204 and 283.
- The newest code anywhere is `20811003` (2026-10-15).

So the rows below come from the Play listing and its What's New. They're marked **verify** until they've been
observed on the Android emulator. The AVD is ready; it waits for the user's one-time Play sign-in (NEEDS USER in
parity-status.md).

| ID | Area | Full app (listing / What's New) | macOS status | Gap / issue | Proposed macOS design | Pri | Eff |
|---|---|---|---|---|---|---|---|
| FA-1 | Multiple play queues | "Keeps recent queues by source (folders, albums, playlists, etc.) so you can switch back anytime" | **branch** (Q-2) | Verify: the cap on recent queues and the switcher UX. The user's rules take precedence; anything more specific from the app is adopted. | `docs/design/queues.md` | ask | — |
| FA-2 | Sleep timer: finish the current track | "Sleep timer with an option to finish the current track" | **branch** (ST-6) | Verify the exact UX (where the option sits; whether it's remembered) | `docs/design/sleep-timer.md` | ask | — |
| FA-3 | **Favorites playlist** | "Favorites playlist for quick access to your liked tracks" | **branch** (v1.1) | Verify: how a song is liked (player, menus), where Favorites shows, and whether it can be deleted or renamed | A built-in **Favorites** playlist pinned at the top of the sidebar's Playlists. A ♥ toggle in the player bar and in song menus ("Add to Favorites" / "Remove from Favorites"), a keyboard shortcut, and Now Playing's `likeCommand`. Stored as a flagged playlist (no new system). | P1 | M |
| FA-4 | "Now playing" screen | "Optional 'Now playing' screen with a large album cover (off by default)" | missing | Verify the layout and the controls on it | View › **Now Playing**: a big-artwork mode of the main window's content area (or a resizable mini-player window), off by default | P2 | M |
| FA-5 | Rename artist / album / genre across tracks | listed | done | Rename Artist / Rename Genre / Edit Album Info. Merging onto an existing name: branch (T-12). | — | — | — |
| FA-6 | Track details in lists | "Option to configure track details in lists (album, comment, and genres). Settings › Display" (2026-12) | partial | Song tables have Album, but no **Genre** or **Comment** columns | Add Genre and Comment columns (hidden by default) to the table's column customization, the Mac way to "configure details in lists". The queue rows could optionally show the album too. | P2 | S |
| FA-7 | **Opus tag editing** | "Tag editor: added .opus format support" (2026-12) | **branch** (v1.1) | `.opus`/`.ogg` play, but Get Info is read-only for them: the TagWriter covers MP3, FLAC and M4A | An Ogg Vorbis-comment writer for Opus (`OpusTags`) and Vorbis files: repaginate the header pages, recompute CRCs, renumber the following pages. Uses the same write-copy → verify → swap safety as the other writers. | P1 | L |
| FA-8 | Tag editor performance | "Significantly improved tag editor performance" | N/A | Our writers stream the copy; batch edits show progress | — | — | — |
| FA-9 | Equalizer: built-in or the system one | listed | by design | macOS has no system EQ to hand off to (EQ-1) | — | — | — |
| FA-10 | Lyrics screen with time marks | "Lyrics on a separate screen, view and edit, time marks are supported" | done / verify | Lyrics inspector, plus Get Info › Lyrics (plain or LRC). Verify whether the app has a time-stamping editor. | If it does: "Insert Time Mark" (⌘T) at the playhead in the Lyrics editor | P2 | S |
| FA-11 | Home-screen widgets | listed | by design | macOS's system Now Playing (Control Center, menu bar) already shows our song through MPNowPlayingInfoCenter | Optional WidgetKit widget later | — | — |
| FA-12 | Android Auto | listed | N/A | — | — | — | — |
| FA-13 | Cloud sync (Dropbox, Google Drive) | Optional two-way library sync | **dropped (user, for now)** | User decision 2026-12-26 23:05 | — | — | — |
| FA-14 | Color themes; customizable menus (Android 10+) | listed | by design | Confirmed dropped (SE-23, PL-6) | — | — | — |
| FA-15 | Everything else on screen | — | verify | An emulator walkthrough of every screen, menu and setting adds rows here | — | — | — |

## 4. Fix plan: themes, design notes and commits

The fixes are grouped into themes, so the result feels like one product rather than a string of patches. Each
commit is small, builds on its own, and passes core and app unit tests. New UI behaviour gets a UI test in
`AppUITests/ParityTests.swift`.

**Release routing:**
- **[parity] P0** commits fix existing features. They're candidates for v1.0.0 and are listed in
  `~/Developer/smp-team/review/for-lead.md`.
- **feature** commits stay on `feature/parity`. The default is to merge them after v1.0.0, into v1.1.0 with
  YouTube.

| Theme | Design note | Commit | Rows | Kind |
|---|---|---|---|---|
| **A. Stopping playback** | `docs/design/sleep-timer.md` | A1: Repeat mode 3 relabelled "Stop After Each Song" | Q-8 | [parity] P0 |
| | | A2: Stop After Current Song (one-shot) and Sleep Timer › Finish Current Song; chip, Dock item, tests | ST-6, ST-7, SE-27 | feature (ask) |
| **B. Multiple queues** | `docs/design/queues.md` | B1: migration v3, queue store, play-from-list queues, switching, delete/merge with undo, tests from the v1/v2 schemas | Q-2 | feature (ask) |
| | | B2: Queues list in the Queue inspector, Controls › Queues, queue sources at every Play, Show in Library, UI tests | Q-2, L-34 | feature (ask) |
| **C. Existing features that misbehave** | (this doc §2) | C1: Undo Exclude Folder / Include shows the songs right away | F-6 | [parity] P0 |
| | | C2: ⌘I / ⇧⌘R act on the focused selection | L-33 | [parity] P0 |
| | | C3: Sort Playlist By keeps entries of hidden songs | PL-11 | [parity] P0 |
| | | C4: Artwork from paste, drop or Choose is normalized (JPEG/PNG, ≤ 1400 px) | T-5 | [parity] P0 |
| | | C5: Open With inserts library files after the current song instead of replacing the queue | M-8 | [parity] P0 |
| **D. Playlist integrity** | `docs/design/playlist-safety.md` | D1: Reorder and drop-insert by entry id (hidden entries no longer shift moves) | PL-10 | P1 |
| | | D2: Playlist backup files (`Playlists/*.m3u8`) plus re-import of orphans at launch | PL-16 | P1 |
| **E. Get Info editing** | `docs/design/get-info-editing.md` | E1: Rename the file from Get Info › File | T-7 / F-3 | P1 |
| | | E2: Library autocomplete for artist, album and album artist | T-3 | P1 |
| | | E3: Renaming an artist or genre onto an existing name merges | T-12 | P1 |
| **F. Playback edges** | `docs/design/output-devices.md` | F1: Pause on a headphones/Bluetooth → other-device transition | SE-17 | P1 |
| | | F2: Now Playing elapsed time follows loop jumps and restarts | M-3 | P1 |
| **G. Open non-library files** | `docs/design/open-with.md` | G1: Transient "From Finder" playback that doesn't touch any queue | M-9 | P1, **user decision** (M; see §6) |
| **H. Polish** | — | H1: Share…, Dock menu (disabled when empty; Shuffle/Repeat), Controls › Mute, `stopCommand` | X-8, M-2, M-6, M-7 | P2 |
| | | H2: Copy and plurals; minimum-duration clamp and debounce; Settings › Review… focuses the main window | X-4, S-1, SE-2 | P2 |
| | | H3: One "show file names" title helper (queue, player bar, Now Playing, Dock) | X-3, Q-22 | P2 |

The rest of the P2 rows are listed and costed in §3. They stay open unless the user picks them.

## 5. Totals

- **Rows:** 190+ across 13 areas.
- **P0:** 7.
  - Q-8, F-6, L-33, PL-11, T-5 and M-8 are fixed on this branch.
  - P0-4 (nested-root removal) was already fixed by the reviewer.
- **P1:** 8 (T-7/F-3, T-3, T-12, PL-10, PL-16, SE-17, M-3, M-9). **All implemented on `feature/parity`** for
  v1.1.0, plus two P1s from the full app: FA-3 Favorites and FA-7 Opus/Vorbis tags.
- **P2:** about 65.
- **Explicit asks:** 2. Both are implemented on this branch: multiple queues follow the user's rules.

## 6. Decisions for the user / lead

**Recorded user decisions** (2026-12-26, `~/Developer/smp-team/user-decisions.md`):
- all P0 fixes go into v1.0.0;
- the explicit asks and the 8 P1 items go into v1.1.0;
- the dropped list is confirmed;
- cloud sync is out of scope for now.

The questions below were the original ones; their answers are recorded above.

1. **Which P0 fixes go into v1.0.0?** Recommendation: all six [parity] P0 commits (C1–C5, A1). Each one is a few
   lines, and A1 is a label only.
2. **Explicit asks (A2, B1, B2):** v1.0.0 or v1.1.0? The default is v1.1.0 with YouTube. B1 adds a DB migration, so
   shipping it in v1.0.0 means v1.0.0 users never see a v2 schema. That's harmless either way: the migration is
   additive and tested from v1 and v2.
3. **G1 (play files that aren't in the library):** a transient session is about a day of work. It touches the
   player's "every item is a library track" assumption. The recommendation is v1.1.0. Until then, the current
   "Add its folder?" prompt stays.
4. **Dropped on purpose:** P-11, P-13, P-14, SE-7, SE-15, SE-22, SE-23, PL-6, F-4. The reasons are in the rows.
   Confirm or overrule.

## 7. Spec corrections found during this review

- **Rescan** doesn't force a full tag re-read upstream. The re-read path is unused
  (`StorageScannerRepositoryImpl.kt:55-68`). android-features §2.4 and §11.1 overstate it. Our incremental rescan is
  at parity.
- **Tapping a song inside Folders** queues the visible items with subfolders expanded upstream
  (`LibraryFoldersInteractor.kt:171-181`). android-ui B4.6 calls our own-songs-only behaviour "matching Android",
  which is wrong. We keep it as a deliberate, Finder-like difference (L-26).
- **Renaming an artist or album onto an existing name merges** upstream. The "already exists" strings are unused,
  so android-ui A7/B13 is wrong to describe them as errors. Fixed by E3.
- **`sleep_timer_play_last`** is still dead code at the latest upstream commit. Upstream still has **one queue**.
