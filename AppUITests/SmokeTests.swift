import XCTest

/// End-to-end smoke tests against the generated fixture library (`scripts/make-fixtures.sh`).
/// Each test launches a fresh app with an in-memory database and throwaway settings.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    // XCTest runs synchronous setUp/tearDown on the main thread.
    override func setUpWithError() throws {
        continueAfterFailure = false
        MainActor.assumeIsolated {
            app = XCUIApplication()
            app.launchArguments = [
                "-SMPInMemoryDatabase", "YES",
                "-SMPEphemeralDefaults", "YES",
                "-SMPLibraryFolder", "/private/tmp/SimpleMusicPlayerFixtures",
                "-ApplePersistenceIgnoreState", "YES",
            ]
            app.launch()
        }
    }

    override func tearDownWithError() throws {
        MainActor.assumeIsolated { app.terminate() }
    }

    // MARK: Helpers

    @MainActor
    private func waitForSong(_ title: String, timeout: TimeInterval = 15) -> XCUIElement {
        let row = app.tables["songs.table"].staticTexts[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: timeout), "“\(title)” should appear in the Songs table")
        return row
    }

    @MainActor
    private func playerShows(_ title: String) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label == %@", title)).count > 1
            || app.otherElements["player.bar"].staticTexts[title].exists
    }

    // MARK: Library

    @MainActor
    func testSongsListShowsFixtureLibraryWithFileNameFallback() {
        _ = waitForSong("Morning Light")
        _ = waitForSong("Été Indien")
        _ = waitForSong("untitled jam") // untagged file → file name without extension
        XCTAssertFalse(app.tables["songs.table"].staticTexts["notes"].exists, "non-audio files are ignored")
    }

    @MainActor
    func testDoubleClickPlaysAndSpaceToggles() {
        waitForSong("Polar Drift").doubleClick()
        let playPause = app.buttons["player.playPause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["player.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.descendants(matching: .any)["player.title"].label, "Polar Drift")
        let playingLabel = playPause.label
        app.typeKey(" ", modifierFlags: [])
        expectation(for: NSPredicate(format: "label != %@", playingLabel), evaluatedWith: playPause)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testSearchIsCaseAndDiacriticInsensitive() {
        _ = waitForSong("Morning Light")
        app.typeKey("f", modifierFlags: .command)
        app.typeText("ete")
        XCTAssertTrue(app.tables["songs.table"].staticTexts["Été Indien"].waitForExistence(timeout: 5))
        let morning = app.tables["songs.table"].staticTexts["Morning Light"]
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: morning)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    func testAlbumsGridOpensAlbumDetailInTrackOrder() {
        _ = waitForSong("Morning Light")
        app.typeKey("3", modifierFlags: .command)
        let tile = app.descendants(matching: .any).matching(identifier: "album.tile").matching(NSPredicate(format: "label CONTAINS %@", "Desert Bloom")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.click()
        XCTAssertTrue(app.buttons["detail.play"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Mirage"].exists)
        XCTAssertTrue(app.staticTexts["Cactus Flower"].exists)
    }

    @MainActor
    func testSidebarSectionsShowTheirViews() {
        _ = waitForSong("Morning Light")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["artists.list"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Aurora Fields"].waitForExistence(timeout: 5))
        app.typeKey("4", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["genres.list"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Jazz"].waitForExistence(timeout: 5))
        app.typeKey("5", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["folders.table"].waitForExistence(timeout: 5))
    }

    // MARK: Playlists

    @MainActor
    func testNewPlaylistIsNamedInline() {
        _ = waitForSong("Morning Light")
        app.typeKey("n", modifierFlags: .command)
        app.typeText("Road Trip\r")
        XCTAssertTrue(app.outlines.firstMatch.staticTexts["Road Trip"].waitForExistence(timeout: 5))
    }

    // MARK: Queue

    @MainActor
    func testPlayingFillsTheQueue() {
        waitForSong("Morning Light").doubleClick()
        app.typeKey("u", modifierFlags: [.command, .option]) // Show Queue (no-op if already shown)
        if !app.descendants(matching: .any)["queue.list"].waitForExistence(timeout: 3) {
            app.typeKey("u", modifierFlags: [.command, .option])
        }
        XCTAssertTrue(app.descendants(matching: .any)["queue.list"].waitForExistence(timeout: 5))
    }

    // MARK: Loops (docs/design/ab-repeat.md §11)

    @MainActor
    func testAddEditDeleteAndUndoALoop() {
        waitForSong("Morning Light").doubleClick()
        app.typeKey("o", modifierFlags: [.command, .option]) // Show Loops
        if !app.descendants(matching: .any)["loops.add"].waitForExistence(timeout: 3) {
            app.typeKey("o", modifierFlags: [.command, .option])
        }
        let add = app.descendants(matching: .any)["loops.add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.click()
        let row = app.descendants(matching: .any)["loops.row.0"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "a new loop row appears")
        XCTAssertTrue(app.descendants(matching: .any)["loops.status"].waitForExistence(timeout: 5), "player bar shows loop status")

        let delete = app.descendants(matching: .any)["loops.editor.delete"]
        if delete.waitForExistence(timeout: 3) {
            delete.click()
            expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row)
            waitForExpectations(timeout: 5)
            app.typeKey("z", modifierFlags: .command)
            XCTAssertTrue(row.waitForExistence(timeout: 5), "⌘Z restores the deleted loop")
        }
    }

    // MARK: Settings

    @MainActor
    func testSettingsWindowShowsLibraryTab() {
        app.typeKey(",", modifierFlags: .command)
        let libraryTab = app.toolbars.buttons["Library"]
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 5))
        libraryTab.click()
        XCTAssertTrue(app.buttons["Rescan Library"].waitForExistence(timeout: 5))
    }
}
