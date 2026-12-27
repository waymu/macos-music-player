# YouTube / YouTube Music downloads: design, spike and UX spec

Status: building (v1.1.0) · Branch `feature/youtube-download` · Brief: `~/Developer/smp-team/youtube-download-brief.md`
Copy in this doc is final English. Every string goes through the String Catalog.

---

## 1. What it does

Paste or drop a YouTube or YouTube Music link. The app shows what it found (title, artist, album, artwork),
lets you fix the tags, asks where to save, and saves the song as a standard AAC `.m4a`. No re-encoding: it's the
audio stream YouTube serves. The song shows up in the library and can be edited with Get Info like any other file.
Playlists and albums download as a batch, with album-level tags and track numbers.

The engine is **yt-dlp** (the maintained youtube-dl fork) with a small JavaScript runtime for YouTube's player
challenges. Neither ships in the app. They're downloaded once, on first use ("Set Up YouTube Downloads"), into the
downloader's own folder, checksum-verified, and yt-dlp keeps itself up to date (YouTube breaks it every few weeks).

## 2. Phase 0 spike

### 2.1 JS runtime: QuickJS-NG vs Deno (brief §0b.1) — **QuickJS-NG chosen**

Setup: mbp2 (M-series, macOS 26.0.2), yt-dlp nightly 2026.12.22.232701 (`yt-dlp_macos`, bundles yt-dlp-ejs 0.9.0),
QuickJS-NG 0.19.0 (`qjs-darwin-arm64`, 1.4 MB) and Deno 2.9.10 (`deno-aarch64-apple-darwin.zip`, 40 MB, 84 MB
unzipped). Commands:

```sh
yt-dlp_macos --ignore-config --no-plugin-dirs --no-cache-dir --no-js-runtimes --js-runtimes quickjs:/abs/qjs -J --no-playlist URL
yt-dlp_macos --ignore-config --no-plugin-dirs --no-cache-dir --no-js-runtimes --js-runtimes deno:/abs/deno  -J --no-playlist URL
```

12 videos (Me at the zoo, Never Gonna Give You Up, Despacito, Gangnam Style, Shape of You, Uptown Funk, Bohemian
Rhapsody, Smells Like Teen Spirit, Hello, Faded, See You Again, Roar), alternating which runtime goes first, 20 s
apart (shared IP, rate limit). Success = exit 0, AAC audio formats present, no challenge warnings.

| | QuickJS-NG 0.19.0 | Deno 2.9.10 |
|---|---|---|
| Success | **12/12** | 12/12 |
| Whole `-J`, no cache (mean / median / max) | 12.1 / 11.5 / 14.9 s | 9.2 / 8.8 / 12.7 s |
| Whole `-J`, warm `--cache-dir` (4 videos, mean) | 13.4 s | 8.6 s |
| **Solver process only** (timing wrapper, 5 videos) | **3.39–3.59 s** | 0.65–0.75 s |
| Size on disk | **1.4 MB** | 84 MB |

- **Added extraction time with QuickJS-NG: +2.8 s per video** (solver-only difference; whole-command means
  +2.9 s uncached, +4.8 s warm, dominated by network noise).
- yt-dlp runs the challenge solver on **every** extraction, even with a warm `--cache-dir` (the log shows
  "Solving JS challenges" each time), so the cost applies per song. The download step uses `--load-info-json`
  and needs no second solve.
- Rule (brief §0b.1): QuickJS-NG if 10/10 and ≤ 5 s added → **QuickJS-NG**. The cost is one ~3 s pause in
  "Getting info…", and it saves ~83 MB per install.

### 2.2 Sandbox exec (S1, S2) and architecture

Harness: a minimal app bundle (`/tmp/smp-spike-yt/sbx`, `Spike.app`) whose main executable carries the app's
sandbox entitlements (`app-sandbox`, `network.client`, user-selected files, app-scope bookmarks) and runs each check
from inside the sandbox; plus an embedded non-sandboxed XPC service for architecture B. It runs in the Aqua session
through `scripts/gui-run.sh` (the agent shell is itself sandboxed: a sandboxed binary started from it dies with
`Could not set sandbox profile data: Operation not permitted`).

Run 2026-12-26 23:15 (launched through LaunchServices with `open -n -W -a Spike.app`; container
`~/Library/Containers/dev.simplemusicplayer.spike-yt`). Tools signed ad hoc with `app-sandbox` + `inherit`, no
hardened runtime on the tools; the main executable hardened with the app's sandbox entitlements.

| Check | Result |
|---|---|
| **S1** `Contents/Helpers/qjs -e 'print(6*7)'` | ✓ `42` |
| **S1** `Contents/Helpers/deno --version` | ✓ `deno 2.9.10` |
| **S1** `Contents/Helpers/yt-dlp_macos --version` (and `-J`, download) | ✗ exit 1: `[PYI-…:ERROR] Failed to initialize sync semaphore! semctl: Operation not permitted` (the PyInstaller onefile bootloader needs SysV semaphores, which the sandbox denies) |
| **S2** download `qjs` with URLSession into the container, SHA-256 | ✓ matches the pinned hash |
| **S2** xattrs of the downloaded file | `com.apple.quarantine=0086;…;spike;` (forced on every file the sandboxed app writes) |
| **S2** `chmod 755`, then exec | ✗ launch refused (`NSCocoaErrorDomain 4`, posix_spawn fails) |
| **S2** `removexattr com.apple.quarantine` | ✗ `Operation not permitted` |
| **S2** copy the (signed) bundled `qjs` into the container, exec | ✗ quarantined too, launch refused |
| **B** service downloads `qjs` + `yt-dlp_macos` (SHA-256 ✓), xattrs | ✓ none (no quarantine outside the sandbox) |
| **B** exec `qjs`, `yt-dlp_macos --version` | ✓ `42`, `2026.12.22.232701` |
| **B** real download (`-f "bestaudio[ext=m4a]/…" --fixup never`, Me at the zoo) | ✓ format 140, 309,288 bytes |
| **B** hand the file to the sandboxed app as a `FileHandle` over XPC | ✓ 309,288 bytes received |
| **B** AVFoundation passthrough remux in the sandboxed app | ✓ 19.0 s, 1 audio track |

**Decision: architecture B** (S2 ✗, and S1 ✗ for yt-dlp). A sandboxed app can't execute anything it downloads, so
self-updating yt-dlp is impossible in-process; bundling is ruled out by §0b (and onefile yt-dlp doesn't even run
under the sandbox). The onedir `yt-dlp_macos.zip` variant wasn't tried: it could only rescue bundling, which the
footprint requirement excludes.

### 2.3 Architecture B (as built)

```
Simple Music Player.app (sandboxed)                      SimpleMusicPlayerDownloader.xpc (not sandboxed)
  DownloadsModel (MainActor, @Observable)                  ServiceEngine (actor)
  DownloadQueue (actor, one job at a time)   ── XPC ──►     ToolStore  ~/Library/Application Support/
  DownloadPipeline: remux → validate → tag → save              dev.simplemusicplayer.mac.downloader/Tools
  XPCDownloadEngine / FakeDownloadEngine     ◄── FileHandle   YTDLPClient → ProcessRunner (own process group)
                                                              staging in the service's own $TMPDIR
```

- Code layout (in `Packages/PlayerCore`): `DownloadCore` (shared by both processes: errors and the stderr
  classifier, progress, tool manifest, the XPC protocol), `DownloadService` (service only: process runner, tool
  store, yt-dlp client) and `DownloadMetadata` (app only: links, yt-dlp info, metadata inference, file names,
  artwork). The split keeps each binary from carrying the other's code (§7).
- The protocol (`DownloaderServiceProtocol`, DownloadCore) passes JSON payloads and returns the finished raw file as
  a `FileHandle`. The service deletes its copy right after replying. Progress comes back through an exported
  `DownloaderClientProtocol` object.
- Neither process touches the other's paths, so there are no App Data Protection prompts (our self-signed identity
  has no Team ID).
- `interruptionHandler`/`invalidationHandler`: every active item fails with "The Downloader Stopped Unexpectedly"
  (Retry). The player never waits on the service.
- When the app goes away, launchd terminates the service. Its SIGTERM handler ends every tool process group; at
  launch it kills tool processes a crashed predecessor left behind (matched by executable path inside `Tools/`)
  and deletes stale staging.

### 2.4 Install on first use (brief §0b.2)

- "Set Up YouTube Downloads" (first Continue in the sheet) downloads, from the official GitHub releases:
  - `yt-dlp_macos` from the selected channel (nightly by default) plus that release's `SHA2-256SUMS`;
  - QuickJS-NG `qjs-darwin-<arch>`, verified against the SHA-256 **compiled into the app** (`PinnedRuntime`).
- About 40 MB total, with progress and Cancel. HTTPS only; a checksum mismatch is never installed.
- Each tool lives in `Tools/<tool>/<version>/` with a `current` pointer and the previous version kept.
  A new version is self-tested (`--version` must print the version; `qjs -e 'print(6*7)'` must print 42) before the
  pointer switches. Rollback is one pointer swap.
- After the first yt-dlp update the previous version stays for rollback, so the folder is about 79 MB (two yt-dlp
  builds + QuickJS); Settings › Downloads shows the real size, and "Remove Downloader Components (N MB)" deletes all
  of it.

Brief §7's `Vendor/tools.lock.json`, `scripts/fetch-tools.sh` and `make tools` were for bundling the tools and don't
apply: nothing is fetched at build time or shipped in the app. The pins live in the app instead (`PinnedRuntime`:
QuickJS-NG version, URL, size and SHA-256 per architecture); yt-dlp is verified against its release's `SHA2-256SUMS`.
`build-release.sh` checks the embedded service (present, same certificate, hardened runtime, no sandbox or debug
entitlements) and prints its size; CI runs it on every push.

### 2.4.1 Security trade-offs (reviewer findings, 2026-12-27)

- **QuickJS has no permission model like Deno's.** yt-dlp runs it as `qjs --script <temp>.js` (seen in yt-dlp's
  verbose log). In that mode QuickJS-NG doesn't expose its `std`/`os` modules: checked with the installed 0.19.0, a
  script that tries `std.open(…, "w")` or `os.exec([…])` gets `ReferenceError`, and `import('os')` fails ("could not
  load module"); only `qjs --std`, which yt-dlp doesn't pass, would allow file and process access. QuickJS has no
  network API at all. So the YouTube-served challenge code can compute, but can't touch files, run programs or open
  connections. The residual risk is a QuickJS engine bug (memory safety), in a process that isn't sandboxed. Deno
  would add its permission sandbox at +83 MB per install; the user's footprint requirement chose QuickJS (§2.1).
  Accepted for v1.1.0 (lead, 2026-12-27). **v1.1.1 hardening:** run `qjs` through a `sandbox-exec` wrapper passed as
  `--js-runtimes quickjs:<wrapper>` (deny network, deny file writes outside a per-run temp folder), kept only if it
  passes the live check reliably (the API is deprecated, so it stays optional).
- **yt-dlp's provenance.** Installs and updates come over HTTPS from `github.com/yt-dlp/…/releases` and are checked
  against that release's `SHA2-256SUMS` (integrity, not an independent signature). The release also publishes
  `SHA2-256SUMS.sig` (yt-dlp's signing key); verifying it would add provenance and is a candidate for v1.2. The brief's
  update policy is kept (§2 and §5: nightly by default, at most daily and only when the feature is used, Stable
  selectable), because YouTube breaks older builds every few weeks and a compiled-in seed would fail fresh installs
  soon after each release. Lead decision (2026-12-27): no seed pin; the wording everywhere is "verified against the
  release's published SHA-256 checksums before use".
- **The service re-checks its inputs** (defense in depth; it's only reachable by its own app): links must be https
  YouTube pages, and the info handed to it for a download must describe a YouTube page whose stream URLs are on
  `*.googlevideo.com` (or `*.ytimg.com` for storyboards). The link always comes after `--`, and no shell is involved.
- **Previous version kept:** after an update the previous yt-dlp stays for rollback (brief §5), about +38 MB on disk.

### 2.5 yt-dlp invocation (flags checked against 2026.12.22's `--help`)

Common: `--ignore-config --no-plugin-dirs --color never --no-js-runtimes --js-runtimes quickjs:<abs> --cache-dir <abs>
--socket-timeout 30 --retries 10 --fragment-retries 10 --extractor-retries 3 --no-mtime`.
Info: `-J --no-playlist -- <url>` (or `--flat-playlist`). Download: `--load-info-json <file>
-f "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]" --fixup never --no-playlist -o <staging>/%(id)s.%(ext)s --newline
--progress-template "download:[smp] …" --progress-delta 0.5`. Environment: exactly `PATH=/usr/bin:/bin HOME TMPDIR LANG=LC_ALL=en_US.UTF-8
PYTHONIOENCODING=utf-8 PYTHONDONTWRITEBYTECODE=1 NO_COLOR=1`.

## 3. UX spec

Matches the existing app: sheets like Get Info, system controls, SF Symbols, HIG tone. No custom chrome.

### 3.1 Entry points

| Entry | Behaviour |
|---|---|
| File › **Download from YouTube…** ⇧⌘D | Opens the sheet (⇧⌘D is free in AppCommands). |
| Toolbar **Download** (`arrow.down.circle`) | Same, in every library section. |
| ⌘V with no text field focused | If the pasteboard holds a YouTube link, opens the sheet prefilled (the pasteboard is read only on this key press). Otherwise ⌘V does what it did before. |
| Drop a link on the window | Opens the sheet prefilled. File drops keep their existing meaning. |

### 3.2 Sheet, step 1: Link

```
┌ Download from YouTube ──────────────────────────────────────────┐
│ [ Paste a YouTube or YouTube Music link                      ]  │
│ [Paste Link]   (only when the pasteboard probably has a URL)     │
│ ⚠ callout here on errors                                         │
│                                          [Cancel] [Continue]     │
└──────────────────────────────────────────────────────────────────┘
```

- Pasteboard privacy: the sheet never reads the pasteboard on open. `NSPasteboard.detect(patterns: [.probableWebURL])`
  decides whether to show **Paste Link**; clicking it reads the string.
- Client-side validation as you type (`YouTubeLink`). Continue is enabled for a valid link; an invalid one shows
  "This Isn't a YouTube Link" inline once you press Continue.
- First use: Continue opens **Set Up YouTube Downloads** in the same sheet: "Downloads need two free components
  (yt-dlp and QuickJS, about 40 MB). They're downloaded once from their official GitHub pages and checked before
  use." [Cancel] [Set Up]. Progress bar "12.3 of 39.4 MB", Cancel. On success, info fetching starts automatically.
- Continue → "Getting info…" spinner with Cancel (60 s timeout; 120 s for playlists).

### 3.3 Step 2: Review (one song)

```
┌ Download from YouTube ──────────────────────────────────────────┐
│ ┌──────────┐  Title        [Never Gonna Give You Up         ]   │
│ │ artwork  │  Artist       [Rick Astley                     ]   │
│ │ 160 pt   │  Album        [                                ]   │
│ └──────────┘  Album Artist [                                ]   │
│  (menu: Choose Image…,     Year [1987]  Track [  ]  Disc [  ]   │
│   Remove Artwork; drop)    Genre        [Rock, Indie        ]   │
│ Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)
│ Rick Astley · 3:34 · AAC 129 kbps · ~3.4 MB · Open on YouTube    │
│ ⓘ This link is in a playlist (25 songs). [Download All 25 Instead]│
│ ⓘ You already downloaded this (“Rick Astley - Never….m4a”).     │
│ Save to: [ Music ▾ ]                                             │
│ ⓘ Songs saved here won't appear in your library.                 │
│   [✓] Add “Downloads” to the library                             │
│                                          [Cancel] [Download]     │
└──────────────────────────────────────────────────────────────────┘
```

- The tag fields are the same component as Get Info's Details tab (`TagFields`), which gains **Year**.
- Source line: the original YouTube title (secondary, selectable), then channel · duration · "AAC 129 kbps" · ~size,
  and an **Open on YouTube** link, so you can see what was inferred.
- **Save to** pop-up: last used folder (remembered when a download starts, app-scope security-scoped bookmark
  `downloads.lastFolderBookmark`), the library folders, a divider, **Choose Folder…** (open panel, New Folder
  allowed). With no remembered folder: the first library folder; with no library folders either, Download stays
  disabled until you choose one.
- Outside every library folder: the note and the checkbox (default on). Downloading then adds the folder through
  the existing add-folder path.
- Duplicate: a library song whose comment holds this video id shows the note; the button reads **Download Again**.
- Playlist offer: for `watch?v=…&list=…`, the playlist is looked up in the background; when it has songs, the inline
  control offers to download all of them instead.
- **Download** queues the job and closes the sheet immediately. It never waits for the transfer.

### 3.4 Step 2: Review (playlist or album)

- Album-level fields: Album, Album Artist, Year, Genre, Artwork (YouTube Music album art when available).
- A checklist of the items (title, duration), all checked, with Select All / Select None. Track numbers come from
  the playlist position for albums (YouTube Music "Album - …" / `OLAK5uy_` lists).
- Per-song title and artist are inferred when each song downloads (fix later with Get Info or batch edit).
- More than 100 checked items: "Download 250 songs?" confirmation.

### 3.5 Downloads list

- A **Downloads** sidebar row (`arrow.down.circle`, Library section, after Folders) appears once this session has a
  download. While a job runs it shows a small spinner; failures show a red count badge.
- Selecting it shows the list in the content column, newest first:

| State | Row status line |
|---|---|
| queued | "Waiting" |
| preparing | "Getting info…" |
| downloading | progress bar + "2.1 of 3.6 MB · 5 s left" |
| processing | "Processing…" |
| saving | "Saving…" |
| done | "✓ Saved to Music" |
| failed | ⚠ error callout (title, message, recovery buttons, Show Details) |
| cancelled | "Cancelled" (neutral) |

- Row actions (buttons and context menu): Cancel; Retry; Show in Library; Show in Finder; Get Info; Show Details.
  Toolbar: **Clear Finished**. The list lives for the session only.

### 3.6 Settings › Downloads

- **Save to**: the default folder, with Choose…
- **Downloader**: "yt-dlp 2026.12.22 · QuickJS-NG 0.19.0 · checked 5 minutes ago", **Check Now**.
- **Update channel**: Nightly (recommended by yt-dlp for regular users) / Stable. **Update automatically** (on).
- Format note: "Songs are saved as AAC (.m4a) in the best quality YouTube offers, without re-encoding."
- **Remove Downloader Components (39 MB)…** (confirmation).
- Acknowledgements: yt-dlp, yt-dlp-ejs, QuickJS-NG, with licenses and source links; personal-use note.

### 3.7 Errors (brief §6)

Every error shows a title, a plain message, recovery buttons and **Show Details** (monospaced, selectable, Copy
Details: URL, yt-dlp and runtime versions, sanitized arguments, exit status, stderr tail). yt-dlp's raw
`ERROR: [youtube] …` is never the headline. The same `ErrorCallout` view is used inline in the sheet and in rows.
The classifier and the copy are in `DownloadCore/DownloadError.swift` and `YTDLPErrorClassifier.swift`.

### 3.8 Quit, updates, accessibility

- Quit with active downloads: "Cancel 2 downloads and quit?" [Quit] [Don't Quit]. Cancelling is bounded so the
  existing 3 s quit-save cap still holds.
- Updates: at most once per 24 h and only when the feature is used (sheet opened or download started), plus Check
  Now. A failure classified "needs an update" offers **Update Downloader**, then Retry.
- VoiceOver: every control is labelled; completion and failure are announced. Fully keyboard operable (default and
  cancel buttons, tab order). Dynamic Type follows the app's existing behaviour.

## 4. Metadata (brief §4)

Implemented in `DownloadCore/MetadataInference.swift` and `TitleCleaner.swift`, tested against saved real `-J`
output (`Tests/DownloadCoreTests/Fixtures/info`, stream URLs removed).

- Title: `track` → the title part of "Artist - Title" → the cleaned title. Artist: `artists` → `artist` →
  `creators`/`creator` → the parsed artist → the channel (" - Topic" / trailing "VEVO" removed). Album: `album`
  only. Year: `release_year` → `release_date`, never `upload_date`. Genre: `genres` only. Comment: the canonical
  source link (used for duplicate detection).
- Artwork: the largest square thumbnail (YouTube Music album art on `*.googleusercontent.com`, rewritten to
  `=w1200-h1200`), else `maxresdefault`, else `hqdefault`. Letterbox bars (near-black, symmetric, < 40 % per side)
  are trimmed, then a centre square ≤ 1200 px, JPEG q 0.9 (ImageIO; WebP decodes natively).
- File name: `Artist - Title.m4a` (sanitized, ≤ 200 UTF-8 bytes, NFC); collisions get " (2)", never overwrite.

## 5. Tests

All offline except the live suite. Counts as of 2026-12-27 01:20 on mbp2.

| Suite | Where | What | Result |
|---|---|---|---|
| DownloadCore (77) | `Packages/PlayerCore/Tests/DownloadCoreTests` | links (si=, shorts, youtu.be, music, list/mix params, rejects), info decoding (tolerant), metadata inference from saved real `-J` fixtures (YT Music topic track, official video, VEVO, non-music, flat album, missing fields), title cleaning (48 cases), file names + collisions, classifier on 28 real or yt-dlp-sourced stderr samples (≥1 per case), progress parsing (NA, estimates, garbage), SHA2-256SUMS, version compare, atomic install / self-test failure / rollback / prune, artwork crop (letterbox, size cap, dark art), ProcessRunner + a fake yt-dlp (no orphans after cancel, SIGTERM→SIGKILL, stall, timeout, 200k-line stderr, non-UTF-8, launch failure) | 77/77 |
| PlayerCore (406) | `Tests/PlayerCoreTests` incl. `Downloads/`, `Editing/TagWriterYearTests` | pipeline end to end with the fake engine, never overwrite, missing folder, queue order and cancel, remux + TagWriter on a DASH-like fragmented m4a (AVAssetWriter fMP4 segments), Year round-trips for mp3 (v2.3/v2.4), m4a, flac | 406/406 (+ `AudioEngineLoopTests.playAfterFinishingRestartsTheRegion` flaked once in a parallel run, pre-existing) |
| App unit (40) | `AppTests` | the sheet's flow with the fake engine (invalid link, Set Up then review, info errors, playlist checklist, download queues and cancels), Year in TagDraft and Edit Album Info, progress text | 40/40 |
| UI (5) | `AppUITests/DownloadTests` | ⇧⌘D → review (prefilled, editable) → Download → Downloads row done → Get Info edit persists; error callout with Show Details + Copy Details; playlist checklist; first-use Set Up; Save To remembered across relaunch (`-SMPScratchState`) | 5/5 |
| Live (6) | `AppTests/LiveDownloadTests` (`SMP_LIVE=1`) | real XPC service, setup, network; see §6 | 6/6 |

## 6. Live run on mbp2

2026-12-27 01:21–01:27 JST, Debug build, hosted in the sandboxed app (`TEST_RUNNER_SMP_LIVE=1 xcodebuild … -only-testing:
SimpleMusicPlayerTests/LiveDownloadTests`), real downloader service, real network (no bot checks seen). Report:
`~/Library/Containers/dev.simplemusicplayer.mac/Data/tmp/SMPLive/live-report.txt`.

| Case | Result |
|---|---|
| First-use setup | ✓ 9.1 s; yt-dlp nightly 2026.12.22.232701 + QuickJS-NG 0.19.0, 40.2 MB on disk |
| YT Music song (`music.youtube.com/watch?v=raBobo3GZYA&si=…`) | ✓ "Rick Astley - Whenever You Need Somebody.m4a": title, artist, album, year 1988, 1200×1200 album art, comment = music.youtube.com link; ffprobe: AAC, `ftyp/moov/mdat` (not fragmented) |
| Official video (Never Gonna Give You Up) | ✓ title "Never Gonna Give You Up" (noise removed), artist Rick Astley, no album/year (none in the data), artwork |
| Topic-channel upload (`lYBUbBu4W08`) | ✓ album "Whenever You Need Somebody", year 1987; saved as "… (2).m4a" next to the previous one (no overwrite) |
| `youtu.be/…?si=` link (Smells Like Teen Spirit) | ✓ tracking parameter dropped, title/artist split, artwork |
| "Me at the zoo" (non-music) | ✓ title kept, artist = channel ("jawed"), 19 s |
| Album (`music.youtube.com/browse/MPREb_dcYZhAh5urI`, first 3 of 10) | ✓ album + album artist, track numbers 1–3, per-song titles inferred |
| Removed / nonexistent video | ✓ "Video Unavailable" |
| Invalid link | ✓ rejected client-side |
| Destination folder deleted | ✓ "Folder Unavailable" |
| Cancel mid-download | ✓ "Cancelled" (not an error), no file saved |
| Forced old downloader (2025.10.22) → Update | ✓ "The Downloader Needs an Update" (`no such option: --no-js-runtimes`), Update installed 2026.12.22.232701, info works again |
| Afterwards | `pgrep -fl 'yt-dlp\|qjs\|SimpleMusicPlayerDownloader'`: nothing; app and service staging empty; no hidden partial files; 0 new crash reports (`scripts/crash-summary.py --since 2026-12-27-011200 --count`) |
| Each song | ~11 s "Getting info" (incl. the ~3.5 s QuickJS solve), ~19 s total |
| Network off | Not run: toggling the network on a shared Mac would disrupt the other sessions. Covered by real DNS/proxy failure samples in the classifier tests. |

## 7. Size

Ad-hoc Release builds, universal (arm64 + x86_64), the same settings as `build-release.sh`, on mbp2 (Xcode 27.4),
2026-12-27. "Before" is `origin/main` at 3eaed0d; "after" is this branch (466da2b + the Debug-only test gating).
DMGs from `scripts/make-dmg.sh` (UDZO, zlib 9).

| | Before | After | Growth |
|---|---|---|---|
| App bundle (sum of file sizes) | 13,899,393 B | 16,296,124 B | **+2.40 MB** |
| — main executable | 12,479,248 B | 14,025,760 B | +1.55 MB |
| — `SimpleMusicPlayerDownloader.xpc` | – | 849,918 B | +0.85 MB |
| DMG (what users download) | 6,816,323 B | 7,826,647 B | **+1.01 MB** |
| Downloaded on first use (not in the app) | – | 40.2 MB (yt-dlp 38.8 MB + QuickJS-NG 1.4 MB) | – |

- Against the alternative this replaces (bundling yt-dlp + Deno: ~38 MB + ~84 MB in every install), the app grows
  by 2.4 MB, and nothing is downloaded until the feature is used.
- **The base app's growth is 0.4 MB over the 2 MB target.** What was done to get from +2.92 MB down to +2.40 MB:
  the download code is split into three targets so the app and the service each link only what they use (both
  had carried all of it), those targets and the service are built `-Osize`, the service is fully stripped and linked
  with `-no_exported_symbols`, and the fake engine is left out of Release. Per architecture, the feature adds about
  1.2 MB; most of it is the SwiftUI views (~240 KB of code per arch), the download modules (~190 KB) and the service
  (~425 KB per arch, of which ~210 KB is code and the rest fixed Mach-O overhead: 16 KB-aligned segments, fixups,
  signature).
- **Option for the lead (not applied; it's an app-wide setting):** linking the app's Release build with
  `-Xlinker -no_exported_symbols` lets dead stripping drop unused public API of the statically linked packages
  (mostly GRDB): −0.48 MB on v1.0.0 as is, and v1.1.0 would then be 15.77 MB, **+1.87 MB over v1.0.0**. The trade-off:
  with the current `STRIP_STYLE: non-global`, crash reports would lose the exported symbol names that are kept today
  (the dSYM still symbolicates them). Measured both ways: with the flag on both sides the feature's own cost is
  2.36 MB, so the flag isn't hiding feature size.
- Launch: the downloader adds no work at launch. The XPC service starts only when the download sheet, the Downloads
  settings tab or a download needs it; at launch the app only sweeps its own staging folder in the background.

## 8. Merge plan and v1.1.0

**Merge (by the lead; v1.0.0 is published):**

1. `git fetch && git merge origin/main` on `feature/youtube-download` (merge, never rebase), full local suite green
   (core, app, UI incl. `DownloadTests`, `SMP_LIVE=1` live suite on mbp2).
2. On `main`: `git merge --no-ff feature/youtube-download`, push over ssh. The branch touches `.github/workflows`
   (`live-smoke.yml`, plus `ci-test.sh`'s new `live` step and `DownloadTests` in the UI job), so don't merge it as a PR
   through gh (no `workflow` scope).
3. CI green 3× on the merged `main` (same bar as v1.0.0); the UI job now also runs `DownloadTests` (offline fake engine).
4. Before the tag, on the exact release artifact (the Release-built, hardened, self-signed service has only been
   built, never run): `scripts/build-release.sh` with the real identity → install the DMG with its quarantine → Open
   Anyway → first-use setup → one download → quit. Check that `codesign -dv` on the running
   `SimpleMusicPlayerDownloader` shows `runtime`, that `log show --predicate 'subsystem == "dev.simplemusicplayer" &&
   category == "downloads"'` shows the install and the job, and that `pgrep -fl 'yt-dlp|qjs|SimpleMusicPlayerDownloader'`
   prints nothing after quitting.
5. Release: `MARKETING_VERSION` comes from the tag, so tag `v1.1.0` (optionally `v1.1.0-rc.1` first) and let
   release.yml build, sign and publish. Then download the DMG, verify the checksum and signature, install it, and
   download one song end to end (first-use setup included).

**Release notes (YouTube section, paste-ready):**

> ### Download from YouTube and YouTube Music
>
> - Paste a YouTube or YouTube Music link with **File › Download from YouTube…** (⇧⌘D), the **Download** toolbar button,
>   ⌘V, or by dropping the link on the window. Playlists and albums download as a batch, with track numbers.
> - Before saving, review and **edit the tags** (title, artist, album, album artist, year, genre, track and disc) and the
>   artwork. They're filled in from YouTube's data as far as it allows, and stay editable later with Get Info like any
>   other song.
> - Choose where to save. The app **remembers the last folder**, and songs saved into a library folder appear in your
>   library right away.
> - Songs are saved as AAC (.m4a) in the best quality YouTube offers, **without re-encoding**.
> - Errors say what happened and what you can do, with details you can copy.
> - **First use downloads a ~40 MB downloader component** (yt-dlp and QuickJS) from their official GitHub releases,
>   verified against the releases' published SHA-256 checksums before use. The app itself only grows by about 1 MB to
>   download. The downloader updates itself; Settings › Downloads shows its version and can remove it.
> - Also new: **Year** is editable in Get Info and Edit Album Info.
>
> **Please note:** download only content you have the right to download, for your own personal use. Copy-protected (DRM)
> videos aren't supported, nor are private videos or videos that need you to sign in.
