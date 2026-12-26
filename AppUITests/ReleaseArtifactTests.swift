import XCTest

/// Release-artifact check (release hardening): drives an installed Release build with real, non-ephemeral state the
/// way a first-time user would. Skipped unless SMP_RELEASE_APP names the app bundle (e.g. the copy installed from the
/// DMG); with SMP_RELEASE_ATTACH=1 it attaches to the app already opened with `open`. The Release build can't read the fixture library through the Debug-only sandbox exception, so the test adds
/// it through the real Open panel (⌘O, then ⌘⇧G to type the path), which grants access the way a user does.
@MainActor
final class ReleaseArtifactTests: XCTestCase {
    func testFirstLaunchAddFolderAndPlay() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SMP_RELEASE_APP"], !path.isEmpty else {
            throw XCTSkip("Set SMP_RELEASE_APP to an installed Release build to run this check")
        }
        let library = environment["SMP_RELEASE_LIBRARY"] ?? UITest.fixtureFolder
        continueAfterFailure = false
        waitOutTransientOverlays()
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        // SMP_RELEASE_ATTACH=1: the app was opened the way a user opens it (`open`, Finder); attach to it. XCTest's own
        // launch fails for an app that Gatekeeper has blocked once, even after its quarantine flag is removed.
        if environment["SMP_RELEASE_ATTACH"] == "1" { app.activate() } else { app.launch() }
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the main window opens")

        // Add the library folder through the Open panel.
        app.typeKey("o", modifierFlags: .command)
        let panel = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.dialogs.firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the Open panel")
        app.typeKey("g", modifierFlags: [.command, .shift])
        app.typeText(library + "\r")
        let open = panel.buttons["Open"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the panel's Open button")
        open.click()

        // The library scans and plays.
        let song = app.item("Morning Light", in: "songs.table")
        XCTAssertTrue(app.element("songs.table").waitForExistence(timeout: 60), "the Songs table")
        XCTAssertTrue(song.waitForExistence(timeout: 60), "the fixture library is scanned")
        song.doubleClick()
        XCTAssertTrue(app.element("player.title").waitForExistence(timeout: 10), "playback starts")
        for (key, identifier) in [("2", "artists.list"), ("3", "albums.grid"), ("4", "genres.list"), ("5", "folders.roots"), ("1", "songs.table")] {
            app.typeKey(key, modifierFlags: .command)
            XCTAssertTrue(app.element(identifier).waitForExistence(timeout: 10), identifier)
        }
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.windows.matching(NSPredicate(format: "title CONTAINS[c] %@", "General")).firstMatch.waitForExistence(timeout: 10)
            || app.toolbars.buttons["General"].firstMatch.waitForExistence(timeout: 5), "Settings opens")
        XCTAssertEqual(app.state, .runningForeground, "the Release build is still running")
    }
}
