import XCTest

/// The Song menu (UI polish #10, the lead's decision): it acts on the focused list's selected songs, as in Music.
/// Play Next and Add to Queue moved here from Controls (theme T-L8) with their shortcuts; Get Info and Show in Finder
/// moved from File.
final class SongMenuTests: CoverageTestCase {
    func testItemsAreDisabledWithNothingSelected() {
        show(.albums) // no song list has the focus
        for item in ["Play Next", "Add to Queue", "Show in Folders", "Move to Trash…"] {
            XCTAssertFalse(isMenuItemEnabled("Song", item), "Song › \(item) needs a selection")
        }
    }

    func testPlayNextPlaysTheSelectedSongNext() {
        play("Afterglow")
        let row = app.songRow("Polar Drift")
        waitFor(row, "“Polar Drift”")
        row.click()
        menu("Song", "Play Next")
        app.buttons["player.next"].click()
        waitForLabel(element("player.title"), "Polar Drift")
    }

    func testAddToQueueShortcutStillWorks() {
        play("Afterglow")
        showInspector(.queue)
        let row = app.songRow("Polar Drift")
        waitFor(row, "“Polar Drift”")
        row.click()
        app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [.option, .shift]) // Add to Queue
        let list = element("queue.list")
        waitFor(list, "the queue")
        // Appended after the 25 songs of the Songs queue: the summary counts 26.
        waitFor(mainWindow.texts(startingWith: "26 songs").firstMatch, "the queue with one more song")
    }

    func testMoveToTrashAsksFirst() {
        show(.songs)
        let row = app.songRow("Boardwalk")
        waitFor(row, "“Boardwalk”")
        row.click()
        menu("Song", "Move to Trash…")
        let cancel = alertButton("Cancel")
        XCTAssertTrue(cancel.exists, "the Move to Trash confirmation")
        cancel.click() // never trash the fixtures
        waitFor(app.songRow("Boardwalk"), "the song is still there")
    }
}
