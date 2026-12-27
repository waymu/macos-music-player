# Android full app: observed behavior spec

The behavior of the Play Store **Simple Music Player** (`com.github.anrimian.musicplayer`, version 1.1.1, versionCode
240), observed on an Android emulator (AVD `smp-play`, Pixel 8 profile, Play image) for the deep behavior-matching pass
(user request, 2026-12-27). This spec is the reference for matching our app's behavior and functionality, expressed
natively on macOS. The gap matrix keyed on these IDs is in `docs/review/android-parity.md`.

- **Method:** observe only, through the UI (adb `input`, `uiautomator dump`, `screencap`). No decompiling. The public
  Offline source (github.com/Anrimian/music-player) and our research (`docs/research/android-ui.md`,
  `docs/research/android-features.md`, written from that source) are cross-checked: each entry says whether it
  confirms the research, differs from it, or isn't in it.
- **Library:** `scripts/make-behavior-fixtures.sh` (identical files on the emulator, in `/sdcard/Music`, and in our app).
- **Screenshots** are kept locally on mbp2 only and are never committed. `[shot ID]` refers to one.
- **Out of scope** (user decisions): cloud sync; the confirmed drop list in `docs/review/android-parity.md`.

## Entry format

One bullet per behavior. IDs are stable: never renumbered or reused; a wrong entry becomes `withdrawn: reason`.

```
- **QM-12** Queue › swipe an item left → removed at once; snackbar "<exact text>" with Undo for ~N s; Undo restores it at
  the same position. Not offered when <…>. Persists across relaunch: yes. [shot QM-12] [research A6.3: confirmed]
```

Each entry gives the trigger (where › action) and the observed result, with exact UI strings in quotes. Where they
apply, it also records:
- the default;
- the ordering;
- when the item is enabled, disabled or hidden;
- confirmation or undo, and how long the undo lasts;
- the effect on playback, the queue and the selection;
- persistence across a relaunch.

`not reproduced: <what was tried>` is a valid entry. A guess is not.

## Areas

| Code | Area | Status |
|---|---|---|
| ON | First run, permissions, empty library | – |
| NAV | Navigation and global patterns | – |
| SO | Songs list | – |
| FD | Folders | – |
| AR | Artists (list and detail) | – |
| AL | Albums (list and detail) | – |
| GE | Genres (list and detail) | – |
| SRC | Search | – |
| SRT | Sorting and list display | – |
| MP | Mini player and Now Playing | – |
| QM | Queues | – |
| PM | Playback modes (repeat, shuffle, stop-after, A-B, resume) | – |
| SLP | Sleep timer | – |
| SPD | Speed, pitch and playback options | – |
| EQZ | Equalizer and effects | – |
| PLS | Playlists | – |
| FAV | Favorites | – |
| LYR | Lyrics | – |
| TAG | Tag editor | – |
| FIL | Files and library changes | – |
| SET | Settings | – |
| SYS | System integration (each mapped to a Mac equivalent or dropped) | – |
| PER | Persistence across relaunch | – |
| EDG | Edge cases and stress | – |
| ABT | About, help, misc | – |

<!-- One "## CODE — Area" section per area below, in the order above. -->
