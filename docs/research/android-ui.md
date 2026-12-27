# Android UI inventory + macOS design spec

Source: `Anrimian/music-player` ("Simple Music Player"), cloned read-only at `/tmp/ref-src/music-player`.
Paths below are relative to `app/src/main/` unless noted. `java/.../ui/` = `java/com/github/anrimian/musicplayer/ui/`.
Strings are quoted verbatim from `res/values/strings.xml` (or `strings_non_translatable.xml`). Cloud sync, Wear OS, Android widgets and notifications are out of scope.
README screenshots could not be fetched (sandbox blocks `user-images.githubusercontent.com`); everything here comes from code and resources.

Note on vocabulary: the code says "composition" everywhere, but the English UI says **"song"** (`compositions` = "Songs"). This doc uses "song".

---

# Part A — Android UI inventory

## A1. Navigation structure

**Shell** (`res/layout/fragment_player.xml`, `java/.../ui/player_screen/PlayerFragment.kt`): one activity, one `PlayerFragment` holding:
1. a `DrawerLayout` with a 280dp `NavigationView` (left drawer),
2. a top `AdvancedToolbar` (the library toolbar),
3. a fragment stack container (`JugglerView`) for library/playlist screens,
4. a bottom-sheet `ControlPanelView`, the player panel. It peeks at 64dp (collapsed mini player) and expands to 190dp. Behind it, filling the screen, is a `ViewPager2` with **Lyrics** (page 0) and **Play queue** (page 1), topped by its own `QueueToolbar`.

**Drawer** (`res/menu/drawer_menu.xml`), single-choice:
| Item | Icon | Action |
|---|---|---|
| "Library" | `ic_library_music` | Root library screen (last chosen category) |
| "Playlists" | `ic_playlist_play` | Playlists list |
| "Settings" | `ic_settings` | Pushes Settings screen |
| "About" | `ic_info` | Pushes About screen |

The drawer header (`partial_drawer_header.xml`) has one status line, `tvFileScannerState`. It shows either "Scanning file tags: %s" (file name) or "Missing audio files detected(N)". The second one is tappable and opens the Missing Files dialog. (`PlayerFragment.showCurrentActions`)

**Library categories**: there are no tabs. The toolbar title is always "Library" and the subtitle is the current category. Tapping the title area opens a dropdown popup (`res/menu/library_categories_menu.xml`, `java/.../ui/library/common/ToolbarSetup.kt`):
"Songs" (`ic_library_music`), "Folders" (`ic_folder`), "Artists" (`ic_account_music`), "Albums" (`ic_album`), "Genres" (`ic_genres`). The choice is persisted (`uiStateRepository.selectedLibraryScreen`) and restored on launch, including an open artist/album/genre detail screen (`PlayerFragment.showLibraryScreen`).

**Hierarchy**
```
Library ─┬─ Songs
         ├─ Folders ─ (storage volumes list) ─ folder ─ subfolder … (path drill-down)
         ├─ Artists ─ Artist detail (albums strip + songs) ─ Album detail
         ├─ Albums  ─ Album detail
         └─ Genres  ─ Genre detail
Playlists ─ Playlist detail
Settings ─ Display | Player | Library | Headset | Theme | Excluded folders … (sub-screens)
About
Player panel (bottom sheet) ─ pager: Lyrics ⇄ Play queue
```
Screens push with slide-in-right (`anim_slide_in_right`). Root swaps fade (`anim_alpha_appear`). Back pops.

**Player panel / bottom sheet** (`view/wrappers/PlayerPanelWrapperImpl.kt`, `res/xml/scene_detailed_music.xml`, a MotionLayout):
- Collapsed (64dp): small cover, title, and prev / play-pause / next on the right. Tapping the panel background expands it. A drag handle indicator shows at the top.
- Expanded (190dp, anchored at the bottom): the library toolbar is replaced by the `QueueToolbar`, and the area above the panel shows the Lyrics/Queue pager. Back or drag-down collapses it. The expanded/collapsed state is persisted.
- Tablet landscape (`layout-large-land/fragment_player.xml`): a **two-pane split**. The left half is the toolbar + library. The right half is the `QueueToolbar` + Lyrics/Queue pager + an always-expanded control panel at the bottom. **This is the closest analogue to the Mac layout.**

**Reaching queue and lyrics**: expand the player panel. Then swipe the pager (swipe can be disabled in settings), or tap the `QueueToolbar` title, which opens a popup (`res/menu/player_pager_menu.xml`): "Lyrics" (`ic_lyrics`) / "Play queue" (`ic_play_queue`). The last page is persisted (`presenter.getPlayerContentPage()`).

## A2. Global interaction patterns

- **Toolbar** (`java/.../ui/common/toolbar/AdvancedToolbar.kt`): title + subtitle, a nav button (hamburger, or back on pushed screens), visible actions + overflow (⋮).
- **Search** is in the toolbar. The "Search" action swaps the title for an inline text field and filters live on every keystroke (`addTextChangedListener`, no debounce, no submit). Closing it clears the query. The query is kept in the presenter across rotation. Fields matched (`data/.../dao/*`): songs = title (or file name when title is empty / "display file name" is on) **or** artist. Albums = name or artist. Artists, genres, playlists = name. Folders = folder name plus songs (title/artist).
- **Selection mode**: long-press a row to start it. Tapping rows then toggles them. The toolbar becomes an action-mode bar showing only the **count** ("3") and a selection menu. Back or X exits. Selected rows get an accent tint (accent at alpha 25/255 ≈ 10%) (`ui/utils/views/recycler_view/SelectableViewHolder.java`).
- **FAB** (56dp, cover-shaped corners) on song lists = "Play all". When shuffle ("random mode") is on, the icon is `ic_shuffle` and the description is "Shuffle all and play". **Long-press on the FAB toggles shuffle**, with vibration (`FormatUtils.formatPlayAllButton`, `LibraryCompositionsFragment`). It is hidden when the list is empty.
- **Snackbars** confirm actions (bottom, above the FAB). See the copy in A5.4.
- **Short swipe** (swipe toward start, i.e. left) on song / album / artist / genre / folder rows = **"Play next"**, with an `ic_play_next` reveal panel (`ShortSwipeCallback`, `ItemTouchHelper.START`).
- **Tap a song row**: replaces the queue with the **whole visible list** (respecting the current sort and search) and starts at that song (`setCompositionsQueueAndPlay(list, position)`). Tapping the **currently playing** song toggles play/pause instead (`BaseLibraryCompositionsPresenter.onCompositionClicked`). In selection mode, a tap toggles selection.
- **Tap a song's cover**: same as tapping the row (play from here / toggle play-pause), even in selection mode (`onCompositionIconClicked`).
- **Current-song indication** in every song list and the queue: the row background is tinted with `colorPrimaryVariant` at alpha 25/255 (≈10%; purple in the default light theme). The cover shows a white **pause** glyph (playing) or **play** glyph (paused) over a 20%-black scrim (`cover_dark_foreground #33000000`). Every non-current row also shows the white play glyph over its cover, so the cover doubles as a play button. The glyph morphs with an animated vector (`anim_play_to_pause` / `anim_pause_to_play`). (`common/format/wrappers/CompositionItemWrapper.kt`)
- **Broken files** (`corruptionType != null`): title and subtitle at 50% alpha. A red hint is appended to the subtitle: "Unsupported format", "File not found", "File is too large", "File is corrupted", "File read timeout", "Not allowed path to write file", "Unknown file play error".
- **Fast scroller** (draggable thumb) on long lists (`RecyclerViewUtils.attachFastScroller`).
- **List position** is saved per screen on stop and restored (`presenter.onStop(ListPosition)`).
- **Highlight flash**: after "Show in folders" / reveal, the target row flashes accent at alpha 76/255 (`runHighlightAnimation`, `getHighlightColor`).
- **Subtitle separator**: secondary fields are joined with a small filled circle glyph (`ic_secondary_text_circle`), rendered here as " ⦁ ".

## A3. Row layouts (exact fields)

All list rows share one pattern: 16dp horizontal margins, 8dp vertical margin, a bold primary line, a 12sp secondary line, a ⋮ menu button at the trailing top, and a hairline divider starting at the text column (`res/layout/item_*.xml`). Covers are 40dp with corner = `coverImageCornerSize` (35% rounded-rect by default, 50% = circle optional; `res/values/themes.xml` `RoundedRectangleCorners`/`RoundedCorners`).

| Row | Leading | Line 1 (bold) | Line 2 (secondary, " ⦁ "-joined) | Trailing | Source |
|---|---|---|---|---|---|
| Song (library, artist, genre, playlist, folder) | 40dp cover (or flat accent square when "Show covers" is off) + white play/pause glyph overlay | title, or file name if title is empty (or always the file name if "Display song file name instead of title") | artist (or "Unknown author") ⦁ duration `mm:ss` / `hh:mm:ss` [⦁ red corruption hint] | ⋮ | `item_storage_music.xml`, `CompositionItemWrapper.kt` |
| Song in album detail | same | same | "Disc N" ⦁ "Track N" ⦁ artist ⦁ duration (disc/track only when tagged) | ⋮ | `AlbumCompositionItemWrapper.kt` |
| Queue item | same (40dp cover + play/pause overlay) | same | artist ⦁ duration | ⋮ | `item_play_queue.xml`, `PlayQueueViewHolder.kt` |
| Album | 40dp cover (album art, or accent placeholder with `ic_album`) | album name | album artist (if any) ⦁ "N songs" | ⋮ | `item_album.xml`, `FormatUtils.formatAlbumAdditionalInfo` |
| Album tile (artist detail strip) | 56dp cover, tile 130dp wide | album name | "N songs" | — | `item_album_horizontal.xml` |
| Artist | none (no image) | artist name | "N songs" ⦁ "N albums" (each part only if > 0) | ⋮ | `item_artist.xml`, `FormatUtils.formatArtistAdditionalInfo` |
| Genre | none | genre name | "N songs" ⦁ total duration (if ≠ 0) | ⋮ | `item_genre.xml`, `GenreViewHolder.kt` |
| Playlist | see A4.9 | name | "N songs" ⦁ total duration | ⋮ | `FormatUtils.formatPlaylistAdditionalInfo` |
| Folder / file / volume | see A4.2 | | | | |

Plurals: "%1$s song" / "%1$s songs", "%1$s album" / "%1$s albums".
Time format (`FormatUtils.formatMilliseconds`): `mm:ss`, with an `hh:` prefix only when hours > 0. Minutes are always 2-digit ("03:25").

## A4. Screens

### A4.1 Songs (`library/compositions/LibraryCompositionsFragment.kt`, `fragment_library_compositions.xml`)
- Title "Library", subtitle "Songs" (title is a dropdown, see A1).
- Toolbar (`library_compositions_menu.xml`): "Search" (icon), overflow: "Sorting", "Sleep timer", "Equalizer".
- Rows: song rows. Short swipe = "Play next". FAB = "Play all".
- Sort options (`showSelectOrderScreen`): "By name", "By file name", "By artist", "By date of addition", "By duration", "By size", plus a reverse toggle (see A5.3).
- States: loading = centered circular progress. Empty = "No songs found on the device". Empty search = "No matching search results found". Error = message + "Try again" button.
- Selection menu: see A5.2.

### A4.2 Folders (`library/folders/root/LibraryFoldersRootFragment.kt`, `volumes/*`, `LibraryFoldersFragment.kt`, `LibraryFoldersPresenter.kt`, `item_storage_folder.xml`, `item_library_volume.xml`)
- Stack: **Volumes list → folder → subfolder…** (slide-in pushes; back/edge-swipe pops). The last-open folder is restored on launch.
- Title "Library", subtitle "Folders" (the path is not in the toolbar).
- **Volumes screen**: rows show a storage icon, the volume name, and "path ⦁ N songs", with ⋮ (menu in A5.1). The FAB is "Play all". Overflow: "Excluded folders", "Sleep timer", "Equalizer". Empty: "No songs found on the device".
- **Folder screen**: a 40dp **path header** bar under the toolbar shows a folder-open icon + the full path (truncated at the start), e.g. "/storage/emulated/0/Music/Rock". Tapping it goes up one level. At depth ≥ 2 a trailing "folder up" icon ("Go to root folder") jumps to the volume root. The header hides while searching. There is no ".." row.
- **List order**: subfolders first, then songs (fixed). The sort applies within each group.
- **Folder row**: folder icon, name, "N songs" (recursive), ⋮. Tap opens it. Short swipe = "Play next".
- **Song row**: the standard song row. Tap plays *this folder's song list* from that song.
- **FAB**: "Play all in folder" (plays everything under the folder recursively, or the selection). Long-press toggles shuffle.
- **Sort**: "By name", "By file name", "By date of addition", "By duration", "By size" (+ "Display song file name instead of title" checkbox).
- **Search** (toolbar) persists while drilling into subfolders. No results: "Songs and folders matching search results not found". Empty folder: "No songs found in this folder".
- **Move**: in selection mode a floating pill shows "Move" (scissors; a "Copy" button exists but is permanently hidden). Tapping it enters move mode (items tinted) with a pill containing X ("Close"), "Paste", and "Paste in new folder" (asks "New folder" / hint "Folder name" / "Create"). Progress "Moving…". Errors: "Target and source folder matches", "Moving and destination folders matches", "File with this name already exists".
- **Rename folder**: dialog "Rename folder", hint "Folder name", "Change"/"Cancel". Progress "Renaming…".
- **Delete folder**: see A7. Progress "Deleting…".
- **Hide** (= exclude from scanning): snackbar "Folder '%s' added to excluded folder list" [Cancel]. If already excluded: "This folder is already excluded from scanning".
- **Show in folders** (from any song menu): collapses the player, switches to Library › Folders, rebuilds the stack down to the song's folder, scrolls to the row, and flashes it (`PlayerFragment.locateCompositionInFolders`).

### A4.3 Artists (`library/artists/list/ArtistsListFragment.kt`)
- Title "Library", subtitle "Artists". Toolbar (`library_artists_menu.xml`): "Search", overflow "Sorting", "Sleep timer", "Equalizer". No FAB.
- Rows: artist rows. Short swipe = "Play next" (all of that artist's songs). Tap = Artist detail.
- Sort: "By name", "By song count" (+ reverse "Z - A" / "More first").
- Empty: "No artists in library". Empty search: "No matching search results found".

### A4.4 Artist detail (`library/artists/items/ArtistItemsFragment.kt`)
- Title = artist name. Subtitle = "N songs ⦁ N albums".
- Toolbar (`library_artist_items_menu.xml`): "Rename" (shown when there is room), overflow "Sleep timer", "Equalizer". No search, no sort.
- Content: a header section "Albums" (horizontal scroller of album tiles, hidden if none), then a section title "Songs", then song rows. FAB "Play all" = all the artist's songs.
- Empty (no songs and no albums): "No songs". Selection menu = the songs selection menu.

### A4.5 Albums (`library/albums/list/AlbumsListFragment.kt`)
- Title "Library", subtitle "Albums". Toolbar (`library_albums_menu.xml`): "Search", overflow "Sorting", "Sleep timer", "Equalizer". No FAB.
- Rows: album rows. Tap = Album detail. Short swipe = "Play next".
- Sort: "By name", "By artist", "By song count".
- Empty: "No albums in library".

### A4.6 Album detail (`library/albums/items/AlbumItemsFragment.kt`)
- Title = album name. Subtitle = "album artist ⦁ N songs".
- Toolbar (`library_album_items_menu.xml`): "Edit" (opens the album tag editor), overflow "Sleep timer", "Equalizer". No search, no sort (order is disc/track).
- Rows: album-song rows ("Disc 1 ⦁ Track 3 ⦁ artist ⦁ 03:25"). FAB "Play all".
- Empty: "No songs".

### A4.7 Genres (`library/genres/list/GenresListFragment.kt`)
- Title "Library", subtitle "Genres". Toolbar (`library_genres_menu.xml`): same as Albums. Sort: "By name", "By song count".
- Empty: "No genres in library".

### A4.8 Genre detail (`library/genres/items/GenreItemsFragment.kt`)
- Title = genre name. Subtitle = "N songs". Toolbar (`library_genre_items_menu.xml`): "Rename", overflow "Sleep timer", "Equalizer". FAB "Play all".
- Empty: "No songs in selected genre".

### A4.9 Playlists (`ui/playlists/list/PlaylistsScreen.kt`, `PlaylistsViewModel.kt`; Compose)
- Title "Playlists", no subtitle. Toolbar: "Search" (by name), overflow "Import playlist", "Sleep timer", "Equalizer".
- **Row**: no cover. Shows the name, "N songs ⦁ total duration", ⋮, and a full-width divider. Tap opens the detail. Long-press selects. Short swipe = "Play next" (disabled for empty playlists).
- **Row menu** (`common/models/menu/AppMenuDefinitions.kt` `PlaylistMenuItems`): "Play" · "Play next" · "Add to queue" · "Add to playlist" · "Rename" · "Save as .m3u file" · "Send" · "Delete playlist", and on page 2 "Configure menu". Play/queue/add/send are hidden for empty playlists.
- **Selection**: see A5.2.
- **FAB**: "+" = "Create playlist".
- Empty: "No playlists found on the device". Empty search: "No matching search results found".
- **Delete**: see A7. Then snackbar `Playlist "%1$s" was deleted` / "%d playlists deleted" (**no undo**). Error "Can not delete playlist: %1$s".
- **Import** (system picker, `audio/x-mpegurl`; opening an .m3u from outside also imports). On success it navigates to the new playlist. If the name exists: "Playlist with this name already exists. \nOverwrite it?" [OK/Cancel]. Partial: "Playlist was imported successfully, but %d file(s) was/were not found in library".
- **Export** (folder picker): `File "%1$s.m3u" was saved to internal storage` / "%d playlists were saved to internal storage".

### A4.10 Playlist detail (`ui/playlists/details/PlaylistDetailsScreen.kt`, `PlaylistDetailsViewModel.kt`)
- Title = playlist name. Subtitle = "N songs ⦁ total duration".
- Toolbar (`play_list_toolbar_menu.xml`): "Search", overflow "Sorting", "Rename", "Save as .m3u file", "Sleep timer", "Equalizer", "Delete playlist".
- **Rows**: standard song rows (cover with play/pause overlay, title, "artist ⦁ duration [⦁ error]", ⋮). **No drag handle, no index numbers.** The now-playing row is tinted.
- **Tap**: plays the playlist from that row (current row → play/pause).
- **Reorder**: long-press anywhere + drag (haptic, shadow). Disabled while searching. The order is saved on drop.
- **Swipe toward start**: past 90dp = "Play next". Past ≈189dp = "Delete from playlist" (the row slides away), then snackbar `Song "%1$s" deleted from playlist "%2$s"` [**Cancel**] (10 s) restores it.
- **Row menu** (`PlaylistEntryMenuItems`): "Play" · "Play next" · "Add to queue" · "Add to playlist" · "Edit tags" · "Show in folders" · "Send" · "Delete from playlist" · "Delete" (file), and on page 2 "Configure menu".
- **No multi-select** on this screen.
- **Sorting** ("By name", "By artist", "By duration" + reverse) **permanently reorders** the playlist, then shows snackbar "Playlist sorted" [**Undo**] (18 s).
- **FAB**: "Play all" (long-press = shuffle).
- Empty: "Playlist is empty. Songs can be added to playlists on library screens.". Empty search: "No matching search results found".
- Deleting the playlist from here confirms, then closes the screen.

**Song popup-menu header** (`common/compose/components/popup/menu/composition/CompositionPopupMenu.kt`, `common/menu/composition/CompositionPopupMenu.kt`): no cover. Line 1 = title (medium weight). Line 2 = "artist ⦁ duration ⦁ file size" (e.g. "Unknown author ⦁ 03:25 ⦁ 4.2 MB"). An optional comment-tag line, then a divider. Menu items: 24dp icon + title, 8dp popup corners. Compose menus have a second page ("‹ Back") reached by swiping or tapping the header.

### A4.11 Settings and About — see A8.

## A5. Menus

### A5.1 Item context menus (opened from a row's ⋮; exact order)
Menu XMLs live in `res/menu/`. Titles resolve to these strings: `play_action`/`play` = "Play", `play_next` = "Play next", `add_to_play_queue` = "Add to queue", `add_to_playlist` = "Add to playlist", `edit_tags` = "Edit tags", `show_in_folders` = "Show in folders", `share` = **"Send"**, `delete` = "Delete".

| Entity | Items in order | Source |
|---|---|---|
| Song (Songs, Artist/Album/Genre detail) | Play · Play next · Add to queue · Add to playlist · Edit tags · Show in folders · Send · Delete | `composition_actions_menu.xml` |
| Song in folder view | Play · Play next · Add to queue · Add to playlist · Edit tags · Send · Delete | `composition_folder_actions_menu.xml` |
| Song in playlist | Play · Play next · Add to queue · Add to playlist · Edit tags · Show in folders · Send · "Delete from playlist" · Delete | `AppMenuDefinitions.kt` `PlaylistEntryMenuItems` (same as `play_list_item_menu.xml`) |
| Queue item | Add to playlist · Edit tags · Show in folders · Send · "Delete from play queue" · Delete | `play_queue_item_menu.xml` |
| Current song (player panel ⋮) | Add to playlist · Edit tags · Show in folders · Send · Delete | `composition_short_actions_menu.xml` |
| Album | Play · Play next · Add to queue · Add to playlist · "Edit" · Send | `album_menu.xml` |
| Artist | Play · Play next · Add to queue · Add to playlist · "Rename" · Send | `artist_menu.xml` |
| Genre | Play · Play next · Add to queue · Add to playlist · "Rename" · Send | `genre_menu.xml` |
| Folder | Play · Play next · Add to queue · Add to playlist · "Rename folder" · Send · **"Hide"** (= exclude from scanning) · "Delete folder" | `folder_item_menu.xml` |
| Storage volume | Play · Play next · Add to queue · Add to playlist · Send · "Hide" | `volume_item_menu.xml` |
| Playlist | Play · Play next · Add to queue · Add to playlist · "Rename" · "Save as .m3u file" · Send · "Delete playlist" | `AppMenuDefinitions.kt` `PlaylistMenuItems` |
| Playlist (in Choose-playlist sheet) | "Rename" · "Delete playlist" | `play_list_short_menu.xml` |

Song popups have a header (title / "artist ⦁ duration ⦁ size", see the note under A4.10). Playlist and playlist-entry menus can be reordered or hidden by the user via "Configure menu" (A8).

### A5.2 Selection-mode menus (action bar; first item always visible, rest if room → overflow)
| Screen | Items | Source |
|---|---|---|
| Songs, Artist/Album/Genre detail | "Play all" · "Select all" · Play next · Add to queue · Add to playlist · Send · Delete | `library_compositions_selection_menu.xml` |
| Folders | Play all · Select all · Play next · Add to queue · Add to playlist · Send · Delete (+ cut/copy/paste, see A4.2) | `library_folders_selection_menu.xml` |
| Artists / Albums / Genres | Play all · Select all · Play next · Add to queue · Add to playlist · Send | `library_{artists,albums,genres}_selection_menu.xml` |
| Volumes | Play all · Select all · Play next · Add to queue · Add to playlist · Send | `library_volumes_selection_menu.xml` |
| Playlists | Play all · Select all · Play next · Add to queue · Add to playlist · "Save as .m3u file" · Send · Delete | `play_lists_selection_menu.xml` |

After Play next / Add to queue / Add to playlist / Play all, selection mode closes.

### A5.3 Toolbar overflow menus
| Screen | Items |
|---|---|
| Songs / Artists / Albums / Genres | Search · "Sorting" · "Sleep timer" · "Equalizer" |
| Folders | Search · Sorting · "Excluded folders" · Sleep timer · Equalizer (`library_files_menu.xml`) |
| Volumes | Excluded folders · Sleep timer · Equalizer |
| Artist detail / Genre detail | "Rename" · Sleep timer · Equalizer |
| Album detail | "Edit" · Sleep timer · Equalizer |
| Playlists | Search · "Import playlist" · Sleep timer · Equalizer (`play_lists_toolbar_menu.xml`) |
| Playlist detail | Search · "Sorting" · "Rename" · "Save as .m3u file" · Sleep timer · Equalizer · "Delete playlist" (`play_list_toolbar_menu.xml`) |
| Play queue | "Save as playlist" · "Sleep timer" · "Equalizer" · "Clear play queue" (Save/Clear disabled when the queue is empty) (`play_queue_menu.xml`) |
| Lyrics | "Edit lyrics" · Sleep timer · Equalizer (`lyrics_menu.xml`) |

Sleep timer and Equalizer are reachable from **every** screen's overflow. On Mac this becomes the global Controls menu.

### A5.3b Sort ("Sorting") dialog (`library/common/order/SelectOrderDialogFragment.kt`, `SelectOrderDialog.kt`, `dialog_order.xml`)
Title "Sorting". A radio list of types, then a **reverse checkbox whose label depends on the type**, then (for song screens) a divider + "Display song file name instead of title". Buttons "OK" / "Cancel".

| Type | Label | Reverse label |
|---|---|---|
| NAME | "By name" | "Z - A" |
| FILE_NAME | "By file name" | "Z - A" |
| ARTIST | "By artist" | "Z - A" |
| ADD_TIME | "By date of addition" | "Later first" |
| COMPOSITION_COUNT | "By song count" | "More first" |
| DURATION | "By duration" | "Longest first" |
| SIZE | "By size" | "Largest first" |

| Screen | Options (in order) |
|---|---|
| Songs | name, file name, artist, date of addition, duration, size |
| Folders | name, file name, date of addition, duration, size (folders always first) |
| Artists | name, song count |
| Albums | name, artist, song count |
| Genres | name, song count |
| Playlist detail | name, artist, duration (permanent reorder + Undo) |

### A5.4 Feedback copy (snackbars; `common/format/MessagesUtils.kt`)
- Play next: `Song "%s" will be played next` / "%s songs will be played next".
- Add to queue: `Song "%s" added to end of play queue` / "%s songs added to end of play queue".
- Add to playlist: `Song "%1$s" added to playlist "%2$s"` / `%1$d songs added to playlist "%2$s"`.
- Delete from playlist: `Song "%1$s" deleted from playlist "%2$s"` / `%1$d songs deleted from playlist "%2$s"`.
- Delete songs: `Song "%1$s" deleted` / "%1$d songs deleted". Errors: "Can not delete song: %1$s".
- Queue item removed: "Queue item removed" with action "Cancel" (restores the item).
- Playlist deleted: `Playlist "%1$s" was deleted` / "%d playlists deleted".
- Generic error: "Error: %s".

## A6. Player

### A6.1 Control panel (expanded) (`res/layout/partial_control_panel.xml`, `player_screen/view/views/ControlPanelView.kt`)
Top to bottom, left to right:
1. Row 1: **cover** 48dp (cover-shaped corners; accent placeholder with a music glyph when there is no art; long-press is unused). Then the **title** (15sp, "No current song" when the queue is empty) over the **artist** (14sp secondary, single line, "Unknown author" when empty). **⋮** at the trailing edge opens the current-song menu (A5.1).
2. **Seek bar**, full width. The thumb animates bigger on press. Dragging updates the elapsed label live and seeks on release (`onSeekStart/onTrackRewoundTo/onSeekStop`).
3. Row 3: **elapsed time** (13sp, left). Next to it are outline "chip" buttons: **volume** "75%" with a speaker icon (opens a popup with a vertical volume slider plus +/− buttons that repeat while held, `common/menu/VolumePopupMenu.kt`). Then **sleep timer** remaining "12:34" with a timer icon (only while a timer runs; tap opens the timer dialog). On the right: **speed** "1.00x" (format `%.2fx`; tap opens the speed dialog; hidden when the engine doesn't support speed), then **total duration** (13sp).
4. Row 4: **shuffle** (left; animated on/off icon), **previous**, **play/pause** (larger, animated morph), **next**, and **repeat** (right).
5. An **error line** (small red text, bottom center) shows the play error message for the current item.

- **Previous**: if position > 15 s, restart the song; otherwise go to the previous song (`LibraryPlayerInteractor.skipToPrevious`, `skipConstraintMillis = 15000`).
- **Hold previous / next**: fast-seek ∓/± 10 s repeatedly (`onRewindHold`, `rewindValueMillis = 10000`).
- **Repeat**: tapping opens a popup (`repeat_mode_menu.xml`) with a checked radio. Options: "Repeat play queue" (`ic_repeat`), "Repeat song" (`ic_repeat_once`), "Do not repeat" (`ic_repeat_off`), "Play once" (`ic_play_once`: stop after the current song). The button icon reflects the mode.
- **Shuffle** ("random mode"): a toggle. The queue is shuffled while it is on.
- With no current item, everything is disabled and the times read 00:00.

### A6.2 Mini player (collapsed, 64dp)
Cover (≈48dp), title (single line), then prev · play/pause · next at the trailing edge. Tapping anywhere else expands the panel. There is no seek bar when collapsed (`scene_detailed_music.xml` `collapsed` ConstraintSet).

### A6.3 Queue panel (`player_screen/queue/PlayQueueFragment.kt`, `PlayQueuePresenter.kt`, `item_play_queue.xml`)
- `QueueToolbar` title "Play queue" (tappable switcher), subtitle "N songs", overflow as in A5.3.
- Rows: queue rows (A3). The current item has the tinted background and play/pause glyph. Covers can be turned off with "Show covers".
- **Tap** a row = jump to that item (keeps the queue). Tap the current item = play/pause. **Tap the cover** = jump and force play.
- **Long-press + drag** reorders (live swap, `swapItems`). **Swipe toward start** removes the item. The reveal panel shows `ic_remove_from_queue` + "Delete from play queue", and the snackbar reads "Queue item removed" [Cancel].
- **Auto-scroll** keeps the current item in a comfortable window (top/bottom offsets), *unless* the user is dragging or scrolled within the last 120 ms (`scrollQueueToPosition`, `AUTOSCROLL_ON_SCROLL_LOCK_MILLIS`).
- Empty: "Play queue is empty". Error: message + "Try again". Limit error: "Play queue items count can not be more than %d".
- No multi-select in the queue.

### A6.4 Lyrics (`player_screen/lyrics/LyricsScreen.kt`, `LyricsViewModel.kt`, `parser/LyricsParser.kt`)
- Header "Lyrics" (same switcher as the queue). Overflow: "Edit lyrics" (disabled with no song), "Sleep timer", "Equalizer".
- Every line is **centered**, medium text style. No font-size setting.
- **Plain lyrics**: static lines with no highlight. Scroll resets to the top on track change.
- **Synced (LRC)**: `[mm:ss.xx]` lines, multiple timestamps per line, `<mm:ss.xx>` word timing (enhanced LRC), `[offset:±ms]`, sorted by time. Speaker prefixes (`F:`) get their own highlight colour. Metadata tags like `[ar:]` are *not* stripped (shown as text, which is a bug to avoid).
- **Highlight**: a rounded rect behind the active **word** (or line) in primary colour at 40% alpha, and 20% for the upcoming line during gaps.
- **Auto-scroll** keeps the current line about **60% down** the viewport. The first positioning jumps. Auto-scroll pauses while the user drags and for **3 s** after.
- **Tap a word/line = seek** to its time (synced only). **Long-press a line = copy** ("Text copied").
- States: no song = "No current song". No lyrics = "No lyrics for current song" + an "Edit lyrics" text button. Error = message only. The loading spinner appears after 750 ms.

## A7. Dialogs

Dialog shell (`ui/utils/compose/components/dialogs/BaseDialog.kt`): card, 12dp corners, 280–560dp wide, optional title, buttons with neutral on the left and negative/positive on the right.

**Playlist create / rename** (`ui/playlists/create/CreatePlaylistDialog.kt`, `ui/playlists/rename/RenamePlaylistDialog.kt`, `common/compose/components/dialogs/CommonTextInputDialog.kt`):
| | Create | Rename |
|---|---|---|
| Title | "Create playlist" | "Rename" |
| Field hint | "Name" (empty, no default name) | "Name" (prefilled, cursor at end) |
| Buttons | "Cancel" / "Create" | "Cancel" / "Change" |
| Error line | "Can not create playlist: %1$s" | "Can not change playlist name: %1$s" |
Confirm is disabled while blank. Return submits. While saving it shows a spinner + "Creating…". Validation errors fill `%1$s`: "name can not be empty", "name is too long" (255 UTF-8 bytes incl. ".m3u"), "playlist with this name already exists".

**Choose playlist** (`ui/playlists/choose/ChoosePlayListDialogFragment.kt`, `dialog_select_play_list.xml`): a bottom sheet (50% height) titled "Select playlist". A "+" button in the header = "Create playlist" (the new playlist is *not* auto-selected). Rows show the name and "N songs ⦁ duration" (no cover), with ⋮ = "Rename", "Delete playlist". Tap a row: the sheet closes, the songs are added, then the snackbar from A5.4. Empty: "No playlists found on the device".

**Duplicates** (`common/compose/components/dialogs/PlaylistDuplicateEntriesDialog.kt`): title "Duplicates detected". Message "Some songs already are in the playlist '%1$s'. \nAdd them anyway?", then up to 5 titles + "…%d more". Checkbox "Check playlist for duplicates before adding new songs" (global). Buttons "Add without duplicates" (only if some aren't duplicates), "Cancel", "Add".

**Delete confirmations** (`common/compose/components/dialogs/delete/*`, `common/format/MessageTextFormatter.kt`, `common/dialogs/DialogUtils.kt`). Every one is titled **"Deleting"**, with buttons "Cancel" / "Delete".
- One song: `Delete song "X"? This action cannot be undone.`
- N songs: `Delete N songs? This action cannot be undone.` (plural "Delete %d song" / "Delete %d songs")
- Empty folder: `Delete folder "X"? This action cannot be undone.`. Folder with files: `Delete N songs from folder "X"? This action cannot be undone.`
- Playlist: `Delete playlist "X"?`. Several: `Delete N playlists?` (no "cannot be undone" line).
- Optional checkbox "Don't show application confirm delete dialog" (Android 11+ only).

**Missing files** (`common/dialogs/missing/MissingFilesDialogFragment.kt`): title "Missing audio files detected". Body: "The Android system reports that these files are no longer available at their original locations.\nThey might have been moved, deleted by another app, or are on a disconnected SD card.\nYou can remove these invalid entries from your library.\nUnavailable songs (%d):", followed by a bulleted list of paths. If there are more than 8, only 5 show plus the link "See more (%d)". Buttons "Close" / "Remove". Remove confirms with "Delete missing songs?" / `Delete N songs from your library? This action cannot be undone.` [Cancel / Delete].

**Sleep timer** (`ui/sleep_timer/SleepTimerDialogFragment.kt`, `dialog_sleep_timer.xml`): title "Sleep timer". There is an editable `HH : MM : SS` picker (hours 0–99, default **00:30:00**, saved as you type), then "Playing will be stopped in:" and a big countdown `HH:MM:SS` (36sp bold). Buttons: "Close" + one state button: "Start" (stopped), "Stop" (running; picker disabled), "Resume" (paused). The countdown **only ticks while music plays**. At zero it pauses playback. The domain has a "play last song to end" flag but no UI for it.

**Playback speed** (`common/dialogs/speed/SpeedSelectorDialogFragment.kt`): title "Playback speed". Labels "0.25x" (min), current "1.00x" (centre), "2.00x" (max). Below: [−] slider [+], range 0.25–2.00 in steps of 0.01, ± repeat while held, applied live. Buttons "Reset" (disabled at 1.00) / "Close".

**Equalizer** (`ui/equalizer/EqualizerDialogFragment.kt`, `dialog_equalizer.xml`): a bottom sheet titled "Equalizer" with a close X. Radio options: "System equalizer" (with "Open" button, plus the note "System equalizer work depends on external equalizer application and may not work with some applications" or "External equalizer application not found"), "App equalizer" (with a "Restart" button shown only after an error), and "None" (default). Then a "Presets" button (device presets popup) and one horizontal slider per device band: level label "+3.00 dB" left, frequency "60.00 Hz" / "14.00 kHz" right, applied live and saved on release. Bands and presets are enabled only for App equalizer. **No reset/flat button.** Error: "Unable to initialize in-app equalizer. Try to restart it."

**Sound balance** (`DialogUtils.showSoundBalanceSelectorDialog`): title "Sound balance". "100%" labels left and right over a centre-detented slider (centre = both 100%; moving toward one side attenuates the other). Buttons "Reset" / "OK".

**Tag editor — song** (`ui/editor/composition/CompositionEditorActivity.kt`, `activity_composition_edit.xml`; 2 columns at w600dp). Screen "Edit tags". Each field is a small label over its value. Tap opens an input dialog ("Cancel"/"Change", prefilled). Long-press copies ("Text copied").
| # | Label | Dialog title / hint | Notes |
|---|---|---|---|
| 1 | "File name" | "Change file name" / "File name" | edits the name without extension; cannot be empty |
| 2 | "Cover" (64dp) | menu "Change cover": "Pick from gallery", "Remove cover" | |
| 2 | "Title" | "Change title" / "Title" | |
| 2 | "Artist" | "Change artist" / "Artist" | autocomplete artists; shows "Unknown author" when empty |
| 3 | "Album" | "Change album" / "Album" | autocomplete albums |
| 4 | "Album artist" | "Change album artist" / "Artist" | hidden if album is empty |
| 5 | "Track number" \| "Disc number" | "Change track number" / "Change disc number" | digits only; hidden if album is empty |
| 6 | "Genres" (chips) | chip tap: "Change song genre"; "+ Add genre" chip: "Add genre" (buttons "Add"/"Cancel") | chip X = "Remove genre", then snackbar `Genre "%s" was removed` [Cancel]; chips drag-reorder |
| 7 | "Comment" | "Change comment" / "Comment" | multi-line |
| 8 | "Lyrics" | opens the full-screen lyrics editor | |
Progress: "Changing file…" [Cancel]. Errors (snackbar): "Tag editor timed out. Perhaps file format is unsupported", "File with this name already exists", "No permission to modify this file. Try through file manager.", "Genre with this name already exists", "Tag reading error: %s", "Failed to check song tags: %s".
There is no separate "file info" screen. The editor *is* the info view (file name + tags). Size, format, and bitrate are not shown anywhere in the Android UI.

**Tag editor — album** (`ui/editor/album/AlbumEditorActivity.kt`): "Edit album tags". Fields "Name" ("Change name", cannot be empty) and "Album artist" ("Change album artist", autocomplete). This rewrites every file in the album, with progress "Renaming…" / "Renaming(%1$d/%2$d)…".

**Rename artist / genre** (`ui/editor/artist|genre/*`, shared `editor/batch/BatchEditorDialogFragment.kt`): title "Rename", hint "Name", buttons "Cancel" / "Change" (disabled when empty or unchanged). Progress "Renaming(%1$d/%2$d)…" inline. Errors inline in red ("Artist with this name already exists", "Genre with this name already exists").

**Lyrics editor** (`ui/editor/lyrics/LyricsEditorActivity.kt`): full screen "Edit lyrics", a multi-line field (hint "Lyrics"), and a bottom button "Change".

**Error report** (on launch after a crash): "Error report" with buttons "View file", "Send file", "Delete file", "Close". Android-specific; dropped on Mac.

## A8. Settings (`ui/settings/**`; defaults from `data/.../SettingsRepositoryImpl.java`)

Main screen "Settings": an optional banner "Missing audio files detected(N)" (opens Missing files), then rows **Display · Library · Player · Headset · Theme**, then "Rescan media storage" (subtitle "Usually all changes with files on the device will appear automatically. But on some devices or system builds it won't work. This button runs files scan manually."; when done, snackbar "Scanning completed"). Sub-screens use the title "Settings" with the section as subtitle.

| Section | Setting (exact label) | Control | Default / notes | Mac |
|---|---|---|---|---|
| Display | "Language" / "Follow system language" | picker | system | drop (system per-app language) |
| Display › "Interface" | "Enable swipe gesture for switching between play queue and lyrics screen" | checkbox | on | drop |
| Display › "Songs" | "Display song file name instead of title" | checkbox | off | **keep** |
| Display › "Covers" | "Show covers" | checkbox | on | **keep** ("Show artwork in song lists") |
| Display › Covers | "Show covers in notification", "Color notification in cover colors", "Show cover stub in notification when cover is not found", "Show covers on lock screen and on android auto" | checkboxes | on | drop (Now Playing always gets artwork) |
| Library | "Excluded folders" | sub-screen (path rows + X "Remove excluded folder"; undo snackbar "Excluded folder removed"; empty "Folders excluded from scanning will appear here") | — | **keep** |
| Library | "Don't show application confirm delete dialog" | checkbox | off | drop (always confirm moving to Trash) |
| Library | "Exclude songs from scanning" / "With duration less than %s" | number picker 0–120 s | **10 s** | **keep** |
| Library | "Allowed file extensions" / "Only files with these extensions will be included in the library: \n%s" | text dialog ("Extensions are separated by the symbol ','"; "Restore default"/"Cancel"/"Change") | mp4a, fmp4, webm, matroska, mp3, m4a, ogg, wav, wma, aac, flac, opus, vorbis, mkv, mp4, ts, 3gp | keep (P2) |
| Library › "Playlists" | "Insert new songs at the beginning of the playlist" | checkbox | off | **keep** |
| Library › Playlists | "Check playlist for duplicates before adding new songs" | checkbox | on | **keep** |
| Player › "System interaction" | "Decrease volume when notification is received", "Pause on calling, music/video playing, etc.", "Pause when volume level reaches zero" | checkboxes | on | drop |
| Player › System interaction | "Pause on audio output device disconnect" | checkbox | on | **keep** (headphones unplugged / AirPods out) |
| Player › "Sound processing" | "Skip silence" / "Automatically skip silent parts longer than 2.0s" | checkbox | off | P2 |
| Player › Sound processing | "Sound balance" / "Left: %1$d%%, Right: %2$d%%" | dialog | 100/100 | P2 (in EQ window) |
| Player › Sound processing | "Equalizer" / "System equalizer" \| "App equalizer" \| "None" | opens EQ | None | → Equalizer window |
| Player › "Advanced" | "Prevent player notification from auto-closing after pause"; "Enabled media players" | — | — | drop |
| Headset | "Start playing when bluetooth device is connected" ("With 1.5s delay"); "Ignore 'Play' commands for 3 seconds after a Bluetooth device connects"; "Treat any unrecognized media event as a play/pause command" | checkboxes | off | drop |
| Theme | 18 colour themes (purple/teal default, matte dark blue, indigo/green, orange, pink, red, completely white/black, blue/orange, dark, …) shown as mini preview cards | grid | WHITE_PURPLE_TEAL | drop (system appearance + accent) |
| Theme | "Auto night mode" (on), "Follow system theme" (Android 12+) | checkboxes | on | drop (follow system) |
| Theme | "Covers shape": circle / rounded rectangle | 2 swatches | rectangle | drop (fixed rounded rect) |

Also: "Configure menu" (`common/compose/components/dialogs/menu/MenuConfigDialog.kt`, title "Configure menu items", groups "Main" / "Additional" / "Hidden", buttons "Reset"/"Cancel"/"Save") lets the user reorder and hide items of the playlist and playlist-entry menus. Drop on Mac.

**About** (`ui/about/AboutAppFragment.kt`): title "Music Player", "Version %1$s(Build %2$d)", a crash-report checkbox, log file buttons, and a FAQ/links HTML text (source, privacy policy, patch notes, Crowdin). Mac: standard About panel.

## A9. Visual design

**Palette** (`res/values/colors.xml`, `styles.xml` `AppTheme`, `themes.xml`):
| Token | Default light ("purple") | Default dark |
|---|---|---|
| colorPrimary (toolbar, player panel bg in dark) | `#673AB7` deep purple | `#2E2E2E` |
| colorPrimaryDark (status bar) | `#512DA8` | `#3D3D3D` |
| colorAccent (FAB, seek bar, switches, **cover placeholder fill**, selection tint) | `#009688` teal | `#03A9F4` light blue |
| colorPrimaryVariant (**now-playing row tint**) | `#673AB7` | `#F57C00` orange |
| background / list item bg | `#FAFAFA` / `#FAFAFA` | `#1D1D1D` / `#1D1D1D` (list bg `#121212`) |
| text primary / secondary | `#212121` / `#757575` | `#F3F3F3` / `#B1B1B1` |
| error | `#C62828` | `#FF8989` |
| divider | `#80BDBDBD` | — |
| snackbar | `#323232` | white |

Other themes (user-selectable) are listed in A8.

**Typography** (`styles_content.xml`, `common/compose/AppTypography.kt`): system Roboto. List primary = Body1 (≈14–16sp) **bold**. List secondary = 12sp, +2dp line spacing. Player title 15sp, player artist 14sp secondary. Times 13sp. Toolbar title 18–20sp. Section titles ("Albums", "Songs") use the content-title style (bold).

**Spacing** (`res/values/dimens.xml`): base 4dp. Content horizontal margin 16dp, list vertical margin 8dp, internal spacing 4dp, dialog padding 20–24dp. Touch targets 48dp. Divider 0.5dp.

**Shapes**: covers are rounded-rect at **35% of the side** by default (squircle-like), or a **circle** if "Covers shape" = round. The FAB uses the same shape. Popup menus have 4dp corners, snackbars 8dp, the bottom sheet 16dp top corners, chips 22dp. Swiped rows animate to 8dp corners.

**Cover placeholder** (`drawable/ic_music_placeholder.xml`, `ic_album_placeholder.xml`, `ic_music_placeholder_simple.xml`): a solid **accent-colour** square (clipped to the cover shape) with a white music-note-in-circle glyph inset 8dp (`ic_album` for albums). With covers disabled, the plain accent square has the play glyph overlay only. Loaded covers get a 20% black scrim so the white play glyph reads.

**Icons**: Material Design Icons (outline style where available), e.g. `ic_dots_vertical`, `ic_playlist_plus`, `ic_play_next`, `ic_add_to_queue`, `ic_circle_edit_outline`, `ic_show_in_folders`, `ic_share_variant`, `ic_delete_outline`, `ic_remove_from_queue`, `ic_timer`, `ic_equalizer`, `ic_lyrics`, `ic_play_queue`, `ic_repeat*`, `ic_shuffle*`, `ic_play_once`, `ic_folder*`, `ic_cut`, `ic_copy`, `ic_paste`, `ic_visibility_off`, `ic_sort`, `ic_magnify`. Mapped to SF Symbols in B18.

**Animations of note**: play⇄pause morph (everywhere), shuffle on/off morph, bottom-sheet MotionLayout (cover moves and grows from the mini to the expanded position; secondary controls fade in over the last ~5% of the drag), queue-toolbar title cross-fade when switching pages, list state-colour cross-fades (selection/current), swiped-row corner rounding, highlight flash on reveal, seek-thumb grow on press, slide-in-right push and fade root swap.

## A10. Key UX details worth preserving
1. Playing a song from any list makes **that list (in its current order and filter) the queue**. Playing the current song again toggles pause.
2. The **now-playing row is tinted** wherever it appears (all song lists + queue), and the cover glyph shows play/pause state.
3. **Play next** is one gesture away (short swipe) and available for songs **and** containers (album/artist/genre/folder/playlist).
4. The queue **auto-follows** the current song but never fights a user who is scrolling.
5. Long-press the Play-all FAB = toggle shuffle. "Play all" becomes "Shuffle all and play" when shuffle is on.
6. Previous restarts the song if > 15 s in. Holding prev/next seeks ±10 s.
7. **Show in folders** jumps to the song's folder and flashes the row.
8. Undo is offered for queue removal (and playlist edits, A4.10).
9. Broken/missing files stay visible but dimmed, with a red reason.
10. Destructive file operations always confirm with exact counts (A7).
11. Every screen remembers its scroll position, sort, and last category. The app relaunches into the same place.

---

# Part B — macOS design spec
Engineers should be able to build the UI from this part alone. Where Part A shows Android behaviour, this part says what to do on the Mac.

## B0. Principles
1. **Native first.** Use system materials, colours, SF Pro, SF Symbols, standard controls, standard menu commands and shortcuts. No custom window chrome and no custom-drawn controls where a system one exists.
2. **One window, four regions**: Sidebar · Content · Inspector (Queue/Lyrics) · Player bar. This mirrors the Android tablet split (A1).
3. **Finder interaction model, applied consistently.** Click selects. Double-click or Return acts (songs play, containers open). Right-click opens a context menu for the clicked row or the selection. ⌘A selects all. ⌫ removes from the current container (playlist/queue). ⌘⌫ moves files to the Trash.
4. **Keep the Android behaviours in A10. Drop Android-only affordances**: drawer, title-dropdown category switcher, FAB, snackbars, swipe-to-close, themes. Undo replaces snackbar "Cancel": destructive container edits are undoable with ⌘Z. Routine actions (Play Next, Add to Queue, Add to Playlist) give no toast. The queue or playlist simply updates, and the target sidebar playlist row flashes once (selection-style highlight, 0.6 s).
5. **Mac copy conventions.** Title Case for menu items and buttons. "Song", never "Composition". "Get Info" replaces "Edit tags". "Move to Trash" replaces "Delete" (file). "Exclude from Library" replaces "Hide". "Unknown Artist" replaces "Unknown author". Times are `m:ss` / `h:mm:ss` (not "03:25"). Long durations are abbreviated ("1 hr 12 min", `DateComponentsFormatter` `.abbreviated`). Counts use grouping ("5,234 songs").

## B1. Window structure

```
┌──────────────────────────────────────────────────────────────────────────────────────┐
│ ●●●   ‹ ›  Songs                                   [⤮]  [🔍 Search Songs         ]    │ unified toolbar
│            5,234 songs                                                               │
├─────────────┬──────────────────────────────────────────────────┬─────────────────────┤
│ LIBRARY     │                                                  │ [ Queue | Lyrics ]  │
│ ♪ Songs     │   Content: Table / Grid / master–detail          │                     │
│ 🎤 Artists  │                                                  │  Inspector          │
│ ▣ Albums    │                                                  │  (300 pt)           │
│ 🎸 Genres   │                                                  │                     │
│ 📁 Folders  │                                                  │                     │
│ PLAYLISTS   │                                                  │                     │
│ ≡ Chill     │                                                  │                     │
│ ≡ Running   │                                                  │                     │
│ (status)    │                                                  │                     │
│ [+]         │                                                  │                     │
├─────────────┴──────────────────────────────────────────────────┴─────────────────────┤
│ [art] Title             ⤮  ⏮  ⏯  ⏭  🔁          1.00×  ⏲12:34  ☰  ❝  🔈━━━━        │ player bar 64 pt
│       Artist — Album   0:42 ━━━━━━━●───────── 3:25                                    │
└──────────────────────────────────────────────────────────────────────────────────────┘
```

SwiftUI composition:
```
Window("Simple Music Player", id: "main")          // single-window app (not WindowGroup)
  VStack(spacing: 0) {
    NavigationSplitView(columnVisibility:) {
      SidebarView()                                 // List(selection:) .listStyle(.sidebar)
    } detail: {
      NavigationStack(path:) { ContentRoot(for: sidebarSelection) }
        .inspector(isPresented: $inspectorShown) { InspectorView() }   // trailing, full content height
    }
    PlayerBar()                                     // 64 pt, below everything, full window width
  }
```
- Default window size is 1200×760. Minimum is 900×560. Sidebar is 200 pt (180–280). Inspector is 300 pt (260–420).
- Persist sidebar selection, navigation path, column visibility, inspector visibility and tab, and per-view sort and column layout (`@SceneStorage` / `@AppStorage`). The app relaunches exactly where it was (Android A10.11).
- Closing the window (⌘W) does **not** quit or stop playback. Clicking the Dock icon or choosing Window › Simple Music Player (⌘0) reopens it.
- **Why this layout**: NavigationSplitView gives the native sidebar for free. `.inspector` is the native trailing panel and matches the Android tablet's right-hand queue/lyrics pane. A bottom bar keeps transport and a wide seek bar always visible, which a toolbar-embedded player can't do well in SwiftUI.

## B2. Sidebar
`List(selection:)` with `.listStyle(.sidebar)`, two sections:

| Section | Items (icon) | Notes |
|---|---|---|
| **Library** | Songs (`music.note`), Artists (`music.mic`), Albums (`square.stack`), Genres (`guitars`), Folders (`folder`) | fixed order. ⌘1–⌘5 select them |
| **Playlists** | one row per playlist (`music.note.list`), sorted by name (`localizedStandardCompare`) | drop target, inline rename |

- **Bottom bar** (`safeAreaInset(edge: .bottom)`): a borderless `+` button (help "New Playlist") on the leading side. Above it, only when relevant, a status row:
  - while scanning: small `ProgressView` + "Scanning library…" (11 pt secondary), replacing Android's "Scanning file tags: X";
  - when files are missing: `exclamationmark.triangle.fill` (yellow) + "Missing Files (12)". Clicking it opens the Missing Files sheet (B14).
- **Playlist row interactions**:
  - Click shows the playlist.
  - Return, or the context-menu "Rename", starts **inline rename** (TextField in the row). Return commits, Esc cancels.
  - ⌫ / ⌘⌫ deletes after confirmation.
  - Dropping songs (or albums/artists/genres/folders) onto a row adds them.
- **Playlist context menu**: Play · Shuffle · Play Next · Add to Queue · — · Rename · Export Playlist… · — · Delete Playlist…. The four play items are disabled for empty playlists.
- Settings and About are not in the sidebar (App menu, B16).

## B3. Toolbar and search (per content view)
| View | `navigationTitle` | `navigationSubtitle` | Toolbar items (trailing) | Search prompt |
|---|---|---|---|---|
| Songs | "Songs" | "5,234 songs" | Shuffle All button (`shuffle`) | "Search Songs" |
| Artists | "Artists" | "312 artists" | Sort menu | "Search Artists" |
| Albums | "Albums" | "421 albums" | Sort menu | "Search Albums" |
| Album detail (pushed) | album name | album artist | — | — |
| Genres | "Genres" | "38 genres" | Sort menu | "Search Genres" |
| Folders | current folder name ("Folders" at root) | "N songs" | Shuffle button | "Search in “Rock”" |
| Playlist | playlist name | "N songs · 1 hr 12 min" | — | "Search Playlist" |

- **Search**: `.searchable(placement: .toolbar)`. ⌘F focuses it, Esc clears it. Filtering is live with a 150 ms debounce and runs off the main thread. Previous results stay visible until new ones arrive.
  - Each view keeps its own query for the session.
  - Fields matched: songs = title (or file name when that setting is on), artist, album. Albums = name, artist. Artists / genres / playlists = name. Folders = folder names + song title/artist within the current subtree (results flattened, folders first).
- **Sort menu** (non-Table views): toolbar `Menu` with `arrow.up.arrow.down`, containing a `Picker` of options, a divider, then "Ascending" / "Descending". The same items appear in View › Sort By. Table views sort by clicking column headers.
- Back/forward come from NavigationStack (⌘[ / ⌘]).

## B4. Content views

### B4.1 Shared song-table spec (used by Songs, Artist, Album, Genre, Playlist, Folder)
- SwiftUI `Table` with multi-selection `Set<Track.ID>`. Use `.contextMenu(forSelectionType:menu:primaryAction:)`; `primaryAction` handles double-click and Return.
- **Double-click a song**: the queue becomes **all rows of this table in their current sort and filter**, starting at the clicked song (A10.1). If it is already the current song, toggle play/pause instead.
- **Return with several rows selected** plays only the selection, in table order. Return with one row behaves like double-click.
- **Now-playing row**:
  - the status column shows `speaker.wave.2.fill` (playing) or `speaker.fill` (paused) in accent colour;
  - the Title text is accent-coloured.
  - Only the row whose track equals the current track is marked. SwiftUI Table has no per-row background API, so there is no background tint.
- **Broken or missing file**: all text in that row uses `.tertiary`. The status column shows `exclamationmark.triangle.fill` (secondary), with a tooltip giving the Android reason: "File not found", "Unsupported format", "File is corrupted", "File is too large", "File read timeout", or "Unknown playback error". Double-click still tries to play.
- **Columns** (default visibility; widths in pt). Users can hide/show columns via the header context menu (`TableColumnCustomization`, persisted per view).

| Column | Default | Width | Cell | Sort ↔ Android order |
|---|---|---|---|---|
| (status) | shown | 22 fixed | indicator described above | — |
| Title | shown | min 180, ideal 320 | 24 pt artwork (if "Show artwork in song lists") + title, or file name if title is empty / setting on | "By name" |
| Artist | shown | min 100, ideal 180 | artist, or "Unknown Artist" in `.secondary` | "By artist" |
| Album | shown | min 100, ideal 180 | album | (new) |
| Time | shown | 56, trailing-aligned, `.monospacedDigit()` | `m:ss` | "By duration" |
| Date Added | hidden | 110 | date, `.abbreviated` style | "By date of addition" |
| Size | hidden | 70, trailing | "4.2 MB" (`ByteCountFormatter`, `.file`) | "By size" |
| File Name | hidden | 200 | file name with extension | "By file name" |

- Clicking a header sorts; clicking it again reverses the direction. The default sort for Songs is Title ascending. Sorting uses `localizedStandardCompare` on cached sort keys. For views where order is intrinsic (album, playlist), header sorting is disabled; see below.
- **Drag source**: selected rows drag out as track IDs plus file URLs. Dropping on Finder copies the files (standard behaviour).

### B4.2 Songs
- Shared song table with all library songs.
- The toolbar "Shuffle All" button sets shuffle on and plays all songs in the current filter (Android FAB with shuffle).
- Empty states are listed in B15.

### B4.3 Artists — master–detail
- `HSplitView`. The left pane is the artist `List` (single selection), 240 pt (180–360). The right pane is the artist detail. The first artist is preselected, and the last selection is restored.
- **Artist row**: two lines, about 36 pt tall. Name in `.body`, then "12 songs · 3 albums" in `.subheadline .secondary` (each part only if > 0, as on Android). No image, matching Android. Placeholder art adds nothing here.
- Sort menu: "Name", "Song Count" + Ascending/Descending.
- **Artist detail** (right pane, top to bottom):
  1. Header with 20 pt padding:
     - name (`.title`, bold);
     - "12 songs · 3 albums" (`.callout .secondary`);
     - buttons `[▶ Play]` (`.borderedProminent`) `[⤮ Shuffle]` (`.bordered`), both `.controlSize(.large)`.
  2. "Albums" (`.title3 .semibold`), then a horizontal `ScrollView` of album tiles: 110 pt artwork, name (1 line, `.callout`), "N songs" (`.subheadline .secondary`). Clicking a tile pushes Album detail. This section is hidden when the artist has no albums.
  3. "Songs" (`.title3 .semibold`), then the shared song table (columns: status, Title, Album, Time). It fills the remaining height and is header-sortable (default: album, then track).
- Artist context menu: B6.

### B4.4 Albums — grid
- `LazyVGrid(columns: [.adaptive(minimum: 160, maximum: 220)], spacing: 20)` with 20 pt padding.
- **Tile**:
  - square artwork, 8 pt corner radius;
  - 6 pt gap, then the album name (`.body .medium`, 1 line);
  - artist (`.subheadline .secondary`, 1 line).
- On hover, a 30 pt circular play button (`.regularMaterial`, `play.fill`) appears at the artwork's bottom-left. Clicking it plays the album.
- **Click a tile** pushes Album detail. No multi-selection (P2).
- Sort: "Name", "Artist", "Song Count" + Ascending/Descending. Default Name ascending.
- **Album detail** (pushed):
  - Header:
    - 180 pt artwork (8 pt radius, soft shadow);
    - to its right: name (`.title`, bold), album artist (`.title3 .secondary`; clicking it navigates to that artist, P1), "12 songs · 48 min" (`.callout .secondary`);
    - `[▶ Play] [⤮ Shuffle]`, plus a `…` menu: Play Next, Add to Queue, Add to Playlist ▸, —, Edit Album Info….
  - Table columns: "#" (track number, 32, trailing), status, Title, Artist (only when the album has more than one distinct track artist), Time.
  - Order is fixed (disc, then track, then title). Header sorting is disabled.
  - Multi-disc albums use Table `Section`s titled "Disc 1", "Disc 2".

### B4.5 Genres — master–detail
- Same structure as Artists.
- **Row**: name, then "38 songs · 2 hr 14 min".
- Sort: "Name", "Song Count".
- **Detail**: header with name, "38 songs · 2 hr 14 min", and `[Play] [Shuffle]`. Then the shared song table (status, Title, Artist, Album, Time), header-sortable, default Artist.

### B4.6 Folders
- **Root**: the user's library folders (the Mac equivalent of Android storage volumes). Each row shows a folder icon, the display path ("~/Music"), and "N songs".
- **Inside a folder**: one Table. **Subfolders always come first**, then songs; header sorting applies within each group.
  - Columns: status, Name (folder icon or song artwork + name), Artist (for folder rows: "N songs" in `.secondary`), Album, Time.
- Double-click or Return on a folder pushes it onto the NavigationStack. Back is ⌘[.
- **Path**: `.toolbarTitleMenu` on the navigation title lists the ancestors (Finder-style). Choosing one pops to it. There is no separate path bar.
- Double-click a song: the queue becomes this folder's song rows (not recursive), matching Android.
- The folder context menu's "Play" plays all songs under the folder **recursively** (Android "Play all in folder").
- The toolbar Shuffle button shuffles everything under the current folder recursively.
- **Show in Folders** (from any song): select Folders in the sidebar, rebuild the path down to the song's folder, then select and scroll to the row.
- Android's move / copy / paste / rename-folder / delete-folder are **dropped**; Finder owns file management. "Show in Finder" covers it.

### B4.7 Playlist detail
- **Header**: name (`.title`, bold), "24 songs · 1 hr 32 min" (`.callout .secondary`), `[▶ Play] [⤮ Shuffle]`, and a `…` menu: Rename, Sort Playlist By ▸ (Name / Artist / Duration, then Ascending / Descending; P1), Export Playlist…, —, Delete Playlist….
- **Table**: "#" (position, 32, trailing), status, Title, Artist, Album, Time. **Header sorting is disabled** because the order is manual.
- **Reorder** by dragging rows (multi-row allowed). An insertion line shows the drop point. Reordering is disabled while a search is active.
- **⌫ removes** the selected entries with no confirmation. Edit › Undo reads "Undo Remove from Playlist" (⌘Z), replacing Android's snackbar "Cancel".
- **Sort Playlist By** permanently reorders. It is undoable ("Undo Sort Playlist"), replacing Android's "Playlist sorted" [Undo].
- Dropping songs from any view onto the table inserts them at the drop point. Dropping on the sidebar row appends them (or prepends, if "Add new songs to the beginning of playlists" is on).

## B5. Interaction summary
| Input | Song tables | Containers (artist/genre list rows, album tiles, folder rows) | Queue | Sidebar playlist |
|---|---|---|---|---|
| Click | select | select (artist/genre) / open (album tile) | select | show |
| ⌘/⇧-click | multi-select | — | multi-select | — |
| Double-click | play list from here (current song → toggle play/pause) | open folder (artist/genre already open on select) | jump to item (current → toggle) | — |
| Return | same as double-click (multi-selection → play selection) | open | jump | rename |
| Space | play/pause (global) | play/pause | play/pause | play/pause |
| ⌫ | — (playlist: remove from playlist) | — | remove from queue | delete playlist… |
| ⌘⌫ | Move to Trash… | — | Move to Trash… | delete playlist… |
| Drag out | to playlist row, queue, Finder | to playlist row, queue | reorder | — |

Drag payload: a custom `Transferable` carrying `[Track.ID]` (UTType `local.simplemusicplayer.tracks`) plus a `fileURL` representation for Finder. Containers resolve to their songs at drop time.

## B6. Context menus (exact items and order)
Add to Playlist ▸ submenu: "New Playlist…" (creates a playlist from these songs, B14), a divider, then all playlists alphabetically.

| Entity | Items |
|---|---|
| **Song** (Songs, Artist, Album, Genre detail) | Play · Play Next · Add to Queue · Add to Playlist ▸ · — · Get Info ⌘I · Show in Folders · Show in Finder ⇧⌘R · — · Move to Trash… ⌘⌫ |
| **Song in Folders view** | same, without "Show in Folders" |
| **Song in playlist** | Play · Play Next · Add to Queue · Add to Playlist ▸ · — · Get Info · Show in Folders · Show in Finder · — · Remove from Playlist ⌫ · Move to Trash… |
| **Queue item** | Play · — · Add to Playlist ▸ · Get Info · Show in Folders · Show in Finder · — · Remove from Queue ⌫ · Move to Trash… |
| **Current song** (right-click player-bar artwork/title) | Go to Current Song ⌘L · Add to Playlist ▸ · Get Info · Show in Folders · Show in Finder · — · Move to Trash… |
| **Album** (tile, header `…`) | Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸ · — · Edit Album Info… |
| **Artist** | Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸ · — · Rename Artist… |
| **Genre** | Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸ · — · Rename Genre… |
| **Folder** | Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸ · — · Show in Finder · — · Exclude from Library |
| **Library root folder** | Play · Shuffle · Play Next · Add to Queue · Add to Playlist ▸ · — · Show in Finder · Rescan Folder · — · Remove from Library… |
| **Playlist** (sidebar) | Play · Shuffle · Play Next · Add to Queue · — · Rename · Export Playlist… · — · Delete Playlist… |

- With multiple selected songs, every item applies to all of them. "Get Info" is disabled for more than one song in v1 (batch edit is P2).
- "Share…" (Android "Send") is P2.
- "Exclude from Library" adds the folder to Excluded Folders immediately. It is undoable ("Undo Exclude Folder").

## B7. Player bar
- 64 pt tall, full window width, `.background(.bar)`, with a 1 px top `Divider`.
- Three zones in an `HStack`. The left and right zones are `maxWidth: .infinity` (min 220) so the centre stays visually centred. The centre zone is clamped to 360–560 pt. Horizontal padding is 12 pt.

**Left zone** (leading-aligned):
- Artwork: 44×44, 6 pt radius, 0.5 pt `separator` stroke.
- 10 pt gap, then two text lines:
  - Title: `.headline` (13 semibold), 1 line, tail truncation.
  - Subtitle: "Artist — Album", `.subheadline .secondary`, 1 line. Without an album it is just "Artist". Without an artist it is "Unknown Artist".
- Clicking the artwork or title triggers **Go to Current Song** (⌘L, B16). Right-click shows the Current song menu (B6). Hovering the title shows the full title and artist as a tooltip.

**Centre zone** (two rows, 6 pt apart):
1. Transport, centred, 18 pt spacing, borderless buttons:
   - Shuffle: `shuffle` 13 pt, 28×28. Accent when on, `.secondary` when off.
   - Previous: `backward.fill` 15 pt, 28×28.
   - Play/Pause: `play.fill` / `pause.fill` 20 pt, 36×36, `.contentTransition(.symbolEffect(.replace))`.
   - Next: `forward.fill` 15 pt, 28×28.
   - Repeat: `repeat` (secondary when off, accent for All), `repeat.1` (accent) for One, `arrow.right.to.line` (accent) for Stop After Current Song.
     - Click cycles **Off → All → One → Off**. "Stop After Current Song" is only set from the button's right-click menu or Controls › Repeat. Clicking while in that mode returns to Off.
     - This UI cycle intentionally differs from `RepeatMode.next`, so call `setRepeatMode(_:)` explicitly.
   - Previous follows Android: restart the song if more than 15 s in, otherwise go to the previous song. **Press-and-hold** Previous/Next seeks ∓/±10 s every 400 ms (P1).
2. Seek row:
   - Elapsed time: `.subheadline .monospacedDigit .secondary`, 44 pt, trailing-aligned.
   - `Slider`, `.controlSize(.small)`, fills the width.
   - Total time: 44 pt, leading-aligned. **Clicking it toggles total ⇄ remaining ("-2:31")**, persisted. Default is total, matching Android.
   - While dragging, the elapsed label follows the thumb and the seek is committed on release (`onEditingChanged`). Clicking the track jumps there.

**Right zone** (trailing-aligned, 14 pt spacing):
1. **Speed** button: text "1.00×" (`.subheadline .monospacedDigit`), borderless, capsule hover background. `.secondary` at 1.00, accent otherwise. Click opens the Speed popover (B11).
2. **Sleep timer** chip, only while a timer runs: `timer` + "12:34" (`.monospacedDigit`, accent). Click opens the Sleep Timer popover (B10).
3. **Queue** toggle (`list.bullet`) and **Lyrics** toggle (`quote.bubble`):
   - accent when the inspector is open on that tab;
   - clicking the active one closes the inspector;
   - clicking the other switches tab (and opens the inspector).
4. **Volume**:
   - Speaker button: `speaker.fill` at 0, `speaker.wave.1.fill` under 33%, `speaker.wave.2.fill` under 66%, `speaker.wave.3.fill` otherwise, `speaker.slash.fill` when muted. Clicking it toggles mute.
   - `Slider` 90 pt wide, `.controlSize(.small)`, range 0–1.
   - This is **app volume** (`setVolume`), persisted, not system volume.

**States**
| State | Left zone | Centre | Right |
|---|---|---|---|
| Nothing loaded (empty queue) | placeholder artwork; "Not Playing" (`.secondary`); no subtitle | all transport disabled; slider disabled at 0; times "0:00" | speed disabled; toggles enabled |
| Playing | artwork, title, subtitle | `pause.fill` | — |
| Paused | same | `play.fill` | — |
| Error / missing file | subtitle replaced by `exclamationmark.triangle.fill` + error text in `Color.red` (e.g. "File not found") | play shows `play.fill`; controls stay enabled so the user can skip | — |

## B8. Inspector (Queue / Lyrics)
- At the top of the inspector content there is a segmented `Picker` ("Queue" | "Lyrics"), full width, 12 pt padding, `.labelsHidden()`.
- View › Show Queue (⌥⌘U) and Show Lyrics (⌥⌘L) open the inspector on that tab, or close it if that tab is already showing.

### B8.1 Queue
- **Header row**:
  - "Play Queue" (`.headline`);
  - below it, "128 songs · 7 hr 3 min" (`.subheadline .secondary`);
  - a trailing `…` menu: "Save as Playlist…" and "Clear Queue". Both are disabled when the queue is empty.
- **List** (`List(selection:)` multi-select), in the **active** order (shuffled order when shuffle is on). Rows are 44 pt:
  - artwork 32 pt, 4 pt radius (hidden if "Show artwork in song lists" is off);
  - title (`.body`, 1 line);
  - "Artist · 3:25" (`.subheadline .secondary`).
- **Current item**:
  - row background `Color.accentColor.opacity(0.12)`, 6 pt radius;
  - title `.semibold`;
  - the artwork gets a 35% black overlay with a white `speaker.wave.2.fill` (playing) or `speaker.fill` (paused). This is the only animated, overlaid row.
- Double-click or Return on a row jumps to it (`skip(to:)`) and plays. On the current row it toggles play/pause.
- **Reorder** with `.onMove` (multi-row). **Drop** songs from anywhere with `.dropDestination` / `onInsert` at the drop index.
- **Remove**: ⌫, the context menu, or a trackpad **swipe** (trailing swipe action "Remove", destructive, `minus.circle`). All are undoable ("Undo Remove from Queue", via `removeFromQueue` → `restoreQueueItems`).
- **Clear Queue** has no confirmation. It is undoable ("Undo Clear Queue").
- **Auto-follow**:
  - When the current item changes, scroll it into view at about 25% from the top (animated).
  - Skip this if the user has scrolled the list within the last 3 s.
  - When the inspector opens, jump (no animation) to the current item.
- Empty: `ContentUnavailableView("Queue Is Empty", systemImage: "list.bullet", description: "Double-click a song, or use Play Next or Add to Queue.")`.

### B8.2 Lyrics
- **Header**: current song title (`.headline`, 1 line) and a trailing `…` menu: "Edit Lyrics…" (opens Get Info on the Lyrics tab), "Copy Lyrics".
- **Synced (LRC)**:
  - `ScrollView` + `LazyVStack(alignment: .leading, spacing: 10)` with 16 pt padding. Lines use `.title2 .semibold` (17 pt), leading-aligned.
  - The current line is `.primary`, on a 6 pt-radius `Color.accentColor.opacity(0.15)` rounded rect. Other lines are `.secondary`.
  - Auto-scroll puts the current line at about 40% from the top (animated 0.3 s; a jump under Reduce Motion). It pauses while the user scrolls and for 3 s after.
  - **Click a line to seek** to its time (pointer cursor plus a hover background).
  - Right-click: "Copy Line", "Copy Lyrics".
  - Word-level highlight is P2.
  - **Strip LRC metadata tags** (`[ar:] [ti:] [al:] [by:] [length:] [offset:] [re:] [ve:]`) from display. Android shows them, which is a bug.
- **Plain**: the same scroll container, `.title3` (15 pt) regular, `.textSelection(.enabled)`. No highlight. Scrolls to the top on track change.
- **States**:
  - no current song: `ContentUnavailableView("Not Playing", systemImage: "quote.bubble")`;
  - no lyrics: `ContentUnavailableView("No Lyrics", systemImage: "quote.bubble", description: "This song doesn’t have lyrics.")` with a button "Add Lyrics…" (Get Info › Lyrics);
  - error: message + "Try Again".

## B9. Equalizer window (P1)
- `Window("Equalizer", id: "equalizer")` with `.windowResizability(.contentSize)`. Content is about 600×320.
- Opened from Window › Equalizer and Controls › Equalizer… (⌥⌘E).
- Bound to `EqualizerSettings`: 10 bands at 32/64/125/250/500/1K/2K/4K/8K/16K Hz, ±12 dB, preamp, `isEnabled`. Changes apply live via `setEqualizer`. There is no Apply button.
- **Top row**:
  - `Toggle("On")` (checkbox) on the leading side. This maps to Android "App equalizer" vs "None". The "System equalizer" option is dropped.
  - A `Picker("Preset")` popup on the trailing side. Options: Manual, Flat, Acoustic, Bass Booster, Bass Reducer, Classical, Dance, Electronic, Hip-Hop, Jazz, Pop, Rock, Spoken Word, Treble Booster, Vocal Booster. "Manual" is shown automatically when the gains match no preset. "Flat" serves as reset.
- **Sliders**: 11 vertical sliders.
  - "Preamp" first, then a vertical divider, then the 10 bands.
  - Each column has the value on top ("+3 dB", `.caption .monospacedDigit .secondary`), a 150 pt slider, and the frequency label below ("32", "64", …, "1K", …, "16K", `.caption .secondary`).
  - A left-hand scale shows "+12 dB", "0 dB", "−12 dB".
  - **Moving any slider turns the equalizer On** (Music.app behaviour). Double-clicking a slider resets it to 0 dB.
- **Balance row** under the bands: "Balance" + `Slider` −1…1 with "L" and "R" end labels. It snaps to centre within ±0.03, and double-click centres it. Maps to Android "Sound balance" / `setBalance`.

## B10. Sleep timer
- **Controls › Sleep Timer ▸**: "Off" (checkmark when inactive) · — · "15 Minutes" · "30 Minutes" · "45 Minutes" · "1 Hour" · "2 Hours" · — · "Custom…". The active preset is checkmarked.
- **Custom… sheet** (title "Sleep Timer"):
  - text "Stop playback after:";
  - hours field + `Stepper` (0–23) and minutes field + `Stepper` (0–59), labelled "hr" / "min", default 0 hr 30 min (Android default);
  - buttons "Cancel" / "Start" (default; disabled at 0:00).
- **Behaviour** (Android parity): the countdown runs only while playing and **pauses playback** at zero, then the timer turns off.
- **Player-bar chip popover**:
  - "Playback stops in" (`.subheadline .secondary`);
  - remaining time "12:34" (`.title .monospacedDigit`);
  - buttons "Turn Off" and "Change…" (opens the Custom sheet).

## B11. Playback speed
- **Popover** from the player-bar speed button, 260 pt wide:
  - title "Playback Speed" (`.headline`);
  - current value "1.25×" (`.title2 .monospacedDigit`, centred);
  - a row of `[−]` `Slider(0.25…2.0, step 0.05)` `[+]`; the ± buttons step 0.05 and auto-repeat on hold;
  - below the slider, the end labels "0.25×" and "2.00×" (`.caption .secondary`);
  - a "Reset" button, disabled at 1.00.
  - Changes apply live (`setRate`). Pitch is preserved.
- **Controls › Playback Speed ▸**: "0.5×" · "0.75×" · "Normal" · "1.25×" · "1.5×" · "2×" · — · "Custom…" (opens the popover). The current value is checkmarked.
- Display format is `%.2f×` with the multiplication sign.

## B12. Settings window
`Settings { TabView }`, standard toolbar-style tabs, 520 pt wide, `Form` with `.formStyle(.grouped)`.

**General** (`gearshape`)
| Section | Control | Default | Android source |
|---|---|---|---|
| Display | Toggle "Show artwork in song lists" | on | "Show covers" |
| Display | Toggle "Show file names instead of song titles" | off | "Display song file name instead of title" |
| Playback | Toggle "Pause when headphones are disconnected" | on | "Pause on audio output device disconnect" (`pausesWhenHeadphonesDisconnect`) |
| Playlists | Toggle "Add new songs to the beginning of playlists" | off | "Insert new songs at the beginning of the playlist" |
| Playlists | Toggle "Warn before adding duplicate songs" | on | "Check playlist for duplicates before adding new songs" |

**Library** (`music.note.house`)
| Section | Control | Notes |
|---|---|---|
| Music Folders | List of folders (folder icon, display path, "N songs", yellow warning icon + tooltip "Folder not found" if inaccessible) + `+` / `−` buttons beneath (bordered, small) | `+` opens an `NSOpenPanel` (directories, starting at ~/Music); stored as security-scoped bookmarks |
| Music Folders | Button "Rescan Library", with caption "Changes in your music folders are detected automatically. Rescan if something looks out of date." | Android "Rescan media storage" |
| Excluded Folders | List of paths + `+` / `−`; empty text "Folders excluded from scanning will appear here." | Android "Excluded folders" |
| Filtering | "Ignore songs shorter than" `[10]` "seconds" (field + Stepper 0–120) | Android "Exclude songs from scanning" |
| Missing Files | "12 songs can’t be found." + button "Review…" (hidden when 0) | Android missing-files banner |

Dropped (Android-only): Language, swipe gesture, notification and lock-screen cover options, themes, auto night mode, cover shape, configure menu, system-interaction toggles (except headphones), headset/Bluetooth options, media-player engine choice, keep notification, confirm-delete toggle, error reporting. P2: Skip silence, allowed file extensions.

## B13. Get Info (tag editor + file info)
- A **sheet** on the main window, 540 pt wide, opened with ⌘I, the context menu, or Edit Lyrics….
- At the top: 48 pt artwork + title + "Artist — Album" for orientation. Below it a segmented `Picker`: **Details · Artwork · Lyrics · File**.
- Footer: "Cancel" and "OK" (default; ⌘Return also saves while a multi-line editor has focus). While saving: a small `ProgressView` + "Saving…", with OK disabled.

**Details tab** (`Form`, labels trailing-aligned in a 110 pt column):
| Field | Control | Notes |
|---|---|---|
| Title | TextField | placeholder = file name |
| Artist | TextField + `.textInputSuggestions` (library artists) | |
| Album | TextField + suggestions (albums) | |
| Album Artist | TextField + suggestions (artists) | |
| Genre | TextField, comma-separated ("Rock, Indie"), suggestions for the last token | multi-genre like Android chips; token field P2 |
| Track / Disc | two 56 pt number fields on one row: "Track" `[ 3 ]` "Disc" `[ 1 ]` | digits only, empty clears |
| Comment | TextEditor, 3 lines | |

**Artwork tab**:
- 240×240 image well (8 pt radius) showing the artwork or the placeholder. It accepts drag-and-drop of an image file and ⌘V paste.
- Buttons "Choose Image…" (`NSOpenPanel`, image types) and "Remove Artwork". These map to Android "Pick from gallery" / "Remove cover".

**Lyrics tab**:
- TextEditor, about 280 pt tall, body font, placeholder "Lyrics".
- Caption: "Plain text or synced LRC ([mm:ss.xx] per line)."

**File tab** (read-only, except File Name in P1):
- File Name (TextField without extension, with the ".mp3" suffix as a label; P1)
- Location (path, middle truncation) + a `arrow.right.circle` "Show in Finder" button
- Kind ("MPEG audio", "Apple Lossless", …)
- Duration
- Size
- Bit Rate ("320 kbps")
- Sample Rate ("44.1 kHz")
- Channels
- Date Added
- Date Modified

**Errors**: an alert titled "Couldn’t Save Changes" whose message is one of:
- "This file format doesn’t support editing tags."
- "A file with this name already exists."
- "You don’t have permission to change this file."

These map to the Android editor errors.

**Edit Album Info…** (sheet, 380 pt):
- "Album" and "Album Artist" (with suggestions).
- Buttons "Cancel" / "Save".
- Determinate progress "Updating 12 songs…" (Android "Renaming(%1$d/%2$d)…").

**Rename Artist… / Rename Genre…** (sheet, 340 pt):
- Title "Rename Artist" or "Rename Genre", a prefilled TextField, buttons "Cancel" / "Rename" (disabled when empty or unchanged).
- Same progress as Edit Album Info.
- Inline red errors: "An artist with this name already exists." / "A genre with this name already exists."

## B14. Playlists, confirmations, other sheets
- **New Playlist** (⌘N, the sidebar `+`): creates "Untitled Playlist" (made unique with " 2", " 3", …), selects it, and starts inline rename. **New Playlist from Selection** (⇧⌘N) and "Add to Playlist ▸ New Playlist…" do the same, with the songs added. There is no create dialog; the Android dialog is replaced by Mac-native inline naming.
- **Rename validation** (inline):
  - empty → revert to the old name;
  - duplicate → alert "A playlist named “X” already exists." [OK], then return to editing;
  - over 255 bytes → alert "That name is too long." [OK].
- **Choose playlist** is replaced by the "Add to Playlist ▸" submenu and by drag-to-sidebar. There is no sheet.
- **Duplicates alert** (when "Warn before adding duplicate songs" is on): `NSAlert`-style.
  - Title: "Some songs are already in “Chill”."
  - Informative text: up to 5 titles, one per line, + "and 3 more".
  - Buttons: "Add Anyway" (default), "Skip Duplicates" (only if some are new), "Cancel".
  - Suppression checkbox "Don’t warn me again", which turns the setting off.
- **Delete playlist**:
  - Alert "Delete the playlist “Chill”?" with informative text "The songs stay in your library."
  - Buttons "Delete" (destructive) / "Cancel".
  - For several: "Delete 3 playlists?"
- **Move to Trash** (songs):
  - Alert "Move “Song Title” to the Trash?" or "Move 3 songs to the Trash?"
  - Informative text: "The files will be removed from your library and moved to the Trash."
  - Buttons "Move to Trash" (destructive) / "Cancel".
  - On failure: alert "Couldn’t move “X” to the Trash." + reason. Android "Can not delete song: %1$s".
- **No confirmation, undo instead**: Remove from Playlist, Remove from Queue, Clear Queue, Exclude from Library, Sort Playlist.
- **Missing Files sheet** (560×420):
  - title "Missing Files";
  - text "These songs are in your library, but their files can’t be found. They may have been moved, renamed, or be on a disconnected drive.";
  - a Table (Title, Location);
  - buttons "Close" and "Remove from Library…", which confirms with "Remove 12 songs from your library?" / "This can’t be undone." [Remove (destructive) / Cancel].
- **Import Playlist…** (`NSOpenPanel`, .m3u/.m3u8):
  - On a name conflict: alert "A playlist named “X” already exists." with buttons "Replace", "Keep Both" (default; appends " 2"), "Cancel".
  - On partial success: alert "Playlist Imported" / "3 songs in the playlist weren’t found in your library." [OK].
  - Afterwards the imported playlist is selected.
- **Export Playlist…** (`NSSavePanel`, default name "Chill.m3u8", UTF-8 extended M3U). No success alert; Finder shows the file.

## B15. Empty, loading and error states (`ContentUnavailableView`)
| Where | Title | Description | Action |
|---|---|---|---|
| Any library view, no music folders | "Add Your Music" | "Choose a folder that contains music to build your library." | "Add Folder…" |
| Songs, folders added but nothing found | "No Songs" | "No songs were found in your music folders." | "Rescan" |
| Artists / Albums / Genres empty | "No Artists" / "No Albums" / "No Genres" | "They appear here once your songs have artist / album / genre tags." | — |
| Folder empty | "No Songs in This Folder" | — | — |
| Artist/genre detail empty | "No Songs" | — | — |
| Playlist empty | "Playlist Is Empty" | "Drag songs here, or use Add to Playlist in any song’s menu." | — |
| Any search, no hits | system `ContentUnavailableView.search(text:)` | — | — |
| Queue / Lyrics | see B8 | | |
| First scan in progress, nothing loaded yet | `ProgressView("Scanning Library…")` centred; rows stream in as found | | |
| Load error | "Couldn’t Load Library" (`exclamationmark.triangle`) | error message | "Try Again" |

## B16. Menu bar
| Menu | Items (shortcut) |
|---|---|
| **Simple Music Player** | About Simple Music Player · — · Settings… (⌘,) · — · Services · — · Hide (⌘H) · Hide Others (⌥⌘H) · Show All · — · Quit (⌘Q) |
| **File** | New Playlist (⌘N) · New Playlist from Selection (⇧⌘N) · — · Add Folder to Library… (⌘O) · Import Playlist… (⇧⌘O) · Export Playlist… · — · Get Info (⌘I) · Show in Finder (⇧⌘R) · Show in Folders · — · Rescan Library · — · Close Window (⌘W) |
| **Edit** | Undo ‹action› (⌘Z) · Redo (⇧⌘Z) · — · Cut · Copy · Paste (standard; text fields) · Delete (⌫, titled contextually "Remove from Playlist" / "Remove from Queue") · Move to Trash (⌘⌫) · Select All (⌘A) · — · Find (⌘F) |
| **View** | Songs (⌘1) · Artists (⌘2) · Albums (⌘3) · Genres (⌘4) · Folders (⌘5) · — · Show Queue (⌥⌘U) · Show Lyrics (⌥⌘L) · — · Sort By ▸ (options of the current view + Ascending/Descending) · Show Artwork in Song Lists (toggle) · — · Show/Hide Sidebar (⌃⌘S) · Enter Full Screen (⌃⌘F) |
| **Controls** | Play / Pause (Space) · Next (⌘→) · Previous (⌘←) · Skip Forward 10 Seconds (⌥⌘→) · Skip Back 10 Seconds (⌥⌘←) · — · Increase Volume (⌘↑) · Decrease Volume (⌘↓) · Mute (⌥⌘↓) · — · Shuffle (toggle, checkmark) · Repeat ▸ Off / All / One / Stop After Current Song (radio) · Playback Speed ▸ (B11) · Sleep Timer ▸ (B10) · — · Go to Current Song (⌘L) · Equalizer… (⌥⌘E) |
| **Window** | Minimize (⌘M) · Zoom · — · Simple Music Player (⌘0) · Equalizer · — · Bring All to Front |
| **Help** | standard search field only (no help book) |

- **Volume steps**: ⌘↑ / ⌘↓ change volume by 0.1.
- **Go to Current Song** (⌘L): select the sidebar item the queue was started from (Songs / album / playlist / folder…) if it still exists, otherwise Songs. Clear that view's search if the song is filtered out. Scroll the row into view and select it (Android "scroll to current" + highlight flash).
- **Space / ⌘← / ⌘→ engineering note**: menu key equivalents fire before the first responder sees the key. Route these three through a check that does nothing (passes the event on) when the key window's first responder is a text input (`NSText`/field editor). Otherwise typing a space or moving the caret in the search field or Get Info would trigger playback commands.
- **Dock menu** (P1): current song title (disabled) · Play/Pause · Next · Previous.

## B17. Now Playing and media keys
- `MPNowPlayingInfoCenter`:
  - fields: title, artist, album title, artwork (`MPMediaItemArtwork` from a ≥ 600 px decoded cover), playback duration, elapsed time, playback rate (0 when paused), default rate, `playbackState`;
  - update on track change, play/pause, seek, and rate change, **not** every tick.
- `MPRemoteCommandCenter`, enabled commands:
  - `play`, `pause`, `togglePlayPause`;
  - `nextTrack`, `previousTrack` (with the 15 s restart rule);
  - `changePlaybackPosition` (Control Center scrubber);
  - `changeRepeatMode`, `changeShuffleMode` (reflect state);
  - `changePlaybackRate` (supported rates [0.5, 0.75, 1, 1.25, 1.5, 2]).
- **Disable** `skipForward` / `skipBackward`. Otherwise macOS shows ±15 s buttons instead of next/previous.
- Hardware media keys (F7–F9), AirPods/headset buttons, and the Control Center / Lock Screen widget all route through the command center. No extra key-tap code is needed.

## B18. Visual tokens
**Appearance**: follow the system light/dark setting. There is no theme picker.

**Accent colour**: asset-catalog `AccentColor`.
- Light **#673AB7**: the Android brand primary, Material Deep Purple 500, about 7.3:1 on white.
- Dark **#9575CD**: Deep Purple 300, about 4.5:1 on a #1E1E1E background.
- macOS uses this only when the user's system accent is "Multicolor"; otherwise the user's accent wins, which is correct Mac behaviour.
- It drives selection, toggles, sliders, active shuffle/repeat, now-playing indicators, and the lyrics highlight.
- Android's teal secondary accent is not carried over.

**Colours**: system semantic colours only.
| Role | Colour |
|---|---|
| Text | `.primary` / `.secondary` / `.tertiary` |
| Errors | `Color.red` |
| Warnings | `Color.yellow` (missing files) |
| Bars | `.bar` material |
| Sidebar | sidebar material (automatic) |
| Content | default Table/List backgrounds |
| Now-playing background (queue only) | `Color.accentColor.opacity(0.12)` |

**Typography** (SF Pro, macOS text styles):
| Use | Style (pt) |
|---|---|
| Table / list primary text | `.body` (13) |
| Secondary lines, times, counts | `.subheadline` (11), `.monospacedDigit()` for times |
| Player title / inspector headers | `.headline` (13 semibold) |
| Detail header title | `.title` (22) bold |
| Detail header metadata | `.callout` (12) secondary |
| Section titles ("Albums", "Songs") | `.title3` (15) semibold |
| Synced lyrics | `.title2` (17) semibold |
| Plain lyrics | `.title3` (15) regular |
| EQ labels | `.caption` (10) |

**Spacing**: 4 pt grid. Paddings are 8 / 12 / 16 / 20 (20 for content headers and the grid).

**Sizes and radii**
| Element | Size | Corner radius |
|---|---|---|
| Table row | 24 pt (artwork off) / 30 pt (artwork on) | — |
| Table thumbnail | 24 pt | 4 |
| Artist/genre list row | 36 pt | — |
| Queue row / artwork | 44 pt / 32 pt | 4 |
| Player-bar artwork | 44 pt | 6 |
| Album tile artwork | 160–220 pt | 8 |
| Artist album strip | 110 pt | 6 |
| Album detail header artwork | 180 pt | 8 + shadow (radius 4, y 2, black 15%) |
| Get Info artwork well | 240 pt | 8 |

- Every artwork gets a 0.5 pt `Color.primary.opacity(0.08)` stroke so white covers don't dissolve into the background.
- Android's 35%-radius "squircle" / circle cover shapes are dropped in favour of subtle Mac radii.

**Placeholder artwork**: `Rectangle().fill(.quaternary)` with a centred `music.note` at 40% of the side in `.secondary`, clipped to the same radius. It is deliberately neutral (Android uses a solid accent square). Accent-coloured squares tile badly in a grid.

**Motion**:
- system defaults only;
- `.symbolEffect(.replace)` for play/pause;
- inspector and sidebar use standard transitions;
- the lyrics auto-scroll is the only custom animation (0.3 s easeInOut, disabled under Reduce Motion).
- No springs, no parallax, no blur effects in rows.

## B19. SF Symbols mapping
| Android drawable / action | SF Symbol |
|---|---|
| `ic_library_music` (Songs) | `music.note` |
| `ic_account_music` (Artists) | `music.mic` |
| `ic_album` (Albums) | `square.stack` |
| `ic_genres` (Genres) | `guitars` |
| `ic_folder` / `ic_folder_open` | `folder` / `folder.fill` |
| `ic_storage` / `ic_storage_volume` (library root) | `externaldrive` |
| `ic_playlist_play` (Playlists) | `music.note.list` |
| `ic_settings` | `gearshape` |
| `ic_info` (About) | `info.circle` |
| `ic_play` / `ic_pause` | `play.fill` / `pause.fill` |
| `ic_skip_previous` / `ic_skip_next` | `backward.fill` / `forward.fill` |
| `ic_rewind` / `ic_fast_forward` (±10 s) | `gobackward.10` / `goforward.10` |
| `ic_shuffle` / `ic_shuffle_disabled` | `shuffle` (accent / `.secondary`) |
| `ic_repeat` / `ic_repeat_once` / `ic_repeat_off` / `ic_play_once` | `repeat` (accent) / `repeat.1` / `repeat` (`.secondary`) / `arrow.right.to.line` |
| `ic_play_next` | `text.line.first.and.arrowtriangle.forward` |
| `ic_add_to_queue` | `text.line.last.and.arrowtriangle.forward` |
| `ic_playlist_plus` (Add to Playlist / Save as Playlist) | `text.badge.plus` |
| `ic_playlist_remove` (Remove from Playlist) | `text.badge.minus` |
| `ic_remove_from_queue` | `minus.circle` |
| `ic_clear_all` (Clear Queue) | `xmark.bin` |
| `ic_circle_edit_outline` (Get Info) | `info.circle` |
| `ic_rename_box` / `ic_playlist_edit` (Rename) | `pencil` |
| `ic_show_in_folders` (Show in Folders) | `folder` |
| — (Show in Finder) | `arrow.right.circle` |
| `ic_share_variant` (Share, P2) | `square.and.arrow.up` |
| `ic_delete_outline` (Move to Trash) | `trash` |
| `ic_visibility_off` (Exclude from Library) | `eye.slash` |
| `ic_timer` (Sleep Timer) | `timer` |
| `ic_equalizer` | `slider.vertical.3` |
| `ic_lyrics` | `quote.bubble` |
| `ic_play_queue` | `list.bullet` |
| `ic_magnify` (Search) | `magnifyingglass` (provided by `.searchable`) |
| `ic_sort` | `arrow.up.arrow.down` |
| `ic_dots_vertical` (overflow) | `ellipsis.circle` |
| `ic_volume_up` / `ic_volume_off` | `speaker.wave.{1,2,3}.fill` / `speaker.slash.fill` |
| `ic_minus_circle` / `ic_plus_circle` (speed ±) | `minus` / `plus` |
| `ic_select_all` | `checkmark.circle` |
| `ic_drag_handle` | none (rows drag directly) |
| `ic_music_placeholder` / `ic_album_placeholder` | `music.note` on `.quaternary` fill |
| `ic_photo_library` (Choose Image) | `photo.on.rectangle` |
| `ic_alert` / corruption hint | `exclamationmark.triangle.fill` |
| "Import playlist" / "Save as .m3u file" (no dedicated icons on Android) | `square.and.arrow.down` / `square.and.arrow.up` |
| now playing (rows) | `speaker.wave.2.fill` / `speaker.fill` |
| `ic_cut` / `ic_copy` / `ic_paste`, `ic_folder_plus_outline`, `ic_folder_up` | dropped (no in-app file management) |

## B20. Performance-conscious design notes
- **Tables for big lists**: Songs and every song list use `Table`, which is NSTableView-backed and reuses cells. It handles 10k–50k rows if cells stay cheap.
  - Row models are small `Sendable` structs with stable `Int64` IDs and pre-formatted strings (duration text, size text).
  - Sort keys are precomputed (case-folded, `localizedStandardCompare`-ready) and kept on the row model. Re-sort only when the sort descriptor or data changes, never in `body`.
- **Cell budget**:
  - no `GeometryReader`, no per-row `.onHover`, no shadows, materials or `AnyView`;
  - no per-row `AsyncImage`;
  - the now-playing check is a cheap `trackID == currentTrackID` comparison against a single observed value.
- **Artwork pipeline**:
  - one shared thumbnail cache (`NSCache`) keyed by cover identity (album + `coverModifyTime` / content hash), so one album means one thumbnail;
  - decode off the main thread with ImageIO `CGImageSourceCreateThumbnailAtIndex` at 2× display size (48 px for tables, 64 px for queue, 88 px for the player bar, 440 px for grid tiles, 360 px for the album header);
  - the `ArtworkView` requests on appear and cancels on disappear, showing the placeholder until loaded, with no fade animation in tables.
- **Observation granularity**: playback position (updated about 4×/s) lives in its own `@Observable` (e.g. `PlaybackClock`) read only by the seek row, the lyrics view, and the sleep-timer chip.
  - The current track ID and `isPlaying` live in a separate small observable.
  - Library data lives in the store. Position ticks must never invalidate tables, the grid, or the sidebar.
- **Search** is debounced (150 ms) and executed in the library actor (or via SQL `LIKE` in GRDB). Results are diffed by ID so selection is preserved.
- **Queue** is a lazy `List`; with up to `PlayQueue.maxItems` = 100,000 it relies on ID-based diffing. Auto-scroll uses `ScrollViewReader.scrollTo(id)`.
- **Lyrics**: parse once per track. The current line comes from a binary search over timestamps on each clock tick, and the view updates only when the index changes.
- **Grid**: `LazyVGrid` with fixed tile metrics (no per-tile `GeometryReader`). Thumbnails are downsampled.
- **Launch**: render from the persisted library immediately. Scanning runs in the background, with progress shown only in the sidebar status row.

## B21. Prioritized scope
Principle: ship a calm, complete core first. Every P0 item has a direct Android counterpart.

**P0 — v1 must**
1. Window shell: sidebar (Library + Playlists), NavigationStack content, inspector, player bar. State restoration.
2. Songs table (columns, header sort, column customisation, search, multi-select, double-click/Return play, now-playing and broken-file indicators).
3. Albums grid + Album detail. Artists and Genres master–detail. Folders browsing (roots, drill-down, title-menu path).
4. Playlists: New (⌘N, inline name), rename, delete, add via submenu and drag-to-sidebar, remove (⌫ + undo), drag reorder, Play/Shuffle header.
5. Song / album / artist / genre / folder / playlist / queue context menus (B6) except P1/P2 items.
6. Player bar, complete: transport, 4 repeat modes, shuffle, seek, total/remaining toggle, volume + mute, speed popover, error state.
7. Queue inspector: highlight, jump, reorder, drop-insert, remove + undo, clear + undo, Save as Playlist, auto-follow.
8. Lyrics inspector: plain + synced (line level), click-to-seek, auto-scroll, metadata stripping, empty states.
9. Menu bar commands and shortcuts (B16), including responder-aware Space/⌘←/⌘→. Now Playing + media keys (B17).
10. Settings: General + Library (music folders, rescan, excluded folders, minimum duration).
11. Get Info: Details, Artwork, Lyrics editing. File tab read-only.
12. Sleep timer (menu presets, custom sheet, bar chip).
13. Move to Trash with confirmation. All empty/loading/error states (B15).

**P1 — next**
1. Equalizer window (10-band + preamp + presets + balance).
2. Missing Files sheet and sidebar status row.
3. Import / Export M3U.
4. Duplicate-songs alert.
5. Edit Album Info, Rename Artist / Genre (batch tag writes with progress).
6. Show in Folders, Go to Current Song origin tracking.
7. Sort Playlist By (permanent, undoable).
8. File rename in Get Info.
9. Press-and-hold seek on prev/next.
10. Album artist link in album header.
11. Dock menu.

**P2 — later**
1. Share…
2. Batch Get Info for multiple songs.
3. Word-level synced lyrics.
4. Album multi-select and keyboard navigation in the grid.
5. Genre token field.
6. Skip silence.
7. Allowed-file-extensions setting.
8. Drag folders from Finder onto the sidebar to add them.
9. Get Info previous/next-song buttons.

**Explicitly not planned** (Android-only or contrary to "clean and simple"):
- drawer and title-dropdown navigation, FAB, swipe-to-close;
- colour themes, cover shape, language picker;
- notification and lock-screen options, headset/Bluetooth rules;
- media-player engine selection, configurable menus;
- in-app folder move/copy/paste/rename/delete;
- crash-report dialog, Android permission screens.
