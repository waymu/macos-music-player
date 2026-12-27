import AppKit
import XCTest

/// The update notifier (~/Developer/smp-team/update-notifier-brief.md) against fake feeds: `-SMPUpdateFeedURL` with a
/// `data:` URL (no network), `-SMPUpdateCurrentVersion 1.1.0` for a fixed "you have", and `-SMPUpdateDryRun YES` so
/// Download copies its link instead of opening a browser.
@MainActor
final class UpdateCheckTests: XCTestCase {
    private var app: XCUIApplication!

    private static let dmgURL = "https://github.com/waymu/macos-music-player/releases/download/v9.9.9/Simple-Music-Player-9.9.9.dmg"
    private static let newer = feed("""
        {"tag_name": "v9.9.9", "html_url": "https://github.com/waymu/macos-music-player/releases/tag/v9.9.9",
         "body": "## What's new\\n- **Faster** everything", "draft": false, "prerelease": false,
         "assets": [{"name": "Simple-Music-Player-9.9.9.dmg", "browser_download_url": "\(dmgURL)"}]}
        """)
    private static let current = feed("""
        {"tag_name": "v1.1.0", "html_url": "https://github.com/waymu/macos-music-player/releases/tag/v1.1.0",
         "body": "", "draft": false, "prerelease": false, "assets": []}
        """)
    private static let broken = feed("<html>not the API</html>")

    private static func feed(_ json: String) -> String {
        "data:application/json;base64," + Data(json.utf8).base64EncodedString()
    }

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    private func launch(feed: String, extra: [String] = []) {
        app = UITest.makeApp(libraryFolder: "SMP_TEMP/UpdateTests-\(UUID().uuidString.prefix(8))")
        app.launchArguments += ["-SMPUpdateFeedURL", feed, "-SMPUpdateCurrentVersion", "1.1.0", "-SMPUpdateDryRun", "YES"] + extra
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
    }

    private var updateWindow: XCUIElement { app.windows["softwareUpdate"] }

    private func checkFromTheAppMenu() {
        app.menuBars.menuBarItems["Simple Music Player"].click()
        let item = app.menuBars.menuItems["Check for Updates…"]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Check for Updates… is in the app menu")
        item.click()
    }

    private func text(_ identifier: String) -> String {
        let element = updateWindow.staticTexts[identifier].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), identifier)
        return (element.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? element.label
    }

    // MARK: Tests

    func testManualCheckFindsAnUpdateAndDownloadLinksTheDMG() {
        launch(feed: Self.newer)
        checkFromTheAppMenu()
        XCTAssertTrue(updateWindow.waitForExistence(timeout: 10), "the update window opens")
        XCTAssertTrue(updateWindow.buttons["update.download"].waitForExistence(timeout: 10), "an update is offered")
        XCTAssertEqual(text("update.title"), "A new version of Simple Music Player is available.")
        XCTAssertEqual(text("update.message"), "Simple Music Player 9.9.9 is available — you have 1.1.0.")
        XCTAssertTrue(updateWindow.descendants(matching: .any)["update.notes"].exists, "the release notes show")
        NSPasteboard.general.clearContents()
        updateWindow.buttons["update.download"].click()
        XCTAssertTrue(updateWindow.waitForNonExistence(timeout: 5), "Download closes the window")
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), Self.dmgURL, "Download opens the release's DMG")
    }

    /// Skip This Version keeps automatic checks quiet about that version, across launches; a manual check still shows it.
    func testSkipKeepsAutomaticChecksQuietButNotManualOnes() {
        let state = ["-SMPScratchState", "UpdateSkip", "-SMPUpdateAutoCheck", "YES"]
        launch(feed: Self.newer, extra: state + ["-SMPResetScratchState", "YES"])
        let skip = updateWindow.buttons["update.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15), "the automatic check announces the update")
        skip.click()
        XCTAssertTrue(updateWindow.waitForNonExistence(timeout: 5))
        app.terminate()

        launch(feed: Self.newer, extra: state)
        XCTAssertFalse(updateWindow.waitForExistence(timeout: 6), "the automatic check stays quiet about the skipped version")
        checkFromTheAppMenu()
        XCTAssertTrue(updateWindow.buttons["update.download"].waitForExistence(timeout: 10), "a manual check still offers it")
        updateWindow.buttons["update.later"].click()
        XCTAssertTrue(updateWindow.waitForNonExistence(timeout: 5), "Remind Me Later closes the window")
    }

    func testManualCheckWhenUpToDate() {
        launch(feed: Self.current)
        checkFromTheAppMenu()
        XCTAssertTrue(updateWindow.buttons["update.ok"].waitForExistence(timeout: 10))
        XCTAssertEqual(text("update.title"), "You’re up to date.")
        XCTAssertEqual(text("update.message"), "Simple Music Player 1.1.0 is the latest version.")
        updateWindow.buttons["update.ok"].click()
        XCTAssertTrue(updateWindow.waitForNonExistence(timeout: 5))
        // Settings › General shows when it last checked.
        app.typeKey(",", modifierFlags: .command)
        let lastChecked = app.staticTexts.matching(NSPredicate(format: "value BEGINSWITH 'Last checked' OR label BEGINSWITH 'Last checked'")).firstMatch
        XCTAssertTrue(lastChecked.waitForExistence(timeout: 10), "Settings shows the last check")
        XCTAssertTrue(app.checkBoxes["settings.updates.automatic"].exists || app.switches["settings.updates.automatic"].exists)
    }

    func testManualCheckWithAnUnexpectedResponse() {
        launch(feed: Self.broken)
        checkFromTheAppMenu()
        XCTAssertTrue(updateWindow.buttons["update.ok"].waitForExistence(timeout: 10))
        XCTAssertEqual(text("update.title"), "Couldn’t check for updates.")
        XCTAssertEqual(text("update.message"), "GitHub sent an unexpected response.")
    }
}
