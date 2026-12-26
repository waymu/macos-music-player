# QA coverage map

This maps every step of [`docs/QA.md`](QA.md) to the automated UI tests that cover it. Steps that automation can't
check are marked **manual + screenshot**. Those are recorded checks: a person does the step on a release candidate
and attaches a screenshot or a short note.

UI tests live in `AppUITests/`. Run one suite with `-only-testing:SimpleMusicPlayerUITests/<Suite>`, or one test
with `…/<Suite>/<test>`. On mbp2, run them through `scripts/gui-run.sh`. Every test launches a fresh app on the
fixture library (in-memory database, throwaway settings), so they pass in any order.

Suites:

- **Smoke**: `SmokeTests`
- **Stability**: `StabilityTests`
- **Tour**: `QATourTests` (screenshots)
- **Coverage suites:**
  - `CoverageLibraryTests`, `CoveragePlaybackTests`, `CoverageLoopsTests`
  - `CoveragePlaylistsTests`, `CoverageShellTests`
  - Pending for v1.0.1 (not in the v1.0.0 gate set): `AccessibilityAuditTests`, `CoveragePersistenceTests`,
    `CoverageTagsTests`, 5 tests listed in the rows below as "manual for v1.0.0", and two tests that flaked under a
    full run (`testCountedLoopPlaysEachRepeatWithItsPauseThenMovesOn`: 2 s states too short to poll reliably;
    `testQueueReorderByDragging`: synthesized drag timing). Their behaviour is unit-tested in PlayerCore (loop
    repeats and pauses; queue moves) and by StabilityTests' loop editor test.

## Library and navigation

| QA step | Covered by | Notes |
|---|---|---|
| 1. First launch: 25 songs, not `notes.txt`; nothing autoplays; "Not Playing", transport disabled | Smoke `testSongsListShowsFixtureLibraryWithFileNameFallback`; Shell `testMenuItemsEnabledStateFollowsPlayback` (transport disabled with nothing loaded) | The status row disappearing is visible in Tour `songs` |
| 2. Untagged files by file name, "Unknown Artist" | Smoke `testSongsListShowsFixtureLibraryWithFileNameFallback` | |
| 3. Title sort both ways; search `été`/`ete`; clearing restores | Library `testTitleColumnHeaderSortsBothWays`; Smoke `testSearchIsCaseAndDiacriticInsensitive`; Library `testSearchIgnoresCaseAndAccentsInEachSection` | |
| 4. Albums: Desert Bloom Disc 1/Disc 2 in order; Summer Mix under Various Artists | Smoke `testAlbumsGridOpensAlbumDetailInTrackOrder`; Library `testAlbumsDrillDownAndBack` | Covers: Tour `albums-grid`, `album-detail` |
| 5. Artist Glass Harbor (songs + Tidal); Cactus Flower under Jazz and Latin | Library `testArtistDetailShowsAlbumsAndOpensAnAlbum`, `testGenreDetailListsMultiGenreSongUnderEachGenre` | |
| 6. Folders: drill down, folders first, Back; no "Show in Folders" in the Folders song menu | Library `testFoldersDrillDownAndBackOneLevelAtATime`; Stability `testFoldersDrillDownAndBack`, `testContextMenus` | |

## Playback

| QA step | Covered by | Notes |
|---|---|---|
| 7. Double-click plays; bar shows title/artist/album; time advances; Play → Pause | Smoke `testDoubleClickPlaysAndSpaceToggles`; every `play(_:)` in the coverage suites waits for the title and the Pause state | Artwork: Tour `dark-player-playing` |
| 8. Space / → / ← (< 15 s previous song, > 15 s restart); Space ignored while typing | Playback `testPlayPauseNextAndPreviousFollowTheQueue`, `testPreviousAfterFifteenSecondsRestartsTheSong`; Smoke `testSearchIsCaseAndDiacriticInsensitive` (typing in search doesn't toggle) | |
| 9. Seek on release; ⌥⌘→/⌥⌘← ±10 s; total ⇄ remaining | Playback `testSeekSliderSkipKeysAndRemainingTime` | "Stays after relaunch": persistence, see step 25 note |
| 10. Gapless Mirage → Sandglass | Playback `testNextSongStartsAtTheEndWithoutStopping` (advances without stopping) | **manual + screenshot** for the audible gap/click (listening test) |
| 11. Repeat cycle, Stop After Current Song, Shuffle | Playback `testRepeatButtonCyclesAndContextMenuOffersStopAfterCurrent`, `testRepeatOneReplaysAndStopAfterCurrentStops`, `testShuffleTogglesFromButtonAndMenu` | |
| 12. Speed popover ±, Reset, menu presets; keeps playing | Playback `testSpeedPopoverStepsAndResets`; Stability `testSpeedPopoverAndSleepTimer` | Pitch preserved: **manual** (listening) |
| 13. Volume slider, ⌘↑/⌘↓, mute/unmute | Playback `testMuteButtonTogglesAndVolumeKeysWork` | |
| 14. Unplayable file is skipped with a warning | **manual + screenshot** | Needs renaming a fixture during playback; unit-tested in PlayerCore (`PlayerController` skips unplayable items) |

## Queue

| QA step | Covered by | Notes |
|---|---|---|
| 15. Queue view: title, summary, current row | Smoke `testPlayingFillsTheQueue`; Playback `testQueueRemoveUndoAndRedo` (summary counts) | Tint/glyph: Tour `queue` |
| 16. Reorder by drag; ⌫ + undo/redo; drop from Songs | Playback `testQueueReorderByDragging`, `testQueueRemoveUndoAndRedo` | Drop from Songs into the queue: **manual** |
| 17. Play Next / Add to Queue | Playback `testPlayNextAndAddToQueueFromSongMenu` | |
| 18. Save as Playlist, Clear Queue, undo | Tour (`playlistWithSongs` saves the queue as a playlist); Playback `testClearQueueAndUndo` | |

## Lyrics

| QA step | Covered by | Notes |
|---|---|---|
| 19. Synced lyrics highlight/follow; tags hidden; click seeks | Stability `testLyricsFollowPlaybackWhileSkipping`; Tour `lyrics-synced` | Click-to-seek timing: **manual + screenshot** |
| 20. Plain lyrics; "No Lyrics" + Add Lyrics… | **manual + screenshot** | Tour shows synced only |

## Loops (A-B repeat)

| QA step | Covered by | Notes |
|---|---|---|
| 21. ⌥⌘[ / ⌥⌘] create a playing loop | Loops `testMarkingALoopWithKeyboardShortcuts` | |
| 22. Plays 2, pause 2 s, then continues | Loops `testCountedLoopPlaysEachRepeatWithItsPauseThenMovesOn` | |
| 23. Forever; ⌃⌘L off/on | **manual for v1.0.0** (automated test `testForeverLoopAndTurningLoopsOffAndOn` pending, v1.0.1); loop engine forever/off/on unit-tested in PlayerCore | |
| 24. Second loop, time order, ⇧⌘→/⇧⌘←, pause between loops | Loops `testSeveralLoopsInTimeOrderAndNextPreviousLoop`; Stability `testAddingLoopsInLoopsPanel` | Pause between loops: **manual for v1.0.0** (`testPauseBetweenLoopsIsHonored` pending; pauses unit-tested in PlayerCore) |
| 25. Delete + undo; persistence across relaunch | Loops `testDeleteLoopAndUndoKeepsItsValues`; Smoke `testAddEditDeleteAndUndoALoop` | Relaunch persistence: pending the scratch-state launch argument (proposed App patch); until then **manual** |

## Playlists

| QA step | Covered by | Notes |
|---|---|---|
| 26. ⌘N + name; drag onto sidebar; Add to Playlist; duplicates alert | Smoke `testNewPlaylistIsNamedInline`; Playlists `testAddFromSongMenuAndDuplicatesAlert`, `testDragSongsOntoSidebarPlaylist` | |
| 27. Reorder, ⌫, undo | Playlists `testReorderRemoveAndUndoInPlaylist` | |
| 28. Export / import M3U | **manual + screenshot** | Save/open panels run out of process for the sandboxed app; M3U matching is unit-tested in PlayerCore |
| 29. Delete with confirmation; songs stay | Playlists `testRenameAndDeletePlaylistKeepsSongsInLibrary` | |

## Get Info and batch edits

| QA step | Covered by | Notes |
|---|---|---|
| 30. Get Info edit title/artwork/lyrics; File tab | Stability `testGetInfoSheetOnPlayingSong` (opens every tab) | Writing to disk: pending the writable-fixture entitlement (proposed patch); until then **manual + screenshot**. Tag writing is unit-tested (write → verify → swap) |
| 31. Edit Album Info, Rename Artist, Rename Genre | **manual + screenshot** | Same entitlement dependency |

## Equalizer, sleep timer, settings

| QA step | Covered by | Notes |
|---|---|---|
| 32. EQ preset, band drag → Custom + On, double-click resets, balance | Stability `testEqualizerAndSettingsWindows` (band drag/preset: **manual for v1.0.0**, `testEqualizerPresetBandAndBalance` pending) | Audible change and "survives relaunch": **manual** |
| 33. Sleep timer preset, chip popover, Change…/custom sheet, Turn Off | Shell `testCustomSleepTimerSheetStartsACountdownAndTurnOffEndsIt`, `testSleepTimerPresetFromMenuAndOffAgain` | Countdown freezing while paused and pausing at zero: unit-tested (`SleepTimer`) |
| 34. Settings: artwork toggle, minimum duration hides/restores | Shell `testSettingsGeneralFileNameToggle` (minimum duration: **manual for v1.0.0**, test pending); Smoke `testSettingsWindowShowsLibraryTab` | Artwork thumbnails off: Tour screenshot |
| 35. Missing files row + Review… | **manual + screenshot** | Excluding/including folders is covered by Shell `testExcludeFolderAndIncludeItAgain` |
| 36. Headphones disconnect pauses | **manual** | Needs hardware |

## Media keys and Now Playing

| QA step | Covered by | Notes |
|---|---|---|
| 37. Now Playing in Control Center | **manual + screenshot** | Outside the app's accessibility tree |
| 38. Media keys | **manual** | Needs hardware keys |

## Stability spot checks

| Check | Covered by |
|---|---|
| Rapid double-click / skip / seek / Loops toggling | Stability `testRapidNextPreviousAndSpace`, `testSeekingRepeatAndShuffle`; Library `testRapidSectionSwitchingStaysResponsive` |
| Minimum size with each inspector tab | Stability `testNarrowWindowWithEachInspectorTabAndSidebarToggle`, `testResizingWindowInEverySection…`; Library `testFullScreenInAndOutWithSidebarAndInspectorToggles` |
| Relaunch restores queue/position/settings | Pending the scratch-state launch argument; **manual** until then |

## Accessibility

`AccessibilityAuditTests` (pending for v1.0.1; not in the v1.0.0 gate set) runs `performAccessibilityAudit()` on:

- **Library screens:** Songs, Albums, Album detail, Artists, Genres, Folders.
- **Player and inspector:** Queue, Lyrics, Loops.
- **Windows and sheets:** Settings (both tabs), Equalizer, Get Info.

Exemptions, with their reasons, are listed in the test.
