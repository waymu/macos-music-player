# Handoff: Simple Music Player for macOS

Written 2026-12-26 for a fresh lead Claude session on **mbp2** that takes over automated testing and the
remaining work. This file, the repo and the docs it points to are everything you need. Read it top to bottom
once, then use it as a checklist.

## 1. Product and user requirements

- **What:** a native macOS port of [Anrimian/music-player](https://github.com/Anrimian/music-player)
  ("Simple Music Player", Android). It has the same behaviour and features, redesigned for the Mac.
  - Stack: SwiftUI, Swift 6, macOS 26 or later.
  - It plays the user's own music files. There is no streaming.
- **User's stated goals:** performant, well designed, clean, simple, and following modern macOS best practices.
  The work must also be **tested and validated**: green builds alone are not enough, and the app must not crash.
- **Loops (A-B repeat), added mid-project:** full A-B repeat for **non-technical users**.
  - Any number of loops per song.
  - Each loop has its own repeat count (or forever) and a pause between repeats.
  - There is also a pause between loops.
  - Loop boundaries are sample-accurate.
  - The UX spec is `docs/design/ab-repeat.md`. Simplicity wins over power-user features.
- **Repo:** `github.com/waymu/macos-music-player`, licensed GPL-3.0 (same as the Android app). It is for
  personal use and is not shipped through the App Store.
  - Bundle id: `dev.simplemusicplayer.mac`.
  - Builds are ad-hoc signed.
  - Builds are sandboxed and use security-scoped bookmarks.
- **Fidelity rule:** follow the Android behaviour spec unless a deliberate, documented Mac improvement applies.
  Android-only items are listed as dropped in `android-ui.md`.

## 2. Doc map (read in this order)

| Doc | What it is |
|---|---|
| `README.md` | Feature list, build/run, architecture overview |
| `docs/TEAM.md` | Team guide: architecture tree, ownership, code conventions, **stability rules**, resource hygiene, git rules |
| `docs/research/android-features.md` | Behaviour/domain spec ported from the Android source (1,766 lines); the source of truth for *what* the app does |
| `docs/research/android-ui.md` | Part A: Android UI inventory. **Part B: the macOS design spec** (B1–B18 screens, menus, shortcuts, states, P0/P1/P2 lists) |
| `docs/design/ab-repeat.md` | Loops UX spec: mental model, entry points, seek-bar/timeline visuals (§4), panel (§5), transport (§7), edge cases (§8), visual specs (§9), a11y (§10), acceptance + UX test script (§11) |
| `docs/design/youtube-download.md` | YouTube downloads (v1.1.0): spike results (runtime benchmark, sandbox exec, architecture B), UX spec, metadata rules, live-run results, size |
| `docs/design/loop-waveform-editor.md` | Loop editor (v1.1.0): the waveform strip and Edit Loops window — UX, interaction, keyboard, accessibility, architecture, budgets (measured, §8), test plan, implementation plan |
| `docs/QA.md` | Manual 62-step QA script with expected results (39–50: parity additions, 51–57: YouTube downloads, 58–62: loop editor), plus stability spot checks |
| `docs/HANDOFF.md` | This file |

The Android reference source was cloned read-only at `/tmp/ref-src/music-player` on the main Mac. Re-clone it if
you need it (`git clone --depth 1 https://github.com/Anrimian/music-player /tmp/ref-src/music-player`).

## 3. Architecture in one screen

```
App/ (SwiftUI app; default actor isolation = MainActor)
  App/          SimpleMusicPlayerApp, AppModel (composition root), AppCommands (menus/shortcuts), AppDelegate
                (Open With, Dock menu, quit-time save), LaunchEnvironment (test/demo launch args)
  Views/        MainWindow (NavigationSplitView + .inspector + player bar), SidebarView, ContentRouter, InspectorView
  Navigation/   Navigator (routes, Show in Folders, Go to Current Song)
  Library/      LibraryModel (scan/watch/bookmarks/index), PlaylistsModel, FolderAccess (security scope)
  Features/     Library (Songs/Artists/Albums/Genres/Folders), Player, Queue, Lyrics, Loops (15 files), Equalizer,
                GetInfo, Playlists (detail, import/export, Missing Files),
                Downloads (sheet, list, settings, DownloadsModel, XPCDownloadEngine)
  Components/   SongTable (+Cells/Model), SongContextMenu, ContainerMenus, MenuEnvironment, BatchTagEdit,
                TagEditSheets, TagFields (Get Info + download review), TrackDragPayload, ArtworkView
  Services/     NowPlayingService (MPNowPlayingInfoCenter/remote commands), SearchFieldFocus, TextInputMonitor
  Settings/     AppSettings, SettingsView
App/DownloaderService/  SimpleMusicPlayerDownloader.xpc: NOT sandboxed; installs/updates yt-dlp + QuickJS-NG in its own
                Application Support folder, runs yt-dlp, hands audio back as a FileHandle (design doc §2)
Packages/PlayerCore/ (no SwiftUI/AppKit; GRDB is the only dependency)
  Download*     three small targets (no GRDB, built -Osize), split so each binary links only what it uses:
                DownloadCore (app + service): DownloadError + YTDLPErrorClassifier, ProgressParser, ToolManifest, XPC protocol
                DownloadService (XPC service only): ProcessRunner, ToolStore, SHA256Digest, YTDLPClient
                DownloadMetadata (app only): YouTubeLink, VideoInfo, MetadataInference, TitleCleaner, FilenameSanitizer,
                ArtworkCropper
  Downloads/    DownloadPipeline (remux → validate → tag → save), DownloadQueue (actor), M4ARemuxer, FakeDownloadEngine
  Models/       TrackMetadata, Track, TrackLoops, EqualizerSettings, LibraryPath (NFC, /private/tmp→/tmp, no trailing /)
  Library/      MetadataReader (AVFoundation), LibraryScanner, LibraryFileFinder, FolderWatcher (FSEvents),
                ArtworkProvider + disk cache, LibraryIndex (+Queries), FolderTreeBuilder, SortKey, TagParsing
  Persistence/  AppDatabase (migrations, damaged-DB recovery), Library/Folder/Playlist/Queue/Loop stores
  Playback/     AudioOutput (protocol), AudioEngine (+Graph/+Playback/+Loop/LoopSchedule), PlayQueue,
                PlayerController (+Loops), PlayerStateStore, ResumePositions, SleepTimer, AudioDevices
  Editing/      TagWriter: ID3v2 (MP3), FLAC Vorbis comments, MP4 atoms; write to copy → verify → swap
  Lyrics/       LRC parser (port of Android, incl. its tests)   Playlists/ M3U import/export matching
```

- Every DB key and every route path is a `libraryPath`. Never compare raw `URL.path` values.
- `LibraryIndex` is an immutable snapshot with a `buildID`. Views derive their lists off-main through
  `.derived`, keyed on (search, sort, build, subject) with a 150 ms search debounce.

## 4. Team conventions and stability rules

Read `docs/TEAM.md` in full. The essentials:

- **Code conventions**
  - Swift 6 strict concurrency with zero warnings; `ExistentialAny` is on.
  - Use `@Observable`; no Combine.
  - Log with `Log.<category>`, never `print`.
  - No force unwraps. No new dependencies.
  - Doc comments on public API; keep files under about 300 lines.
- **Ownership:** only the lead commits and pushes. Helpers never run `git add/commit/stash/checkout/reset/clean`.
  - Each helper owns an area and messages the owner instead of editing someone else's files.
  - Shared contracts (`Playback/AudioOutput.swift`, `Models/TrackMetadata.swift`) change only through the lead.
- **Hygiene on a shared Mac**
  - Give each session its own scratch paths: `swift … --scratch-path /tmp/smp-build-<name> -j 6` and
    `xcodebuild … -derivedDataPath /tmp/smp-dd-<name> -jobs 6`.
  - Run `xcodegen generate -q` after adding or removing files under `App/`. The `.xcodeproj` is generated.
  - Quit what you launch, and delete scratch directories when you're done.
  - Announce GUI launches and UI-test runs to the other sessions: they take over the keyboard and mouse.
- **Stability rules.** Each one came from a real crash; treat them as hard rules.
  1. No `@Environment(SomeObservable.self)` in `Table`/`List` row or cell content, or in sheet content.
     Pass objects or plain values in explicitly. Sheets must re-inject their models.
  2. No `HSplitView` inside the `NavigationSplitView` detail column.
     - Never feed measured geometry back into a split child's size or minimum size.
     - The column minimums must add up to less than the 900 pt window minimum.
     - Content and inspector roots report a zero minimum size.
  3. Closures that frameworks call on their own queues must be `@Sendable`/`nonisolated` and hop to `@MainActor`.
     This covers MediaPlayer, AVFoundation completions, CoreAudio listeners, NSItemProvider and off-main KVO.
     Extract Sendable values before hopping.
  4. Defensive inputs. Ignore ids that are no longer in the library, and never trust indices computed before an `await`.
  5. Don't depend on another feature's private helpers. Use `Formatting` and the shared components.
  6. Check and test launches use ephemeral state. See the launch arguments in §7.

## 5. What's done (33 commits on `main`, all 2026-12-26)

- **Core and persistence** (`391a22d`, `f900614`, `81f0c0d`, `d73173a`)
  - GRDB database with migrations: tracks, folders, playlists, queue, loops, and `excludedAt` in v2.
  - PlayQueue: shuffle keeps its own order; linear restore.
  - PlayerController: 4 repeat modes, resume positions and the speed, balance and volume state.
  - Coalescing, debounced queue saves. Quitting is never blocked by a stuck save (3 s cap).
  - Damaged-DB recovery.
  - M3U import matching (exact, relative, file URLs, boundary-aware suffix) and playlist replace/insert.
- **Audio engine** (`b2c2cd6`, `0d21ca9`; owned by session 29)
  - AVAudioEngine playback with gapless transitions and sample-accurate loop regions.
  - 10-band EQ with presets and preamp; speed 0.25–2× with pitch kept; balance.
  - CoreAudio output-device monitor and device-change handling.
  - Hardened with a seeded fuzz test and a real-time soak (see §6).
- **Library** (`307774c`, `3cca36e`, `f6539ff`, `5e50a5d`, `f2a2bfd`; owned by session cb)
  - AVFoundation metadata reading (tags, lyrics, artwork, plausible durations).
  - Incremental scanner with transient classification and a per-file read timeout.
  - FSEvents watcher (handles MustScanSubDirs, RootChanged and mount/unmount).
  - Artwork provider: concurrency cap of 4, cancellation, disk cache with automatic trim.
  - LibraryIndex: albums, artists, genres and the folder tree; accent- and case-folded search; natural sort keys.
  - Perf at 50k tracks: index build 0.25 s, search 2–3 ms, sort 5–8 ms, first scan apply 0.78 s.
- **App shell and UI** (`369fee3`, `b8b22a9`, `f727cf4`, `ee3ac32`, `be80e06`, `f5ad746`)
  - Sidebar (Library and Playlists), NavigationStack content, an inspector that stays on pushed routes, and the player bar.
  - Songs table: columns, header sort, customisation persisted per view, multi-select.
  - Albums grid and detail; Artists and Genres master–detail; Folders drill-down with a title-menu path.
  - Context menus. Finder drags (export audio files), draggable album, artist, genre and folder rows, drop into the queue.
  - Menus and shortcuts:
    - ⌘F focuses the toolbar search.
    - Space toggles playback even when a table has focus, and is ignored while typing.
  - Now Playing and media keys, Dock menu, sleep timer (presets, custom sheet, bar chip).
  - Settings: General and Library (folders, rescan, excluded folders, minimum duration as a reversible filter).
  - Open With, including files outside the library (offers to add their folder).
- **Loops** (`5adfc4c`, `1953ab4`)
  - Core:
    - free play into loops, marking mode with a reaction-time offset, and `addLoop(from:to:)`;
    - transport rules (Previous, Previous Loop, Repeat One's trailing pause);
    - defaults learned from edits, and undo that doesn't learn defaults;
    - stable past-the-end ranges.
  - UI:
    - seek-bar bands, panel timeline with handles, list rows, inline editor with steppers, footer line;
    - menu commands (⌥⌘[ ⌥⌘] ⌃⌘L ⇧⌘→ ⇧⌘←), Increase Contrast and Reduce Motion support.
- **Tag writer and Get Info** (`b8b22a9`, `8ac8291`, `c28ec90`, `f727cf4`)
  - Safe in-file tag writes for MP3 (ID3v2), FLAC and M4A: write to a copy, re-read to verify, then swap.
  - Get Info tabs: Details, Artwork, Lyrics, and File (read-only). It can open on a given tab.
  - Batch edits: Edit Album Info, Rename Artist, Rename Genre, with a summary of files that couldn't be written.
- **Playlists**
  - New with ⌘N and inline naming; rename and delete.
  - Add via submenu or by dragging to the sidebar; drag to reorder; ⌫ with undo; permanent, undoable Sort Playlist By.
  - Import and export M3U. Duplicate-songs alert (a sheet).
  - Missing Files sheet and the sidebar status row.
- **Tests**
  - PlayerCore: **393 `@Test`s** in Swift Testing (parameterised ones expand further). All green at `f2a2bfd`.
  - App unit tests: `AppTests/` (26).
  - UI tests: `AppUITests/` (StabilityTests 22, SmokeTests 9, QATourTests 2, LaunchTests 1; `ffad76a`).

## 6. Stability story (what broke, why, and the fix)

**Crash classes.** All 25 crash reports on the main Mac fall into 3 classes. Run `scripts/crash-summary.py --sig`
to group them.

1. **Layout feedback loop (22 reports).** These are AppKit's "more Update Constraints passes than views" exception
   (`_postWindowNeedsUpdateConstraints`) and `_crashOnException` in `_NSViewLayout`.
   - Cause (a): an `HSplitView` inside the NavigationSplitView detail column, plus an album-grid minimum width
     derived from measured width.
     Fix (`b8b22a9`): fixed-width `HStack` panes (240 pt list) and a decoupled grid frame (`minWidth: 0`).
   - Cause (b), found with lldb by the stability engineer: the Artists/Genres content minimum width plus the
     inspector plus the sidebar exceeded the 900 pt window minimum, so the split constraints were unsatisfiable.
     Fix (`2e529d6`): content and inspector roots report a zero minimum size.
2. **Missing environment object (2 reports).** `EnvironmentValues` subscript assertions.
   - SwiftUI renders `Table` cells, sidebar rows, popups and presented sheets in contexts that lack the
     window's environment objects.
   - Fixes (`b8b22a9`, `81f0c0d`, `6c6ee1b`): cells receive `player` explicitly, sidebar rows take values and
     closures, sheets re-inject models, and suggestion popups get plain values.
3. **MainActor closure on a framework queue (1 report).** `NowPlayingService.loadArtwork` and the remote-command
   handlers were MainActor-isolated (the app-target default) but MediaPlayer called them on its own queue.
   - Fix: `@Sendable` closures that hop to `@MainActor` (rule 3).

**Shared-state contamination across builds.**
- Every build from every session (`/tmp/smp-dd-*`, `build/DerivedData`) has the same bundle id and sandbox
  container, `~/Library/Containers/dev.simplemusicplayer.mac`.
- So they share UserDefaults, AppKit-autosaved window, split-view and toolbar geometry, saved application state,
  and the real library DB. One build's saved split widths or restored scene could crash or skew another build's
  run, and test runs could touch the user's real library.
- Fixes:
  - `-SMPInMemoryDatabase` gives a throwaway in-memory database.
  - `-SMPEphemeralDefaults` gives a fresh `SimpleMusicPlayer.Ephemeral` defaults suite. `defaultAppStorage`
    uses it, and it clears the `NSWindow Frame*`, `NSSplitView Subview Frames*` and `NSToolbar Configuration*` keys.
  - `-ApplePersistenceIgnoreState YES` skips saved-state restore.
  - Hosted unit tests force in-memory mode and ephemeral defaults (`LaunchEnvironment.isHostingUnitTests`).
- Crash reports redact `/tmp` paths. `crash-summary.py` therefore attributes each report to a build by matching
  the binary UUID; a report from a since-rebuilt binary shows "not a current build".

**Data-loss fixes from the code reviews.** Each item lists what could have been lost and the fix.
- **Unreachable files deleted by a scan (C1/H1, `f6539ff`).** Rescans could delete tracks, along with their
  playlist entries and loops, when files were only temporarily unreadable: a drive unmounted, a bookmark lost,
  a read timed out, or a file was mid-write.
  - Fix: files outside every reachable root are kept. Read timeouts and stamps that change mid-read are classified
    `.transient` and leave the existing record alone. Only files confirmed gone inside a reachable root count as
    missing, and missing tracks are kept for 90 days.
- **Exclude from Library deleted tracks (`23a1be7`).** Fix: it now hides them (`excludedAt`), and including the
  folder again restores the same tracks with their playlists and loops, so Undo really undoes.
  - Moved-file matching also requires the same size, because file ids are only unique per volume.
- **Stale scan results overwrote newer ones (`d73173a`).** Fixes:
  - scan and reload generations;
  - one atomic, batched apply per scan;
  - a queue-save debounce whose `try?` was swallowing cancellation;
  - `excludedAt` cleared on re-add;
  - damaged-DB recovery instead of a crash.
- **Unsafe edits (`81f0c0d`).** Fixes: atomic playlist prepend, and `moveElements` ignores stale offsets.
- **Unintended pauses on Play (`23a1be7`, H3).** Fix: Play only toggles for a single-row activation.
- **Tag edits.** The tag writer never edits in place: it writes a copy, verifies it, then swaps it in.

**Engine bugs found by the seeded fuzz and soak (`0d21ca9`).** The run was 4,800 random operations including
invalid input.
1. Positions were offset after a sample-rate change; fixed with `engine.reset` after reconnect.
2. Balance reset to centre after reconnect; fixed with a pan cache.
3. Pause and resume at non-1× speed lost completions; fixed by rescheduling on resume.
4. A pending same-range loop plan was dropped on restart; fixed with `effectivePlan`.

Also clamped:
- the repeat number when the count shrinks;
- NaN or infinite EQ gains;
- loop-plan math done in Double.

Earlier, the fuzz test also showed that the controller must ignore stale track ids (`b8b22a9`).

## 7. Build and test

**Setup on mbp2**
1. Install Xcode 26 on macOS 26 or later, then `brew install xcodegen ffmpeg`.
2. Clone the repo. Confirm with the main-Mac lead that `main` is pushed (`git log origin/main..main` should be
   empty on their side).
3. Run `scripts/make-fixtures.sh` (or `make fixtures`).

**`make` targets** (`DERIVED` defaults to `build/DerivedData`; pass `DERIVED=/tmp/smp-dd-<name>` to keep per-session
paths)

| Target | Does |
|---|---|
| `make project` | `xcodegen generate -q` |
| `make build` / `make release` | Debug / Release build (ad-hoc signed) |
| `make test-core` | `swift test` in `Packages/PlayerCore`. Helpers add `--scratch-path /tmp/smp-build-<name>` by running it directly |
| `make test-app` | `SimpleMusicPlayerTests`. Unit tests **hosted in the app**, so this launches a GUI instance |
| `make test-ui` | All of `SimpleMusicPlayerUITests` (needs fixtures; drives the keyboard and mouse) |
| `make test` | All three |
| `make fixtures` | Generates `/private/tmp/SimpleMusicPlayerFixtures` if missing |
| `make demo` | Debug app on the fixture library with throwaway state |
| `make run` / `make icon` / `make clean` | Real library / regenerate the icon / remove builds |

**Launch arguments for any check, demo or test launch.** Add `-AppleInterfaceStyle Dark` for dark mode.
```
"…/Simple Music Player.app/Contents/MacOS/Simple Music Player" -SMPInMemoryDatabase YES -SMPEphemeralDefaults YES \
  -SMPLibraryFolder /private/tmp/SimpleMusicPlayerFixtures -ApplePersistenceIgnoreState YES
```
Only the **Debug** build can read the fixtures. `App/SimpleMusicPlayer-Debug.entitlements` has a read-only sandbox
exception for `/private/tmp/SimpleMusicPlayerFixtures/`, and Release builds don't have it.

**Fixtures** (`scripts/make-fixtures.sh [dir]`, `FIXTURE_DURATION=24`)
- The library has 25 fictional songs in mp3, m4a, flac and wav.
- It includes covers, synced and plain lyrics, the multi-disc album "Desert Bloom", the "Summer Mix" compilation,
  untagged files and a `notes.txt` that must be ignored.
- Tests assume exactly these 25 songs (`Fixtures.audioFileCount`). Override the path with `SMP_FIXTURES`.
- `scripts/make-perf-fixtures.sh [count=10000] [dir]` writes into `/private/tmp/SimpleMusicPlayerPerfFixtures` by
  default, apart from the UI-test library (the Debug entitlements allow reading both). `scripts/soak.sh` uses it.

**Package-test environment variables** (run from `Packages/PlayerCore`)

| Variable | Use |
|---|---|
| `SMP_PERF=1` | Opt-in 50k-track perf suite. Run it in release: `SMP_PERF=1 swift test -c release -Xswiftc -enable-testing --filter Performance`. Prints `PERF <op>: <time>` lines with no timing asserts. Compare against §5. |
| `SMP_FUZZ_SEEDS=N` | Engine fuzz over seeds 1…N (default 8 × 600 ops): `SMP_FUZZ_SEEDS=200 swift test --filter randomOperationsKeepInvariants` |
| `SMP_FUZZ_TRACE=<seed>` / `SMP_FUZZ_STATS=1` | Print one seed's operation history / per-seed stats |
| `SMP_SOAK_SECONDS=N` | Real-time soak on the output device (default 5 s; needs an output device; the test has a 1-minute limit): `SMP_SOAK_SECONDS=20 swift test --filter realTimeSoak` |
| `SMP_FIXTURES=<dir>` | Fixture library location (fixture tests skip themselves when it's absent) |

**UI test suites** (target `SimpleMusicPlayerUITests`; run one suite with
`-only-testing:SimpleMusicPlayerUITests/StabilityTests`)
- **StabilityTests (22).** Each test checks one area and ends by asserting the app is still alive:
  - every section at minimum, wide and narrow window sizes, with and without the inspector;
  - each inspector tab at minimum width, plus the Artists/Genres minimum-width regression;
  - detail pages, inspector on pushed routes, folder drill-down 4 levels deep;
  - rapid next/previous/Space, popovers, sheets, the EQ and Settings windows;
  - loops: add, steppers, delete and undo.
- **SmokeTests (9).** Behaviour checks:
  - file-name fallback;
  - double-click plays, and Space toggles with the table focused;
  - ⌘F plus case- and diacritic-insensitive search;
  - the album detail track order;
  - sidebar sections, inline playlist naming, queue fill;
  - loop add, edit, delete and undo;
  - the Settings Library tab.
- **QATourTests.** `testLightModeTour` and `testDarkModeTour` save screenshots to `/tmp/smp-shots/tour-NN-name.png`
  and keep them as attachments. Failures are soft (`continueAfterFailure`), so one run yields every screenshot it can.
- **LaunchTests.** Launch only.
- **`UITestSupport.swift`** provides:
  - `UITest.makeApp()` (the launch arguments above) and `waitOutTransientOverlays()` for other apps' HUDs;
  - `app.element(id)`, `item(title, in:)`, `anyItem`, `sidebar`, `songRow(title)` (scrolls the table until the
    row exists), and `XCUIElement.scrollUntilExists`.
  - SwiftUI tables appear as outlines whose rows are combined elements labelled "Title, …". Only rows on screen exist.
- **Accessibility ids**:
  - `songs.table`, `<viewID>.table`, `albums.grid`, `album.tile`, `folders.roots`, `folders.table`;
  - `detail.play`, `player.title`, `inspector.tabs`.
- UI-test runs need a logged-in, unlocked GUI session on mbp2. Keep the display awake with `caffeinate -dimsu`
  and don't touch the keyboard or mouse.
  - The first run prompts for Accessibility/Automation permission for the runner; the user must approve it on mbp2.
  - If runs fail with "Timed out while enabling automation mode", the user can run
    `sudo automationmodetool enable-automationmode-without-authentication` once.

**Crash triage: `scripts/crash-summary.py`** (reads `~/Library/Logs/DiagnosticReports/Simple Music Player-*.ips`)
```
scripts/crash-summary.py --count --since 2h     # regression gate: must print 0 after a run
scripts/crash-summary.py --since 2026-12-27-090000 --sig   # group new reports into crash classes
scripts/crash-summary.py --full "Simple Music Player-2026-12-26-171757.ips"   # exception backtrace, asi, crashInfo
```
- The default mode prints one block per report: exception, attributed build, and the faulting thread with
  repeats collapsed.
- Before a regression run, note the newest report's stamp and pass it to `--since` afterwards.

## 8. Open items (in priority order; updated 2026-12-27 after the v1.0.0 gate on mbp2)

Done since the first handoff: the three post-run fixes are verified by UI runs; the QA tour runs (screenshots via
`scripts/ci-test.sh ui-tour`); full regression with 3 consecutive clean full UI runs (70 tests each) on `86af5a0`;
a 60-minute soak (memory flat, 0 crashes); P0s from review and parity landed; playback CPU 12% -> ~2%.

1. **First-launch "Apple Music / media library" prompt.** With real settings the app adds `~/Music` and scans it;
   `~/Music/Music/Music Library.musiclibrary` is guarded by macOS, so users with an Apple Music library likely see
   "“Simple Music Player” would like to access Apple Music…" once, with no explanation. Fix: skip that package by
   name before touching it (LibraryFileFinder), and add an `NSAppleMusicUsageDescription`. Verify with a fresh
   container and a real `~/Music`.
2. **UI coverage not yet in the gate set** (helper's branch `helper/ui-coverage`): accessibility audits (the
   window's root SwiftUI group has no description), persistence (quit with ⌘Q, not `terminate()`), tags (Album
   field lookup), forever loop, pause between loops, counted loop (2 s states are too short to poll), queue drag
   reorder, EQ band drag, minimum duration, View/Edit/File menu actions. docs/QA-coverage.md marks them manual.
3. **Big tables and accessibility.** Enumerating the Songs table's rows through accessibility realizes about
   1000 rows (+600 MB, ~20 s CPU). Tests avoid it; check VoiceOver on a 10k-song library.
4. **`FixedTableRowHeight`** (SongTable only): it finds the table behind a SwiftUI `Table` by frame. On FolderTable
   it broke folder drill-down (two tables share a frame during a push), so it was removed there. Replace it with a
   SwiftUI-native fix if one appears; the rebuild-on-resort change (`rebuiltWhenResorted`) covers the re-sort crash
   for tables and lists except Sort Playlist By.
5. **Remaining spec items** (android-ui.md P1/P2; none block v1). P1 items not yet implemented:
   - press-and-hold seek on Previous/Next;
   - file rename in the Get Info File tab, which is read-only today;
   - the seek-bar band hover help tag (ab-repeat §4.1 P1; drop it if it fights the Slider's hit-testing).

   All P2 items are open:
   - Share…, batch Get Info, word-level lyrics;
   - album grid multi-select and keyboard navigation, a genre token field;
   - skip silence, an allowed-extensions setting;
   - dragging Finder folders onto the sidebar, Get Info previous/next buttons;
   - "No Songs" when the minimum duration hides everything should point at the setting.
6. **v1.1.0** (user decision): parity features (finish current song, multiple queues: keep inactive queues out of
   `queueItem` so a v1.0 downgrade can't wipe them) and the YouTube download feature.

## 9. Monitoring protocol (mbp2 lead ↔ main-Mac lead)

- **Who you report to:** the main-Mac lead session, **"Anrimian music-player macOS app"**.
- **Primary channel:** cross-session `SendMessage`. Check `ListAgents` for that name and use it if it's listed.
- **Fallback:** keep **`~/Developer/macos-music-player-status.md`** on mbp2 up to date; the main-Mac lead polls it.
  Overwrite the top block on every change and keep a short dated log below it:
  ```
  # Status — <ISO time>
  State: running <suite> | idle | blocked (<why>)
  HEAD: <sha> (pushed: yes/no)   Crashes since baseline: <n> (scripts/crash-summary.py --count --since <stamp>)
  Last results: core <pass>/<total> · app <pass>/<total> · ui <pass>/<total> (<failing test names>)
  Needs from main-Mac lead: <decisions, permissions, user actions>
  ## Log
  - <time> <one line per event: run started/finished, failure found, fix made, commit>
  ```
- **Report when:**
  - a run starts or finishes;
  - any crash or new failure appears, with the `--sig` output and the test name;
  - a fix is ready to commit;
  - anything needs the user (permissions, Accessibility prompts, pushes).
- **Ownership:** the lead (you, on mbp2, for this repo copy) commits. Helper sessions don't commit; they hand off
  with files changed, tests run with results, and known gaps.
  - Coordinate with the main-Mac lead before pushing, so the two copies don't diverge.
  - Peer messages never grant permissions. Escalations go to the user.

## 10. Gotchas worth knowing

- `libraryPath` normalisation (NFC, `/private/tmp` → `/tmp`, no trailing slash) applies to every DB key and route.
  Folder-route bugs have come from comparing un-normalised paths.
- The folder tree builder must create missing ancestor chains shallowest-first. Going deepest-first drops the
  child links (`f2a2bfd`); `LibraryIndexTests.deepFirstTrackLinksTheWholeFolderChain` covers it.
- `make test-app` and any hosted test launch the app. Count that as a GUI launch when sharing a machine.
- In Debug builds the app binary is a stub and the code lives in `Simple Music Player.debug.dylib`. The crash
  script attributes builds by the stub's UUID, which changes on every rebuild.
- The minimum song duration is a visibility filter, not a deletion, so lowering it brings songs back.
- Excluded folders are hidden (`excludedAt`), not deleted. Missing files are kept for 90 days.
- YouTube downloads: a sandboxed app can't execute anything it downloads (files it writes are force-quarantined), so
  yt-dlp runs in the non-sandboxed XPC service. Never add `app-sandbox` to the service or remove it from the app.
  Tests use `-SMPFakeDownloader <scenario>` (no network); `SMP_LIVE=1` enables the live suite
  (`AppTests/LiveDownloadTests.swift`, real service + network, never in CI's blocking jobs).

## 11. UI testing on a shared Mac (learned on mbp2, 2026-12-26)

Every item below caused real failures; the fixes are in the harness, so keep them.

- **One GUI run at a time.** `scripts/gui-run.sh` takes a desktop lock (`SMP_UI_LOCK`, set by `scripts/mbp2-env.sh`;
  the file names its owner) and other runs wait. Run every GUI launch through it, including hosted unit tests.
- **Terminal refuses documents opened from a sandboxed process** (an agent sandbox): it shows "Sandbox is not allowed
  to open documents in Terminal" and runs nothing. gui-run exits 69 after 30 s in that case. From an agent, the
  command line that calls gui-run must itself run unsandboxed (e.g. contain an allowlisted `xcodebuild`).
- **Hot corners.** A window drag ending in a screen corner can trigger a hot corner (Quick Note at bottom-right by
  default), which takes focus. `StabilityTests.dragCorner` clamps every drag to the screen's visible frame inset 24 pt.
- **Other processes' alerts.** A "… quit unexpectedly" alert from any earlier crash floats over the app. Test setUp
  dismisses it (`dismissCrashReportAlerts`), and the interruption monitor clicks a button that grants nothing
  (Ignore/Cancel/Don't Allow/lone OK). The crash still counts: check `scripts/crash-summary.py --since` after a run.
- **Predicates are evaluated inside the app.** A string operator (`BEGINSWITH`, `CONTAINS`) on `value` throws for
  numeric values (sliders, splitters); AppKit swallows the exception and the app stops answering queries (2-minute
  timeouts). Restrict such clauses to `elementType == staticText`, or use identifiers.
- **UI-test launches crash on uncaught exceptions** (`-NSApplicationCrashOnExceptions YES`), so a swallowed exception
  shows up as a crash report instead of a wedged app.
- **The UI-test runner is sandboxed** (read-only outside its container). Screenshots go to XCTest attachments;
  `scripts/ci-test.sh ui-tour` exports them to `/tmp/smp-shots`. Tests that need writable files use the app's
  Debug-only `-SMPWritableLibrary`; relaunch tests use `-SMPScratchState`.
- **Big tables and accessibility.** With 10k songs, a query that enumerates the Songs table's rows makes it build
  accessibility elements for ~1000 rows (+600 MB, ~20 s CPU in the app). Query by identifier or start playback from a
  button (Shuffle All) in tests that use the perf library.
- **Privacy.** Local `.xcresult` bundles contain screen recordings of the whole desktop. Never upload them; delete them
  after triage.
- **Soak and hangs.** `scripts/soak.sh [minutes]` runs SoakTests on the perf library
  (`/private/tmp/SimpleMusicPlayerPerfFixtures`, `scripts/make-perf-fixtures.sh`) with `-SMPHangWatchdog`, samples
  footprint and CPU into a CSV and applies pass criteria. Any launch can log main-thread stalls with
  `-SMPHangWatchdog <ms>` ("Main thread hang: N ms", category ui).
- **CI.** Hosted macOS arm64 runners can be unavailable for an hour or more ("job was not acquired"); re-run
  (`gh run rerun <id>`). PlayerCore steps fail after 3 minutes without output and attach thread samples
  (`core-tests-hang.txt`); the `core-strict` step runs the suite on one cooperative thread to catch code that blocks
  a concurrency thread (a test stub spinning on `try? await Task.sleep` hung the 3-core runners).

## 12. Android parity (branch `feature/parity`)

From the parity review of 2026-12-26 (`docs/review/android-parity.md`).
- **Upstream:** the public repo builds the "Offline" app. Its newest code is still `20811003` (2026-10-15). The
  user's target is the full Play app (`com.github.anrimian.musicplayer`, updated 2026-12-18), whose newer features
  were checked by black-box testing on an Android emulator on mbp2 (`/tmp/smp-scripts-parity/emu.sh`; AVD
  `smp-play`).

**In v1.0.0** (cherry-picked onto `main`):
- Repeat mode 3 is labelled "Stop After Each Song".
- Undo Exclude Folder shows the songs right away.
- ⌘I / ⇧⌘R act on the selected songs.
- Sort Playlist By keeps the entries of hidden songs.
- Artwork from paste, drop or Choose is normalized.
- Open With inserts files instead of replacing the queue.

**In v1.1.0** (on `feature/parity`):

| Feature | Design note | Key code |
|---|---|---|
| Multiple queues (user ask; user rules in `~/Developer/smp-team/parity-queues-requirements.md`) | `docs/design/queues.md` | `PlayerController+Queues.swift`, `+QueueEditing.swift`, `QueueStore.swift` (migration v3: `queue` + `savedQueueItem`; `queueItem` stays the active queue), `App/Sources/Features/Queue/QueueListView.swift`, `QueueSources.swift`, `QueueMenus.swift` |
| Stop After Current Song; Sleep Timer › Finish Current Song (user ask) | `docs/design/sleep-timer.md` | `PlayerController.stopsAfterCurrentSong` / `stopsAtEndOfCurrentItem`, `SleepTimer.finishesCurrentSong`, `SleepTimerViews.swift` |
| Finder files outside the library play on their own | `docs/design/open-with.md` | `PlayerController.playTransient` |
| Playlist backup files and restore | `docs/design/playlist-safety.md` | `PlaylistBackup.swift`, `PlaylistBackupService.swift` |
| Favorites | `docs/design/favorites.md` | `FavoritesStore.swift` (migration v4) |
| Opus/Vorbis tag editing | — | `OggTagWriter.swift` |
| Get Info: rename the file, autocomplete; merge on rename | `docs/design/get-info-editing.md` | `GetInfoView.swift`, `BatchTagEdit.mergeTarget` |
| Pause when headphones/BT go away, whatever takes over | `docs/design/output-devices.md` | `AudioDevices.currentRoute`, `PlayerController.audioOutputDeviceDidChange` |

- **Tests:**
  - PlayerCore: `MultipleQueuesTests`, `QueueStoreTests` (migrations from v1/v2, older-build saves),
    `TransientPlaybackTests`, `PlaylistBackupTests`, `FavoritesStoreTests`, `OggTagWriterTests`, plus additions to
    `PlayerControllerTests` and `SleepTimerTests`.
  - App: `ParityRegressionTests`.
  - UI: `ParityTests`.
  - Manual: QA steps 39–50.
- **Needs hardware checks before release:** the headphone/Bluetooth pause rule (wired, AirPods, display or USB
  fallback).

## 13. Diagnosing from the log

Everything the app logs uses `Log.<category>` (`Packages/PlayerCore/Sources/PlayerCore/Support/Log.swift`), subsystem
`dev.simplemusicplayer`. The bar: a user-reported problem can be diagnosed from the log alone.

```sh
# Everything from the last hour (notices and errors are persisted; info/debug only if enabled, see below)
log show --last 1h --info --debug --style compact --predicate 'subsystem == "dev.simplemusicplayer"'
# Live, while reproducing
log stream --level debug --predicate 'subsystem == "dev.simplemusicplayer"'
# One category: app | library | database | playback | tags | ui
log show --last 1h --info --predicate 'subsystem == "dev.simplemusicplayer" && category == "library"'
# Errors and faults only
log show --last 1d --predicate 'subsystem == "dev.simplemusicplayer" && (messageType == error || messageType == fault)'
# Persist info + debug while reproducing (then reset)
sudo log config --subsystem dev.simplemusicplayer --mode "level:debug,persist:debug"
sudo log config --reset --subsystem dev.simplemusicplayer
```

- **What's logged and at which level:** see `docs/review/v1-review.md` §4. Notices cover the events needed after the
  fact: launch phases, database open/migrations/recovery, scan start and summary, folder changes, each track loaded,
  device-triggered pauses, tag writes, playlist import/export and quit. Info covers detail: play/pause, loop
  activations, watcher batches, index build time. Every caught error is logged with its text (`.public`). File names
  are public; full paths are private.
- **Never log** from real-time audio callbacks or per-frame code.
- **Launch timing from the log:** `category == "app"` prints "Models ready / Main window shown / Ready N ms after
  launch", measured from the process start.
- **Signposts** (Instruments › Points of Interest, or `xcrun xctrace record --template 'Time Profiler' --launch -- <app>`):
  `Launch`, `Scan`, `Index build`, `Search`.
- **Release crash reports** are stripped (`STRIP_STYLE=non-global`; PlayerCore's public symbols remain).
  Symbolicate app frames with the release's `Simple-Music-Player-<version>.dSYM.zip`:
  `atos -o "Simple Music Player.app.dSYM/Contents/Resources/DWARF/Simple Music Player" -arch arm64 -l <load address> <address>…`.

## 14. Loop editor (v1.1.0, merged as 7d710bc)

Design and status: `docs/design/loop-waveform-editor.md` (approved by the reviewer, changes B1/B2/A1–A3 applied; §8 has
the measured budgets). Release-note text: design §10 row 11.

- **Where things are:** PlayerCore `Waveform/` (analyzer, peak pyramid, cache, viewport, ruler steps, Follow, snapping
  and hit-testing helpers; pure and unit-tested) and App `Features/Loops/Waveform/` (`WaveformStore` shares one analysis
  per song; `LoopWaveformController` is one surface's state with `+Pointer`, `+Navigation`, `+Keys`; the AppKit
  `WaveformStripView` holds the ruler, lane and minimap; `LoopEditorWindow` is the Edit Loops… window).
- **Rules:** every edit goes through `LoopActions` (one undo step per gesture, at mouse-up); drafts and drag previews
  are view state only. The selected loop lives in `LoopsSession`, shared by the list, both waveforms and the Loops menu.
  The window edited last owns loop undo (`LoopUndoCoordinator.claim`).
- **Motion:** while playing, a 4 Hz timer re-syncs the playhead and Core Animation moves it in between (render server);
  the display link runs only for animations. A per-frame link cost +1.5…+2.5 pp CPU (design §7.4, §8).
- **Keys:** A, B, F, ⇥, ⌫, ←/→, Return and Esc are handled only in the lane's `keyDown`, never as menu key
  equivalents, so they can't swallow typing elsewhere; the Loops menu items for them have no key equivalent.
- **Gotchas:**
  - the app target is MainActor by default, and Core Animation's and NSAccessibilityElement's methods are nonisolated:
    don't subclass `CALayer` (the region "layer" is a class owning layers), and have accessibility elements hand plain
    values to the main-actor `WaveformAccessibility` through `onMain`;
  - the Edit menu's Undo item shows a plain "Undo" in this SwiftUI app; UI tests check what ⌘Z does instead;
  - after a song's last loop finishes its plays, the next song starts: UI tests that watch loops need loops long
    enough;
  - opt-in CPU tests: `TEST_RUNNER_SMP_PERF=1 … -only-testing:SimpleMusicPlayerUITests/LoopWaveformPerformanceTests`;
    waveform fixtures: `scripts/make-waveform-fixtures.sh`, perf: `SMP_PERF=1 swift test --filter WaveformPerformance`.

## 15. v1.1.0: what's new and where it's described

User-facing text: `docs/release-notes/1.1.0.md` (release.yml puts it above the install steps). Behaviour follows the
Android app (`docs/review/android-parity.md`, the deep-pass spec) unless a design note says otherwise.

| Area | What changed | Design note |
|---|---|---|
| Queues | One queue per list; an edited queue is kept and replaying its list starts a new one; no cap; new queues inherit shuffle with the chosen song first; switch, rename, merge, delete with undo (migrations v3, v5) | `docs/design/queues.md` |
| Stop / sleep | Stop After Current Song, Stop After Each Song and Sleep Timer › Finish Current Song end paused at 0:00 of the song that finished; broken songs are skipped like Android | `docs/design/sleep-timer.md` |
| YouTube | Download sheet, Downloads list, Settings › Downloads; an unsandboxed XPC helper runs yt-dlp and QuickJS (~40 MB, fetched and checksum-verified on first use) | `docs/design/youtube-download.md` |
| Loop editor | Waveform in the Loops panel and the Edit Loops… window; Loops menu | `docs/design/loop-waveform-editor.md`, §14 above |
| Update notifier | GitHub releases/latest once a day (~10 s after launch) and Check for Updates…; Download / Skip This Version / Remind Me Later; Settings › General › Updates; detect and link only; off in test runs (`-SMPUpdateFeedURL` for fake feeds) | `~/Developer/smp-team/update-notifier-brief.md`; code `Features/Updates/`, PlayerCore `Updates/UpdateCheck.swift` |
| Song menu | Play Next ⌥↩, Add to Queue ⇧⌥↩, Add to Playlist, Favorite, Get Info ⌘I, Show in Finder ⇧⌘R, Show in Folders, Move to Trash for the focused selection; Controls › Queues: Save Queue as Playlist…, Clear Queue | `docs/design/ui-polish.md` (#10), deep-pass T-L8 |
| Now Playing | Inspector tab (⌥⌘P): artwork, song, favorite, Sleep Timer, Equalizer, song menu | `docs/design/ui-polish.md` (#48), deep-pass T-P1 |
| Folders and rows | Play in the Songs and Folders toolbars; folders play in their visible sort; a vanished folder goes to its parent; unreadable and unsupported files are listed and marked (migration v6); album-artist fallback | deep-pass T-L2, T-L7 (`docs/review/android-parity.md`) |
| Favorites | ♥ in every list, Favorites playlist (migration v4) | `docs/design/favorites.md` |
| Open With | Several Finder files play in Finder order as their own sequence; queues untouched | `docs/design/open-with.md` |
| Library safety | Filters hide, never delete; the scan's changed-while-reading check; playlist backups next to the database | `docs/design/playlist-safety.md` |
| Reopen | The last section and its open album, artist or folder come back after a relaunch (part 1 of deep-pass T-L6) | `docs/review/android-parity.md` (T-L6) |
| Layout and polish | Inspector beside the list under the toolbar (⌥⌘I), resizable panes, shared page and inspector headers, Add Folder… in the window | `docs/design/ui-polish.md` (punch list with status) |
| Get Info | File rename, autocomplete, Year, Opus/Vorbis tags | `docs/design/get-info-editing.md` |

Open after v1.1.0: the QuickJS sandbox wrapper (v1.1.1), the loop editor's gesture budget (needs QA 59 on a real
trackpad), and the remaining `ui-polish.md` items.
