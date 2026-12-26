# Android "Simple Music Player": behavioral and domain specification (for the macOS port)

Source analysed: `github.com/Anrimian/music-player` (offline build), commit `20811003` (2026-10-15), cloned read-only at `/tmp/ref-src/music-player`.

**Out of scope:** cloud sync (`libs/fsync`), Wear OS, DI wiring, Android permission plumbing. Where sync code touches a behavior it is marked *(sync)* and can be ignored.

**Path abbreviations used for citations:**

| Prefix | Path |
|---|---|
| `D/` | `domain/src/main/java/com/github/anrimian/musicplayer/domain/` |
| `DA/` | `data/src/main/java/com/github/anrimian/musicplayer/data/` |
| `UI/` | `app/src/main/java/com/github/anrimian/musicplayer/ui/` |
| `RES/` | `app/src/main/res/` |
| `SH/` | `shared/*/src/main/java/...` (small shared utils) |

**Terminology:** the code says *composition*; the UI says **"song"**. Statements tagged **Quirk** describe the Android behavior exactly. Where the port could improve on a quirk, a recommendation is listed in §14.

---

## 1. Data model

### 1.1 Entities

The library is an SQLite database, schema version 20. Sources: `DA/database/entities/**`, `DA/database/LibraryDatabase.kt`.

**`compositions`** (one row per track / audio file)

| Column | Type | Meaning |
|---|---|---|
| `id` | PK autoinc | Library id. Every other table refers to it. |
| `artistId` | FK → artists, nullable | **Track artist** (tag ARTIST). |
| `albumId` | FK → albums, nullable | Album. The album row carries the **album artist**. |
| `folderId` | FK → folders, nullable | Containing folder node. |
| `title` | text? | Tag title. The UI falls back to `fileName` when it is null or empty (§13). |
| `trackNumber`, `discNumber` | int? | From tags. |
| `comment`, `lyrics` | text? | From tags. Lyrics are covered in §9. |
| `fileName` | text, not null | File name **including the extension**. |
| `duration` | ms | 0 means unknown. |
| `size` | bytes | |
| `storageId` | int? | Id of the file in the OS media catalog. **null means the file is currently absent** (`isFileExists = storageId != null`). |
| `addedTime` | ms epoch | "Date added", taken from the OS catalog the first time the file is seen. Never changes afterwards. |
| `modifiedTime` | ms | Library-record modification time. Set to 0 on insert and to now on every in-app edit. Set to the file mtime when the tag scanner detects an external change. |
| `storageModifyTime` | ms | File mtime as reported by the OS catalog. A change triggers a tag re-read. |
| `pathModifyTime` | ms? | When the path or name last changed through a rename or move. |
| `lastScanTime` | ms | Last tag-scan time. 0 means "needs scan". |
| `missingTime` | ms | Greater than 0 means the file disappeared at that time (§12.3). |
| `coverModifyTime` | ms | Bumped when the embedded cover changes in-app. Used as the cover-cache key. |
| `localFileStatus` | enum | `AVAILABLE(1)`, `DISAPPEARED(2)`, `LIBRARY_ENTRY_ONLY(3)` *(sync)*. |
| `corruptionType` | enum? | Last playback or scan problem. null means OK. |
| `initialSource` | enum | `LOCAL(1)`, `REMOTE(2)` *(sync)*, `APP(3)`. LOCAL changes to APP after any in-app write to the file. |

**`CorruptionType`** (`D/models/composition/CorruptionType.kt`). The UI hint shown for each value is in §13.

| Value | Id | When it is set |
|---|---|---|
| `UNKNOWN` | 1 | Duration was 0 at insert; cleared once the tag scan supplies a duration. Also any player error that has no specific mapping. |
| `UNSUPPORTED` | 2 | Player error. |
| `NOT_FOUND` | 3 | File vanished from the OS catalog, or the player could not find it. |
| `NOT_FOUND_IN_ALL_STORAGES` | 4 | *(sync)* |
| `TOO_LARGE_SOURCE` | 5 | Player error. |
| `FILE_IS_CORRUPTED` | 6 | Player error. |
| `FILE_READ_TIMEOUT` | 7 | Player error. |
| `NOT_ALLOWED_PATH` | 8 | Player error. |

**Other tables**

- **`artists`**: `id`, `name`.
  - `name` is UNIQUE, exact and case-sensitive. "Queen" and "queen" are two different artists.
  - Track artists and album artists live in the same table.
- **`albums`**: `id`, `artistId` (the **album artist**, nullable), `name`.
  - UNIQUE(`artistId`, `name`). Album identity is the pair (album artist, album name).
- **`genres`**: `id`, `name` UNIQUE.
- **`genre_entries`**: PK(`genreId`, `compositionId`), plus `position`.
  - `position` is the 0-based order of the genre within the track, kept contiguous.
  - Rows cascade when either side is deleted.
- **`folders`**: `id`, `parentId` (self-FK, CASCADE), `volumeId`, `name`.
  - `volumeId` is set only on volume root folders.
  - `name` is one path segment.
  - Each volume has one root folder, whose `name` is the volume storage key.
- **`volumes`**: `id`, `storageKey`, `path` (UNIQUE), `isPrimary`.
- **`ignored_folders`**: `path` (PK, full folder path), `addTime`.
- **`play_lists`**: `id`, `storageId?` (mirrored OS playlist), `name` UNIQUE (case-sensitive), `addedTime`, `modifiedTime`.
- **`play_lists_entries`**: `itemId` PK, `storageItemId?`, `audioId` (FK, **CASCADE**), `playListId` (FK, CASCADE), `orderPosition`.
  - `orderPosition` is 0-based and contiguous.
  - **Duplicates allowed:** the same composition can appear several times in one playlist.
- **`play_queue`**: `id` PK (the "queue item id"), `audioId` (FK, **CASCADE**), `position` UNIQUE, `shuffledPosition` UNIQUE.
  - Positions are **not compacted**, so gaps are possible.
- **`track_positions`**: `queueItemId` PK (FK, CASCADE), `trackPosition` ms, `writeTime`.
  - Per-queue-item resume point; at most 7 rows (§4.8).

**View models** (domain)

| Model | Fields |
|---|---|
| `Composition` | id, title (already resolved, §13), artist, album, duration, size, comment, storageId, addedTime, modifiedTime, coverModifyTime, fileStatus, corruptionType, isFileExists, initialSource |
| `FullComposition` | Adds albumArtist, trackNumber, discNumber, lyrics, fileName, `genres` (names joined with `", "` in `position` order) |
| `Album` | id, name, artist = album-artist name (optional), compositionsCount |
| `Artist` | id, name, compositionsCount (as track artist), albumsCount (as album artist) |
| `Genre` | id, name, compositionsCount, totalDuration |
| `Playlist` | id, name, addedTime, modifiedTime, compositionsCount, totalDuration |
| `PlaylistEntry` | entryId plus the composition fields |
| `PlayQueueItem` | itemId plus the composition fields |
| `FolderFileSource` | id, name, filesCount (recursive), hasAnyStorageFile |
| `CompositionFileSource` | a Composition |
| `Volume` | id, rootFolderId, storageKey, path, compositionsCount |
| `IgnoredFolder` | path, addTime |

There are **no** play counts, play history, ratings, "recently played" or statistics anywhere in the app.

### 1.2 How artists, albums and genres are derived

Sources: `DA/database/dao/compositions/StorageCompositionsInserter.kt`, `CompositionsDaoWrapper.kt`, `ArtistsDaoWrapper.kt`, `AlbumsDaoWrapper.kt`, `GenresDaoWrapper.kt`.

**Two-phase population**
1. When a file is first discovered, it is inserted with `title` and `artist` from the OS catalog. `albumId`, genres, track, disc, comment and lyrics are all null.
2. The background **tag scanner** (§2.6) then fills in or updates title, artist, album, album artist, track, disc, comment, lyrics, genres and size from the file's tags.

**Artist**
- Looked up by exact name and created if missing.
- A blank name means no artist (null).
- Artist strings are never split: "A feat. B", "A; B" and "A/B" each stay a single artist.

**Album** (`updateAlbum`)
- A blank album name sets `albumId = null`.
- Otherwise the album artist is taken from the composition's *current* album if it has one, else from the composition's **track artist**.
- Find album (that artist, name), or create it.

**Album artist** (`updateAlbumArtist`)
- Does nothing if the composition has no album.
- Otherwise moves the composition to album (newAlbumArtist, same name), creating it if needed.
- Then deletes the old album if it is empty and the old artist if it is unreferenced.

**Effective rule:** album artist = the ALBUMARTIST tag if it is non-empty, otherwise the track artist. Artists that exist only as album artists still appear in the Artists list, with 0 songs and N albums.

**Scan updates only overwrite with non-empty tag values** (the full rule set is in §2.6). Clearing a tag in another app therefore never clears the stored value.

**Multi-genre**
- The tag genre string is split on `", "` (comma followed by a space). See §2.7.
- Entries are stored in order.
- On rescan the stored genres are re-joined, split again and compared element-wise with the tag array. If they differ, all entries are replaced.

**Garbage collection** runs after every scan batch and every delete. It removes:
- albums with no compositions;
- artists with no compositions and no albums;
- genres with no entries;
- folders with no children and no compositions (repeated until nothing changes);
- volumes with no root folder.

**Merges on rename** (tag editor, §10)
- **Rename artist X→Y:**
  - If Y does not exist, rename the row.
  - If Y exists: move X's compositions to Y; for each album of X, merge it into Y's album with the same name if there is one, otherwise re-parent it to Y; delete X.
- **Rename album:** if (same album artist, new name) exists, merge into it; otherwise rename the row.
- **Change an album's artist:** if (new artist, same name) exists, merge into it; otherwise re-parent the album.
- **Rename genre:** if the new name exists, re-point all entries to it and delete the old genre; otherwise rename the row.
- Every merge or rename sets `modifiedTime = now` on all affected compositions.

### 1.3 Other persisted state (key-value preferences)

There are five preference stores:

| Store | Holds |
|---|---|
| `settings_preferences` | User settings (§11) |
| `ui_preferences` | Session state (below) |
| `state_preferences` | Scanner bookkeeping (below) |
| `equalizer_preferences` | Equalizer state (§6) |
| `theme_preferences` | Theme choice (§11) |

**`ui_preferences`** (`DA/repositories/state/UiStateRepositoryImpl.java`):

| Key | Default | Meaning |
|---|---|---|
| `current_play_queue_id` | `Long.MIN_VALUE` (= none) | Current queue item id. |
| `current_queue_item_last_position` | 0 | Raw position of the current item. Used to choose a successor if it is deleted. |
| `playback_speed` | 1.0 | Library player speed. |
| `selected_drawer_screen` | 1 | Screen ids: LIBRARY=1, PLAY_LISTS=2, LIBRARY_COMPOSITIONS=3, LIBRARY_FOLDERS=4, LIBRARY_ARTISTS=5, LIBRARY_ALBUMS=6, LIBRARY_GENRES=7. |
| `selected_library_screen` | 3 (Songs) | |
| `player_content_page` | 1 | 0 = lyrics, 1 = queue. |
| `is_player_panel_open` | false | |
| `selected_folder_screen_id` | 0 (root) | Last opened folder. The folder back stack is rebuilt from its parent chain. |
| `selected_playlist_screen`, `_artist_`, `_album_`, `_genre_` | | Last opened detail screen; restored on launch. |
| Scroll positions `(index, offset)` | | One each for the Songs, Artists, Albums, Genres and Playlists lists. LRU caches for detail screens: folders 15 entries; album, artist, genre and playlist details 5 each. |

**`state_preferences`:**

| Key | Meaning |
|---|---|
| `last_file_scanner_version` | Current scanner version is **7**. A mismatch forces a full tag re-read. |
| `last_complete_scan_time` | Time the last full tag scan finished. |
| `is_storage_playlists_imported` | Whether OS playlists have already been imported (once per install). |

---

## 2. Library scanning

Sources: `DA/storage/providers/music/SystemAudioCatalogProvider.kt`, `DA/storage/providers/MediaStoreUtils.kt`, `DA/repositories/scanner/**`, `DA/database/dao/compositions/StorageCompositionsInserter.kt`, `DA/storage/source/CompositionSourceEditor.java`.

### 2.1 Source of truth and inclusion filter

- **File discovery comes only from Android MediaStore** (`MediaStore.Audio.Media`, across all external volumes). There is no filesystem walk.
- **Columns read:** ARTIST, TITLE, DISPLAY_NAME, DURATION, SIZE, `_ID`, DATE_ADDED, DATE_MODIFIED, RELATIVE_PATH, VOLUME_NAME (or DATA on old Android). Album, year and MIME type are *not* taken from MediaStore.
- **Selection:**
  - `(DURATION >= minDurationMs OR DURATION IS NULL)`.
    - Files with an unknown duration are deliberately kept.
    - `minDurationMs` = setting `audio_file_min_duration`, default **10,000 ms** (UI range 0–120 s).
  - `AND (_display_name LIKE '%.ext1' OR …)` for every allowed extension. This filter is applied only when the extension set is non-empty.
    - Setting `allowed_file_extensions`; default set below.
    - `LIKE` is case-insensitive for ASCII, so `.MP3` matches.
  - The `IS_MUSIC = 1` filter exists but is disabled: "show all audio files" is hard-coded to true.
- **Default allowed extensions** (`D/Constants.java`): `mp4a, fmp4, webm, matroska, mp3, m4a, ogg, wav, wma, aac, flac, opus, vorbis, mkv, mp4, ts, 3gp`.
- **Rows dropped:**
  - empty DISPLAY_NAME;
  - `SIZE == 0`;
  - an unknown or unparseable volume.
- **Normalisation:**
  - ARTIST `"<unknown>"` becomes null.
  - DATE_ADDED and DATE_MODIFIED are seconds, multiplied by 1000. A value of 0 is replaced with now.
- **No file-size limit and no MIME filter at scan time.** `TOO_LARGE_SOURCE` comes only from the player.

### 2.2 Paths, volumes, folders

- **Paths** are stored without a leading slash: `storage/emulated/0/Music/Artist`.
- **File identity** in the library is `(parentPath, fileName)`, compared exactly and case-sensitively.
- **Volumes:** `storage/emulated/<user>` is the primary volume; `storage/<label>` is a removable volume. Other paths are rejected.
- **Folder tree:** a root folder per volume, then one folder row per path segment `(name, parentId)`.
  - Full paths are rebuilt as `volume.path + "/" + the segment names`.
- **macOS mapping:** volumes become user-chosen **library root folders**. Keep the same tree model: one root per library folder, then a node per path segment.

### 2.3 Ignored (excluded) folders

- **Match rule:** `parentPath == ignored || parentPath.startsWith(ignored + "/")`. This covers the folder itself and every descendant, as an exact, case-sensitive segment-boundary match. `Music` does not match `Music2`.
  - Source: `DA/repositories/scanner/StorageAudioFileAnalyzer.kt#excludeCompositions`.
- **Adding:** `INSERT OR IGNORE`. A duplicate raises `FolderAlreadyIgnoredException`, shown as "This folder is already excluded from scanning". A rescan follows.
- **Effect:** library rows for excluded files are **deleted**. Cascades then remove them from the queue and from playlists.
- **Un-excluding:** delete the entry, run a blocking rescan. The files come back as **new rows**: new ids, and their old playlist and queue membership is lost.
- **Side effect:** renaming a folder, or moving files into a new directory, deletes any ignored entry for the destination path.
- **Ways to add:** the "Hide" action on a folder or volume, which shows an undo snackbar. The excluded-folders settings screen lists them sorted by `addTime` and removes them with an undo.

### 2.4 Change detection and rescan triggers

A rescan is triggered (`StorageScannerRepositoryImpl.createStorageChangesObservable`) by any of:
1. a manual "Rescan media storage" (settings);
2. a change to `audio_file_min_duration` or `allowed_file_extensions`;
3. a MediaStore content-observer notification.

- Triggers are throttled to **500 ms** (latest wins).
- **Each pass is a full catalog query plus an in-memory diff.** There is no incremental token.
- **Errors:** DB and query errors are retried 5 times. After that the pass yields an empty result.
- **In-app writes:** the app turns its observer off during its own edits and moves. One deferred update is replayed when the observer comes back on.
- **After every pass:** the tag scanner is scheduled. On the first pass of the process, playlist-file reconciliation runs (§8.6).
- **"Full rescan"** (the settings button) sets `lastScanTime = 0` on every row, forcing all tags to be re-read, then runs a storage rescan.
- **macOS mapping:** use FSEvents on the library roots, throttled to about 500 ms. Run a full directory enumeration plus a diff on launch and on manual rescan.

### 2.5 Diff algorithm

`StorageAudioFileAnalyzer.applyCompositionsData`, synchronized, applied in one transaction.

**Inputs**
- `old` = all DB rows keyed by `(parentPath, fileName)`.
- `new` = storage files, with ignored folders already removed.
- Fast path: if the DB is empty, insert everything.

**DB rows whose key is absent from `new`**
- **Delete** the row if any of these holds:
  - it is in an excluded folder;
  - it is not `AVAILABLE` and has been missing for more than **90 days** (`MISSED_RECORD_KEEP_TIME_MILLIS`);
  - it is "now filtered": `duration < minDuration`, or its extension is not allowed. This extension check is case-sensitive.
- **Otherwise mark it "missed"**, if it was `AVAILABLE`.

**DB rows present in `new` but not `AVAILABLE`:** mark them **restored**.

**Keys in `new`**
- Not in the DB → **added**.
- In the DB and changed → **modified**. "Changed" means any of:
  - `storage.mtime > db.storageModifyTime`
  - `storage.mtime > db.lastScanTime`
  - the duration differs
  - the `storageId` differs

**Move detection:** an "added" file whose catalog `_ID` equals an existing row's `storageId` is treated as a **path change of that row**.
- The row id, playlist entries and queue entries are kept.
- The row is taken out of "missed".
- On macOS, use a file-resource identifier or bookmark for the same purpose.

**Apply step:**

| Change | Effect |
|---|---|
| added | Get or create the artist (OS artist string) and the folder. If a row with the same `fileName` and `folderId` exists, only update its `storageId` and clear NOT_FOUND. Otherwise insert: title from the OS; album, track, disc, comment and lyrics null; `addedTime` = DATE_ADDED; `modifiedTime` = 0; `storageModifyTime` = DATE_MODIFIED; `lastScanTime` = 0; `corruptionType` = UNKNOWN if duration is 0, else null; `initialSource` = LOCAL; status AVAILABLE. |
| restored | `storageId` = new value, `missingTime` = 0, status AVAILABLE, `corruptionType` = null |
| missed | `storageId` = NULL, `missingTime` = now, `corruptionType` = NOT_FOUND, status DISAPPEARED, `lastScanTime` = 0 |
| deleted | Delete the row. This cascades to queue, playlist and genre entries. |
| modified | If the path changed, update `folderId`. Update `fileName`, `duration` and `storageModifyTime`. If the path or name changed, set `pathModifyTime`. |

Garbage collection (§1.2) runs at the end of every apply.

### 2.6 Tag scan (metadata, cover, lyrics)

Source: `DA/repositories/scanner/files/FileScanner.kt`.

**Batching**
- Batches of **150** rows selected by:
  ```sql
  WHERE (lastScanTime < storageModifyTime OR lastScanTime < :lastCompleteScanTime)
    AND storageId IS NOT NULL
  ORDER BY storageModifyTime DESC
  ```
- `:lastCompleteScanTime` is 0 unless the scanner version changed.
- Batches repeat until a batch returns fewer than 150 rows. The scanner then stores the version and `last_complete_scan_time = now`.

**Per-file read**
- Read timeout **6 s**, with **2** retries. Obtaining the source has its own 3 s timeout.
- An unreadable file is skipped, but its `lastScanTime` is still set, so it is not retried until its mtime changes.

**UI state**
- `FileScannerState = Idle | Running(composition)`.
- While running, the drawer and player screen show "Scanning file tags: <fileName>".

**Fields read with jaudiotagger** (`CompositionSourceEditor.getAudioFileInfo`):
- TITLE, ARTIST, ALBUM, ALBUM_ARTIST.
- Track length in **seconds**.
- TRACK and DISC_NO, parsed as integers. A value like `"3/12"` fails to parse and becomes **null** (quirk).
- COMMENT, LYRICS (first value only), GENRE (split, §2.7), file length.
- **Not read:** year, composer, BPM.
- **Cover** is never stored in the DB. The first embedded artwork is read on demand (`tag.getFirstArtwork()`) and cached using `coverModifyTime` as the key.

**Applying tags** (`CompositionsDaoWrapper.updateCompositionByFileInfo`)

| Field | Rule |
|---|---|
| title, artist, album, albumArtist, comment, lyrics | Written only if the tag is **non-empty** and differs. Order: artist → album → album artist. |
| duration | Filled only when the DB value is 0 (tag seconds × 1000). That also clears UNKNOWN. |
| trackNumber, discNumber, genres, size | Always synced to the tag value, including null or empty. |

- If anything changed, the scanner version matches and the row had been scanned before (`lastScanTime != 0`), then `modifiedTime = storageModifyTime`. This means "the file was modified by another app".

### 2.7 Splitting rules

- **Genres** (`D/models/utils/CompositionHelper.splitGenres`): `null`/`""` → `[]`; otherwise `split(", ")`.
  - The divider is exactly a comma followed by a space. `"Rock,Pop"` and `"Rock; Pop"` stay one genre each.
  - For display, genres are re-joined with `", "`.
- **Artists** are never split.

### 2.8 Date semantics summary

| Field | Meaning |
|---|---|
| `addedTime` | First-seen catalog DATE_ADDED. Used for the "By date of addition" sort. |
| `modifiedTime` | Library edit time. Used only for change detection and cache invalidation; never displayed. |
| (any date) | **No date is ever displayed in the UI.** |

---

## 3. Library browsing

All lists are **live**: reactive queries that re-emit on any change to the underlying tables.

### 3.1 Navigation

- **Drawer:** Library, Playlists, Settings, About.
- **Library categories:** Songs, Folders, Artists, Albums, Genres. A popup on the toolbar title switches between them; the subtitle shows the current one.
- **Restored on launch:** the selected category and detail screen, the folder chain, and per-list scroll positions (§1.3).

### 3.2 Sort orders

`Order = (OrderType, isReversed)`.

| OrderType | Id |
|---|---|
| NAME | 1 |
| ADD_TIME | 3 |
| COMPOSITION_COUNT | 5 |
| DURATION | 7 |
| SIZE | 9 |
| FILE_NAME | 11 |
| ARTIST | 13 |

- An order is persisted as the int `id + (reversed ? 1 : 0)`.
- The "Sorting" dialog has a radio list, a "reverse" checkbox whose label depends on the type, and on Songs/Folders a "Display song file name instead of title" checkbox. That checkbox writes the global `show_file_name` setting.

**Labels**

| Type | Label | Reverse checkbox label |
|---|---|---|
| NAME | By name | Z - A |
| FILE_NAME | By file name | Z - A |
| ARTIST | By artist | Z - A |
| ADD_TIME | By date of addition | Later first |
| DURATION | By duration | Longest first |
| SIZE | By size | Largest first |
| COMPOSITION_COUNT | By song count | More first |

**Per screen.** Source: `DA/repositories/settings/SettingsRepositoryImpl.java`, DAO wrappers.

| Screen | Offered types | Default | Sort key |
|---|---|---|---|
| Songs | NAME, FILE_NAME, ARTIST, ADD_TIME, DURATION, SIZE | **ADD_TIME desc** | NAME = title if non-empty, else fileName. ARTIST = track-artist name. |
| Folders | NAME, FILE_NAME, ADD_TIME, DURATION, SIZE (no ARTIST) | **ADD_TIME desc** | Folders are listed first, then songs. Folder keys: NAME and FILE_NAME → name; ADD_TIME → max(addedTime) under it (recursive); DURATION → sum; SIZE → sum. Songs use the song keys. |
| Artists | NAME, COMPOSITION_COUNT | **COMPOSITION_COUNT desc** | count = tracks with this track artist |
| Albums | NAME, ARTIST, COMPOSITION_COUNT | **COMPOSITION_COUNT desc** | ARTIST = album-artist name |
| Genres | NAME, COMPOSITION_COUNT | **COMPOSITION_COUNT desc** | |
| Album details | fixed | – | `discNumber, trackNumber, fileName` ASC. NULLs sort first. |
| Artist details | fixed | – | No ORDER BY, i.e. insertion order |
| Genre details | fixed | – | No ORDER BY, i.e. insertion order |
| Playlists list | fixed | – | `modifiedTime DESC` |
| Playlist details | manual order | – | One-shot "Sorting" command (§8.3) |
| Play queue | queue order | – | `position`, or `shuffledPosition` when shuffle is on |

**Quirk:** string sorts use SQLite BINARY collation. That is case-sensitive byte order ("Zebra" sorts before "apple") with NULLs first in ascending order. The playlist-entry sort command is the exception and uses `COLLATE NOCASE`.

### 3.3 Search

- **Available on:** Songs, Folders, Artists, Albums, Genres, Playlists, Playlist details. Not available on album, artist or genre details, or in the queue.
- **Behavior:** live on every keystroke, no debounce. Implemented as SQL `LIKE '%q%'`; an empty query means no filter.

| Screen | Matched fields |
|---|---|
| Songs, Playlist details | Display title (fileName if `show_file_name`, else title falling back to fileName) **or** track artist |
| Folders | **Global**, not limited to the current folder. Folders anywhere whose name matches, then songs anywhere whose title or artist matches. |
| Artists, Genres, Playlists | name |
| Albums | album name or album-artist name |

- **Quirk:** `LIKE` is case-insensitive only for ASCII letters (Cyrillic "Кот" ≠ "кот"). There is **no diacritics folding**. `%` and `_` typed in the query act as wildcards.
- **Empty results:** "No matching search results found". Folders: "Songs and folders matching search results not found".

### 3.4 Screen contents and counts

Source: `UI/common/format/FormatUtils.java`, item wrappers. The dot separator is rendered as `●`.

| Item | Display |
|---|---|
| Song row | cover · title · `artist or "Unknown author"` ● `duration` [● corruption hint in error colour; whole row at 50 % alpha when corrupted] |
| Album-details row | [`Disc N`] ● [`Track N`] ● artist ● duration |
| Artist row | name · [`N songs`] ● [`N albums`], each part only if > 0. No cover. |
| Album row | cover · name · [album artist] ● `N songs` |
| Genre row | name · `N songs` ● [total duration, if > 0]. No cover. |
| Folder row | name · `N songs` (recursive count). No cover. (`hasAnyStorageFile` is used only to decide whether the delete-confirm dialog applies.) |
| Volume row (folder root) | `path ● N songs` |
| Playlist row | name · `N songs ● total duration` |

**Detail-screen headers**
- Album: name; subtitle [artist] ● N songs.
- Artist: name; subtitle [N songs] ● [N albums]. A horizontal strip of the artist's albums sits above the song list.
- Genre: name; subtitle N songs.
- Playlist: `N songs ● total duration`.
- Queue: `N songs`.

A detail screen **closes automatically** when its entity disappears (for example after a rename merged it into another).

**Empty states**

| Screen | Message |
|---|---|
| Songs | "No songs found on the device" |
| Artists | "No artists in library" |
| Albums | "No albums in library" |
| Genres | "No genres in library" |
| Genre details | "No songs in selected genre" |
| Folder | "No songs found in this folder" |
| Queue | "Play queue is empty" |
| Playlist | "Playlist is empty. Songs can be added to playlists on library screens." |

### 3.5 Play semantics from lists

**Tap a song row** (no selection active)
- If it is the current track: toggle play/pause.
- Otherwise: **replace the queue with the entire visible (sorted, filtered) list and start at the tapped item** (§4.2).

**Long-press** starts multi-select.
- In selection mode, a tap toggles the item. The selection is an **insertion-ordered set**, so batch actions use the order in which items were selected.
- **Selection actions:** Play, Select all, Play next, Add to queue, Add to playlist, Send (share), Delete. There is no Delete for artists, albums, genres or volumes.
- The selection closes after any action.

**Swipe** on a library row means **Play next**. Playlist entries have two swipe actions: Play next and Delete from playlist.

**Floating "Play all" button**
- Tap plays the whole list from the start (`NO_POSITION`), or plays the selection if there is one.
- Long-press toggles shuffle, with a vibration.
- The icon shows a shuffle glyph ("Shuffle all and play") when shuffle is on, otherwise "Play all".
- Hidden when the list is empty.

**Artist "play"** (menu or multi-select): tracks whose track artist is X. **If there are none**, tracks on albums whose album artist is X (`ArtistsDao.getAllCompositionIdsByArtist`). The artist details list itself shows only the track-artist tracks plus the albums strip.

**Folder "play all"** (`FoldersDaoWrapper.getAllCompositionsInFolder`) is recursive and depth-first. **Sub-folders come first**, in the current folder order and each fully expanded, then the folder's own files in the current order.
- Tapping a file in a folder builds the queue from the visible items, expanding every folder in the list, and starts at the tapped file.
- In search mode the same composition can appear twice. The tapped one is matched by object identity.

**Multi-select play** on artists, albums, genres or playlists concatenates each entity's tracks in selection order.

**Shuffle all** (media-session "shuffle" action, `UI/../infrastructure/MediaSessionHandler.kt`): set shuffle ON, then replace the queue with all songs (current sort) and play from the first *shuffled* item.

**Voice / media "play from search"** (Android `MEDIA_PLAY_FROM_SEARCH`): search Songs with the query and play the results from index 0.

### 3.6 Per-item context menus

| Context | Items |
|---|---|
| Song (lists, details) | Play, Play next, Add to queue, Add to playlist, Edit tags, Show in folders, Send, Delete |
| Song inside Folders | same, minus Show in folders |
| Queue item | Add to playlist, Edit tags, Show in folders, Send, Delete from play queue, Delete |
| Album | Play, Play next, Add to queue, Add to playlist, Edit, Send |
| Artist, Genre | Play, Play next, Add to queue, Add to playlist, Rename, Send |
| Folder | Play, Play next, Add to queue, Add to playlist, Rename folder, Send, Hide (exclude), Delete folder |
| Volume (folder root) | Play, Play next, Add to queue, Add to playlist, Send, Hide |
| Playlist (configurable) | Play, Play next, Add to queue, Add to playlist, Rename, Save as .m3u file, Send, Delete playlist, Configure menu. Play-type items are hidden for empty playlists. |
| Playlist entry (configurable) | Play, Play next, Add to queue, Add to playlist, Edit tags, Show in folders, Send, Delete from playlist, Delete, Configure menu |

- The song popup header shows title, then `artist ● duration ● size`, then the comment if it is not blank.
- "Show in folders" opens the folder chain (`getAllParentFoldersForComposition`) and highlights the item.

**Menu configuration** (playlist and playlist-entry menus only; keys `menu_playlist`, `menu_playlist_entry`):
- Drag items between Main (PRIMARY = 0), Additional (SECONDARY = 1) and Hidden (−1). Reset stores null.
- Applying a config:
  - Items are ordered by the config; Hidden items are dropped; unknown ids are ignored.
  - Default items missing from the config are appended as SECONDARY.
  - A null config means every item is PRIMARY except "Configure menu", which is SECONDARY.
- Source: `UI/common/menu/utils/MenuConfigUtil.kt`.

### 3.7 Folders screen specifics

- **Root:** the list of volumes. Opened folders form a stack.
  - The header shows the path; tapping it goes to the parent.
  - "Go to root folder" appears when `level >= 2`.
- **Search:** opening a subfolder while search text is present keeps search mode.
- **Cut / Copy:**
  - Available from selection mode when not searching.
  - Choosing one enters "move mode" with Paste, "Paste in new folder" (asks for a name, which must not be empty) and close. Paste is disabled while searching.
  - **Copy is not implemented** and returns an error.
  - **Errors:** "Target and source folder matches" (same folder); "Moving and destination folders matches" (folder into itself or a descendant); "File with this name already exists".
- **Rename folder:** dialog "Rename folder", must not be empty. The data side is in §10.4.
- **Hide:** adds the folder to the excluded list. Snackbar `Folder '<path>' added to excluded folder list` with **Cancel**, which removes it again.
- **Delete folder:** confirm, then delete every file under it (§12.1).

---

## 4. Play queue

Sources: `D/interactors/player/LibraryPlayerInteractor.kt`, `DA/repositories/play_queue/PlayQueueRepositoryImpl.kt`, `DA/database/dao/play_queue/PlayQueueDaoWrapper.kt`, `PlayQueueDao.kt`, `domain/src/test/.../LibraryPlayerInteractorTest.kt`.

### 4.1 Model

- There is exactly one persistent queue.
- Every item has two independent orderings: `position` (original order) and `shuffledPosition` (a random permutation). The global shuffle flag selects which one is active.
- The current item is stored as a **queue item id**, not an index.
- **Max 30,000 items.** Exceeding it raises `TooManyPlayQueueItemsException` ("Play queue items count can not be more than %d"). Adding an empty list raises "No songs".
- The same composition may appear multiple times.

### 4.2 Starting playback from a list ("play now")

`setQueueAndPlay(ids, firstPosition = NO_POSITION (-1))`:
1. Empty list → no-op.
2. **Replace the whole queue** with `ids`, in list order.
3. `shuffledPosition` is a fresh random permutation of the indices.
4. Choose the current item:
   - **Shuffle off:** the item at `firstPosition`, or the first item if `NO_POSITION`.
   - **Shuffle on:** the tapped item, **left at its random place in the shuffled order**, or the first shuffled item if `NO_POSITION`.
   - **Quirk:** the tapped item is not moved to the front, so items shuffled before it play only after the queue wraps around.
5. Prepare the item at position 0 (it is a new item, so it has no resume point) and start playing.
6. Notify the UI (`queueCreateTime`) so the queue list scrolls to the current item.

### 4.3 Play next / Add to queue

- **Play next:**
  - Inserts the items, in order, **immediately after the current item in both orderings**. Later items shift by N, so in shuffle mode "play next" still plays next.
  - If the queue is empty or has no current item: insert at position 0 and make the first inserted item current. It is prepared but **not** auto-played.
- **Add to queue** (add to end):
  - Appends in order to the end of both orderings. New items are not randomly interleaved into the shuffled order.
  - If there is no current item, the first added item becomes current.
- **Feedback:** single item `Song "X" will be played next` / `Song "X" added to end of play queue`; plural `N songs will be played next` / `N songs added to end of play queue`.

### 4.4 Shuffle

- **Toggle on:** reshuffle **all** items, then swap the current item into shuffled index 0. The current track continues and everything else follows in a new random order.
- **Toggle off:** only the flag changes. Playback continues from the current item in original order.
- **Persistence:** `shuffledPosition` is persisted, so the shuffle order survives restarts until the next reshuffle or a new queue.
- Setting `random_playing_enabled`, default false. The external player has no shuffle.

### 4.5 Repeat modes

`D/models/player/modes/RepeatMode.java`; default NONE.

| Value | Name | UI label | Behavior when a track ends naturally |
|---|---|---|---|
| 0 | `NONE` | "Do not repeat" | Save position 0, reset the next item's position, skip to next. If it **wrapped** to the first item: pause at position 0. |
| 1 | `REPEAT_PLAY_QUEUE` | "Repeat play queue" | Same, but on wrap it keeps playing. |
| 2 | `REPEAT_COMPOSITION` | "Repeat song" | Seek to 0 and keep playing. |
| 3 | `PLAY_COMPOSITION_ONCE` | "Play once" | Pause and seek to 0, staying on the same item ("stop after current"). |

- **Player-screen repeat button:** opens a popup with the 4 checkable options.
- **Notification / widget repeat button:** cycles `NONE → PLAY_COMPOSITION_ONCE → REPEAT_PLAY_QUEUE → REPEAT_COMPOSITION → NONE`.
- **Quirk:** wrap detection is "the new current item's raw `position` == 0". Positions are not compacted, so if the original first item was removed, a wrap goes undetected and NONE keeps looping.

### 4.6 Next / previous / skip to item

- **Next** (button, media key, notification):
  - Save the resume point (thresholds in §4.8), then move to the next item in the active ordering.
  - **Always wraps from last to first**, regardless of repeat mode.
  - The play/pause state is preserved.
- **Previous:**
  - If the position is **> 15,000 ms** (`skipConstraintMillis`, fixed), restart the current track.
  - Otherwise save 0 for the current item and move to the previous item, **skipping items whose `corruptionType != null`**.
  - If no valid earlier item exists, wrap to the **last** item. The wrap target is not checked for corruption.
- **Skip to item** (tap in the queue):
  - Tapping the current item toggles play/pause.
  - Otherwise save the resume point and make that item current. Play state is *not* forced.
  - Tapping the item's cover icon skips to it **and** plays.

### 4.7 Remove, reorder, clear, external deletions

- **Remove** (swipe or menu "Delete from play queue"):
  - Deletes the item and remembers it in a single "last deleted" slot.
  - Snackbar "Queue item removed" with **Cancel**. Cancel re-inserts the same row with the same id and positions, so it returns to its exact place. If the queue had no current item, the restored item becomes current.
  - **If the removed item was current**, the new current item is the first item whose raw position is ≥ the removed item's last known position, i.e. the following item. If there is none, the first item. If the queue is now empty, the player **resets**: it stops and the Now Playing UI hides.
  - Playback continues on the new current item if it was playing.
- **Reorder** (drag): applied as successive **swaps of adjacent items** in the active ordering only (`shuffledPosition` when shuffle is on).
- **Clear play queue:** no confirmation. Deletes everything and resets the player.
- **Library deletions:** FK CASCADE deletes the affected queue items, playlist entries and resume points. The "current item removed" rule above applies.
- **Metadata changes to the current item:**
  - If duration, size or modifiedTime changed (the file changed), re-prepare at the current position.
  - Otherwise just refresh the displayed metadata.
- **"Save as playlist"** (queue menu): create a playlist, then add all queue items in the active order.

### 4.8 Persistence and resume

**Persisted:** the queue (both orderings), the current item id, shuffle, repeat mode and speed.

**On launch:** the current item is prepared at its saved position, **paused**. The app never auto-plays on launch.

**Per-queue-item resume points** (`track_positions`, at most **7** rows; the oldest by write time is evicted):

| Event | Saved position |
|---|---|
| Pause | Actual position (no thresholds) |
| Stop | 0 |
| Seek finished | Target |
| Skip next / skip to item | Current position, **but 0** if `pos < 15,000 ms` (`skipSaveStartMillis`) or `pos > duration − 10,000 ms` (`skipSaveEndMillis`) |
| Skip previous | 0 |
| Natural end | 0 for the finished item, and the next item is reset to 0 |

- When an item becomes current, it starts from its saved point, or 0 if it has none.
- **Consequence:** skipping away from a long track and coming back later resumes where you left off, as long as the point is still among the last 7 written.

### 4.9 Unplayable files during playback

Sources: `LibraryPlayerInteractor.handleErrorWithComposition`, `PlayerInteractor.parseError`, `DA/controllers/music/error/PlayerErrorParserImpl.kt`, `DA/controllers/music/players/CompositeMediaPlayer.kt`.

**Error mapping**

| Low-level error | Mapped to |
|---|---|
| File not found | `LocalSourceNotFound` |
| Unrecognized format | `Unsupported` |
| Parser error | `CorruptedMediaFile` |
| Out of memory while loading | `TooLargeSource` |
| Transient codec error, security error, unknown engine error | `RelaunchSource` |
| Media catalog unavailable | `AcceptablePlayerException` |

**Handling**
1. **Relaunch:** re-prepare the same source at the same position, up to **2** times per source. If that still fails, handle the underlying cause as a normal error.
2. **Engine fallback** (Android-only): ExoPlayer, then Android MediaPlayer, on unsupported or out-of-memory errors. On macOS one AVFoundation path is enough.
3. **Acceptable error:** player state becomes `Error`; pause, seek to 0. No skip, no DB mark.
4. **Any other error:**
   - If the current item is the **last** in the active ordering: **stop**. Otherwise **skip to next**, keeping the play state.
   - Then write `corruptionType` to the composition.
   - For NOT_FOUND, also set `storageId = null` and `lastScanTime = 0`. If the row was AVAILABLE, set `DISAPPEARED` and `missingTime = now`, so it shows up in Missing files.
   - **There is no global error counter.** A queue of broken files is walked once to the end and then stops; the error path never wraps.
5. **Successful prepare** clears any existing `corruptionType` on that composition.
6. **Timeout:** opening a source times out after 6 s.
7. **Display:** the error text appears under the player controls, e.g. "File not found".

---

## 5. Player behavior

Sources: `D/interactors/player/PlayerInteractor.kt`, `PlayerCoordinatorInteractor.kt`, `LibraryPlayerInteractor.kt`, `ExternalPlayerInteractor.kt`, `CommonPlayerInteractor.java`, `DA/controllers/music/**`, `UI/player_screen/**`.

### 5.1 State machine

`PlayerState`:

| State | Meaning |
|---|---|
| `IDLE` | Nothing loaded |
| `LOADING` | Resolving the file |
| `PREPARING` | Engine preparing |
| `PLAY` | Playing |
| `PAUSE` | Paused |
| `STOP` | Stopped |
| `Error(e)` | Error |

A separate **`isPlaying`** stream reflects user intent. It becomes true immediately on play, even while preparing.

- **`play(delay = 0)`:**
  - Not prepared: prepare first, then play.
  - Prepared: request audio focus.
    - If focus is denied, go to PAUSE.
    - If granted, resume immediately or after `delay` (used by headset auto-play), then state PLAY.
- **`pause()`:** state PAUSE. A pending delayed resume is cancelled.
- **`stop()`:** state STOP, position 0.
- **`reset()`:** source cleared, IDLE. Happens when the queue becomes empty.
- **Prepare:** LOADING → PREPARING → seek to the start position → PLAY (if `isPlaying`) or PAUSE.
- **Position updates:** every **50 ms** while playing. Used by the seek bar and lyrics.
- **Two player types** share one engine (§12.5): `LIBRARY` (the queue) and `EXTERNAL` (a single file opened from outside).
  - Activating one pauses the other and remembers its position.
  - Closing the external session falls back to the library session, prepared and paused.

### 5.2 Seeking and transport

- **Seek bar:** `onSeekStarted` (pauses position ticks) → `seekTo(p)` (preview only) → `onSeekFinished(p)` (real seek; saves the resume point).
- **Fast-forward / rewind:** ±**10,000 ms** (`rewindValueMillis`, fixed).
  - The target is clamped to ≥ 0.
  - If the target is beyond the duration (and the duration is known), the action is **ignored**.
- **Hold Previous / Next** on the player screen: repeated fast-seek.
  - The first repeat comes after 500 ms, then every 400 ms, and every 200 ms after 5 repeats. The first repeat vibrates.
  - If any repeat happened, the tap's skip is suppressed.
  - Source: `SH/.../ui/utils/RepeatListener.java`.
- **Previous** restarts the current track when the position is > 15 s (§4.6).
- **Media keys:**

  | Key | Action |
  |---|---|
  | PLAY, PLAY_PAUSE | Toggle |
  | PAUSE, STOP | Also **toggle** (quirk) |
  | NEXT, PREVIOUS | Skip (library player only) |
  | FAST_FORWARD, REWIND | ±10 s |

### 5.3 Playback speed

- **Range** 0.25×–2.00×, step 0.01, default 1.0. Displayed as `"%.2fx"`.
- **Dialog:** slider plus −/+ buttons (hold to repeat), "Reset" (enabled when the speed is not 1.0), and "Close". Changes apply live.
- **Persistence:** the library speed is persisted (`ui_preferences.playback_speed`). The external player always starts at 1.0 and is not persisted.
- **Pitch:** ExoPlayer `PlaybackParameters(speed)` keeps pitch at 1.0, i.e. time-stretch. On macOS use `AVAudioUnitTimePitch`, or `AVPlayer.rate` with a pitch-preserving algorithm.
- The speed chip is shown only when the engine supports speed changes.

### 5.4 Sound balance

- `SoundBalance(left, right)`: per-channel gains 0.0–1.0, default (1, 1). Stored as `volume_left` and `volume_right`.
- **Slider** 0..200, centre 100:

  | Slider value p | Left | Right |
  |---|---|---|
  | p < 100 | p/100 | 1 |
  | p > 100 | 1 | (200 − p)/100 |

- The dialog shows `"%d%%"` for each side. Changes apply live while dragging and are saved on release. Buttons: OK and Reset (1, 1).
- The settings summary reads `"Left: %d%%, Right: %d%%"`.
- Applied as independent L/R gain after decoding. This is **not** a pan law: both channels stay at 1.0 until one is reduced. On macOS, implement it as a 2-channel gain stage; `AVAudioMixerNode.pan` is not equivalent.

### 5.5 Skip silence

- Setting `is_skip_silence_enabled`, default false. Summary: "Automatically skip silent parts longer than 2.0s".
- ExoPlayer `SilenceSkippingAudioProcessor` parameters:
  - minimum silence 2.0 s;
  - retention ratio 0;
  - max silence kept 2.0 s;
  - threshold: 16-bit amplitude 128.
- Applied live. On macOS this needs a custom audio tap.

### 5.6 Audio focus, ducking, output devices

| Event | Behavior |
|---|---|
| Focus GAIN | Volume 1.0. Resumes if it was paused *transiently*. |
| Focus LOSS_SHORTLY (duck) | If playing and `decrease_volume_on_audio_focus_loss` (default true): volume **0.5**. |
| Focus LOSS_TRANSIENT (call, etc.) | If playing and `pause_on_audio_focus_loss` (default true): pause as transient; auto-resume on GAIN. |
| Focus LOSS (permanent) | If playing and `pause_on_audio_focus_loss`: pause, no auto-resume. |
| Audio becoming noisy (headphones unplugged, BT disconnected) | If `pause_on_audio_device_remove` (default true): pause, and cancel any pending transient resume. |
| System media volume reaches 0 while playing | If `pause_on_zero_volume_level` (default true): pause. |
| Bluetooth audio device connected | If `bluetooth_auto_play` (default false): play after `bluetooth_connect_auto_play_delay` (default **1500 ms**, UI 0–5000, step 100). Only for headset, handsfree, headphones, portable-audio, uncategorized-A/V and wearable-headset device classes. |
| PLAY media button within 3000 ms of a BT connection | Ignored if `ignore_play_after_connection` (default false). |
| Malformed media-button event | Treated as play/pause if `bluetooth_process_unsupported_event` (default false), debounced to once per 1000 ms. |

There are **no volume fades**; play and pause are instantaneous. The player screen also has a volume chip `NN%` with a slider popup controlling **system** media volume; its −/+ buttons repeat every 80 ms after 50 ms.

### 5.7 Player screen

- **Collapsed panel / expanded player:** cover, title, artist, seek bar with elapsed and total time (§13 format), Previous, Play/Pause, Next, Repeat, Shuffle, the speed chip, a sleep-timer chip (shows the remaining time; only while a timer is running), the volume chip, and the current song's context menu. Every control is disabled when there is no current item.
- **With no current item:** title "No current song", artist "Unknown author", times `00:00`.
- **Pager:** page 0 = Lyrics, page 1 = Play queue (default 1, persisted). A title popup switches pages; swipe switching is controlled by `is_player_screens_swipe_enabled`.
- **"Current action" banner** (drawer header):
  - "Scanning file tags: <file>" while the tag scanner runs;
  - otherwise "Missing audio files detected(N)", which opens the missing-files dialog;
  - otherwise nothing.
- **Not persisted:** the play/pause state. The app always starts paused.

---

## 6. Equalizer

Sources: `DA/controllers/music/equalizer/**`, `DA/repositories/equalizer/**`, `D/models/equalizer/**`, `UI/equalizer/EqualizerDialogFragment.kt`.

**Type** (`selected_equalizer_type`):

| Value | Name | Meaning |
|---|---|---|
| 0 | NONE | **Default.** No equalizer. |
| 1 | EXTERNAL | Opens the system or third-party EQ app for the audio session. Android-only. |
| 2 | APP | Built-in equalizer. |

**Built-in EQ**
- Uses the platform `android.media.audiofx.Equalizer` on the player's audio session.
- **Bands, level range and presets are all reported by the device:** `EqualizerConfig(lowestBandRange, highestBandRange` in millibels, `bands[(index, centerFreq mHz)], presets[(index, name)])`.
- Typical AOSP values, for reference only (not defined in this repo):
  - 5 bands at 60 Hz, 230 Hz, 910 Hz, 3.6 kHz, 14 kHz;
  - range ±1500 mB (±15 dB);
  - presets Normal, Classical, Dance, Flat, Folk, Heavy Metal, Hip Hop, Jazz, Pop, Rock.

**State and persistence**
- `EqualizerState(currentPreset: Short, bandLevels: Map<band, mB>)`. `-1` means custom.
- Persisted as JSON in `equalizer_preferences.equalizer_state`:
  ```json
  {"selected_preset": n, "bands": [{"band_number": b, "band_level": l}, ...]}
  ```

**Behavior**
- **Pick a preset:** apply it, read back all band levels, save (preset = n).
- **Drag a band:** applied live, preset becomes −1, state **saved on slider release**.
- **On every playback start:** attach the EQ, then apply the saved levels, or read the device state if nothing is saved.
- **Initialization:** up to 3 attempts. `IDLE` / `INITIALIZED` / `INITIALIZATION_ERROR` are exposed to the UI, which shows "Unable to initialize in-app equalizer. Try to restart it." with a Restart button.
- Applies to everything the app plays (library and external player).

**UI**
- Radio choice: System equalizer (with an "Open" button), App equalizer, None.
- The App EQ shows vertical band sliders, labelled with `formatDecibels` and `formatMilliHz` (§13), and a "Presets" popup.

**macOS mapping**
- Use `AVAudioUnitEQ` with a fixed band layout (for example the 5 AOSP bands, or 10 bands) and ±15 dB.
- Ship an in-app preset table.
- Drop EXTERNAL. Keep NONE vs APP as an on/off toggle.

---

## 7. Sleep timer

Sources: `D/interactors/sleep_timer/SleepTimerInteractor.kt`, `UI/sleep_timer/**`.

**Duration**
- Free HH:MM:SS input: hours 0–99, minutes 0–59, seconds 0–59.
- Default **30 min** (`sleep_timer_time`).
- Every edit saves immediately, but only while the timer is not running. There are no preset buttons.

**States**

| State | UI |
|---|---|
| `DISABLED` | "Start"; fields editable |
| `ENABLED` | "Stop"; fields disabled; shows "Playing will be stopped in: HH:MM:SS" |
| `PAUSED` | "Resume" |

`pause()` is never called by the app, so PAUSED is effectively unreachable.

**Countdown**
- **Counts down only while the library player is in PLAY state.** While it is paused, stopped or loading, the remaining time freezes.
- Ticks every 1 s, with a 1 s initial delay after entering PLAY.
- The timer fires when the remaining value drops **below 0**, about 1 s after 00:00:00 is shown.

**On fire**
- Pause the library player, countdown = `-1` (NO_TIMER), state DISABLED.
- **No "finish current track" option.** The stored setting `sleep_timer_play_last` (default false) is never read and has no UI.

**Other**
- Stop resets everything.
- The timer is **not persisted** across restarts.
- The player-screen chip shows the remaining time as `[HH:]MM:SS`.

---

## 8. Playlists

Sources: `D/interactors/playlists/**`, `DA/repositories/playlists/PlaylistsRepositoryImpl.java`, `DA/database/dao/playlist/**`, `DA/repositories/scanner/storage/playlists/**`, `UI/playlists/**`.

### 8.1 Create / rename / delete

**Name normalisation and validation** (`PlaylistFileNameValidator`, `PlaylistNameValidator`)
1. Replace every one of ``\ / : * ? " < > |`` with **`0`**, then trim.
2. Empty → "name can not be empty".
3. UTF-8 byte length of `name + ".m3u"` > **255** → "name is too long".
4. Name already exists (exact, case-sensitive) → "playlist with this name already exists".
   - **Quirk:** renaming a playlist to its current name also fails this check.

**Create**
- `addedTime = modifiedTime = now`, empty.
- The internal `.m3u` backup file is created too (§8.6).

**Rename**
- Changes only the name. **`modifiedTime` is not touched.** The backup file is renamed.

**Delete**
- Confirm `Delete playlist "X"?` or `Delete N playlists?`. No undo.
- The DB row and its entries are deleted (cascade), along with the backup file.
- Result message `Playlist "X" was deleted` / `N playlists deleted`.

### 8.2 Entries

**Add** (bottom-sheet playlist picker, which also has "Create playlist")
- **Insert position:** end of the playlist, or position 0 if `play_list_insert_start` (default false) is on. Later entries shift.
- **Duplicates are allowed.** If `play_list_duplicate_check` (default true) is on and some songs are already in the playlist, a "Duplicates detected" dialog appears:
  - text `Some songs already are in the playlist '%s'. Add them anyway?` plus up to 5 titles and `…N more`;
  - buttons **Add** (all), **Add without duplicates** (only when some songs are not duplicates), **Cancel**;
  - a checkbox that toggles the duplicate-check setting.
- **Limits:** max **30,000** entries per playlist; an empty input is an error.
- **Side effect:** `modifiedTime = now`, so the playlist moves to the top of the list.
- **Feedback:** `Song "X" added to playlist "P"` / `N songs added to playlist "P"`.

**Remove entry** (menu or swipe)
- Later positions shift down.
- Snackbar with **Cancel**, which re-inserts the entry at its old index. Single slot.
- `modifiedTime` is not touched.

**Reorder:** drag, saved when the drag ends (`moveItems(from, to)`). Disabled while a search query is active.

**Sort command** (playlist details → "Sorting")
- A **one-time rewrite** of the entry order. Options: NAME (title or file name, case-insensitive), ARTIST (case-insensitive), DURATION, each with "reverse". FILE_NAME exists in the DAO but is not offered.
- The dialog opens with nothing selected.
- Sets `modifiedTime = now`.
- Snackbar "Playlist sorted" with **Undo**, valid for **18 s**, which restores the previous positions.

**Play:** tap plays the visible (filtered) entry list from the tapped index. Tapping the current song toggles play/pause.

**Library deletions** remove entries through cascade.

### 8.3 Playlists list

- Sorted by `modifiedTime DESC`; searchable by name.
- Each row: `N songs ● total duration`.
- Swipe = Play next (disabled for empty playlists).
- Multi-select actions include "Save as .m3u file".

### 8.4 M3U writing

Source: `DA/repositories/scanner/storage/playlists/m3uparser/M3UEditor.kt`. Output is UTF-8 with `\n` line endings:

```
#EXTM3U
#EXT-VERSION:1
#EXT-CREATE-DATE:<epoch ms>
#EXT-MODIFY-DATE:<epoch ms>
<path>           (one per entry, in order; no #EXTINF lines)
```

`<path>` is the full path **without a leading slash** (`storage/emulated/0/Music/a.mp3`).

### 8.5 M3U reading and import

**Parsing**
- Line 1 must *contain* `#EXTM3U`, otherwise the file is rejected. A BOM is tolerated, but **header-less m3u files are rejected**.
- Optional lines, accepted only in this order: `#EXT-VERSION:`, `#EXT-CREATE-DATE:<long>`, `#EXT-MODIFY-DATE:<long>`. A non-numeric date is an error; missing dates default to now.
- Every remaining line except those containing `#EXTINF:` becomes an entry. That includes blank lines and other `#` lines. No trimming, no URL decoding.

**Matching entries to library tracks** (`CompositionsDaoWrapper.getCompositionIds`)
- Split the entry at the last `/`.
- Candidates are tracks with exactly that file name. The **first** whose full parent path **ends with** the entry's parent part wins.
- **Quirks:**
  - It is a raw string suffix, so `Music` matches `MyMusic`.
  - Absolute paths with a leading `/` never match.
  - Bare file names never match.
  - `\` separators and `../` are not handled.
  - Unmatched entries are dropped.

**Import** (toolbar "Import playlist", or opening an `audio/mpegurl` / `audio/x-mpegurl` file with the app)
- The playlist name is the file name without its extension.
- If the name exists: dialog "Playlist with this name already exists. Overwrite it?". Overwrite replaces the entries.
- No entries → "Playlist has no records".
- Partial match → "Playlist was imported successfully, but N file(s) was/were not found in library". The playlist is kept and opened.
- The playlist keeps the file's create and modify dates.

**Export** ("Save as .m3u file")
- The user picks a folder; `<name>.m3u` is written for each playlist.
- The bytes are copied from the internal backup file.
- Message `File "X.m3u" was saved to internal storage` / `N playlists were saved…`.

### 8.6 Internal playlist backup ("sync with storage")

Sources: `PlaylistFilesStorage.kt`, `StoragePlaylistsAnalyzer.kt`.

- Every playlist is mirrored to `<appFiles>/playlists/<name>.m3u`. It is rewritten on create, rename, delete, add/remove/move/sort, and on any track path change.
- **Reconciliation** runs on the first scan of each process:

  | Situation | Action |
  |---|---|
  | Playlist in DB only | Write the file. |
  | File only | Create the playlist in the DB. |
  | Both exist and differ | The DB wins if `db.modifiedTime > file.modifyDate` or `db.count > file.count`; otherwise the DB entries are replaced from the file. |

- Effect: **playlists survive a library DB wipe**.
- *(Android only)* OS MediaStore playlists are imported once per install and mirrored on change. Drop this on macOS.

---

## 9. Lyrics

Sources: parser `app/src/main/java/com/github/anrimian/musicplayer/ui/player_screen/lyrics/parser/LyricsParser.kt`; tests `app/src/test/.../lyrics/parser/LyricsParserTest.kt`; `UI/player_screen/lyrics/LyricsViewModel.kt`, `LyricsScreen.kt`.

### 9.1 Storage

| Aspect | Behavior |
|---|---|
| Source | **Only the embedded tag**: jaudiotagger `FieldKey.LYRICS`, first value. That is the first USLT frame (any language or description) for ID3, `LYRICS` for Vorbis/FLAC, `©lyr` for MP4, `WM/Lyrics` for ASF. |
| Sidecar `.lrc` files | **Not supported.** |
| ID3 SYLT | Not supported. |
| Synced lyrics | Work only when the plain lyrics text is LRC-formatted. |
| DB | `compositions.lyrics`, no length limit. Read with `IFNULL(lyrics, '')` as a live query, so the lyrics page updates right after an edit. |
| When read | By the tag scanner (§2.6). The "non-empty only" rule applies: **lyrics removed from a file by another app are never cleared in the DB**. |
| Parsing | Happens in the UI layer on every emission. |
| External player | No lyrics. |

**Editing**
- **Entry points:** the lyrics page menu "Edit lyrics" (disabled with no current song), the empty-state "Edit lyrics" button, and the tag editor's lyrics row. Long-pressing that row copies the lyrics.
- **Editor:** full-screen multiline text with no length limit, prefilled with the current text.
  - "Change": unchanged text just closes the editor.
  - Otherwise the text is written **verbatim** (no trimming). A cleared field is written as `""`.
- **Write path:** the tag is written to the file (§10.2), then the DB is updated (`lyrics`, `initialSource = APP`, `modifiedTime = now`).

### 9.2 Parser output model

```
LyricsText { lines: [LyricsLine], isHighlightAvailable: Bool }  // true iff ANY line has timeStart != -1
LyricsLine { words: [LyricsWord], timeStart: Int64 ms (-1 = unsynced), duration: Int64 ms (-1 = unknown), roleIndex: Int (0 = none) }
LyricsWord { text, timeStart, duration, charStartIndex, charEndIndex, trimmedCharEndIndex }  // UTF-16 offsets in the line text
```

- A line's text is the concatenation of its words, with no separator.
- `words == []` is a blank line. It is kept and rendered as an empty row.
- Word text is **not trimmed**, and a role prefix like `"M: "` stays in the text.

### 9.3 Grammar (exact)

**Regexes**
```
LINE_SPLIT_REGEX  = "\\r?\\n"                                  // a lone \r does not split
OFFSET_REGEX      = "^\\[offset:\\s*([+-]?\\d+)\\s*\\]$"       // IGNORE_CASE, matched against rawLine.trim()
ROLE_PREFIX_REGEX = "^([A-Za-z0-9]+):"
```

**Time tags** do not use a regex. They are parsed by the hand-written `parseTimeTag(text, startIndex, endChar)`, which is called just after `[` (endChar `]`) or after `<` (endChar `>`). It returns milliseconds, or -1 if the tag is invalid.

```
minutes = seconds = millis = -1; cur = 0; digits = 0; sepSeen = false
for i in startIndex ..< text.length:
  c = text[i]
  if c is digit:              cur = cur*10 + digit(c); digits += 1
  elif c == ':' or c == '.':  sepSeen = true
                              if minutes == -1: minutes = cur
                              elif seconds == -1: seconds = min(cur, 59)
                              else: millis = cur              // 3rd+ separator overwrites
                              cur = 0; digits = 0
  elif c == endChar:
      if !sepSeen: return -1
      if seconds == -1: seconds = min(cur, 59)               // "mm:ss" form
      else: millis = cur; if digits == 1: millis *= 100; elif digits == 2: millis *= 10
            // 0 digits → 0; 3 → as-is; 4+ → raw value (NOT rescaled; quirk)
      return minutes*60000 + seconds*1000 + max(millis, 0)
  else: return -1                                             // space, '-', letters, ... → invalid
return -1                                                     // unclosed
```

**Accepted forms**

| Input | Result (ms) |
|---|---|
| `[00:10]` | 10000 |
| `[00:10.5]` | 10500 |
| `[00:10.50]` | 10500 |
| `[00:10.123]` | 10123 |
| `[00:10:50]` | 10500 (colon works as the fraction separator) |

**Edge cases**

| Input | Result | Note |
|---|---|---|
| `[120:00]` | 7,200,000 | Minutes are unbounded |
| `[00:75]` | 59000 | Seconds are capped at 59 |
| `[01:02:03.45]` | 62450 | **No hours support** |
| `[:00.00]` | 0 | |
| `[1.5]` | 65000 | |
| `[]`, `[10]` | invalid | |

- Accept ASCII digits only (Kotlin `isDigit` also accepts Unicode digits; the difference is irrelevant in practice).

**Line processing** (`parseLyrics`)
```
if text == "": return LyricsText([], false)
rawLines = text.trim().split(/\r?\n/)
try processLines(rawLines) catch → fallback: every raw line as one unsynced word, isHighlightAvailable=false

processLines:
  offset = first rawLine whose trim() matches OFFSET_REGEX → Long(group1) (overflow → 0); none → 0
  roles = {}   // shared across the whole text
  for raw in rawLines:
    if OFFSET_REGEX matches raw.trim(): continue          // ALL [offset:] lines are dropped
    role = roleIndex(raw, roles)
    ts = []; buf = ""; hasNonWs = false; flushed = false; i = 0
    while i < raw.length:
      if raw[i] == '[' and (t = parseTimeTag(raw, i+1, ']')) != -1:
        adj = max(0, t - offset)
        if hasNonWs and ts.notEmpty:                      // mid-line timestamp ⇒ split into a new line
          emit(ts, buf, trailingEnd = adj, role); ts = []; buf = ""; hasNonWs = false; flushed = true
        ts.append(adj); i = indexOf(']', i) + 1; continue
      buf += raw[i]; if !isWhitespace(raw[i]): hasNonWs = true; i += 1
    if ts.notEmpty:
      if !buf.isBlank or !flushed: emit(ts, buf, -1, role)
      else:                                               // "[t1]text[t2]" trailing end-marker case
        last = ts.removeLast(); if ts.notEmpty: emit(ts, "", trailingEnd = last, role)
    else: emit([-1], buf, -1, role)                       // unsynced line (also blank lines)
  return finalize(out)
```

- Text before the first `[time]` on a line merges into that line: `"Hi [00:10]there"` becomes `"Hi there"` @10000.
- Invalid bracket content stays as **literal text**. Examples: `[ti:…]`, `[ar:…]`, `[al:…]`, `[by:…]`, `[length:…]`, `[Chorus]`, `[00:10.00 ]`, `[-01:00]`, an unclosed `[00:20.00`.
- **Metadata tags are not interpreted.** They show as unsynced lines, which sort to the top.
- **`[offset:N]`:** `adjusted = max(0, tagTime − N)`.
  - Positive N makes lyrics appear **earlier**.
  - Only the first such line counts. It must be the whole line, case-insensitive, and an integer number of ms (`[offset:1.5]` stays as text).
  - It applies to both `[line]` and `<word>` tags.

**Word (enhanced LRC) processing** (`emit(ts, text, trailingEnd, role)`)
```
parts = []; lastT = nil; trailingTag = -1; cur = ""; j = 0
while j < text.length:
  if text[j] == '<' and (t = parseTimeTag(text, j+1, '>')) != -1:
    if cur.notEmpty: parts.append((cur, lastT))           // whitespace-only middle parts are kept
    cur = ""; adj = max(0, t - offset); lastT = adj; trailingTag = adj
    j = indexOf('>', j) + 1; continue
  cur += text[j]; if !isWhitespace(text[j]): trailingTag = -1; j += 1
if !cur.isBlank: parts.append((cur, lastT)); trailingTag = -1   // a trailing blank part is dropped
for (k, start) in ts.enumerated():                       // one LyricsLine per timestamp (multi-timestamp lines)
  words = parts.isEmpty ? (text.isBlank ? [] : [Word(text, start, -1)])
                        : parts.map { Word($0.text, $0.time ?? start, -1) }
  duration = (k == ts.lastIndex && trailingEnd != -1) ? (start == -1 ? -1 : max(0, trailingEnd - start))
           : (trailingTag != -1)                     ? (start == -1 ? -1 : max(0, trailingTag - start))
           : -1
  out.append(Line(words, start, duration, role))
```

- A trailing `<t>` sets the line's end.
- **Quirks:**
  - Word times are absolute and are copied unchanged into every copy of a multi-timestamp line.
  - A line consisting only of word tags (`[00:10]<00:11>`) becomes one word with the literal text `"<00:11>"`.

**Roles** (`roleIndex`)
- Strip all valid `[time]` tags, `trimStart`, then match `ROLE_PREFIX_REGEX`. No match → 0.
- The key is `name.uppercase()`. New keys get `roles.count + 1`.
- `<word>` tags are *not* stripped first.
- The prefix stays in the text.
- Side effect: unsynced lines such as `Chorus: …` or `http:…` also get a role.

**Finalization**
```
lastSynced = -1; highlight = false
keyed = lines.enumerated().map { (idx, l) in if l.timeStart != -1 { lastSynced = l.timeStart; highlight = true }
                                            return (l, key: lastSynced, idx) }
sorted = keyed.sorted(by: key ASC, then idx ASC)      // stable; unsynced lines stick to the preceding synced line
nextSynced = -1
for l in sorted.reversed():
  fromNext = (nextSynced != -1 && l.timeStart != -1) ? max(0, nextSynced - l.timeStart) : -1
  lineDur  = l.duration != -1 ? l.duration : fromNext  // an explicit end marker beats the next-line distance
  off = 0
  for w in words.indices:
    nextT = w+1 < count ? words[w+1].timeStart : ((lineDur != -1 && l.timeStart != -1) ? l.timeStart + lineDur : -1)
    words[w].duration = (nextT != -1 && words[w].timeStart != -1) ? max(0, nextT - words[w].timeStart) : -1
    charStart = off; charEnd = off + len(text); trimmedCharEnd = off + len(text.trimEnd()); off = charEnd
  if l.timeStart != -1: nextSynced = l.timeStart
  l.duration = lineDur
return LyricsText(sorted, highlight)
```

- Unsynced lines before the first synced line stay at the top, in their original order.
- Out-of-order LRC lines are reordered by time.
- The last synced line has duration -1 unless it has an end marker.
- Duplicate timestamps give the earlier line duration 0.
- "Synced vs plain" is decided per line. `isHighlightAvailable` is true if any line is synced.

### 9.4 Current part from the playback position (`findTimePart(position, trackDuration)`)

```
if lines.isEmpty or position >= trackDuration: return nil
r = binarySearch(lines by timeStart, position)
lineIndex = r >= 0 ? r : insertionPoint - 1             // last line with timeStart <= position
if lineIndex < 0: return Focus(0, 0, focused: false)    // before the first line → "anticipate" line 0
line = lines[lineIndex]
lineDur = line.duration != -1 ? line.duration : (line.timeStart == -1 ? -1 : max(0, trackDuration - line.timeStart))
inGap = position >= line.timeStart + lineDur            // an unsynced line (-1, -1) is always "in gap"
if inGap or all words are blank:
  return first i in lineIndex+1 ..< count with any non-blank word → Focus(i, 0, false); else nil
w = binarySearch(line.words by timeStart, position)
if exact:              Focus(lineIndex, w, true)
elif insertion == 0:   Focus(lineIndex, 0, false)
elif insertion < n:    prev = words[insertion-1]
                       (prev.duration == -1 || position < prev.timeStart + prev.duration)
                          ? Focus(lineIndex, insertion-1, true) : Focus(lineIndex, insertion, false)
else:                  last = words.last; inLast = last.duration == -1 || position < last.timeStart + last.duration
                       if !inLast && lineIndex == count-1: return nil
                       Focus(lineIndex, count-1, inLast)
```

- Ranges are start-inclusive and end-exclusive.
- In gaps, the **next** non-blank line is returned unfocused. This is the "anticipation" state.
- Fully unsynced lyrics always return nil, so nothing is highlighted.
- **Quirk:** the binary search assumes sorted `timeStart`. That breaks when unsynced (-1) lines sit between synced ones, or when timestamps are duplicated.

**Driving the highlight** (`LyricsViewModel`)
- Uses the 50 ms position ticks.
- **Skipped** when there is no song, `duration == 0`, no lines, or `position == -1` (which is the value right after a track change).
- **Sticky:** if the current part is focused and the position is still inside it (duration -1 with `pos >= start`, or `start < pos < start + duration`), it is kept without recomputing.

### 9.5 Display

- **States:**
  - "No current song".
  - "No lyrics for current song" plus an **Edit lyrics** button. Shown when the parse produced 0 lines.
  - Content.
  - Quirk: whitespace-only lyrics show Content with one blank row.
- **Lines:** centred, uniform style. Other lines are not dimmed.
- **Highlight:** a rounded rectangle behind the **active word** only, covering `[charStart, trimmedCharEnd)`.
  - For plain synced lines the whole line is one word, so the whole line is highlighted.
  - Horizontal padding 3sp, corner radius 6dp.
  - Colour: theme primary at alpha **0.4** when focused, **0.2** when anticipating.
  - If `roleIndex > 0`, the hue is rotated by `roleIndex × 137.5°` in LAB a/b (`UI/common/AppColorUtils.kt`).
- **Tap a word:** seek to its `timeStart` (and save the resume point). Tapping an unsynced line does nothing.
- **Long-press a line:** copy its raw text. Shows "Text copied".
- **Auto-scroll** (`UI/utils/compose/LazyListUtils.kt`):
  - Triggered when the current `lineIndex` changes, including to an anticipated line.
  - Comfort window: from 1/6 to 0.6 of the viewport height. A visible row is scrolled only to bring it inside the window; an off-screen row is scrolled to the nearer window edge.
  - Animation: linear-out-slow-in, duration `|Δ| / 0.05 px per ms`, clamped to 170–500 ms. The first scroll after a track change snaps.
  - **Suppressed** while the user drags, for **3000 ms** after a drag ends, during an ongoing scroll, and for the line the user just tapped.
- **Unsynced lyrics** scroll to the top on every track change.
- There are no lyrics settings.

### 9.6 Unit tests to port

From `LyricsParserTest.kt`. Copy fixtures `rawLyrics`, `rawLyricsAdv1` and `rawLyricsAdv2` verbatim. `text` means the words joined with `""`. `find` is `findTimePart(position, trackDuration)` and returns (line, word, focused).

| # | Input | Expected |
|---|---|---|
| 1 | Hand-built line: words "Word 1 "@1000 (dur 1000) and "Word 2 "@3000 (dur 1000); line start 1000, dur 5000; track 10000 | find 500 → (w0, unfocused); 1500 → (w0, focused); 2500 → (w1, unfocused); 3500 → (w1, focused); 4500 → nil |
| 2 | `rawLyricsAdv2` (metadata at lines 0–3, blank line 4) | `lines[13].words[0] == "Ooh"`; find(31000, 60000) → (13, 0, false); find(21000, 60000) → (11, 0, false); find(175000, 180000) → nil |
| 3 | `rawLyrics` | smoke test |
| 4 | `rawLyricsAdv2`, first synced line containing "Monday" | 3 words; w0 = "Monday - ", start 490, dur 180 |
| 5 | `rawLyricsAdv1`, find(65000, 360000) | (4, 0, false); the blank `[01:04.50]` line is skipped |
| 6 | `"[00:10.00]Line 1\n[00:15.00]\n[00:20.00]Line 2"`, find(16000, 60000) | (2, 0, false) |
| 7 | 3 indented lines `[01:50.70]`, `[01:55.80]`, `[02:00.80]` | starts 110700, 115800, 120800 |
| 8 | `"[01:00.00]Line 1\n[04:00.00]Line 2"`, track 180000 | find 170000 → line 0, focused; find 250000 → nil |
| 9 | `"[ti:Song Title]\n[00:10.00]First line [Chorus]\n[00:20.00]Second line"` | line @10000 contains "First line [Chorus]" |
| 10 | `""` | 0 lines |
| 11 | `"Just some plain text without any LRC tags."` | 1 line, start -1 |
| 12 | `"[00:10.00]Valid line\n[00:20.00Unclosed bracket"` | 2 lines: 10000, -1 |
| 13 | `"[00:xx.00]Invalid time tag"` | 1 line, -1 |
| 14 | `"[-01:00.00]Negative time"` | 1 line, -1 |
| 15 | `"[:00.00]Missing minute"` | 1 line, start 0 |
| 16 | `"[00:10.00]Line 1 <00:11.00>Word 2 <00:12.00>Word 3"` | 1 line, words "Line 1 ", "Word 2 ", "Word 3" |
| 17 | `"[00:10.00]Line 1"`, find(-5000, 60000) | (0, 0, false) |
| 18 | `"[00:10.00]Word 1 <00:11.00>Word 2\n[00:15.00]Next Line"` | find 10000 → (0,0,true); 11000 → (0,1,true); 15000 → (1,0,true) |
| 19 | `"[00:10.00]Line 1"`, find(10000, 5000) | nil (position ≥ track duration) |
| 20 | `"[00:10.00]Last Line"` | find(20000, 30000) → (0, _, true); find(35000, 30000) → nil |
| 21 | `"Pure text line 1\nPure text line 2"` | 2 lines, all times and durations -1, 1 word each |
| 22 | `"Intro text \n[00:10.00] First synced line\nOutro text"` | 3 lines in original order: -1, 10000, -1 |
| 23 | `"[00:10.00][01:20.00] Chorus"` | 2 lines @10000 and @80000, same text |
| 24 | `"[ar:Artist Name]\n[ti:Track Title]\n[invalid] This is just text\n[00:15.00] Valid second line"` | line @15000 trimmed == "Valid second line" |
| 25 | `"[01:00.00]So close no matter how far[01:04.50]"` | 1 line, 60000, dur 4500, marker removed from text |
| 26 | #25 between `[00:00.00]By RentAnAdviser.com` and `[01:05.10]Couldn't be much more from the heart` | 3 lines; middle 60000, dur 4500 |
| 27 | #25, find(62000, 300000) | (0, _, true), duration 4500 |
| 28 | `"[00:00.66]My lover's got humour[00:03.51]She's the giggle at a funeral"` | 2 lines: (660, dur 2850, "My lover's got humour") and (3510, "She's the giggle at a funeral") |
| 29 | `"[00:00.00]First[00:05.00]Second[00:10.00]Third"` | 3 lines at 0, 5000, 10000; the first two have dur 5000 |
| 30 | `"[01:00.00]Some text[01:04.50]"` | 1 line, 60000, dur 4500 |
| 31 | `"[00:00.00]Intro\n[00:00.66]…humour[00:03.51]…funeral\n[00:10.00]Next verse"` | 4 lines; no two consecutive lines have identical text |

**Derived vectors** (not in the repo):

| # | Input | Expected |
|---|---|---|
| D1 | `[00:10.1234]A` | t = 11234 (4-digit fraction taken raw) |
| D2 | `[00:10.]A` | t = 10000 |
| D3 | `"[offset:+500]\n[00:10.00]A"` | 9500 |
| D4 | `"[offset:-500]\n[00:10.00]A"` | 10500 |
| D5 | `"[offset:2000]\n[00:01.00]A"` | 0 (clamped) |
| D6 | `[00:10.00 ]A` | unsynced; text kept literally |
| D7 | `"[00:10.00]M: Hi\n[00:12.00]F: Yo\n[00:14.00]m: again\n[00:16.00]plain"` | roles 1, 2, 1, 0 |
| D8 | `"[00:20.00]B\n[00:10.00]A"` | [A(10000, dur 10000), B(20000, dur -1)] |
| D9 | `"[00:10.00]A\nplain\n[00:05.00]C"` | [C(5000, dur 5000), A(10000, -1), plain(-1, -1)] |
| D10 | `"[00:01.00]<00:01.00>Hello <00:01.50>world<00:02.00>"` | 1 line t 1000, dur 1000; words ("Hello ", 1000, 500, chars 0–6, trimmedEnd 5) and ("world", 1500, 500, chars 6–11) |
| D11 | `"   "` | 1 line with no words |
| D12 | `"[ti:T]\n[00:05.00]A"`, find(1000, 60000) | (1, 0, false) |
| D13 | `"[00:10.00][00:20.00]A[00:30.00]B"` | [A@10000 dur 10000, A@20000 dur 10000, B@30000 dur -1] |
| D14 | `"[00:10.00]A\n[00:20.00]B"`, track 30000 | find 5000 → (0,0,false); 10000 → (0,0,true); 20000 → (1,0,true); 29999 → (1,0,true); 30000 → nil |
| D15 | `"a\nb"` | find → always nil |

**Character offsets** are UTF-16 code units. In Swift, either use `utf16` offsets throughout or convert them to `String.Index` ranges.

---

## 10. Tag editor and file operations

Sources: `D/interactors/editor/EditorInteractor.kt`, `DA/repositories/library/edit/EditorRepositoryImpl.kt`, `DA/storage/source/CompositionSourceEditor.java`, `DA/repositories/library/LibraryFilesRepositoryImpl.kt`, `UI/editor/**`.

### 10.1 Editable fields

**Per song** (screen "Edit tags"):

| Field | Tag key | Rules |
|---|---|---|
| File name | – | Rename the file (§10.4). Must not be empty. The extension is kept and is not editable. A "copy file name" action is available. |
| Cover | artwork | "Pick from gallery" / "Remove cover" (§10.3) |
| Title | `TITLE` | Must be non-null; empty is allowed |
| Artist | `ARTIST` | Empty → field deleted. Autocomplete from existing artist names. |
| Album | `ALBUM` | Empty → no album. Autocomplete from album names. |
| Album artist | `ALBUM_ARTIST` | Autocomplete. **Hidden when the album is empty.** If the song has no album, the tag is written but the DB does nothing. |
| Track #, Disc # | `TRACK`, `DISC_NO` | Digits only. **0 or empty → field deleted.** Hidden when the album is empty. |
| Genres | `GENRE` | Reorderable chips: tap to rename, "Add genre" chip, remove with undo (`Genre "%s" was removed` + Cancel). Autocomplete from genres the song doesn't already have. |
| Comment | `COMMENT` | Multiline |
| Lyrics | `LYRICS` | Separate full-screen editor (§9.1) |

**Not editable:** year/date, composer, and any other tag.

**Dialog rules**
- Text is trimmed.
- Submitting a value equal to the original does nothing.
- The read-only display shows "Unknown author" for an empty artist.

**Genre rules**
- **Add:** a name containing `,` is rejected (`IllegalInputException`). The name is trimmed. A duplicate (checked in the DB and in the tag) is rejected with "Genre with this name already exists". The genre is appended to the tag as `existing + ", " + new`.
- **Rename:** the same checks apply. Replaces the **first textual occurrence** of the old name in the raw tag string. The DB keeps the genre's position.
- **Move:** reorders the genre in the tag and in `genre_entries.position`.
- **Remove:** removes every exactly-equal token. The last removal can be undone.

**Album editor:** Name (must not be empty) and Album artist (autocomplete).

**Artist / Genre rename:** a single field. "Change" is enabled only when the trimmed text is non-empty and differs from the original.

### 10.2 Write mechanics and library effects

- Files are written with jaudiotagger. On Android 11+ (or when the file is not writable) the write goes through a temp copy that is then streamed back.
- The app's own change observer is suspended during the write, and the OS catalog rescans the file afterwards.
- **After a successful write, the DB is updated directly:**
  - artist → `updateArtist`;
  - album → `updateAlbum`;
  - album artist → `updateAlbumArtist` (rules in §1.2);
  - title, track, disc, comment, lyrics → column update;
  - always `modifiedTime = now` and `initialSource = APP`.
- **Batch edits** (from album, artist or genre screens) work like this:
  1. Fetch all affected files.
  2. Write each one. Album and artist renames run in sequence; album-artist and genre renames run in parallel.
  3. Progress shows as "Renaming(x/y)…".
  4. **The DB is changed only if every write succeeded.** Files already written stay changed if a later one fails.
- **Batch operations:**
  - **Album rename:** writes `ALBUM` to every file in the album. DB: merge into (same album artist, new name) if that exists, otherwise rename.
  - **Album artist:** writes `ALBUM_ARTIST` to every file in the album. DB: merge into (new artist, name) if that exists, otherwise re-parent.
  - **Artist rename:**
    - The file set is the tracks with this track artist; *if there are none*, tracks on albums with this album artist.
    - In each file, `ARTIST` is replaced only if it exactly equals the old name, and likewise `ALBUM_ARTIST`.
    - DB: merge or rename as in §1.2.
  - **Genre rename:** replaces the first *substring* occurrence in each file's genre tag. DB: merge or rename.
    - **Quirk/bug:** renaming "Rock" in `"Punk Rock, Rock"` changes the first, wrong, occurrence.
- **"Update tags from source"** re-reads the file and applies the scan rules (§2.6).
- **Errors:**
  - "Tag editor timed out. Perhaps file format is unsupported";
  - "No permission to modify this file. Try through file manager.";
  - "Failed to check song tags: %s".
- **Progress:** "Changing file…", shown after a short delay.

### 10.3 Cover editing

- **Set:**
  1. Decode the picked image with integer down-sampling `max(1, min(w/1000, h/1000))`.
  2. Re-encode as **PNG**.
  3. Delete every existing artwork field, then write this one. Exactly one embedded cover remains.
- **Remove:** delete the artwork field.
- **DB effect of both:** `size` = new file length, `coverModifyTime = modifiedTime = now`.
- **Timeout:** 25 s.

### 10.4 Rename and move files and folders

**Rename song file**
- The user types a base name; the original extension is re-appended (`FileUtilsKt.applyNewName`; a dot at index 0 or at the end does not count as an extension).
- **Conflicts:** the app picks a unique name `name (1).ext`, `name (2).ext`, …, checking both the DB folder and the disk.
- **No character validation.**
- **DB effect:** `fileName` and `pathModifyTime` are updated, `initialSource = APP`, and the playlist backup files are rewritten.

**Rename folder**
- Every file under the folder is moved to the new path. Conflicts get `" (n)"`.
- If the target folder already exists, the folders are **merged**.
- The DB folder row is renamed, and an ignored-folder entry for the new path is removed.
- **Quirk:** the path is rewritten with `String.replace`, which replaces *every* occurrence of the old folder path inside the file path.

**Move** (cut/paste, §3.7)
- Moving into the same folder → error. Moving a folder into itself or a descendant → error.
- "Paste in new folder" creates `<target>/<name>`.
- Conflicts get `" (n)"`.
- Empty source directories are deleted (on old Android).
- **DB:** `folderId` updated, empty folders garbage-collected.
- **Copy is not implemented.**
- On Android 11+ destinations are limited to standard media directories. This restriction is Android-only and should be dropped.

---

## 11. Settings

Defaults are from `DA/repositories/settings/SettingsRepositoryImpl.java`. Labels are from the UI screens. **Platform** marks Android-only settings that the macOS port should drop; in that column, "maps" means there is an equivalent setting to implement on macOS.

### 11.1 User-visible settings

**Display**

| Label | Key | Type | Default | Platform |
|---|---|---|---|---|
| Language | (per-app locale) | – | system | Android-only |
| Enable swipe gesture for switching between play queue and lyrics screen | `is_player_screens_swipe_enabled` | bool | true | |
| Display song file name instead of title (also in Songs/Folders sort dialog) | `show_file_name` | bool | false | |
| Show covers | `show_covers` | bool | true | |
| Show covers in notification | `show_covers_in_notification` | bool | true | Android-only |
| Color notification in cover colors | `colored_notification` | bool | true | Android-only |
| Show cover stub in notification when cover is not found | `show_notification_cover_stub` | bool | true below Android 11 | Android-only |
| Show covers on lock screen and on android auto | `show_covers_on_lock_screen` | bool | true on Android 11+ | maps → Now Playing artwork |

**Library**

| Label | Key | Type | Default | Platform |
|---|---|---|---|---|
| Excluded folders (list with remove + undo) | table `ignored_folders` | – | empty | |
| Don't show application confirm delete dialog | `show_app_confirm_delete_dialog` (inverted) | bool | dialog shown | maps → "confirm before Move to Trash" |
| Exclude songs from scanning: with duration less than N seconds (0–120 s) | `audio_file_min_duration` | long ms | 10000 | |
| Allowed file extensions (comma-separated; Change / Cancel / Restore default) | `allowed_file_extensions` | string set | 17 defaults (§2.1) | |
| Insert new songs at the beginning of the playlist | `play_list_insert_start` | bool | false | |
| Check playlist for duplicates before adding new songs | `play_list_duplicate_check` | bool | true | |

**Player**

| Label | Key | Type | Default | Platform |
|---|---|---|---|---|
| Decrease volume when notification is received | `decrease_volume_on_audio_focus_loss` | bool | true | weak equivalent |
| Pause on calling, music/video playing, etc. | `pause_on_audio_focus_loss` | bool | true | weak equivalent |
| Pause when volume level reaches zero | `pause_on_zero_volume_level` | bool | true | maps (system output volume) |
| Pause on audio output device disconnect | `pause_on_audio_device_remove` | bool | true | maps (route change) |
| Skip silence (silent parts longer than 2.0 s) | `is_skip_silence_enabled` | bool | false | |
| Sound balance | `volume_left`, `volume_right` | float | 1.0, 1.0 | |
| Equalizer (System / App / None) | `selected_equalizer_type` | int | 0 (None) | System → drop |
| Prevent player notification from auto-closing after pause (0–15 min) | `keep_notification_time` | long ms | 0 | Android-only |
| Enabled media players (Exo / MediaPlayer, ordered) | `enabled_media_players` | int[] | [1, 2] | Android-only |

**Headset**

| Label | Key | Type | Default | Platform |
|---|---|---|---|---|
| Start playing when bluetooth device is connected; "With %.1fs delay" | `bluetooth_auto_play`, `bluetooth_connect_auto_play_delay` | bool, long | false, 1500 | optional (route change) |
| Ignore 'Play' commands for 3 seconds after a Bluetooth device connects | `ignore_play_after_connection` | bool | false | optional |
| Treat any unrecognized media event as a play/pause command | `bluetooth_process_unsupported_event` | bool | false | Android-only |

**Theme** (store `theme_preferences`)

| Label | Key | Type | Default | Platform |
|---|---|---|---|---|
| Theme grid, 18 themes | `theme_id` | int | 0 (white/purple/teal) | maps → accent colour / appearance |
| Auto night mode | `auto_dark_theme` | bool | true | maps → follow system appearance |
| (last dark theme used by auto mode) | `latest_dark_theme_id` | int | 12 | |
| Follow system theme | `follow_system_theme` | bool | true on Android 12+ | Android-only (Material You) |
| Covers shape: circle vs rounded rectangle | `circle_shape` | bool | false | |

**Main settings screen**
- **Rescan media storage:** full tag rescan (§2.4), then "Scanning completed".
- **Long-press on Rescan:** rescans playlists only.
- **Missing songs (N):** shown only when N > 0; opens the missing-files dialog (§12.3).

### 11.2 Non-UI persisted settings

| Key | Default | Set from |
|---|---|---|
| `random_playing_enabled` | false | shuffle button |
| `repeat_mode` | 0 | repeat button |
| `compositions_order` | ADD_TIME desc | sort dialogs |
| `folder_order` | ADD_TIME desc | sort dialogs |
| `artists_order` | COMPOSITION_COUNT desc | sort dialogs |
| `albums_order` | COMPOSITION_COUNT desc | sort dialogs |
| `genres_order` | COMPOSITION_COUNT desc | sort dialogs |
| `sleep_timer_time` | 1,800,000 | timer dialog |
| `sleep_timer_play_last` | false | **unused** |
| `external_player_repeat_mode` | 0 | external player |
| `external_player_keep_in_background` | true | external player |
| `menu_playlist`, `menu_playlist_entry` | null | menu configuration |
| `show_all_audio_files` | stored, but the getter is hard-coded to **true** | – |

### 11.3 Hard-coded constants worth keeping

| Constant | Value |
|---|---|
| skip-previous restart threshold | 15 s |
| resume save thresholds | < 15 s from start → 0; > duration − 10 s → 0 |
| rewind / fast-forward step | 10 s |
| queue / playlist max items | 30,000 |
| resume points kept | 7 |
| missing-record retention | 90 days |
| tag scan batch / timeout / retries | 150 / 6 s / 2 |
| file-change throttle | 500 ms |
| playlist-sort undo window | 18 s |
| lyrics auto-scroll pause after drag | 3 s |
| BT play-ignore window | 3 s |

---

## 12. Other features

### 12.1 Delete files

**From:** song menu, multi-select, folder delete (recursive), queue item menu, playlist entry menu.

**Confirm dialog** "Deleting" (Delete / Cancel). Text pattern `"<question>? This action cannot be undone."`:
- `Delete song "X"?`
- `Delete N songs?`
- `Delete N songs from folder "F"?`
- `Delete folder "F"?` (empty folder)

**Steps:** delete the files (Android 11+ uses the system confirmation instead), recursively delete empty parent directories, delete the DB rows, garbage-collect. Queue, playlist and genre entries cascade.

**Result:** `Song "X" deleted` / `N songs deleted`. **No undo.** Failure: "Can not delete song: %s".

**macOS:** delete = Move to Trash, behind the app confirmation (setting §11).

### 12.2 Share ("Send")

- System share sheet with MIME `audio/*`. Title "Send", or "Send (N files)".
- Folders, artists, albums, genres and playlists share all of their songs.
- **macOS:** `NSSharingServicePicker` with file URLs.

### 12.3 Missing files

A song is "missing" when `missingTime > 0`. That is set when the file disappears from the scan (§2.5) or on a playback NOT_FOUND error (§4.9).

**Where it surfaces:** the drawer banner "Missing audio files detected(N)", the nav icon alert badge, and the settings row.

**Dialog:**
- An explanation (moved, deleted by another app, or on a removed SD card), then the list of `parentPath/fileName`. If there are more than 8, the first 5 are shown plus "See more (N−5)".
- Buttons: **Remove** and **Close**.
- Remove confirms "Delete missing songs?" / `Delete N songs from your library? This action cannot be undone.`, then deletes **DB rows only** (cascading to queue and playlists).
- The dialog closes when the list becomes empty.
- ("Restore" is a sync-only feature; drop it.)

**Automatic handling:**
- Missing rows are deleted after **90 days**.
- If a file reappears at the same path, the row is restored with the same id.
- If it reappears at a new path with the same catalog id, it is treated as a move.

### 12.4 Song details

- **There is no separate "file info" dialog.**
- Details are spread across the song popup header (title; artist ● duration ● size; comment) and the tag editor (File name with extension, Cover, Title, Artist, Album, Album artist, Track, Disc, Genres, Comment, Lyrics).
- No bitrate, format, sample rate, path or dates are shown anywhere.
- **macOS suggestion:** keep parity, with an optional Get Info panel.

### 12.5 External player (open a file from outside)

**Triggers:** opening `audio/mpeg|mp4|flac|ogg|x-wav|midi` with the app.

**Behavior:**
- A separate small window titled "Music Player - Play File".
- **Not** added to the library or the queue. It uses the `EXTERNAL` player type (§5.1).
- Metadata is read via the OS (title, artist, album, duration). The title falls back to the file name **without** its extension.
- The file is cached locally while playing and the cache is cleared on close.

**Controls:** cover, title, artist or "Unknown author", play/pause, rewind and fast-forward (tap = 10 s, hold repeats), seek bar, speed chip (always starts at 1.0), volume chip, and a repeat button.
- The repeat button toggles **NONE ↔ REPEAT_COMPOSITION** only (`external_player_repeat_mode`).
- Natural end with NONE: pause at 0.

**"Keep playing after window closing"** (`external_player_keep_in_background`, default true): when off, closing the window resets the external session.

**Notification:** Repeat, Rewind, Play/Pause, Fast-forward, Close.

**No URI:** "Not enough data to play song".

**macOS:** handles "Open With…" and drag-and-drop of audio files onto the Dock icon. Decide whether to keep a separate mini player or play in the main player without touching the queue.

### 12.6 Notification, widgets, media session

These are Android-only surfaces. The user-visible behavior to reproduce:
- **Library notification:** title, artist, cover, and the actions [Shuffle] [Previous] [Play/Pause] [Next] [Repeat (cycles)]. Tapping opens the app with the player expanded.
- **Widgets:** three sizes with prev/play/next, optionally plus shuffle, repeat, rewind and fast-forward. The widget menu has Send and Delete.
- **macOS mapping:** `MPRemoteCommandCenter` with play, pause, toggle, next, previous, skip ±10 s, changeRepeatMode, changeShuffleMode and changePlaybackPosition. `MPNowPlayingInfoCenter` gets title, artist, album, duration, elapsed time, rate and artwork. Add a Dock menu with transport controls.

### 12.7 Undo affordances (snackbars)

| Action | Undo | Window |
|---|---|---|
| Queue item removed | Cancel | snackbar |
| Playlist entry removed | Cancel | snackbar |
| Folder hidden | Cancel | snackbar |
| Excluded folder removed (settings) | Cancel | snackbar |
| Genre removed from a song | Cancel | snackbar |
| Playlist sorted | Undo | 18 s |

**No undo** for file deletion, playlist deletion or clearing the queue.

---

## 13. Formatting rules

### 13.1 Durations

`formatMilliseconds(ms, cutZeroNumbers = true)` (`SH/.../ui/common/format/TimeFormatUtils.java`):

```
h = ms / 3_600_000; m = (ms / 60_000) - h*60; s = (ms / 1000) - (ms / 60_000)*60     // truncation, no rounding
result = (h != 0 || !cutZeroNumbers ? "%02d:".format(h) : "") + "%02d:%02d".format(m, s)
```

| Input (ms) | Output |
|---|---|
| 0 | `00:00` |
| 5,000 | `00:05` |
| 65,000 | `01:05` |
| 3,661,000 | `01:01:01` |
| 360,000,000 (100 h) | `100:00:00` |

- There is **never** an `M:SS` form; minutes are always 2 digits.
- `cutZeroNumbers = false` (always `HH:MM:SS`) is used only for the sleep-timer remaining time.
- Negative values are not handled.
- **Where used:** row durations, player elapsed and total, genre and playlist totals, sleep-timer chip.

### 13.2 Title and file-name fallback

- **Library title** (computed in SQL, `CompositionsDao.getCompositionSelectionQuery`):
  - if `show_file_name` is on, `fileName`;
  - else `title` if it is non-null and non-empty;
  - else `fileName`.
- `fileName` **includes the extension**.
  - On Android the OS catalog fills TITLE with the base file name when there is no tag, so the extension rarely shows in practice.
  - On macOS there is no such catalog: when the title tag is missing, store or display the **file name without extension** to match what users see on Android.
- **External player / notification for external files:** `formatCompositionName(title, displayName)` gives title, or the file name without its extension.
- **Tag editor File name row:** shown with the extension; the rename dialog is prefilled without it.

### 13.3 "Unknown" display

- The only placeholder is **"Unknown author"**. It is used wherever an artist is null or empty: song rows, player, notification, widget, external player, editor.
- There is no "Unknown album" or "Unknown genre":
  - album rows omit the artist part when it is empty;
  - songs without an album or genre simply don't appear under those screens.
- Player with no song: "No current song" / "Unknown author".

### 13.4 Subtitles and separators

- Parts are joined with a dot glyph (`●`, the text form `"\u00A0● "`). Optional parts are skipped when empty or zero, as listed in §3.4.
- **Corruption hints**, shown in the error colour, with the row at 50 % alpha:

  | CorruptionType | Hint |
  |---|---|
  | UNSUPPORTED | "Unsupported format" |
  | NOT_FOUND | "File not found" |
  | NOT_FOUND_IN_ALL_STORAGES | "File not found locally or in cloud storages" |
  | TOO_LARGE_SOURCE | "File is too large" |
  | FILE_IS_CORRUPTED | "File is corrupted" |
  | FILE_READ_TIMEOUT | "File read timeout" |
  | NOT_ALLOWED_PATH | "Not allowed path to write file" |
  | other | "Unknown file play error" |

### 13.5 Counts and plurals

English strings from `RES/values/strings.xml` (plural forms one/other):

| Key | Strings |
|---|---|
| `compositions_count` | "%s song" / "%s songs" |
| `albums_count` | "%s album" / "%s albums" |
| `files_count` | "%s file" / "%s files" |
| `seconds_template` | "%d second(s)" |
| `for_at_least_minutes` | "For at least %d minute(s)" |

**Message pairs:** one string names the single song, the other is a plural for N.

| Action | Single song | N songs |
|---|---|---|
| Play next | `Song "%s" will be played next` | "%s songs will be played next" |
| Add to queue | `Song "%s" added to end of play queue` | "%s songs added to end of play queue" |
| Add to playlist | `Song "%1$s" added to playlist "%2$s"` | `%d songs added to playlist "%s"` |
| Delete from playlist | `Song "%1$s" deleted from playlist "%2$s"` | `%d songs deleted from playlist "%s"` |
| Delete songs | `Song "%s" deleted` | "%d songs deleted" |
| Delete playlists | `Playlist "X" was deleted` | "%d playlist(s) deleted" |

Builders live in `UI/common/format/MessagesUtils.kt` and `MessageTextFormatter.kt`.

### 13.6 Other formats

| Item | Format |
|---|---|
| File size | Android `Formatter.formatShortFileSize` (locale short form, e.g. "4.2 MB"). macOS: `ByteCountFormatter` `.file`. Shown only in the song popup header and the widget menu. |
| Dates | Never displayed. |
| Equalizer dB | `formatDecibels(mB)` → `[+|-]D.dd dB`. Tested: 1500 → `+15.00 dB`, 75 → `+0.75 dB`, −175 → `-1.75 dB`, 0 → `0.00 dB`. |
| Equalizer frequency | `formatMilliHz(mHz)`: below 1 kHz → `H.dd Hz` (60,000 → `60.00 Hz`); otherwise `K.dd kHz` (3,600,000 → `3.60 kHz`). |
| Speed | `"%.2fx"` |
| Volume, balance | `"%d%%"` |
| Bluetooth delay | `"With %.1fs delay"` |
| Allowed extensions display | `.mp3, .flac` |

Allowed-extensions parsing: split on `,`, remove `.` and zero-width spaces, trim, lowercase, drop empty entries.

---

## 14. Port notes for macOS

### 14.1 Maps directly (implement as specified)

- Data model and merge semantics (§1): albums keyed by (album artist, name); multi-genre with an order; folder tree; garbage collection.
- Scan rules (§2.5–2.7):
  - non-empty-only tag overwrite;
  - track, disc and genres always synced;
  - duration filled only when it is 0;
  - 90-day retention of missing rows;
  - move detection by a stable file identity (use `URLResourceKey.fileResourceIdentifierKey` or a bookmark in place of MediaStore `_ID`);
  - minimum-duration filter (default 10 s);
  - extension allow-list (default 17).
- The entire play-queue model (§4): dual ordering, current item by id, play-next in both orderings, reshuffle-on-enable with the current item first, adjacent-swap reorder, single-slot undo, per-item resume points with the 15 s / 10 s thresholds, 7-entry LRU, skip-previous 15 s rule, previous skips corrupted items, error → skip/stop and DB mark.
- Repeat modes and their end-of-track behavior, including "Play once".
- Sleep timer, which counts down only while playing.
- Playlists (§8): validation, duplicate dialog, insert-at-start option, one-shot sort with undo, m3u format (header `#EXTM3U` plus `#EXT-*` dates), internal backup and reconciliation.
- Lyrics parser and highlight logic (§9), ported with every test vector.
- Formatting (§13), sort labels and defaults, plural strings, the "Unknown author" placeholder.

### 14.2 Needs adaptation

| Android | macOS equivalent |
|---|---|
| MediaStore catalog + ContentObserver | Your own scanner over user-chosen root folders (security-scoped bookmarks). FSEvents for changes, throttled to 500 ms. Read tags with AVFoundation (`AVAsset` metadata) or TagLib. |
| Volumes (primary / SD card) | Library roots. External drives come and go: treat an unmounted root's files as missing (`DISAPPEARED`), not deleted. |
| jaudiotagger tag writing | TagLib (C++) or ID3/MP4/Vorbis writers. Keep the "write file, then update DB" ordering and the batch all-or-nothing DB commit. |
| Audio focus GAIN / LOSS / LOSS_TRANSIENT / duck | No system equivalent on macOS. Keep the settings but implement them only where signals exist (e.g. pause when another app takes the output device exclusively). Otherwise drop the ducking setting, or keep it hidden. |
| `ACTION_AUDIO_BECOMING_NOISY` | Default output device change (CoreAudio `kAudioHardwarePropertyDefaultOutputDevice` listener, or `AVAudioEngine` configuration-change notification): pause if the previous device was headphones or Bluetooth and the setting is on. |
| Pause at zero system volume | Observe `kAudioDevicePropertyVolumeScalar` / mute on the default output. |
| Bluetooth auto-play / ignore-play-after-connect | Optional. Detect a BT audio route appearing via CoreAudio device-list changes. |
| Media buttons, notification, lock screen, Android Auto | `MPRemoteCommandCenter` + `MPNowPlayingInfoCenter`; Dock menu; menu-bar commands with keyboard shortcuts. |
| Swipe = Play next; long-press = multi-select | Context menu and keyboard shortcuts (⌘-click / ⇧-click selection, e.g. ⌥⏎ for Play next). Native table multi-selection (note that Android uses *selection order* for batch play; on macOS use table order unless the team decides otherwise). |
| Snackbar undo | In-app toast with Undo, plus ⌘Z via `UndoManager` for the same operations. |
| System delete confirmation / RecoverableSecurityException | Move to Trash (`FileManager.trashItem`) with the app confirmation setting. |
| Share sheet | `NSSharingServicePicker`. |
| External player activity | "Open With" / document handler. Optional separate mini window; must not alter the library queue (§12.5). |
| Android Equalizer effect (device presets) | `AVAudioUnitEQ` with a fixed band layout and an in-app preset table (§6). |
| ExoPlayer skip silence, stereo balance processor | `AVAudioEngine` graph: player → time-pitch (speed) → custom silence-skip tap (optional) → per-channel gain (balance) → EQ → output. |
| Themes (18 Material themes) | macOS appearance (light/dark/auto) plus an accent-colour choice. Keep "covers shape" if desired. |
| m3u import from a "VIEW" intent | Open `.m3u` / `.m3u8` via Finder / Open With → import flow (§8.5). |

### 14.3 Drop

- Cloud sync and all *(sync)* paths, including "Restore" in missing files and `LIBRARY_ENTRY_ONLY`/`REMOTE`.
- Widgets and widget menu; notification colouring and cover stub; "keep notification" time.
- Enabled media players and the engine fallback chain.
- External (system) equalizer type.
- MediaStore playlist import and mirroring.
- Android language picker.
- "Follow system theme (Material You)".
- The Android-11 standard-directory write restriction (`NOT_ALLOWED_PATH`).
- Process-unsupported-BT-event.
- The `IS_MUSIC` filter.
- The dead `sleep_timer_play_last` setting (or implement "stop after current track" deliberately).

### 14.4 Known quirks: decide explicitly (recommendations in brackets)

1. BINARY (case-sensitive) string sorting and ASCII-only case-insensitive `LIKE` search with no diacritic folding. [Use `localizedStandardCompare` / `localizedStandardContains`.]
2. Shuffle on + tapping a row leaves the tapped item at a random shuffled index. [Move it to shuffled index 0, as toggling shuffle does.]
3. End-of-queue wrap detection by raw position == 0 (§4.5). [Detect the wrap from the index.]
4. Previous's wrap-to-last ignores corruption; Next never skips corrupted items. [Keep, or skip corrupted items in both directions.]
5. Folder search is global, not scoped to the current folder. [Keep, or scope it.]
6. Folder "play all" order: sub-folders before the folder's own files. [Keep for parity.]
7. Track and disc tags like `"3/12"` parse to null. [Parse the leading integer.]
8. Clearing a tag in another app never clears title, artist, album, comment or lyrics in the library. [Keep for parity, or sync empties on an explicit rescan.]
9. Genre rename replaces the first substring occurrence. [Replace whole tokens.]
10. M3U import: header required, suffix path matching, absolute paths never match. [Accept header-less files and absolute paths; match by normalized full path first, then suffix on segment boundaries.]
11. Renaming a playlist to its own name errors; rename and entry removal don't bump `modifiedTime` (the list is ordered by it). [Keep, or bump on every change.]
12. Lyrics parser quirks (§9.3, §9.4). [Keep the test outcomes; optionally fix hours, 4-digit fractions and the unsorted binary search.]
13. Multi-select play uses selection order, not list order. [Decide per UX.]
14. Media-key PAUSE/STOP toggle instead of pausing. [Map remote "pause" to pause.]
