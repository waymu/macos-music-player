import XCTest

/// Queue lifecycle (docs/design/queues.md; deep pass QM-2, QM-5, QM-6, QM-15, QM-17; themes T2, T3, T-L8): the Edited
/// mark, replaying a list, the song menu's Play, shuffle in new queues, and the menu-bar Play Next / Add to Queue.
/// The rules themselves are unit-tested in PlayerCore (QueueReplayTests, QueueEditedStateTests, ShuffleCarryTests).
///
/// Fixture (scripts/make-fixtures.sh): Songs in title order (Afterglow, Boardwalk, Cactus Flower, …). "Desert Bloom" has
/// 5 songs (Mirage, Sandglass, Oasis, Dune Sea, Cactus Flower).
final class QueueLifecycleTests: CoverageTestCase {
    // MARK: The Edited mark (QM-2, QM-7)

    func testAnEditShowsEditedInTheQueueHeader() {
        playAlbum("Desert Bloom")
        waitForQueueName("Desert Bloom")
        let summary = element("queue.summary")
        waitFor(summary, "the queue header's subtitle")
        XCTAssertFalse(Self.text(of: summary.value).hasSuffix("Edited"), "a list's queue starts unedited")
        songMenu("Afterglow", "Add to Queue")
        waitForQueueName("Desert Bloom")
        waitUntil("“Edited” in the queue header") { Self.text(of: summary.value).hasSuffix("Edited") }
    }

    // MARK: Replaying a list (QM-5, QM-6)

    func testReplayingAnEditedAlbumMakesASecondQueueForIt() {
        playAlbum("Desert Bloom") // the empty first queue becomes "Desert Bloom"
        songMenu("Afterglow", "Add to Queue") // edited: 6 songs
        playAlbum("Desert Bloom")
        let list = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "2 queues").firstMatch, "a second Desert Bloom queue")
        let albums = queueRows(list).filter { $0.label.hasPrefix("Desert Bloom,") }
        XCTAssertEqual(albums.count, 2, "the edited queue and the album's new one")
        XCTAssertTrue(albums.contains { $0.label.contains("6 songs") && $0.label.contains("Edited") }, "the edited queue keeps its 6 songs")
        XCTAssertTrue(albums.contains { $0.label.contains("5 songs") && !$0.label.contains("Edited") }, "the new queue has the album's 5")
    }

    /// A song added to a playlist is in its queue the next time the playlist is played.
    func testReplayingAPlaylistAfterAddingASongPlaysItsNewSong() {
        createPlaylist("Mix")
        addToPlaylist("Afterglow", "Mix")
        addToPlaylist("Boardwalk", "Mix")
        openPlaylist("Mix")
        app.buttons["detail.play"].click()
        waitForQueueName("Mix")
        addToPlaylist("Cactus Flower", "Mix")
        openPlaylist("Mix")
        app.buttons["detail.play"].click()
        waitForLabel(element("player.title"), "Afterglow")
        let list = showAllQueues()
        waitUntil("the Mix queue has the new song") { list.item("Mix").label.contains("3 songs") }
        waitFor(mainWindow.texts(startingWith: "1 queue").firstMatch, "still one queue")
    }

    // MARK: The song menu's Play (QM-15)

    func testPlayFromTheSongMenuUsesTheListsQueue() {
        play("Afterglow") // the Songs queue
        songMenu("Boardwalk", "Play")
        waitForLabel(element("player.title"), "Boardwalk")
        waitForQueueName("Songs")
        let list = showAllQueues()
        waitFor(mainWindow.texts(startingWith: "1 queue").firstMatch, "no extra queue")
        waitUntil("the Songs queue holds just that song") { list.item("Songs").label.contains("1 song") }
    }

    // MARK: Shuffle carries into new queues (QM-17)

    /// With shuffle on, double-clicking a song on an album page plays that song first in a new, shuffled album queue.
    func testANewAlbumQueueKeepsShuffleOn() {
        play("Afterglow") // the Songs queue
        let shuffle = app.buttons["player.shuffle"]
        waitForValue(shuffle, "Off")
        shuffle.click()
        waitForValue(shuffle, "On")
        show(.albums)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile")
            .matching(NSPredicate(format: "label == %@", "Desert Bloom")).firstMatch
        waitFor(tile, "the Desert Bloom tile", timeout: 10)
        tile.click()
        let row = element("album.table").item("Oasis")
        waitFor(row, "Oasis on the album page")
        waitForSettledFrame(row, "“Oasis”")
        row.click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        waitForLabel(element("player.title"), "Oasis")
        waitForQueueName("Desert Bloom")
        waitForValue(shuffle, "On")
    }

    // MARK: Play Next / Add to Queue from the menu bar (T-L8)

    /// ⌥↩ puts the selected songs right after the current song, in list order; ⇧⌥↩ adds them at the end.
    func testPlayNextAndAddToQueueShortcutsActOnTheSelection() {
        play("Afterglow")
        show(.songs)
        app.songRow("Dune Sea").click()
        XCUIElement.perform(withKeyModifiers: .command) { self.app.songRow("Cactus Flower").click() }
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: .option)
        XCTAssertEqual(playerTitle, "Afterglow", "⌥↩ doesn't play the selection")
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Cactus Flower") // list order, not selection order
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Dune Sea")

        app.songRow("Boardwalk").click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [.option, .shift])
        waitForQueueName("Songs")
        let list = showAllQueues()
        waitUntil("25 songs + 2 played next + 1 added") { list.item("Songs").label.contains("28 songs") }
    }

    // MARK: Helpers

    /// Right-click `title` in Songs and choose `item` from the song menu.
    private func songMenu(_ title: String, _ item: String, file: StaticString = #filePath, line: UInt = #line) {
        show(.songs, file: file, line: line)
        let row = app.songRow(title)
        waitForSettledFrame(row, "“\(title)”", file: file, line: line)
        row.rightClick()
        let menuItem = app.contextMenuItem(item)
        waitFor(menuItem, "\(item) in the song menu", file: file, line: line)
        menuItem.click()
    }

    /// The album's page from Albums, then its Play button.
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

    /// Waits until the active queue is `name` (switching the inspector back from the list of queues if needed).
    private func waitForQueueName(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        if !element("queue.name").exists { showInspector(.queue, file: file, line: line) }
        if element("queue.allQueues").exists { element("queue.showAll").click() }
        let nameElement = element("queue.name")
        waitUntil("the active queue “\(name)”", file: file, line: line) {
            nameElement.exists && (nameElement.label == name || Self.text(of: nameElement.value) == name)
        }
    }

    private func queueRows(_ list: XCUIElement) -> [XCUIElement] {
        list.descendants(matching: .staticText).allElementsBoundByIndex.filter { $0.label.contains(" songs") || $0.label.contains(" song ") }
    }

    /// ⌘N, then names the new playlist inline.
    private func createPlaylist(_ name: String) {
        app.typeKey("n", modifierFlags: .command)
        app.typeText(name + "\r")
        waitFor(app.sidebar.item(name), "playlist “\(name)” in the sidebar")
        waitForDisappearance(app.sidebar.textFields.firstMatch, "the inline name field")
    }

    /// Song menu › Add to Playlist › `playlist`, from Songs.
    private func addToPlaylist(_ title: String, _ playlist: String) {
        show(.songs)
        let row = app.songRow(title)
        waitForSettledFrame(row, "“\(title)”")
        row.rightClick()
        let submenu = app.contextMenuItem("Add to Playlist")
        waitFor(submenu, "Add to Playlist")
        submenu.hover()
        let item = submenu.menuItems[playlist]
        waitFor(item, "“\(playlist)” in Add to Playlist")
        item.click()
    }

    private func openPlaylist(_ name: String) {
        let row = app.sidebar.item(name)
        waitFor(row, "playlist “\(name)”")
        row.click()
        waitFor(element("playlist.table"), "the playlist’s songs")
    }
}
