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
- Settings › Downloads › "Remove Downloader Components (N MB)" deletes all of it.

### 2.5 yt-dlp invocation (flags checked against 2026.12.22's `--help`)

Common: `--ignore-config --no-plugin-dirs --color never --no-js-runtimes --js-runtimes quickjs:<abs> --cache-dir <abs>
--socket-timeout 30 --retries 10 --fragment-retries 10 --extractor-retries 3 --no-mtime`.
Info: `-J --no-playlist -- <url>` (or `--flat-playlist`). Download: `--load-info-json <file>
-f "bestaudio[ext=m4a]/bestaudio[acodec^=mp4a]" --fixup never --no-playlist -o <staging>/%(id)s.%(ext)s --newline
--progress-template "download:[smp] …"`. Environment: exactly `PATH=/usr/bin:/bin HOME TMPDIR LANG=LC_ALL=en_US.UTF-8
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

_Filled in as suites land; see §8 of the brief for the required list._

## 6. Live run on mbp2

_Pending._

## 7. Size

_Pending: app and DMG before/after (target: < 2 MB growth in the base app)._
