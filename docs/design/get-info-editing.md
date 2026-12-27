# Get Info editing

Status: implemented on `feature/parity`. Rows T-3, T-5, T-7 and T-12 in `docs/review/android-parity.md`.

- **Artwork (T-5, P0).** Drop, paste and Choose Image… all go through `ArtworkNormalizer`:
  - JPEG or PNG within 1400 px is kept byte for byte;
  - anything else ImageIO reads (HEIC, TIFF, GIF, WebP), or anything larger, is scaled down and re-encoded as
    JPEG, or as PNG when it has transparency;
  - before this, a pasted TIFF or HEIC previewed fine and then failed on save.
- **Autocomplete (T-3).** Artist, Album and Album Artist suggest up to 8 library names as you type. It uses
  `textInputSuggestions`, the same mechanism as Edit Album Info. Album names appear once even when several album
  artists share them.
- **Rename the file (T-7).**
  - Get Info › File has an editable name; the extension is shown and kept.
  - OK writes any tag changes first, then renames the file in the same folder.
  - The library entry keeps its id (`AppDatabase.moveTrack`), so playlists, queue items and loops follow it. The
    next scan sees the new path as known.
  - Errors follow Finder:
    - empty name;
    - "/" or ":";
    - "A file named … already exists in this folder." Android picks a "name (1)" variant instead; the Mac
      convention is to say so.
  - A case-only rename is allowed on case-insensitive volumes.
  - Works for every format, including those whose tags can't be edited.
- **Merging artists and genres (T-12).**
  - Renaming onto a name that already exists now merges the two, as Android does: "Beatles" becomes
    "The Beatles".
  - The sheet says "Songs will be combined with “The Beatles”." and the button reads **Merge**.
  - The existing spelling is used, so no third variant appears.
  - A case-only change of the same name is a plain rename.
