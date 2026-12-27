# Simple Music Player for macOS

A native macOS music player for your own music files, ported from Anrimian's
[Simple Music Player for Android](https://github.com/Anrimian/music-player): same behavior and
features, redesigned for the Mac with SwiftUI.

- **Library**: songs, artists, albums, genres and folders, built from the folders you choose (**Add Folder…** in
  the empty Songs view, on the Folders page and in the sidebar's + menu). Changes on disk are picked up
  automatically. Search ignores case and accents. Missing files are kept for 90 days, so unplugging a drive doesn't
  wipe your playlists, and the minimum-length and excluded-folder filters only hide songs, never delete them.
- **Playback**: gapless playback, four repeat modes (Off, All, One, Stop After Each Song), Stop After Current Song,
  per-song resume positions, speed from 0.25× to 2× with pitch kept, left/right balance, and a 10-band equalizer
  with presets.
- **Multiple queues**, with the Android app's rules: playing from an album, artist, genre, folder, playlist, Songs
  or search results plays in that list's own queue, and going back to the list picks up where you were. A queue
  you edited is kept as it is, and replaying its list starts a new queue. There's no limit on the number of queues;
  show them all from the Queue panel to switch, rename, merge, save as a playlist or delete (with undo).
- **Loops (A-B repeat)**: mark any number of loops in a song, on the song's **waveform**: drag across it to make a
  loop, drag a loop's edges to adjust it, pinch or ⌘-scroll to zoom. Each loop has its own repeat count (or
  forever) and pause between repeats, and there's a pause between loops. Loops › Edit Loops… opens a larger editor.
  Loop boundaries are sample-accurate.
- **Favorites**: a ♥ next to favorite songs in every list, collected in a Favorites playlist.
- **Now Playing**: an inspector tab with the song's artwork (click to play or pause) and quick buttons for favorite,
  sleep timer, equalizer and the song menu.
- **Lyrics**: embedded plain or synced (LRC) lyrics; the current line is highlighted and you can
  click a line to jump to it.
- **Playlists**: create and name them inline, drag to reorder, undo, sort permanently, and import or
  export M3U.
- **Get Info**: edit tags and artwork in the file itself (MP3, FLAC, M4A). Changes are written to a
  copy, checked, and then swapped in.
- **Download from YouTube**: paste a YouTube or YouTube Music link (or a playlist or album) and save the
  songs as AAC `.m4a` with title, artist, album, year and artwork filled in as far as YouTube's data
  allows. See [YouTube downloads](#youtube-downloads).
- **Mac integration**: menu commands and shortcuts, Now Playing, media keys and AirPods controls, a
  Dock menu, Open With for several Finder files at once (files outside your library play in Finder order without
  touching your queues),
  and a sleep timer that only counts while music plays (it can let the current song finish).

## Install

Requires macOS 26 or later.

1. Download `Simple-Music-Player-<version>.dmg` from
   [Releases](https://github.com/waymu/macos-music-player/releases/latest).
2. Open the DMG and drag **Simple Music Player** to **Applications**.
3. Open the app. The first launch is blocked, because releases are signed with the project's own
   self-signed certificate (not an Apple Developer ID) and aren't notarized. macOS shows
   **“Simple Music Player” Not Opened** ("Apple could not verify “Simple Music Player” is free of malware…").
   Click **Done**, then go to **System Settings › Privacy & Security**, scroll down to the Security section
   where it says Simple Music Player was blocked, and click **Open Anyway** (macOS asks for your password).
   You only need to do this once.

   Or, after clicking **Done**, remove the quarantine flag in Terminal and open the app again:

   ```sh
   xattr -dr com.apple.quarantine "/Applications/Simple Music Player.app"
   ```

   Close the warning first: while it's still on screen, opening the app again does nothing.

To check the download, compare its checksum with the `.dmg.sha256` file published next to it:

```sh
shasum -a 256 Simple-Music-Player-<version>.dmg
```

**New versions.** Simple Music Player checks GitHub for a new release once a day (and with **Simple Music Player ›
Check for Updates…**). When there is one, it shows what's new and a Download button that opens the release's DMG;
nothing installs by itself. The check sends only the app's version (as its User-Agent): no account, no cookies, no
tracking. Turn it off in **Settings › General › Updates**.

Updates install the same way. Every release is signed with the same certificate (SHA-1
`CD8EE0C8C50C5ACD2D68AC014229FFC5D944F48B`), so macOS treats each new version as the same app and keeps your
library, settings and folder permissions. If you ran a build signed differently before (for example one you built
yourself), macOS asks once whether "Simple Music Player" may use the data of the previous version: choose
**Open Anyway** to keep your library.

## YouTube downloads

File › **Download from YouTube…** (⇧⌘D), the toolbar's Download button, ⌘V of a link, or dropping a link on
the window. You review the tags, pick a folder (the last one is remembered), and the song is saved without
re-encoding: it's the AAC stream YouTube serves, rewritten into a standard `.m4a`.

- **Components on first use.** Downloads use [yt-dlp](https://github.com/yt-dlp/yt-dlp) and
  [QuickJS-NG](https://github.com/quickjs-ng/quickjs). They aren't part of the app. The first time you
  download, the app offers to fetch them (about 40 MB) from their official GitHub releases and checks them:
  yt-dlp against its release's `SHA2-256SUMS`, QuickJS against a checksum built into the app. They live in
  `~/Library/Application Support/dev.simplemusicplayer.mac.downloader`. Settings › Downloads removes them.
- **Updates.** YouTube changes often, so yt-dlp updates itself (nightly builds by default, as yt-dlp recommends),
  at most once a day and only when you use downloads. Settings › Downloads has Check Now and a Stable channel.
- **Sandbox.** The app stays sandboxed. A small helper inside the app
  (`Contents/XPCServices/SimpleMusicPlayerDownloader.xpc`) runs the components, because a sandboxed app
  can't run programs it downloads (see `docs/design/youtube-download.md`).
- **Please note.** Download only content you have the right to download, for personal use. Copy-protected (DRM)
  videos, private videos and videos that need a sign-in aren't supported.

Acknowledgements: yt-dlp (The Unlicense; its macOS build bundles GPLv3+ components), yt-dlp-ejs (The Unlicense,
<https://github.com/yt-dlp/ejs>), QuickJS-NG (MIT). All are compatible with this app's GPL-3.0 license; none of
them is redistributed with the app.

## Requirements

- macOS 26 or later.
- Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- To generate the demo/test library: ffmpeg (`brew install ffmpeg`).

## Build and run

```sh
make build      # generate the Xcode project and do a Debug build
make run        # open the app with your real library (it starts with ~/Music)
make demo       # run against a generated fictional demo library with throwaway state
make release    # Release build (ad-hoc signed) in build/DerivedData/Build/Products/Release
make test       # package tests, app unit tests and UI smoke tests
```

You can also run `make project` and open `SimpleMusicPlayer.xcodeproj` in Xcode.

## Troubleshooting

The app writes to the unified log under the subsystem `dev.simplemusicplayer`: launch phases, library scans,
folder changes, playback, tag edits, playlist import/export and every error. To see the last hour:

```sh
log show --last 1h --info --debug --style compact --predicate 'subsystem == "dev.simplemusicplayer"'
```

- **Watch live** while you reproduce a problem: `log stream --level debug --predicate 'subsystem == "dev.simplemusicplayer"'`.
- **One area:** add `&& category == "playback"`. The categories are `app`, `library`, `database`, `playback`, `tags`
  and `ui`.
- **Only errors:** `--predicate 'subsystem == "dev.simplemusicplayer" && (messageType == error || messageType == fault)'`.
- **Keep the details:** macOS saves notices and errors, but keeps info and debug messages in memory only. To save them
  too while you reproduce a problem, run
  `sudo log config --subsystem dev.simplemusicplayer --mode "level:debug,persist:debug"`, and afterwards
  `sudo log config --reset --subsystem dev.simplemusicplayer`.
- **Launch time:** the `app` category logs "Main window shown … ms after launch" and "Ready … ms after launch".
- **Crashes:** reports are in `~/Library/Logs/DiagnosticReports/Simple Music Player-*.ips`. Release builds are
  stripped; each GitHub release has a `.dSYM.zip` for symbolicating them (`atos`).

File names appear in the log; full paths don't.

## Architecture

```
App/                     SwiftUI app (single window: sidebar · content · inspector · player bar)
  Sources/App            composition root (AppModel), commands, app delegate
  Sources/Features       Library, Playlists, Player, Queue, Lyrics, Loops, Equalizer, Get Info
  Sources/Components     shared views: SongTable, song menus, artwork
Packages/PlayerCore/     all non-UI logic, unit tested with Swift Testing
  Library/               AVFoundation metadata, incremental scanner, FSEvents watcher, artwork cache, LibraryIndex
  Playback/              AVAudioEngine engine (gapless, loops, EQ, speed, balance), PlayQueue, PlayerController
  Persistence/           GRDB/SQLite: tracks, playlists, queue, loops, folders
  Editing/               safe tag writer (ID3v2, FLAC, MP4)
  Lyrics/  Playlists/    LRC parser, M3U import
docs/                    research specs (behavior, UI) and the Loops UX spec
```

The app follows current macOS conventions: Swift 6 with strict concurrency, Observation, App Sandbox
with security-scoped bookmarks, `NavigationSplitView` + `Table` + `.inspector`, system materials and
SF Symbols. GRDB is the only dependency.

## License

GPL-3.0, the same as the original Android app. Copyright (C) 2017-2026 Anrimian for the original
design and behavior. See [LICENSE](LICENSE).
