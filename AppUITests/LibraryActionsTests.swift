import XCTest

/// Library actions in plain sight (deep-pass theme T-L1; docs/design/ui-polish.md #9):
/// - Add Folder… in the sidebar's "+" menu and the Folders toolbar (the menu bar keeps it too);
/// - the root-removal alert says the songs leave every playlist, queue and loop;
/// - a Rescan the user asked for says what it found.
final class LibraryActionsTests: CoverageTestCase {
    func testSidebarAddMenuOffersNewPlaylistAndAddFolder() {
        let add = element("sidebar.add")
        waitFor(add, "the sidebar's + menu")
        add.click()
        waitFor(app.menuItems["New Playlist"], "New Playlist in the + menu")
        waitFor(app.menuItems["Import Playlist…"], "Import Playlist… in the + menu")
        waitFor(app.menuItems["Add Folder…"], "Add Folder… in the + menu")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    func testFoldersToolbarHasAddFolder() {
        show(.folders)
        let add = element("folders.addFolder")
        waitFor(add, "Add Folder… in the Folders toolbar")
        XCTAssertTrue(add.isEnabled)
    }

    func testRemovingALibraryFolderSaysWhereItsSongsGo() {
        show(.folders)
        let root = element("folders.roots").staticTexts.firstMatch
        waitFor(root, "the library folder")
        root.rightClick()
        let remove = app.menuItems["Remove from Library…"]
        waitFor(remove, "Remove from Library…")
        remove.click()
        // Static texts only: string operators on other elements' numeric values throw inside the app.
        let message = app.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "playlists and queues", "playlists and queues")).firstMatch
        waitFor(message, "the alert says the songs leave playlists and queues")
        let text = message.label + Self.text(of: message.value)
        XCTAssertTrue(text.contains("loops"), "… and their loops: \(text)")
        XCTAssertTrue(text.contains("can’t be undone"), "… for good: \(text)")
        alertButton("Cancel").click()
        waitForDisappearance(message, "the alert after Cancel")
        XCTAssertTrue(root.exists, "Cancel keeps the folder")
    }

    /// While a search filters Songs, the subtitle says how many match ("1 of 25 songs"), not the whole count.
    func testSearchingSaysHowManySongsMatch() {
        show(.songs)
        app.typeKey("f", modifierFlags: .command)
        app.typeText("ete")
        waitFor(element("songs.table").item("Été Indien"), "the search result")
        let count = app.staticTexts.matching(NSPredicate(format: "value == %@ OR label == %@", "1 of 25 songs", "1 of 25 songs")).firstMatch
        waitFor(count, "“1 of 25 songs” in the toolbar")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    func testRescanSaysTheLibraryIsUpToDate() {
        menu("File", "Rescan Library")
        let summary = element("sidebar.scanSummary")
        waitFor(summary, "the Rescan's summary in the sidebar", timeout: 20)
        let text = summary.label + Self.text(of: summary.value)
        XCTAssertTrue(text.contains("Library up to date"), "nothing changed in the fixture library: \(text)")
        waitForDisappearance(summary, "the summary after a few seconds", timeout: 10)
    }
}

/// An empty library folder: "No Songs" offers Add Folder… next to Rescan, so a first-run user whose music is
/// somewhere else doesn't need the menu bar.
@MainActor
final class EmptyLibraryActionsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = UITest.makeApp(libraryFolder: "SMP_TEMP/EmptyLibrary-\(UUID().uuidString)")
        app.launch()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func testNoSongsOffersAddFolder() {
        let add = app.element("library.addFolder")
        XCTAssertTrue(add.waitForExistence(timeout: 20), "Add Folder… in the No Songs state")
        XCTAssertTrue(add.isEnabled)
        XCTAssertTrue(app.buttons["Rescan"].exists, "Rescan stays")
    }
}
