# Simple Music Player for macOS

A simple Mac player for practising with audio files, such as a language course: add the folder that holds the
lessons, play them in order, and mark the phrases to repeat. Based on Anrimian's
[Simple Music Player for Android](https://github.com/Anrimian/music-player).

## Install

Requires macOS 26 or later.

**In Terminal** (the quickest way): a DMG that `curl` downloads isn't marked as coming from the internet, so the app
opens without the "Not Opened" warning below. This downloads 2.1.0, checks it and opens it:

```sh
cd ~/Downloads
curl -LO https://github.com/waymu/macos-music-player/releases/download/v2.1.0/Simple-Music-Player-2.1.0.dmg
curl -LO https://github.com/waymu/macos-music-player/releases/download/v2.1.0/Simple-Music-Player-2.1.0.dmg.sha256
shasum -a 256 -c Simple-Music-Player-2.1.0.dmg.sha256 && open Simple-Music-Player-2.1.0.dmg
```

Then drag **Simple Music Player** to **Applications**.

**In a browser:**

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

To check a browser download, compare `shasum -a 256 Simple-Music-Player-<version>.dmg` with the `.dmg.sha256` file
published next to it.

**New versions.** The app looks for a new release on GitHub when you open it, at most once a day, and with
**Simple Music Player › Check for Updates…**. When there is one, it shows what's new and a Download button; nothing
installs by itself. The check sends only the app's version: no account, no cookies, no tracking. Every release is
signed with the same certificate (SHA-1 `CD8EE0C8C50C5ACD2D68AC014229FFC5D944F48B`), so a new version keeps your
folders and loops. A new version downloaded in a browser is blocked once in the same way; the Terminal commands
above, with its version number, avoid that.

## Use

- **Add your folders** to the sidebar: the **+** button, **File › Add Folder…** (⌘O), or drag them onto the window or
  the Dock icon. Open them like trees in Finder. Click a folder to see every audio file in it and in its subfolders,
  in one list in Finder's order ("2" before "10", Japanese names too).
- **Double-click a track:** it plays, then the tracks after it, across subfolders, and stops after the last one.
- **Make a loop:** drag across the waveform at the bottom. Each loop plays a number of times (or forever) with a
  pause between plays, and there's a pause between loops, so you can repeat after the speaker. Every loop of the file
  is listed in the bar, where you change it, turn it off or delete it (⌘Z undoes).
- The bar also has a playback slider, the **speed** (0.5× to 1.5×, with the voice's pitch kept) and the volume.
  Media keys, AirPods and Now Playing work, and unplugging headphones pauses.
- The app **picks up where you left off**: your folders, the selected one, the track and the place in it (paused),
  the loops, the speed and the volume.

Looking for the music library, playlists, search or the equalizer? Version 2.0 removed them; version 1.0.0 is still
on the Releases page.

## Build from source

You need Xcode 26.6 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and,
for the demo and test folders, ffmpeg (`brew install ffmpeg`).

```sh
make build      # generate the Xcode project and do a Debug build
make run        # open the app with your own state
make demo       # run on a copy of a generated demo folder, with throwaway state
make release    # Release build (ad-hoc signed) in build/DerivedData/Build/Products/Release
make test       # package tests, app unit tests and UI tests
make project    # just generate SimpleMusicPlayer.xcodeproj, to open in Xcode
```

`App/` is the SwiftUI app; `Packages/PlayerCore/` holds everything that isn't UI (folders, playback, loops, the saved
state, waveforms), unit tested with Swift Testing. Swift 6 with strict concurrency, App Sandbox, no third-party
dependencies. The spec is [docs/design/v2-simple.md](docs/design/v2-simple.md),
[docs/v2-tests.md](docs/v2-tests.md) maps every test to it, and [docs/RELEASING.md](docs/RELEASING.md) covers
releases.

## Troubleshooting

The app logs to the unified log under the subsystem `dev.simplemusicplayer` (categories `app`, `folders`,
`playback`, `ui`, `waveform` and `updates`). File names appear in the log; full paths don't.

```sh
log show --last 1h --info --debug --style compact --predicate 'subsystem == "dev.simplemusicplayer"'
```

- **Live:** `log stream --level debug --predicate 'subsystem == "dev.simplemusicplayer"'`; add
  `&& category == "playback"` for one area, or `&& (messageType == error || messageType == fault)` for errors only.
- **Keep the details:** macOS keeps info and debug messages in memory only. To save them while you reproduce a
  problem: `sudo log config --subsystem dev.simplemusicplayer --mode "level:debug,persist:debug"`, then
  `sudo log config --reset --subsystem dev.simplemusicplayer`.
- **Crashes:** reports are in `~/Library/Logs/DiagnosticReports/Simple Music Player-*.ips`. Release builds are
  stripped; each release's `.dSYM.zip` symbolicates them (`atos`).

## License

GPL-3.0, the same as the original Android app. Copyright (C) 2017-2026 Anrimian for the original
design and behavior. See [LICENSE](LICENSE).
