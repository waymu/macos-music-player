# Simple Music Player for macOS

A simple Mac player for practising with audio files, such as a language course: open the folder that holds the
lessons, play them in order, and mark the phrases to repeat. Based on Anrimian's
[Simple Music Player for Android](https://github.com/Anrimian/music-player).

- **Your folders, like Finder.** Add the folders with your courses to the sidebar (+, ⌘O, or drag them onto the
  window or the Dock icon) and open them like trees. Click a folder to see every audio file in it and in its
  subfolders, in one list sorted the way Finder sorts ("2" before "10"; Japanese names too). Double-click a track: it
  plays, then the tracks after it, across subfolders, and playback stops after the last one.
- **Loops for practice.** Drag across the waveform at the bottom to make a loop. Each loop plays a number of times
  (or forever) with a pause between plays, and there's a pause between loops, so you can repeat after the speaker.
  Loops play in the order they appear in the file, exactly on time, and the file plays on after the last one. Every
  loop of the file is listed in the bar, where you change it, turn it off or delete it (with undo).
- **A playback slider** next to the play buttons, the waveform for exact places, **speed** from 0.5× to 1.5× with
  the voice's pitch kept, and volume.
- **Picks up where you left off:** your sidebar folders and which are open, the selected folder, the track and the
  place in it, every file's loops, the speed and the volume.
- **Mac basics:** media keys and AirPods controls, Now Playing, pause when headphones are unplugged, and a daily
  check for a new version.

Version 2.0 removed the music library, playlists, search, shuffle and repeat, tag editing, lyrics, the equalizer and
the sleep timer (see the release notes). Version 1.0.0 is still available on the Releases page.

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
tracking.

Updates install the same way. Every release is signed with the same certificate (SHA-1
`CD8EE0C8C50C5ACD2D68AC014229FFC5D944F48B`), so macOS treats each new version as the same app and keeps your
state and folder permissions. If you ran a build signed differently before (for example one you built
yourself), macOS asks once whether "Simple Music Player" may use the data of the previous version: choose
**Open Anyway** to keep your loops.

## Requirements

- macOS 26 or later.
- Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- To generate the demo/test folder: ffmpeg (`brew install ffmpeg`).

## Build and run

```sh
make build      # generate the Xcode project and do a Debug build
make run        # open the app with your own state
make demo       # run on a copy of a generated demo folder, with throwaway state
make release    # Release build (ad-hoc signed) in build/DerivedData/Build/Products/Release
make test       # package tests, app unit tests and UI tests
```

You can also run `make project` and open `SimpleMusicPlayer.xcodeproj` in Xcode.

## Troubleshooting

The app writes to the unified log under the subsystem `dev.simplemusicplayer`: launch, opening and reading folders
("Listed N files in N ms"), playback, loops and every error. To see the last hour:

```sh
log show --last 1h --info --debug --style compact --predicate 'subsystem == "dev.simplemusicplayer"'
```

- **Watch live** while you reproduce a problem: `log stream --level debug --predicate 'subsystem == "dev.simplemusicplayer"'`.
- **One area:** add `&& category == "playback"`. The categories are `app`, `folders`, `playback`, `ui`, `waveform`
  and `updates`.
- **Only errors:** `--predicate 'subsystem == "dev.simplemusicplayer" && (messageType == error || messageType == fault)'`.
- **Keep the details:** macOS saves notices and errors, but keeps info and debug messages in memory only. To save them
  too while you reproduce a problem, run
  `sudo log config --subsystem dev.simplemusicplayer --mode "level:debug,persist:debug"`, and afterwards
  `sudo log config --reset --subsystem dev.simplemusicplayer`.
- **Crashes:** reports are in `~/Library/Logs/DiagnosticReports/Simple Music Player-*.ips`. Release builds are
  stripped; each GitHub release has a `.dSYM.zip` for symbolicating them (`atos`).

File names appear in the log; full paths don't.

## Architecture

```
App/                     SwiftUI app: one window (header, folder list, practice bar)
  Sources/App            composition root (AppModel), commands, app delegate, launch arguments
  Sources/Folder         the opened folder: bookmark, browsing, reading off the main actor
  Sources/Views  Bar/    the window and the practice bar
  Sources/Features       Loops (waveform, loop editing), Updates
Packages/PlayerCore/     all non-UI logic, unit tested with Swift Testing
  Folder/                FolderListing: subfolders and audio files in Finder's order
  Playback/              AVAudioEngine engine (gapless, sample-accurate loops, speed), PlayerController
  State/                 StateStore: one JSON file with the folder bookmark, the last place and every file's loops
  Waveform/              analysis, peaks, cache, viewport
docs/                    the v2 spec (design/v2-simple.md), the test map (v2-tests.md), releasing
```

Swift 6 with strict concurrency, Observation, App Sandbox with a security-scoped bookmark, SF Symbols. No
third-party dependencies.

## License

GPL-3.0, the same as the original Android app. Copyright (C) 2017-2026 Anrimian for the original
design and behavior. See [LICENSE](LICENSE).
