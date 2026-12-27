# Release notes: Android parity work

## v1.0.0 (fixes; on main)

- Undoing "Exclude from Library" brings the songs back right away.
- File › Get Info (⌘I) and Show in Finder (⇧⌘R) now act on the songs you selected, not only the song that's
  playing.
- Sort Playlist By no longer removes songs that are hidden by an excluded folder or the minimum length.
- Artwork you paste or drop in Get Info can be any image format (screenshots, HEIC, GIF). Large pictures are
  stored at a sensible size.
- Opening songs from Finder plays them next and keeps your queue (it used to replace it).
- The repeat option that stops after every song is now called "Stop After Each Song".

## v1.1.0 (new; on feature/parity)

- **Multiple queues.**
  - Playing from an album, artist, genre, folder, playlist, Songs or search results plays in that list's own
    queue, and going back to the list picks up where you were.
  - Show all your queues from the Queue panel (the stack button) or Controls › Queues. From there you can switch,
    rename, save as a playlist, delete or merge queues. Deleting and merging can be undone.
- **Stop After Current Song.** Find it in the Controls menu and in the Dock menu.
- **Sleep timer: Finish Current Song.** When the time is up, the song that's playing ends before playback stops.
- **Favorites.** Click the heart next to the song title, or use Add to Favorites in any song menu, to collect songs
  in a Favorites playlist.
- **Play files from Finder that aren't in your library** without changing your queues. ✕ brings your music back.
- **Get Info:**
  - rename the song's file;
  - artist and album names complete from your library;
  - Opus and Ogg Vorbis files can be edited.
- Renaming an artist or genre to one that already exists merges them.
- Playlists are backed up next to your library and come back if the library database is ever lost.
- Playback pauses when headphones or AirPods disconnect, even when a display or USB speaker takes over.
- Control Center's elapsed time stays right while loops play.
- Dragging songs in a playlist with hidden songs moves the right songs.
