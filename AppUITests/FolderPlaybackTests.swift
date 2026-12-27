import XCTest

/// Folders and Songs play what you see (theme T-L2; deep pass FD-3, FD-5, NAV-5): the Play buttons, and an open
/// folder that vanishes going up to its parent. The folder sort itself is unit-tested (LibraryViewLogicTests).
///
/// Fixture (scripts/make-fixtures.sh): "Mira Solano/Desert Bloom/Disc 1/01 Mirage.flac" … (5 songs below Mira Solano);
/// Songs in title order start with Afterglow (Night Owls); "Classical/Études" holds the two Études.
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

    /// The open folder's songs are moved to the Trash, so the folder (and its parent, which only held it) leave the
    /// library: the view goes up to the nearest folder still there (the library folder) instead of showing "Folder
    /// Not Found". On copies: the runner can't change the fixtures, so the app copies two folders for itself.
    func testAVanishedFolderGoesUpToItsParent() {
        app.terminate()
        app = UITest.makeApp()
        app.launchArguments += ["-SMPWritableLibrary", "\(UITest.fixtureFolder)|Classical;Night Owls"]
        app.launch()
        waitFor(app.songRow("Afterglow", timeout: 20), "the copied library")
        openFolder("Classical")
        openFolder("Études", fromRoot: false)
        for title in ["Étude No. 1 in C", "Étude No. 2 in E"] {
            let row = element("folders.table").item(title)
            waitForSettledFrame(row, "“\(title)”")
            row.rightClick()
            let trash = app.contextMenuItem("Move to Trash…")
            waitFor(trash, "Move to Trash… in the song menu")
            trash.click()
            let confirm = app.buttons["Move to Trash"]
            waitFor(confirm, "the Move to Trash confirmation")
            confirm.click()
            waitForDisappearance(row, "“\(title)” leaving the folder", timeout: 15)
        }
        waitFor(element("folders.table").item("Night Owls"), "the library folder's contents", timeout: 20)
        XCTAssertFalse(mainWindow.staticTexts["Folder Not Found"].exists)
    }

    /// Opens a library folder below the fixture root, from the Folders root (or a subfolder of the open folder).
    private func openFolder(_ name: String, fromRoot: Bool = true) {
        if fromRoot {
            show(.folders)
            let root = element("folders.roots").staticTexts.firstMatch
            waitFor(root, "the library folder")
            root.doubleClick()
        }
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
