# Handoff: Simple Music Player for macOS (2.0)

2.0 is a practice player: open a folder of audio files (a language course), play it in order, and repeat phrases
with A-B loops in the bottom bar. The product and every screen state are in **`docs/design/v2-simple.md`**; the tests,
one per behavior, are mapped in **`docs/v2-tests.md`**. Version 1.x (library, playlists, queues, YouTube, tag
editing, lyrics, EQ) is archived at the tag `archive/v1.1-full`; 1.0.0 is the last 1.x release.

## 1. Architecture

- **PlayerCore** (`Packages/PlayerCore`, no dependencies, Swift Testing):
  - `Folder/FolderListing`: a folder's subfolders and audio files in Finder's order (`localizedStandardCompare`).
  - `Playback/`: `AudioEngine` (AVAudioEngine: gapless, sample-accurate loop regions and pauses, pitch-preserving
    speed, the output-device monitor) behind `AudioOutput`, so `PlayerController` is tested with a fake;
    `PlayerController` plays one folder's files in order, and `PlayerController+Loops` runs the loop rules.
  - `State/StateStore`: one JSON file (`Application Support/dev.simplemusicplayer.mac/State.json`): the folder
    bookmark, the last file and place, speed, volume, loop defaults and each file's loops. Atomic, at most one write
    a second; a damaged file is set aside as `State-unreadable.json`.
  - `Waveform/`: analysis, the peak pyramid, the disk cache, the viewport math. `Updates/`: the release check.
- **App** (`App/Sources`): `App/` (AppModel, commands, delegate, launch arguments), `Folder/FolderBrowser` (the
  opened folder, its security-scoped bookmark, browsing, reading off the main actor), `Views/` (the window and the
  folder list), `Bar/` (the practice bar), `Features/Loops` (the waveform and loop editing), `Features/Updates`.

## 2. Build and test

- `make build`, `make demo` (a copy of the fixture folder, throwaway state), `make test`.
- `scripts/ci-test.sh` is what CI runs: `core` (with `SMP_CI=1`), `core-strict` (one cooperative thread), `app`,
  `build`; the UI steps `audio`, `ui-preflight`, `ui`. Opt-in perf tests: `SMP_PERF=1`.
- Launch arguments (Debug): `-SMPTestFolder <path>`, `-SMPScratchState <name>` with `-SMPResetScratchState YES`,
  `-SMPEphemeralDefaults YES`, `-SMPHangWatchdog <ms>`, `-SMPAppearance light|dark`; the update feed
  `-SMPUpdateFeedURL file:…` (any build).
- Toolchains: mbp2 builds with a newer Xcode than the VM (26.5) and CI (26.6). Build in the VM before handing off.

## 3. Diagnosing from the log

Everything uses `Log.<category>` (`Packages/PlayerCore/Sources/PlayerCore/Support/Log.swift`), subsystem
`dev.simplemusicplayer`, categories `app`, `folders`, `playback`, `ui`, `waveform`, `updates`.

```sh
log show --last 1h --info --debug --style compact --predicate 'subsystem == "dev.simplemusicplayer"'
log stream --level debug --predicate 'subsystem == "dev.simplemusicplayer"'
```

Notices cover what's needed after the fact: launch, the saved state, each folder listed ("Listed N files in N ms"),
each file loaded, device-triggered pauses, quitting. Every caught error is logged with its text. File names are
public; full paths are private. Never log from real-time audio callbacks or per-frame code.

## 4. Team conventions

See `docs/TEAM.md` for the stability rules and `docs/RELEASING.md` for releases and CI.

## 5. Monitoring protocol (mbp2 lead ↔ main-Mac lead)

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

## 6. UI testing on a shared Mac (learned on mbp2, 2026-12-26)

Every item below caused real failures; the fixes are in the harness, so keep them.

- **One GUI run at a time.** `scripts/gui-run.sh` takes a desktop lock (`SMP_UI_LOCK`, set by `scripts/mbp2-env.sh`;
  the file names its owner) and other runs wait. Run every GUI launch through it, including hosted unit tests.
- **Terminal refuses documents opened from a sandboxed process** (an agent sandbox): it shows "Sandbox is not allowed
  to open documents in Terminal" and runs nothing. gui-run exits 69 after 30 s in that case. From an agent, the
  command line that calls gui-run must itself run unsandboxed (e.g. contain an allowlisted `xcodebuild`).
- **Hot corners.** A window drag ending in a screen corner can trigger a hot corner (Quick Note at bottom-right by
  default), which takes focus. Keep drags inside the screen's visible frame, inset 24 pt.
- **Other processes' alerts.** A "… quit unexpectedly" alert from any earlier crash floats over the app. Test setUp
  dismisses it (`dismissCrashReportAlerts`), and the interruption monitor clicks a button that grants nothing
  (Ignore/Cancel/Don't Allow/lone OK). The crash still counts: check `scripts/crash-summary.py --since` after a run.
- **Predicates are evaluated inside the app.** A string operator (`BEGINSWITH`, `CONTAINS`) on `value` throws for
  numeric values (sliders, splitters); AppKit swallows the exception and the app stops answering queries (2-minute
  timeouts). Restrict such clauses to `elementType == staticText`, or use identifiers.
- **UI-test launches crash on uncaught exceptions** (`-NSApplicationCrashOnExceptions YES`), so a swallowed exception
  shows up as a crash report instead of a wedged app.
- **The UI-test runner is sandboxed** (read-only outside its container). Screenshots go to XCTest attachments.
  Tests open fixtures with the app's Debug-only `-SMPTestFolder` (the app copies the folder into its container);
  relaunch tests use `-SMPScratchState`.
- **Privacy.** Local `.xcresult` bundles contain screen recordings of the whole desktop. Never upload them; delete them
  after triage.
- **Hangs.** Any launch can log main-thread stalls with `-SMPHangWatchdog <ms>` ("Main thread hang: N ms", category
  ui); the gate runs the UI suite and the soak with 16 and expects no lines.
- **CI.** Hosted macOS arm64 runners can be unavailable for an hour or more ("job was not acquired"); re-run
  (`gh run rerun <id>`). PlayerCore steps fail after 3 minutes without output and attach thread samples
  (`core-tests-hang.txt`); the `core-strict` step runs the suite on one cooperative thread to catch code that blocks
  a concurrency thread (a test stub spinning on `try? await Task.sleep` hung the 3-core runners).
