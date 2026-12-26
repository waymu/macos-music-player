# Favorites

Status: implemented on `feature/parity` (v1.1.0). Row FA-3 in `docs/review/android-parity.md`. The full Play app
has "a Favorites playlist for quick access to your liked tracks". The exact Android UX is to be confirmed on the
emulator; this is the Mac design.

- **Model.** An ordinary playlist with `isFavorites = 1` (migration `v4: favorites`; a partial unique index
  allows at most one). It's created the first time a song is favorited, named "Favorite Songs" (or
  "Favorite Songs 2" if a playlist already has that name). A song is a favorite when it's in that playlist.
  Deleting the playlist un-favorites everything; the next favorite recreates it. There's no parallel system:
  playing, sorting, export and backup work as for any playlist.
- **UI:**
  - a heart after the song title in the player bar (filled and accent when the song is a favorite);
  - Controls › Favorite (a checkmark for the current song);
  - "Add to Favorites" / "Remove from Favorites" in every song menu (it applies to all the selected songs; "Remove"
    shows only when all of them are favorites);
  - the playlist is listed first in the sidebar, with a heart icon.
- **Not in this version:** Now Playing's `likeCommand` (Control Center has no like button on macOS), and a
  keyboard shortcut (Music.app has none by default either).
- **Tests:** `FavoritesStoreTests`:
  - created once, each song once;
  - listed first;
  - a user playlist with the same name is left alone;
  - deleting un-favorites, and the next favorite recreates it.
