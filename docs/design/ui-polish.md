# UI polish punch list (v1.1.0)

The user asked for alignment and polish worthy of a well-made macOS app. The UI should stay simple and minimal, but
important actions must not live only in the menu bar, panels should collapse, and every panel should be resizable.
The brief is `~/Developer/smp-team/ui-polish-brief.md`.

**Status:** written from the code and the user's screenshot, then checked against the dark screenshot set
(2026-12-27, 53 shots: typical, minimum, large and full screen, covering every screen, popover, sheet and window)
and a designer review that added #22–#50. The forced-light set is being captured. Only light-specific contrast
(#19) waits for it. The tour is `AppUITests/UIAuditTourTests.swift`. Shots stay local, in
`~/Developer/smp-team/ui-polish-shots/before/`.

**Tags:**

- **layout**: the reviewer owns it: MainWindow, tables, panels, sizes (EFFICIENCY.md §4–5).
- **polish**: the helper owns it: alignment, metrics, headers, the player bar, visible actions, in non-layout files.
- **coord**: touches another owner's file; agree with them first.

**Conventions every fix follows:**

- Spacing on a 4-point grid (2, 4, 8, 12, 16, 20, 24) from one `Metrics` type, not literals.
- macOS text styles only (`.title`, `.headline`, `.subheadline`, `.callout`, …), no `.system(size:)`.
- One symbol size and hit frame per control family.
- Controls in a row share one `controlSize` and height, and are centered on the row (or aligned to the title's
  baseline).
- Title text appears once per page.

## Progress (2026-12-27)

| Done | Items | Where |
|---|---|---|
| Headers | #1–#4, #8 (started), #25–#27, #49, #50 | fc66841 · 895800f, on main |
| Visible actions (T-L1) | #9, plus ON-5, root-removal copy, ON-3, FIL-8, FIL-6 | bf3b5d3, on main |
| Player bar | #6, #7, #23, #24 (glyph), #51 (mute) | 9d35e24 · e272384, on main |
| Inspector headers | #5, #17 (header), #33, #34 (Queue, Lyrics) | 63e0ce5, on main |
| Sheets and windows | #39, #40, #41 (Track/Disc), #42, #43, #44, #47 (scale), #53 | cf7d94a, on feature/ui-polish |
| By the reviewer | #11, #13, #14 (review/layout), #12 (lead, f0c1b12) | main |

**Assigned elsewhere:**

- **Reviewer:** #22, #45, #20, #21, #28–#32.
- **Youtube session** (loop editor): #35–#38 and #51's loop rows.

**Open (helper):**

- #10: menus vs visible actions.
- #24: the seek thumb when disabled.
- #41: one label column across forms.
- #46: search counts.
- #47: the initial focus ring.
- #48: popover headers.
- #18 and #19: re-checks after the reviewer's table items.

## Items

| # | Area | Finding (before) | Fix | Convention | Tag | Status |
|---|---|---|---|---|---|---|
| 1 | Playlist page | The header repeats the toolbar's title and subtitle ("Untitled Playlist / 0 songs" twice): `PlaylistDetailView.swift:69-70` (`navigationTitle`/`navigationSubtitle`) and `:165-171` (`PlaylistHeader`). | One rule for pages with a content header (playlist, album): the header carries the title and metadata, and the toolbar shows no title (`.toolbar(removing: .title)`). Keep `navigationTitle` for the window title and Window menu (UI tests read it). | Title once per page | polish | Confirmed (user screenshot) |
| 2 | Album page | Same duplication: toolbar "Desert Bloom / Mira Solano" (`AlbumDetailView.swift:49-50`) plus `DetailHeader` title and subtitle. | Same as #1. | Title once per page | polish | Confirmed (shot dark-typical-04) |
| 3 | Playlist header controls | Play, Shuffle and "…" don't line up with each other or with the title. `HStack(alignment: .bottom)` mixes `.large` bordered buttons with a borderless, `fixedSize` "…" menu of a different height. | Center the controls on one row. Make "…" an icon-only `.bordered` menu button with the same `controlSize`. Music.app's "…" is a round button as tall as Play and Shuffle. On the album page "…" is also short (about 21 pt vs 27 pt), so the fix applies to both pages. | Shared control height; centered row | polish | Confirmed (user screenshot; shot 13) |
| 4 | Detail headers | Two designs: `PlaylistHeader` (buttons trailing, no artwork) and `DetailHeader` (artwork leading, buttons under the title) for album, artist and genre (`LibraryCommon.swift:136-185`). | The playlist page uses `DetailHeader`: a playlist artwork placeholder or mosaic leading, "…" in `extra`. One header everywhere (see #3 for the "…" height on both pages; #50 adds "…" to artist and genre headers). | Consistency | polish | Confirmed (shots 04, 13) |
| 5 | Queue header | "…" isn't aligned with the queue name ("Play Queue"). The 22 pt toggle and the "…" menu are centered on the two-line name and summary block, and the menu isn't 22 pt (`QueueView.swift:45-95`; the Queues list's "+" has the same structure). | Title row: [toggle · name · Spacer · menu], both icon buttons 22×22 and centered on the name line; the summary below, aligned to the name's leading edge. | Centered row; shared hit frame | polish | Confirmed (user screenshot; shots 04, 13) |
| 6 | Player bar, right group | Uneven sizes and spacing (`PlayerAccessories.swift`):<br>• inspector toggles: 15 pt symbols in 24×24 frames, spacing 10;<br>• mute: 13 pt in 22×22, leading-aligned;<br>• "1.00×": `.subheadline` text in a capsule, not centered against the icons;<br>• group spacing 14, volume spacing 4. | One symbol size and a 24×24 centered hit frame for every icon button; spacing 8 within a group and 16 between groups; "1.00×" and the sleep chip get the same 24 pt height and one resting style (today the "1.00×" capsule only shows on hover); small slider vertically centered. | Shared metrics; 4-pt grid | polish | Confirmed (user screenshot; the speaker symbol is visibly smaller than the toggles in every shot) |
| 7 | Transport controls | Five ad-hoc `.system(size:)` sizes in `PlayerTransportControls.swift`. They need to match #6's family, with play/pause as the one larger control. | Sizes from `Metrics`. | Text styles / metrics | polish | Partly (designer pass): sizes are in the right order; **play/pause renders gray while prev/next are white** (#23); shuffle and repeat at 13 pt are smaller than the 15 pt toggles |
| 8 | Metrics | Literals everywhere:<br>• padding: 20 (×12), 12 (×10), 16, 8, 6, 2;<br>• spacing: 6 (×17), 10 (×8), 1 (×5), 3, 14 (off-grid).<br>The 4-pt grid in the conventions above is a target, not yet followed. | `App/Sources/UI/Metrics.swift` with the spacing scale, header padding, row insets, icon sizes and hit frames. Replace literals per theme, not in one sweeping diff. | 4-pt grid | polish | Confirmed (code) |
| 9 | Visible actions: Add Folder | Add Folder is only in File › Add Folder to Library…, Settings › Library (+) and the first-run empty state (`ContentRouter.swift:65`). The Folders section has none (the user's example). The sidebar footer already has a "+" (bottom left), but only for playlists. | A "+" (Add Folder…) toolbar button in the Folders section; the sidebar footer "+" becomes a menu (New Playlist, Add Folder…). | Key actions visible in context | polish (Folders) · **coord** (sidebar footer: SidebarView, with the reviewer's collapse work) | Confirmed (code) |
| 10 | Visible actions: others | New Playlist (⌘N only, plus menu?), Play/Shuffle (present on detail pages, not in Songs), search (toolbar). | Audit the menu bar against context menus and visible controls, then list what's missing. | Menu bar complete; key actions visible | polish | Partly (designer pass): search, Play/Shuffle, Shuffle All and Download are visible; New Playlist is only the tiny footer "+", and an empty Playlists section has no hint; Add Folder is missing (#9) |
| 11 | Inspector into the header | The inspector column starts at the window top, splitting the toolbar. The detail/inspector splitter has `minY` equal to the window top, above the toolbar's bottom (`MainWindow.swift:27`, `.inspector` on the split view). | Per the lead's analysis in helper-tasks.md, plus a UI test asserting the splitter's `minY ≥ toolbar.maxY - 1`. | — | layout | Confirmed (measured; bug-inspector-into-header.png; every typical shot shows the toolbar split at the inspector's edge, with the Download button stranded above the inspector) |
| 12 | Row-height jump | Songs rows are laid out tall (32 pt) when the table reappears after an album page and shrink to 24 pt at the first mouse-down, so **a double-click plays the row below**. Also after sorting and scrolling (bug-row-height-*.png). | Reviewer's fix. Repro and measurements are in helper-status.md (10:36). | Uniform rows | layout | Confirmed (measured) |
| 13 | Collapsing panels | The sidebar has only the toolbar's system toggle: **there's no View › Hide/Show Sidebar** (the tour's menu lookup failed; no `SidebarCommands`). The inspector has only per-tab toggles (View › Show/Hide Queue, Lyrics, Loops; player-bar buttons): no toolbar inspector button and no single Show/Hide Inspector command. | `SidebarCommands()` (View › Show/Hide Sidebar ⌃⌘S); a toolbar inspector toggle and View › Show/Hide Inspector (⌥⌘I or the app's convention), state remembered. | Standard panel controls | layout | Confirmed (menu lookup in the tour; code) |
| 14 | Resizable inner panes | The Artists and Genres lists are fixed at 240 pt (`ArtistsView.swift:32`, `GenresView.swift:32`). HSplitView is unsafe there (TEAM.md). | The safe custom split from the brief §4: a drag divider, widths in `@SceneStorage`, clamped at render time, no geometry feedback into minimum sizes. | Every panel resizable | layout | Confirmed (code) |
| 15 | Loops panel | Ad-hoc font sizes: LoopRow ×3, LoopsPanelParts ×2, LoopsPanel, LoopsStyle, LoopStatusLabel, LoopEditorView. | Text styles and `Metrics`, aligned with the loop editor's design. | Text styles | polish · **coord** (loop editor owner) | Confirmed in code, low visual impact (glyphs are a consistent 11 pt in 22 pt frames); the visible Loops issues are #35–#38 |
| 16 | Albums grid | An ad-hoc font size in the tile (`AlbumsView.swift`); check the caption's alignment and truncation at every size. | Text styles; tile metrics in `Metrics`. | Text styles | polish | Mostly fine (designer pass): captions use text styles and truncate cleanly at every size; only the hover Play glyph is a literal |
| 17 | Queue list | An ad-hoc font size in `QueueListView.swift` (source glyph or row). | Same family as #5 and #6. | Text styles | polish | Partly (designer pass): Queues rows are 36 pt with no artwork vs queue rows at 44 pt; the trailing slot is a bare "+" in one tab and "…" in the other |
| 18 | Minimum window size | Unknown until the minimum-size shots: truncation of the player bar's left and right groups, header buttons and the inspector at 900 × 560. | Fix what the shots show. | — | polish/layout per item | Confirmed (minimum shots): header buttons truncate to "▶ P"; Songs loses Time; artist/genre tables show only Title; the inspector takes 300 of 900 pt; the player bar is fine. See #27–#29 |
| 20 | Short tables | Detail tables (album, playlist, genre, artist) draw empty striped placeholder rows below the last song, filling the page with large rounded "rows". It looks unfinished next to Music.app. | Also in Songs search results and on artist and genre pages. Don't draw alternating backgrounds beyond the content in detail tables (`.alternatingRowBackgrounds(.disabled)` or the AppKit equivalent), or drop stripes in detail pages. | Quiet empty space | layout (tables) | Confirmed (shots 04, 13) |
| 21 | Table headers | An untitled column header (the status/artwork column) sits between "#" and "Title", with its own separators. | It also leaves a gutter of about 37 pt before Title (#30). Give the status column no visible header cell or separator, or merge it into the artwork or "#" column (#30). | Clean headers | layout (tables) | Confirmed (shots 04, 13) |
| 19 | Dark mode | Unknown until the dark shots: contrast of secondary text on `.bar` and of accent-tinted symbols. | Fix what the shots show. | — | polish | Partly (light and dark): secondary text 3.9–4.0:1 and accent 7.5–10:1 on white are fine; fails: #22 (1.3:1), #23, #37, #51–#53. See audit-notes.md §(e) |

## Designer pass: new findings (#22–#53)

#22–#50 come from the designer review of the 53 dark shots, and #51–#53 from the light-mode pass, which also
found #22, #23 and #40 hold in light (§(e) in the notes) (2026-12-27; full notes with confirmations in
`~/Developer/smp-team/ui-polish/audit-notes.md`). Shot names are `<size>-NN` in `ui-polish-shots/before/`
(`audit-dark-…`). Code pointers are relative to `App/Sources/`.

| # | Screen · state (shot) | What's wrong | Fix (SwiftUI, file:line) | Convention | Tag | Sev |
|---|---|---|---|---|---|---|
| 22 | Any song table, the playing row selected (`typical-02`, `-21`, `-24`, `large-02`, `fullscreen-03`) | The title and speaker glyph use `.tint` on an accent selection, so they nearly vanish. That's exactly the row you just double-clicked. | `SongTableCells.swift:15,46`: read `@Environment(\.backgroundProminence)`; when it's `.increased`, use `.primary` instead of `.tint` (for the glyph too). | Selected rows use the selected-text color (white) | polish · coord (tables) | high |
| 23 | Player bar, always (`typical-28`, zoomed) | Play/Pause is mid-gray, while Previous and Next are white. Play/Pause gets the system `.borderless` style; Prev/Next get `PressReportingButtonStyle` (`.primary`). | `PlayerTransportControls.swift:32-40`: give play/pause the same style (or `.foregroundStyle(.primary)` on its image). Keep shuffle and repeat `.secondary` when they're off. | The primary control is the most prominent | polish | high |
| 24 | Player bar, Not Playing after switching to an empty queue (`typical-27`) | Every transport control is disabled, yet the button shows **Pause**. The seek thumb sits about 60% along the track while the times read 0:00/0:00. | `PlayerTransportControls.swift:33`: show `pause.fill` only when `player.isPlaying && enabled`. `PlayerSeekRow.swift:21-36` computes 0 when disabled, but the thumb doesn't follow; check that the slider value resets to 0. | State shown matches the real state | polish | medium |
| 25 | Playlist, empty, and while renaming (`typical-11`, `-12`) | The header sits mid-page, with about 175 pt of blank space above it. `ContentUnavailableView` has no flexible height, so the `VStack` centers everything. | `PlaylistDetailView.swift:44,54`: add `.frame(maxWidth: .infinity, maxHeight: .infinity)` to both unavailable views, or `.frame(maxHeight: .infinity, alignment: .top)` on the `VStack` at `:32`. | Page header pinned top-leading | polish | high |
| 26 | Playlist, empty (`typical-12`) | Play (prominent accent) and Shuffle are enabled with 0 songs. `DetailHeader` disables them, but `PlaylistHeader` hard-codes `.disabled(false)`. | `PlaylistDetailView.swift:201`: put `.disabled(playlist.trackCount == 0)` on Play and Shuffle only (keep "…" enabled). This disappears if #4 moves the playlist page onto `DetailHeader`. | Correct enabled state | polish | medium |
| 27 | Album, artist and genre headers at narrow widths (`minimum-04/05/06`) | The button labels truncate ("▶ P", "⤨ S"), and the title and metadata truncate. The 180 pt artwork never shrinks. | `LibraryCommon.swift:167-178`: `.fixedSize()` on the button row, and `ViewThatFits(in: .horizontal)` with a compact variant (icon-only Play and Shuffle with `.help`, artwork 120 pt via `AlbumDetailView.swift:26`). Let the title wrap to 2 lines before truncating. | Controls never truncate; the layout adapts | polish | high |
| 28 | Genre detail at typical size; Songs, artist and genre at minimum (`typical-06`, `minimum-01/02/05/06`) | Tables are wider than their column: Artist is cut off ("Mira Solar") with no ellipsis, Album and Time can't be reached, and rows continue under the inspector. The column minimums add up to about 490 pt: Title 180, Artist 100, Album 100, Time 56, status 22, # 32. | `SongTable.swift:101-133`: lower the minimums (Title 120, Artist and Album 72) so columns shrink to fit. Genre detail passes `[.status, .title, .artist, .time]` (`GenresView.swift:136`). | Tables fit their container; text truncates with "…" | layout | high |
| 29 | Every screen at minimum size (`minimum-*`) | The inspector keeps its 300 pt ideal width, leaving about 390 pt for content (sidebar 200 pt). | `MainWindow.swift:31`: `inspectorColumnWidth(min: 240, ideal: 260, max: 420)`. Optionally start with the inspector hidden when the window is narrower than about 1000 pt (the user's choice is remembered after that). | Content first; panels yield | layout | medium |
| 30 | Song tables (`typical-01`, `-05`, `large-05`) | The status column plus cell insets leaves an empty gutter of about 37 pt. Title starts about 45 pt in, while the page title and the "Albums"/"Songs" headings sit at 20 pt. | Drop the separate status column (`SongTable.swift:105-110`). Show the speaker over the artwork, the way `QueueRow` does (`QueueView.swift:253-263`), or in place of the number in the "#" column (album and playlist pages, as Music.app does). Goes together with #21. | One leading edge per page | layout | medium |
| 31 | Album detail (`typical-04`, `large-04`) | Every row repeats the same album artwork (clutter). | `AlbumDetailView.swift:41-47`: pass a `showsArtwork: false` override to `SongTable` (which currently reads the global setting at `SongTable.swift:94`) when the album has one artwork. | Music.app album pages have no row artwork | layout | low |
| 32 | Playlist table (`typical-13`) | Album truncates ("Midnight Sessi…") while about 12 pt of empty column sits after Time, with an extra divider. | Make the last column fill the width (check the stored `songTable.columns.playlist`), and let Title give up space before Album truncates. | Columns fill the table | layout | low |
| 33 | Queue header (`typical-21` vs `typical-22`); sidebar | `square.stack` means **Albums** in the sidebar (`AppCommands.swift:253`) and also **All Queues** in the queue header (`QueueView.swift:48`). The queue one has no button look, so it reads as a decorative icon even though it swaps the whole panel. | Use a glyph that isn't in the sidebar (for example `list.bullet.rectangle.portrait`) and move it to the trailing button group next to "…" (`QueueView.swift:47-56`). | One symbol, one meaning; buttons look clickable | polish | medium |
| 34 | Inspector, all tabs (`typical-21/23/25`) | Each tab uses a different header. Queue: icon, name and summary, with the title at 42 pt. Lyrics: song title only, at 12 pt, one line. Loops: "Loops" plus the song, which repeats the tab label. Lyric text starts at 24 pt, 12 pt to the right of its header (`LyricsView.swift:180,199`). The divider sits at a different height on each tab. | Use one `InspectorHeader(title:subtitle:trailing:)`, with the title and subtitle at 12 pt and 22×22 trailing buttons (with #5).<br>• Queue: name / summary.<br>• Lyrics: song / artist.<br>• Loops: song / "2 loops".<br>Lyric padding: `.padding(.horizontal, 4)` at `:180` plus 8 at `:199`, so the text sits at 12 pt. Files: `QueueView.swift:44-96`, `LyricsView.swift:47-68`, `LoopsPanel.swift:99-131`. | Consistent component; title once | polish | medium |
| 35 | Loops header when the first loop appears (`typical-25` → `-26`) | The header grows by about 3 pt when the switch appears, so everything below it jumps. The switch has no label. | `LoopsPanel.swift:101-112`: give the title row `.frame(height: 22)`; use a `.mini` switch, or move On/Off into the "…" menu as a checkmark item. | No layout shift | polish · coord (loop editor) | low |
| 36 | Loop editor (`typical-26`) | The "+" buttons don't line up in a column because the fields are 64, 40 and 56 pt wide. The trailing column (flags vs. "times" and "between plays") is ragged too. | `LoopEditorView.swift:96,113,135`: use one `fieldWidth` (64) for every stepper. | Grid alignment | polish · coord (loop editor) | medium |
| 37 | Loop row, selected (`typical-26`, crop) | The name shows as a gray placeholder ("Loop 1") above white "Playing 1 of 3", so the hierarchy is inverted. | `LoopRow.swift:81-82`: start the name field with the default name as its text, in the primary color, or style the prompt `.primary`. Show field chrome only while it has focus. | Title outranks detail | polish · coord (loop editor) | low |
| 38 | Loops, empty (`typical-25`) | A 7-line tutorial (headline, paragraph, numbered steps, another paragraph). Every other empty state is a `ContentUnavailableView` with a title and one line. | `LoopsPanelParts.swift:33-64`: `ContentUnavailableView("No Loops", systemImage: LoopsStyle.symbol, description: Text("Click Set Start where the part begins, then Set End."))`. Move the rest into the existing `.help` (`LoopsPanel.swift:104`). | Consistent, quiet empty states | polish · coord (loop editor) | medium |
| 39 | Get Info, switching tabs (`typical-33…36`) | Each tab's content is vertically centered in a fixed 330 pt frame, so it jumps: the Details form starts about 48 pt below the tabs, the File tab about 90 pt. | `GetInfoView.swift:47`: `.frame(height: 330, alignment: .top)`. | Tab content anchored top-leading | polish | medium |
| 40 | Get Info › Details (`typical-33`) | The Comment label has no visible field. Its `TextEditor` background is `.background`, the same color as the sheet in dark mode, and it has no border. | `TagFields.swift:104-108`: `.padding(4).background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))` so it matches the text fields. | Editable areas look editable | polish | medium |
| 41 | Get Info › Details vs File (`typical-33`, `-36`) | The label column moves (labels end about 10 pt further right on File). The inline "Track" and "Disc" labels are secondary while "Year" is primary. | Give both forms one fixed-width (about 100 pt), trailing-aligned label column through a shared `LabeledContentStyle` (`GetInfoView.swift:38`, FileTab form `:208`). `TagFields.swift:94,96`: drop `.secondary`. | Shared label column | polish | low |
| 42 | Settings, every pane (`typical-38/39/40`) | Content is cut off at the window's bottom edge. General hides "Warn before adding duplicate songs" entirely; Library and Downloads end mid-row. | `SettingsView.swift:13`: size each pane to its content (`.scrollDisabled(true)` and `.fixedSize(horizontal: false, vertical: true)` on each grouped `Form`, `:23`, `:50`, `DownloadsSettingsView.swift:74`), so the window resizes per tab. | Settings windows fit their content | polish | medium |
| 43 | Settings › Library (`typical-39`, crop) | The "+" is a square button about 16×16 pt; the disabled "−" is a wider, shorter pill (about 32×11 pt). | `SettingsView.swift:73-77,101-108`: give both labels one fixed frame (for example `.frame(width: 16, height: 16)`), or use the standard borderless +/− pair under the list. | Same control, same size | polish | low |
| 44 | Folders root vs Settings › Library (`typical-07`, `-39`) | The row title is a raw POSIX path, and it differs between the two screens: "/private/tmp/…" (`FoldersView.swift:241`, `url.path`) vs "/tmp/…" (`FolderAccess.swift:54`). | Use one helper. Title = the folder's display name (`FileManager.default.displayName(atPath:)`); subtitle = "~/Music · 25 songs". `FoldersView.swift:91-112`, `SettingsView.swift:56`. | Finder shows names; paths are secondary | polish | medium |
| 45 | Toolbar across pages (`typical-01/03/04/12`) | Grouping changes from page to page. Songs and Folders: one capsule [Download · Shuffle]. Albums, Artists and Genres: [Download] [Sort ▾]. Album and playlist pages: Download alone. | Keep the global Download in its own group, separated from page actions by `ToolbarSpacer(.fixed)` (`MainWindow.swift:49-55`). Put page actions in a `ToolbarItemGroup` (`SongsView.swift:46`, `AlbumsView.swift:29`, `ArtistsView.swift:49`, `GenresView.swift:49`, `FoldersView.swift:37`). | Stable toolbar positions | polish · coord (MainWindow) | low |
| 46 | Songs, searching (`typical-09`) | The subtitle still reads "25 songs" while only 1 result shows. | `SongsView.swift:44`: show "1 of 25 songs" while a search is active. Do the same in other searchable pages. | Counts describe what's shown | polish | low |
| 47 | Equalizer (`typical-37`) | The "+15 / 0 / −15 dB" scale exists in code but is squeezed to zero width: 11 bands × 44 pt plus spacing overflow the 600 pt of content. The Preamp slider also opens with a focus ring. | `EqualizerView.swift:74`: band width 44 → 36 (or `.fixedSize()` on `scale`, `:55-66`). At `:202`, add `.focusEffectDisabled()` and draw your own focus on the knob, or give the On checkbox the initial focus. | Labeled axes; no stray focus ring | polish | low |
| 48 | Speed vs sleep popovers (`typical-29`, `-32`) | Two different header patterns: `.headline` title over a `.title2` value, vs a `.subheadline` caption over a `.title` value. | Use one pattern. Sleep: "Sleep Timer" (`.headline`), "14:57" (`.title2.monospacedDigit()`), "remaining" as a caption. `PlaybackSpeedPopover.swift:12-15`, `SleepTimerViews.swift:69-73`. | Consistent component | polish | low |
| 49 | Album header (`typical-04`) | The artist name is a link (it uses the link pointer) but looks like plain gray secondary text. | `LibraryCommon.swift:155-161`: tint it `.tint` (or underline on hover). | Links look actionable (Music.app tints the artist) | polish | low |
| 50 | Artist and genre headers (`typical-05/06`) vs album and playlist | Artist and genre headers have no "…" menu; album and playlist headers do. | Pass the same "…" (Play Next, Add to Queue, Add to Playlist) through `extra` (`ArtistsView.swift:136-139`, `GenresView.swift:128-132`), together with #4's single header. | One header everywhere | polish | low |
| 51 | Player bar mute glyph (`typical-28`); the selected loop's "next loop" button (`typical-26`) | Both draw at about (191,191,191): 1.8:1 for mute and 2.1:1 for next-loop, below 3:1, while the neighboring secondary toggles are 3.9:1. Dark is 2.5:1 for both, so (c) missed it, but light makes it plainly faint. Cause: a bare `.foregroundStyle(.secondary)` is hierarchical, so on a `.borderless` label that already draws secondary, it dims twice. The toggles avoid this because `cond ? Color.accentColor : .secondary` resolves to `Color.secondary`. | `PlayerAccessories.swift:92`, `LoopRow.swift:114`: use `.foregroundStyle(Color.secondary)`, or (with #23) give bar buttons one style with a `.primary` base and explicit secondary for off states. | One gray per state; controls at least 3:1 | polish · coord (loop editor) | medium |
| 52 | Warning glyphs: unplayable queue row, missing folder in Settings › Library, loop past the song's end, download error callout (code; no captured state) | `exclamationmark.triangle.fill` in plain `.yellow` is about 1.5:1 on white (fine in dark). The callout's `.yellow.opacity(0.35)` border nearly vanishes too. Song tables draw the same warning `.secondary` (`SongTableCells.swift:19`), so the app has two warning styles. | `QueueView.swift:278`, `SettingsView.swift:62`, `LoopRow.swift:55`, `ErrorCallout.swift:16`: replace `.foregroundStyle(.yellow)` with `.symbolRenderingMode(.multicolor)` (yellow triangle with a dark "!", readable in both appearances). `ErrorCallout.swift:43`: stroke `.orange.opacity(0.5)`. Use the same glyph style in `SongTableCells.swift:18-19`. | System multicolor warning glyph; status readable in both appearances | polish · coord (loop editor, downloads) | medium |
| 53 | Get Info › Lyrics (code; `typical-35` not opened, so verify) | A plain `TextEditor` with its default white text background on the white sheet (#FFF, measured in `-33`), with no border. In light, the 280 pt editor is very likely as invisible as Comment (#40), leaving only the tertiary "Lyrics" placeholder. Dark was fine (darker text background). | `GetInfoView.swift:185-192`: give it #40's treatment through one shared modifier (`.scrollContentBackground(.hidden)`, `.padding(4)`, `.background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 5))`, `.overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))`) and use it at `TagFields.swift:104-108` too. | Editable areas look editable | polish | medium |

## #10 audit: menu bar vs visible actions (2026-12-27)

The menu bar covers almost everything:

- **File:** New Playlist ⌘N, Add Folder ⌘O, Import ⇧⌘O, Download ⇧⌘D, Export, Get Info ⌘I, Show in Finder ⇧⌘R,
  Rescan.
- **View:** Sidebar ⌃⌘S, sections ⌘1–5, inspector ⌥⌘I and its tabs.
- **Controls:** transport, ±10 s, volume, Shuffle, Repeat ▸, Stop After Current Song, Favorite, Speed ▸,
  Sleep Timer ▸, Queues ▸, Go to Current Song ⌘L, Equalizer ⌥⌘E.
- **Loops**, with the editor.

**Gaps:**

| Gap | Kind | Proposal | Tag |
|---|---|---|---|
| Play Next, Add to Queue, Add to Playlist ▸ and Move to Trash (⌘⌫ works in tables) are only in song context menus. Music.app has them in a **Song** menu. | Visible, not in the menu bar | A **Song** menu acting on the focused selection (`FocusedValue(\.selectedSongs)` already exists): Play Next, Add to Queue, Add to Playlist ▸, Favorite, Get Info, Show in Finder, Show in Folders, Move to Trash… ⌘⌫. Needs the lead's OK, since it adds a top-level menu. | polish (proposal) |
| The queue's Save as Playlist… and Clear Queue are only in the queue header's "…". | Visible, not in the menu bar | Add them to Controls › Queues ▸. Clear Queue's undo lives in `QueueView`, so move it into `QueueEdits` first. | polish |
| Import Playlist… was menu-only. | Menu-only | **Done:** it's in the sidebar's "+" menu (with New Playlist and Add Folder…). | polish |
| Equalizer and Sleep Timer are menu-only (plus the sleep chip once a timer runs). | Menu-only | The Now Playing tab's action row (T-P1). | T-P1 |
| A page's Play and Shuffle have no menu item. | Visible, not in the menu bar | Fine: Space plays and the toolbar has Shuffle All. No change. | — |

## Order (proposed)

1. **#22:** keep the playing row readable when selected (polish, coord tables; a two-line fix).
2. **Metrics type (#8)**, then the **header theme:** #1–#5, #25, #26, #27, #50.
3. **Player bar:** #6, #7, #23, #24.
4. **Inspector headers:** #5, #17, #33, #34.
5. **Visible actions:** #9, #10.
6. **Sheets and windows:** Get Info #39–#41 and #53, Settings #42–#44, Equalizer #47, popovers #48. **Contrast:**
   #51, #52.
7. **Loops panel** (#15, #35–#38) together with the loop editor owner. **Small items:** #46, #49.

The designer's top 5 also included #11 with #45 (toolbar) and #28–#30 (fit the tables). Those are layout items for
the reviewer.

Layout items (#11–#14, #20, #21, #28–#32) run in the reviewer's own order. Each theme is its own commit on `feature/ui-polish`, with before
and after shots, and the full UI suite and StabilityTests stay green.
