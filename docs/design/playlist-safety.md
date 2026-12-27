# Playlist integrity

Status: implemented on `feature/parity` (C3 in v1.0.0; D1 and D2 in v1.1.0). Rows PL-10, PL-11 and PL-16 in
`docs/review/android-parity.md`.

## Hidden songs and row offsets (C3, D1)

A playlist's table shows only rows whose songs are visible. Songs in an excluded folder, or shorter than the minimum
length, are kept in the database (so undo and re-including restore them) but they aren't shown. Two edits used
visible-row positions against the full entry list:

- **Sort Playlist By** rewrote the playlist from the library index. The index drops ids it doesn't know, so entries
  of hidden songs were **deleted for good** (P0).
  - Now: `LibraryIndex.sortedTrackIDsKeepingUnknown` sorts the known entries and keeps unknown ones, in order,
    after them.
- **Drag to reorder / drop to insert** passed row offsets to `moveEntries(fromOffsets:toOffset:)`, so with hidden
  entries the wrong entries moved (P1).
  - Now: `PlaylistRowMapping` turns row offsets into entry offsets ("before row *i*" becomes "before that row's
    entry"; past the last row becomes right after its entry).

## Backup files (D2)

Android mirrors every playlist to an `.m3u` file and re-imports it when the database loses it
(`PlaylistFilesStorage.kt`, `StoragePlaylistsAnalyzer.kt`). Without this, our playlists exist only in the
database, and a damaged-database recovery (the file is moved aside and a fresh one created) loses all of them.

- **Write.**
  - Each playlist is written to `~/Library/Containers/<bundle>/Data/Library/Application Support/<bundle>/Playlists/<id>.m3u8`.
  - The format is the same extended M3U as Export Playlist, with absolute paths.
  - Writes happen after a change, debounced 2 s.
  - Deleting a playlist deletes its file.
- **Restore.**
  - It runs only when the database was created at launch (`AppDatabase.isNew`: a first launch, a damaged library
    replaced by a fresh one, or a deleted library file), after the first library scan has finished (track paths
    must resolve). With an existing database, a file without a playlist is one deleted or renamed less than 2 s
    before quitting (the write is debounced), so the first sync deletes it rather than bringing the playlist back.
  - A backup file is imported only when no playlist has its name. The import uses the same matcher as Import
    Playlist.
- Not doing: a two-way merge by modification date (upstream's reconciliation). The database is the source of
  truth, and the files only fill in what the database lost.
