import XCTest

/// Folders and Songs play what you see (theme T-L2; deep pass FD-3, FD-5, NAV-5): the Play buttons, and an open
/// folder that vanishes going up to its parent. The folder sort itself is unit-tested (LibraryViewLogicTests).
///
/// Fixture (scripts/make-fixtures.sh): "Mira Solano/Desert Bloom/Disc 1/01 Mirage.flac" … (5 songs below Mira Solano);
/// Songs in title order start with Afterglow; "Classical/Études" holds the Études album.
final class FolderPlaybackTests: CoverageTestCase {
    func testSongsPlayStartsTheFirstRow() {
        show(.songs)
        let play = element("songs.play")
        waitFor(play, "Songs' Play button")
        play.click()
        waitForLabel(element("player.title"), "Afterglow")
    }

    /// A folder's Play button plays everything below it, subfolders first, from the top.
    func testFolderPlayPlaysEverythingBelowIt() {
        openFolder("Mira Solano")
        let play = element("folder.play")
        waitFor(play, "the folder's Play button")
        play.click()
        waitForLabel(element("player.title"), "Mirage")
        showInspector(.queue)
        let name = element("queue.name")
        waitUntil("the folder's queue") { name.label == "Mira Solano" || Self.text(of: name.value) == "Mira Solano" }
        let summary = element("queue.summary")
        waitUntil("all 5 songs below the folder") { Self.text(of: summary.value).hasPrefix("5 songs") }
    }

    /// The open folder is moved away in Finder: the view goes up to its parent (the library folder) instead of
    /// showing "Folder Not Found".
    func testAVanishedFolderGoesUpToItsParent() throws {
        let fixtures = URL(fileURLWithPath: UITest.fixtureFolder)
        let folder = fixtures.appendingPathComponent("Classical")
        // Parked next to the fixtures (the runner's own temporary folder is on the other side of its sandbox).
        let parked = fixtures.deletingLastPathComponent().appendingPathComponent("SMPParked-Classical-\(UUID().uuidString)")
        openFolder("Classical")
        waitFor(element("folders.table").item("Études"), "the folder's contents")
        try FileManager.default.moveItem(at: folder, to: parked)
        addTeardownBlock { try? FileManager.default.moveItem(at: parked, to: folder) }
        waitFor(element("folders.table").item("Mira Solano"), "the parent folder's contents", timeout: 20)
        XCTAssertFalse(mainWindow.staticTexts["Folder Not Found"].exists)
    }

    /// Opens a library folder below the fixture root, from the Folders root.
    private func openFolder(_ name: String) {
        show(.folders)
        let root = element("folders.roots").staticTexts.firstMatch
        waitFor(root, "the library folder")
        root.doubleClick()
        let row = element("folders.table").item(name)
        waitFor(row, "“\(name)”")
        waitForSettledFrame(row, "“\(name)”")
        row.doubleClick()
        if !element("folder.play").waitForExistence(timeout: 5) || !mainWindow.title.hasPrefix(name) {
            row.click()
            app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        }
        waitUntil("the “\(name)” folder") { self.mainWindow.title.hasPrefix(name) }
    }
}
