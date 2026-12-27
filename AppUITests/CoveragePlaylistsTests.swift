import XCTest

/// Playlists (release-hardening item 3, "Playlists"): create, add from the song menu and by dragging onto the
/// sidebar, the duplicates alert, reorder, remove + undo, rename, delete.
final class CoveragePlaylistsTests: CoverageTestCase {
    func testAddFromSongMenuAndDuplicatesAlert() {
        createPlaylist("Road Trip")
        for title in ["Boardwalk", "Heatwave", "Lemonade"] {
            addToPlaylist(title, "Road Trip")
        }
        openPlaylist("Road Trip")
        waitUntil("3 songs in the playlist") { self.mainWindow.title.contains("3 songs") }

        // Adding a song that's already there asks first (the setting is on by default).
        addToPlaylist("Heatwave", "Road Trip")
        let skip = app.buttons["Skip Duplicates"]
        let addAnyway = app.buttons["Add Anyway"]
        waitFor(addAnyway, "the duplicates alert")
        XCTAssertFalse(skip.exists, "“Skip Duplicates” only shows when some songs are new")
        alertButton("Cancel").click()
        waitForDisappearance(addAnyway, "the duplicates alert")
        openPlaylist("Road Trip")
        XCTAssertTrue(mainWindow.title.contains("3 songs"), "Cancel adds nothing")

        addToPlaylist("Heatwave", "Road Trip")
        waitFor(addAnyway, "the duplicates alert again")
        alertButton("Add Anyway").click()
        openPlaylist("Road Trip")
        waitUntil("4 songs after Add Anyway") { self.mainWindow.title.contains("4 songs") }
    }

    func testDragSongsOntoSidebarPlaylist() {
        createPlaylist("Dragged")
        show(.songs)
        let target = app.sidebar.item("Dragged")
        waitFor(target, "the playlist in the sidebar")
        let row = app.songRow("Polar Drift")
        waitFor(row, "“Polar Drift”")
        row.press(forDuration: 0.6, thenDragTo: target)
        openPlaylist("Dragged")
        waitFor(element("playlist.table").item("Polar Drift"), "the dragged song in the playlist")
    }

    func testReorderRemoveAndUndoInPlaylist() {
        createPlaylist("Order")
        for title in ["Boardwalk", "Heatwave", "Lemonade"] {
            addToPlaylist(title, "Order")
        }
        openPlaylist("Order")
        let table = element("playlist.table")
        let boardwalk = table.item("Boardwalk")
        let lemonade = table.item("Lemonade")
        waitFor(lemonade, "“Lemonade” in the playlist")
        XCTAssertLessThan(boardwalk.midY, lemonade.midY, "songs are in the order they were added")

        // Drop on the top edge of "Boardwalk" (inserts above it).
        lemonade.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.6, thenDragTo: boardwalk.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        waitUntil("“Lemonade” moved above “Boardwalk”") { lemonade.midY < boardwalk.midY }

        table.item("Heatwave").click()
        app.typeKey(XCUIKeyboardKey.delete.rawValue, modifierFlags: [])
        waitForDisappearance(table.item("Heatwave"), "the removed song")
        waitUntil("2 songs") { self.mainWindow.title.contains("2 songs") }
        app.typeKey("z", modifierFlags: .command)
        waitFor(table.item("Heatwave"), "the song after undo")
        waitUntil("3 songs after undo") { self.mainWindow.title.contains("3 songs") }
    }

    func testRenameAndDeletePlaylistKeepsSongsInLibrary() {
        createPlaylist("Old Name")
        addToPlaylist("Boardwalk", "Old Name")
        let row = app.sidebar.item("Old Name")
        row.rightClick()
        let rename = app.menuItems["Rename"]
        waitFor(rename, "Rename in the playlist menu")
        rename.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText("New Name\r")
        let renamed = app.sidebar.item("New Name")
        waitFor(renamed, "the renamed playlist")
        waitForDisappearance(app.sidebar.item("Old Name"), "the old name")

        renamed.rightClick()
        let delete = app.menuItems["Delete Playlist…"]
        waitFor(delete, "Delete Playlist… in the playlist menu")
        delete.click()
        alertButton("Delete").click()
        waitForDisappearance(renamed, "the deleted playlist")
        show(.songs)
        waitFor(app.songRow("Boardwalk"), "the song, still in the library")
    }

    // MARK: Helpers

    /// ⌘N, then names the new playlist inline.
    private func createPlaylist(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey("n", modifierFlags: .command)
        app.typeText(name + "\r")
        XCTAssertTrue(app.sidebar.item(name).waitForExistence(timeout: 5), "playlist “\(name)” in the sidebar", file: file, line: line)
        waitForDisappearance(app.sidebar.textFields.firstMatch, "the inline name field", file: file, line: line)
    }

    /// Song menu › Add to Playlist › `playlist`, from Songs.
    private func addToPlaylist(_ title: String, _ playlist: String, file: StaticString = #filePath, line: UInt = #line) {
        show(.songs, file: file, line: line)
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "song “\(title)”", file: file, line: line)
        row.rightClick()
        let submenu = app.contextMenuItem("Add to Playlist")
        XCTAssertTrue(submenu.waitForExistence(timeout: 5), "Add to Playlist", file: file, line: line)
        submenu.hover()
        let item = submenu.menuItems[playlist]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "“\(playlist)” in Add to Playlist", file: file, line: line)
        item.click()
    }

    private func openPlaylist(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = app.sidebar.item(name)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "playlist “\(name)”", file: file, line: line)
        row.click()
        XCTAssertTrue(element("playlist.table").waitForExistence(timeout: 5), "the playlist’s songs", file: file, line: line)
    }
}
