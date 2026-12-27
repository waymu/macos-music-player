# Team guide

A practice player for audio courses (2.0), based on [Anrimian/music-player](https://github.com/Anrimian/music-player).
Goals: minimal code, fast, robust, simple for non-technical users, modern macOS practice.

Specs (single source of truth): `docs/design/v2-simple.md` (behavior, UI, words, budgets) and `docs/v2-tests.md`
(one test per behavior). `docs/HANDOFF.md` has the architecture.

Dependency direction: `App → PlayerCore → Apple frameworks`. PlayerCore never imports SwiftUI/AppKit. No third-party
dependencies.

## Ownership

One owner per area; message the owner instead of editing their files. The current owners are in the team's status
files (`~/Developer/smp-team`).

## Code conventions

- Swift 6 language mode, strict concurrency, no warnings. `ExistentialAny` is on (`any Protocol`).
- UI and playback control run on `@MainActor`; background work uses actors / `Sendable` value types and structured concurrency (`async let`, task groups). No `DispatchQueue` unless an Apple API needs one; no `@unchecked Sendable` without a comment proving safety.
- Observation (`@Observable`) for state; no Combine/`ObservableObject` in new code.
- Logging via `Log.<category>` (os.Logger); never `print` in shipping code.
- Doc comments on public API. Small focused types/files (aim < 300 lines). No force unwraps/try! except provably safe constants.
- No new third-party dependencies (GRDB is the only one) without lead approval.
- Errors: typed or `LocalizedError` with user-presentable messages where they surface in UI.

## Stability rules (learned from crashes — follow them)

1. **No `@Environment(SomeObservable.self)` inside `Table`/`List` row or cell content.** SwiftUI can render
   cells without environment objects → `EnvironmentValues` assertion crash. Read the object once in the
   parent view and pass it (or plain values) into rows.
2. **No `HSplitView` inside the `NavigationSplitView` detail column**, and never feed measured geometry
   (`onGeometryChange`/`GeometryReader`) back into a split child's size or minimum size — it causes an
   infinite update-constraints loop (`SplitViewChildController … didUpdateMinSize`). Sum of column minimums
   must stay below the window minimum (900 pt).
3. **The app target is MainActor by default.** Any closure handed to a framework that calls back on its own
   queue (MediaPlayer, AVFoundation completion handlers, CoreAudio listeners, NSItemProvider, KVO off-main)
   must be explicitly `@Sendable`/`nonisolated` and hop to the main actor (`Task { @MainActor in … }`).
   Extract plain Sendable values before hopping.
4. **Defensive inputs**: controller/model entry points ignore files and indices that are no longer valid (a folder
   can change on disk at any time); never trust indices computed before an `await`.
5. **Don't depend on another feature's private helpers**; use `Formatting`/shared components.
6. Test/demo runs (`-SMPEphemeralDefaults YES`) must not read or write shared scene/user state; add
   `-ApplePersistenceIgnoreState YES` when launching for checks.

## Testing

- PlayerCore: Swift Testing (`import Testing`, `@Test`, `#expect`). Run from `Packages/PlayerCore`.
- Fixtures: `scripts/make-fixtures.sh` → `/private/tmp/SimpleMusicPlayerFixtures` (fictional mp3/m4a/flac/wav files in
  folders, the `Course` folder for the UI suite, an unreadable file, a non-audio file). Tests that need it use
  `Fixtures.root` (see `Tests/PlayerCoreTests/Support/Fixtures.swift`) and are skipped when absent; UI tests open a
  copy with `-SMPTestFolder`.
- App: XCUITest suite: UI runs take over the keyboard and mouse, so run them through `scripts/gui-run.sh` or in the
  VM lane.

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
