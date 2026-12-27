import XCTest

/// Multiple queues (v1.1.0; docs/design/queues.md "Decisions"), beyond ParityTests: replaying a list, per-queue
/// resume, deleting the playing queue, the last queue, merge rules and undo, dragging to merge, Play Next on the
/// current queue, selection and search queues, a new empty queue, Show in Library for each kind of source, Go to
/// Current Song, Controls › Queues.
///
/// Playing from Songs gives the "Songs" queue (25 songs, title order); playing the album "Desert Bloom" from its
/// detail page gives the "Desert Bloom" queue (5 songs, all also in Songs).
final class CoverageQueuesTests: CoverageTestCase {
    // MARK: Creating and replaying

    /// Decision 1a: replaying a list makes its queue active again instead of creating a duplicate.
    func testReplayingAListReusesItsQueue() {
        makeSongsAndAlbumQueues()
        // Songs again, with a click and Return rather than a double-click: after an album page the Songs rows are
        // still measured tall and shrink at the first click, so a double-click's second click lands on the next row
        // (the row-height jump).
        show(.songs)
        let row = app.songRow("Boardwalk")
        waitForSettledFrame(row, "“Boardwalk”")
        row.click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        waitForLabel(element("player.title"), "Boardwalk")
        waitForQueueName("Songs")
        let list = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "2 queues").firstMatch, "still two queues")
        waitFor(list.item("Songs"), "the Songs queue")
        XCTAssertEqual(queueRows(list).filter { $0.label.hasPrefix("Songs,") }.count, 1, "no duplicate Songs queue")
    }

    /// Decision 1b: several selected rows played from the menu get a queue of their own.
    func testSelectedRowsGetAQueueOfTheirOwn() {
        play("Afterglow")
        show(.songs)
        app.songRow("Boardwalk").click()
        XCUIElement.perform(withKeyModifiers: .command) {
            self.app.songRow("Cactus Flower").click()
            self.app.songRow("Dune Sea").click()
        }
        app.songRow("Dune Sea").rightClick()
        let playItem = app.contextMenuItem("Play")
        waitFor(playItem, "Play in the song menu")
        playItem.click()
        waitForLabel(element("player.title"), "Boardwalk")
        let list = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "2 queues").firstMatch, "a second queue for the selection")
        waitFor(list.item("Songs"), "the Songs queue is kept")
    }

    /// Decision 1: playing Songs search results names the queue after the search.
    func testSearchResultsQueueIsNamedAfterTheSearch() {
        show(.songs)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("ete")
        let row = element("songs.table").item("Été Indien")
        waitFor(row, "the search result")
        waitForDisappearance(element("songs.table").item("Afterglow"), "the filtered list")
        row.doubleClick()
        waitForLabel(element("player.title"), "Été Indien")
        waitForQueueName("Search: “ete”")
    }

    // MARK: Per-queue state

    /// Decision 4: switching queues resumes where each queue was left (song and position).
    func testEachQueueResumesItsSongAndPosition() {
        play("Afterglow")
        app.buttons["player.next"].click()
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Cactus Flower")
        seek(to: 0.5)
        waitForPosition("half way into Cactus Flower") { $0 >= 10 }
        playPauseButton.click()
        waitUntil("paused") { !self.isPlaying }
        let saved = playbackPosition?.elapsed ?? 0 // read once paused
        playAlbum("Desert Bloom")
        waitForQueueName("Desert Bloom")
        menu("Controls", "Queues", "Songs")
        waitForQueueName("Songs")
        waitForLabel(element("player.title"), "Cactus Flower")
        waitForPosition("the saved position (\(saved) s)") { abs($0 - saved) <= 3 }
    }

    // MARK: Delete

    /// Decision 2a: deleting the playing queue stops playback and makes the most recent other queue active, paused.
    func testDeletingThePlayingQueueStopsAndActivatesTheMostRecentOne() {
        makeSongsAndAlbumQueues() // the album plays
        let list = showAllQueues()
        let album = list.item("Desert Bloom")
        waitFor(album, "the album's queue")
        album.click()
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        waitForDisappearance(album, "the deleted queue")
        waitUntil("playback stopped") { !self.isPlaying }
        waitForQueueName("Songs")
        app.typeKey("z", modifierFlags: .command)
        waitFor(showAllQueues().item("Desert Bloom"), "the queue after undo")
    }

    /// Decision 2b: the last queue can be emptied but not deleted.
    func testTheLastQueueIsEmptiedNotDeleted() {
        play("Afterglow")
        menu("Controls", "Queues", "Delete Queue")
        waitUntil("playback stopped") { !self.isPlaying }
        waitFor(mainWindow.staticTexts["Queue Is Empty"], "the remaining, emptied queue")
        _ = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "1 queue").firstMatch, "one queue left")
    }

    // MARK: Merge

    /// Decision 3a: the first-selected queue is the target; songs it already has are skipped; the other queue goes.
    /// Undo brings both back as they were.
    func testMergeSkipsSongsAlreadyInTheTargetAndUndoes() {
        makeSongsAndAlbumQueues()
        let list = showAllQueues()
        let album = list.item("Desert Bloom")
        let songs = list.item("Songs")
        waitFor(album, "the album's queue")
        album.click()
        XCUIElement.perform(withKeyModifiers: .command) { songs.click() }
        songs.rightClick()
        let merge = app.menuItems["Merge Queues"]
        waitFor(merge, "Merge Queues")
        merge.click()
        waitForDisappearance(songs, "the merged-away Songs queue")
        // Desert Bloom (5 songs) + the 20 Songs songs it didn't have = 25.
        waitUntil("Desert Bloom has 25 songs") { album.label.contains("25 songs") }
        waitUntil("the album still plays: merging into the playing queue keeps playing") { self.isPlaying }
        app.typeKey("z", modifierFlags: .command)
        waitFor(list.item("Songs"), "the Songs queue after undo")
        waitUntil("Desert Bloom back to 5 songs") { list.item("Desert Bloom").label.contains("5 songs") }
    }

    /// Decision 3: dragging one queue onto another merges it in.
    func testDraggingAQueueOntoAnotherMergesIt() {
        makeSongsAndAlbumQueues()
        let list = showAllQueues()
        let album = list.item("Desert Bloom")
        let songs = list.item("Songs")
        waitFor(songs, "the Songs queue")
        songs.press(forDuration: 0.6, thenDragTo: album)
        waitForDisappearance(songs, "the dragged queue")
        waitUntil("the album queue took the other songs") { album.label.contains("25 songs") }
    }

    // MARK: Acting on the current queue

    /// Decision 1d: Play Next and Add to Queue change only the current queue.
    func testPlayNextActsOnTheCurrentQueueOnly() {
        makeSongsAndAlbumQueues() // Desert Bloom is current
        show(.songs)
        app.songRow("Polar Drift").rightClick()
        let playNext = app.contextMenuItem("Play Next")
        waitFor(playNext, "Play Next")
        playNext.click()
        let list = showAllQueues()
        waitUntil("Desert Bloom has 6 songs") { list.item("Desert Bloom").label.contains("6 songs") }
        XCTAssertTrue(list.item("Songs").label.contains("25 songs"), "the Songs queue is unchanged")
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Polar Drift")
    }

    // MARK: New queue, Show in Library, the Queues menu

    /// (+) in the Queues list creates an empty queue and makes it active.
    func testNewQueueIsEmptyAndActive() {
        play("Afterglow")
        menu("Controls", "Queues", "New Queue")
        waitFor(mainWindow.staticTexts["Queue Is Empty"], "the new, empty queue")
        _ = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "2 queues").firstMatch, "two queues")
    }

    /// Show in Library opens the list a queue came from, also from another section (the album page used to be
    /// popped about half the time by the split view's own pop for the selection change).
    func testShowInLibraryOpensTheQueuesSource() {
        makeSongsAndAlbumQueues()
        show(.artists) // somewhere else
        showInLibrary("Desert Bloom")
        waitUntil("the album's page") { self.mainWindow.title.hasPrefix("Desert Bloom") }
        waitFor(app.buttons["detail.play"], "the album's Play button")
    }

    /// Show in Library for an artist queue selects that artist, whether Artists is showing or not.
    func testShowInLibrarySelectsTheQueuesArtist() {
        show(.artists)
        playDetail(of: "Glass Harbor", in: "artists.list")
        waitForQueueName("Glass Harbor")
        selectRow("Aurora Fields", in: "artists.list")
        waitFor(app.anyItem("Glacier Song"), "Aurora Fields' songs")
        showInLibrary("Glass Harbor")
        waitFor(app.anyItem("Lighthouse"), "Glass Harbor's songs, with Artists showing")
        selectRow("Aurora Fields", in: "artists.list")
        show(.songs)
        showInLibrary("Glass Harbor")
        waitFor(app.anyItem("Lighthouse"), "Glass Harbor's songs, from Songs")
    }

    /// Show in Library for a genre queue selects that genre.
    func testShowInLibrarySelectsTheQueuesGenre() {
        show(.genres)
        playDetail(of: "Jazz", in: "genres.list")
        waitForQueueName("Jazz")
        selectRow("Indie Rock", in: "genres.list")
        waitFor(app.anyItem("Lighthouse"), "Indie Rock's songs")
        show(.songs)
        showInLibrary("Jazz")
        waitFor(app.anyItem("Oasis"), "Jazz's songs")
    }

    /// Show in Library for a folder queue opens that folder's page.
    func testShowInLibraryOpensTheQueuesFolder() {
        show(.folders)
        let table = element("folders.table")
        for (row, next) in [(element("folders.roots").staticTexts.firstMatch, table.item("Mira Solano")),
                            (table.item("Mira Solano"), table.item("Desert Bloom")),
                            (table.item("Desert Bloom"), table.item("Disc 1")),
                            (table.item("Disc 1"), table.item("Oasis"))] {
            open(row, expecting: next)
        }
        open(table.item("Oasis"), expecting: element("player.title"))
        waitForLabel(element("player.title"), "Oasis")
        waitForQueueName("Disc 1")
        show(.artists)
        showInLibrary("Disc 1")
        waitUntil("the folder's page") { self.mainWindow.title.hasPrefix("Disc 1") }
        waitFor(table.item("Sandglass"), "the folder's songs")
    }

    /// Show in Library for a playlist queue selects the playlist.
    func testShowInLibrarySelectsTheQueuesPlaylist() {
        play("Morning Light")
        showInspector(.queue)
        if element("queue.allQueues").exists { element("queue.showAll").click() }
        let actions = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Queue Actions")).firstMatch
        waitFor(actions, "the queue's actions menu")
        actions.click()
        let save = app.menuItems["Save as Playlist…"]
        waitFor(save, "Save as Playlist…")
        save.click()
        app.typeText("Saved\r") // the new playlist starts inline renaming
        waitFor(element("playlist.table"), "the new playlist")
        app.buttons["detail.play"].click()
        waitForQueueName("Saved")
        show(.songs)
        showInLibrary("Saved")
        waitUntil("the playlist") { self.mainWindow.title.hasPrefix("Saved") }
        waitFor(element("playlist.table"), "the playlist's songs")
    }

    /// Go to Current Song (⌘L) from another section opens the page the queue came from: here the album's.
    func testGoToCurrentSongOpensTheAlbumPage() {
        makeSongsAndAlbumQueues()
        show(.artists) // somewhere else
        app.typeKey("l", modifierFlags: .command)
        waitUntil("the album's page") { self.mainWindow.title.hasPrefix("Desert Bloom") }
        waitFor(app.buttons["detail.play"], "the album's Play button")
    }

    /// Controls › Queues also has Clear Queue (undoable) and Save Queue as Playlist…, like the queue's "…" (UI polish #10).
    func testQueuesMenuClearsAndSavesTheQueue() {
        play("Afterglow")
        showInspector(.queue)
        if element("queue.allQueues").exists { element("queue.showAll").click() }
        menu("Controls", "Queues", "Clear Queue")
        waitFor(mainWindow.staticTexts["Queue Is Empty"], "the cleared queue")
        app.typeKey("z", modifierFlags: .command)
        waitFor(element("queue.list").item("Boardwalk"), "the queue after undo")
        menu("Controls", "Queues", "Save Queue as Playlist…")
        app.typeText("Queue Mix\r") // the new playlist starts inline renaming
        waitFor(app.sidebar.item("Queue Mix"), "the saved playlist in the sidebar")
        waitFor(element("playlist.table").item("Boardwalk"), "its songs")
    }

    /// Controls › Queues lists recent queues; picking one switches to it.
    func testQueuesMenuSwitches() {
        makeSongsAndAlbumQueues()
        menu("Controls", "Queues", "Songs")
        waitForQueueName("Songs")
        waitForLabel(element("player.title"), "Morning Light")
        menu("Controls", "Queues", "Desert Bloom")
        waitForQueueName("Desert Bloom")
    }

    // MARK: Helpers

    /// "Morning Light" from Songs, then the album "Desert Bloom" from its page (it plays, its queue is current).
    private func makeSongsAndAlbumQueues() {
        play("Morning Light")
        playAlbum("Desert Bloom")
        waitForQueueName("Desert Bloom")
    }

    private func playAlbum(_ name: String) {
        show(.albums)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label == %@", name)).firstMatch
        waitFor(tile, "the \(name) tile", timeout: 10)
        tile.click()
        let play = app.buttons["detail.play"]
        waitFor(play, "the album page")
        play.click()
        waitUntil("an album song playing") { self.isPlaying && self.playerTitle != "" }
    }

    /// Opens the Queue inspector's list of all queues (its header then shows "N queues").
    @discardableResult
    private func showAllQueues() -> XCUIElement {
        let list = element("queue.allQueues")
        if !list.exists {
            showInspector(.queue)
            let toggle = element("queue.showAll")
            waitFor(toggle, "the queue list toggle")
            toggle.click()
        }
        waitFor(list, "the list of queues")
        return list
    }

    /// The queue's context menu › Show in Library, from the list of queues.
    private func showInLibrary(_ queue: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = showAllQueues().item(queue)
        waitFor(row, "the “\(queue)” queue", file: file, line: line)
        row.rightClick()
        let item = app.menuItems["Show in Library"]
        waitFor(item, "Show in Library", file: file, line: line)
        item.click()
    }

    /// Selects `name` in an Artists or Genres list and plays its songs from the detail's Play button.
    private func playDetail(of name: String, in list: String) {
        selectRow(name, in: list)
        let play = app.buttons["detail.play"]
        waitFor(play, "\(name)'s Play button")
        play.click()
        waitUntil("\(name) playing") { self.isPlaying }
    }

    private func selectRow(_ name: String, in list: String) {
        let row = element(list).item(name)
        waitFor(row, "“\(name)” in \(list)")
        row.click()
    }

    /// Double-clicks a folder (or song) row; falls back to selecting it and pressing Return.
    private func open(_ row: XCUIElement, expecting result: XCUIElement) {
        waitFor(row, "the row to open")
        row.doubleClick()
        if !result.waitForExistence(timeout: 5), row.exists {
            row.click()
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
        waitFor(result, "what the row opens")
    }

    /// Waits until the active queue is `name` (switching the inspector back from the list of queues if needed).
    private func waitForQueueName(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        if !element("queue.name").exists { showInspector(.queue, file: file, line: line) }
        if element("queue.allQueues").exists { element("queue.showAll").click() } // the header reads "Queues" in list mode
        let nameElement = element("queue.name")
        waitUntil("the active queue “\(name)”", file: file, line: line) {
            nameElement.exists && (nameElement.label == name || Self.text(of: nameElement.value) == name)
        }
    }

    private func queueRows(_ list: XCUIElement) -> [XCUIElement] {
        list.descendants(matching: .staticText).allElementsBoundByIndex.filter { $0.label.contains(" songs") || $0.label.contains(" song ") }
    }
}
