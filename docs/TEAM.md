# Team guide

macOS port of [Anrimian/music-player](https://github.com/Anrimian/music-player) ("Simple Music Player").
Personal-use app; goals: performant, well designed, clean, simple, modern macOS best practices.

Reference source (read-only): `/tmp/ref-src/music-player`
Research specs (single source of truth for behavior/UX):
- `docs/research/android-features.md` — domain & behavior spec
- `docs/research/android-ui.md` — Android UI inventory + macOS design spec

## Architecture

```
App/                      SwiftUI app target (default actor isolation: MainActor)
  Sources/
    App/                  @main App, AppModel (composition root), Commands
    Features/<Feature>/   Views + view models per feature (Library, Playlists, Player, Queue, Lyrics, Equalizer, Settings, Editor)
    Components/           Reusable views (ArtworkView, etc.)
    Services/             App-level integrations (Now Playing / media keys, …)
Packages/PlayerCore/      Local Swift package — all non-UI logic, unit-tested with Swift Testing
  Sources/PlayerCore/
    Models/               Value types (Sendable): TrackMetadata, Track, Playlist, EqualizerSettings, …
    Library/              Metadata reading, scanning, folder watching, artwork, library index/search
    Persistence/          GRDB database, migrations, stores
    Playback/             AudioOutput protocol, AudioEngine (AVAudioEngine), PlayQueue, PlayerController, SleepTimer
    Lyrics/               LRC parser
    Support/              Logging, formatting helpers
AppUITests/               XCUITest smoke tests
scripts/                  make-fixtures.sh (demo/test library via ffmpeg)
project.yml               XcodeGen spec (the .xcodeproj is generated, not committed)
```

Dependency direction: `App → PlayerCore → (GRDB, Apple frameworks)`. PlayerCore never imports SwiftUI/AppKit.

## Ownership (avoid editing files you don't own — message the owner instead)

| Area | Owner |
|---|---|
| `Playback/AudioEngine*.swift`, `Models/EqualizerSettings.swift`, engine tests | session **macos-music-player-29** |
| `Library/` (MetadataReader, LibraryScanner, FolderWatcher, Artwork*), their tests | session **macos-music-player-cb** |
| Everything else (models, persistence, queue, controller, lyrics, app shell, project.yml, docs) | lead session **Anrimian music-player macOS app** |

Contracts shared across owners (`Playback/AudioOutput.swift`, `Models/TrackMetadata.swift`) change only via the lead.

## Code conventions

- Swift 6 language mode, strict concurrency, no warnings. `ExistentialAny` is on (`any Protocol`).
- UI and playback control run on `@MainActor`; background work uses actors / `Sendable` value types and structured concurrency (`async let`, task groups). No `DispatchQueue` unless an Apple API needs one; no `@unchecked Sendable` without a comment proving safety.
- Observation (`@Observable`) for state; no Combine/`ObservableObject` in new code.
- Logging via `Log.<category>` (os.Logger); never `print` in shipping code.
- Doc comments on public API. Small focused types/files (aim < 300 lines). No force unwraps/try! except provably safe constants.
- No new third-party dependencies (GRDB is the only one) without lead approval.
- Errors: typed or `LocalizedError` with user-presentable messages where they surface in UI.

## Testing

- PlayerCore: Swift Testing (`import Testing`, `@Test`, `#expect`). Run from `Packages/PlayerCore`.
- Fixture library: `scripts/make-fixtures.sh` → `/private/tmp/SimpleMusicPlayerFixtures` (fictional tagged mp3/m4a/flac/wav, cover art, synced + plain lyrics, multi-disc, compilation, untagged files, a non-audio file). Tests that need it use `Fixtures.root` (see `Tests/PlayerCoreTests/Support/Fixtures.swift`) and are skipped when absent.
- App: XCUITest smoke tests — **only the lead runs UI tests** (they take over keyboard/mouse).

## Resource hygiene (shared Mac — keep it stable)

- Use a private build dir per session and cap parallelism:
  - `swift build --scratch-path /tmp/smp-build-<session> -j 6` / `swift test --scratch-path /tmp/smp-build-<session> -j 6`
  - `xcodebuild -project SimpleMusicPlayer.xcodeproj -scheme SimpleMusicPlayer -derivedDataPath /tmp/smp-dd-<session> -jobs 6 build`
- Run `xcodegen generate -q` (repo root) after adding/removing files under `App/`.
- Don't launch the GUI app unless your task needs it; quit what you launch. Kill any background process you start. No long-running watchers.
- When finished, delete your scratch dirs if no longer needed (`rm -rf /tmp/smp-build-<session> /tmp/smp-dd-<session>`).

## Git

Only the lead commits/pushes. Other sessions: no `git add/commit/stash/checkout/reset/clean`.

## Hand-off

When done, message the lead session with: files added/changed, public API summary, tests run (+ results), known gaps/questions.
