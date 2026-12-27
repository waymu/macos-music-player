import XCTest

/// YouTube downloads with the offline fake engine (`-SMPFakeDownloader <scenario>`: no network, no XPC), beyond
/// DownloadTests: a bot-check failure, cancel and Try Again, the outdated-downloader recovery, the duplicate notice,
/// a downloaded song in Songs, Clear Finished, and the Downloads settings tab.
///
/// The library is a fresh writable folder in the app's temporary folder (listed first, so downloads are saved there)
/// plus the fixture library (so the usual setup finds "Afterglow").
final class CoverageDownloadsTests: CoverageDownloadsTestCase {
    // MARK: Success

    /// A downloaded song joins the library: it's listed in Songs and plays.
    func testDownloadedSongIsInSongsAndPlays() {
        download(link: "https://youtu.be/dQw4w9WgXcQ?si=coverage")
        waitForDone()
        show(.songs) // the Downloads list is showing
        let row = app.songRow("Test Song")
        waitFor(row, "the downloaded song in Songs", timeout: 10)
        row.doubleClick()
        waitForLabel(element("player.title"), "Test Song")
    }

    /// Downloading the same link again says it was downloaded already.
    func testSameLinkAgainShowsTheDuplicateNotice() {
        download(link: "https://youtu.be/dQw4w9WgXcQ?si=coverage")
        waitForDone()
        openSheet(link: "https://youtu.be/dQw4w9WgXcQ?si=coverage")
        waitFor(element("download.duplicate"), "the “already downloaded” notice", timeout: 10)
        app.sheets.firstMatch.buttons["Cancel"].click()
    }

    /// Clear Finished removes finished downloads from the list.
    func testClearFinishedEmptiesTheList() {
        download(link: "https://youtu.be/dQw4w9WgXcQ?si=coverage")
        waitForDone()
        let clear = mainWindow.buttons["Clear Finished"].firstMatch // the toolbar item also has an overflow copy
        waitFor(clear, "Clear Finished")
        clear.click()
        waitForDisappearance(element("downloads.row"), "the finished download")
    }

    /// Settings › Downloads shows the downloader components and the legal note.
    func testSettingsDownloadsTab() {
        app.typeKey(",", modifierFlags: .command)
        let tab = app.toolbars.buttons["Downloads"]
        waitFor(tab, "the Downloads settings tab")
        tab.click()
        waitFor(element("downloads.settings.components"), "the components row")
        waitFor(app.windows.descendants(matching: .staticText).matching(NSPredicate(format: "value BEGINSWITH %@", "Download only content you have the right")).firstMatch,
                "the legal note")
        app.typeKey("w", modifierFlags: .command)
    }
}

/// A download that fails YouTube's bot check shows the error in its row, with Try Again.
final class CoverageDownloadsBotCheckTests: CoverageDownloadsTestCase {
    override var scenario: String { "bot" }

    func testBotCheckFailureShowsInTheRowWithTryAgain() {
        download(link: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let error = element("downloads.row").descendants(matching: .any).matching(identifier: "download.error").firstMatch
        waitFor(error, "the error in the download's row", timeout: 25)
        element("downloads.row").rightClick()
        waitFor(app.menuItems["Try Again"], "Try Again in the row's menu")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }
}

/// Cancelling a download in progress, then Try Again finishes it.
final class CoverageDownloadsCancelTests: CoverageDownloadsTestCase {
    override var scenario: String { "slow" }

    func testCancelThenTryAgain() {
        download(link: "https://youtu.be/dQw4w9WgXcQ?si=slow")
        let cancel = rowButton("Cancel Download")
        waitFor(cancel, "Cancel on the running download")
        cancel.click()
        let cancelled = element("downloads.row").staticTexts["Cancelled"]
        waitFor(cancelled, "the cancelled state")
        rowButton("Try Again").click()
        waitForDone(timeout: 30)
    }
}

/// "Needs an update" offers Update Downloader; after it the download succeeds.
final class CoverageDownloadsOutdatedTests: CoverageDownloadsTestCase {
    override var scenario: String { "outdated" }

    func testUpdateDownloaderThenTheDownloadSucceeds() {
        download(link: "https://youtu.be/dQw4w9WgXcQ?si=outdated")
        let update = element("downloads.row").buttons["Update Downloader"]
        waitFor(update, "Update Downloader in the failed row", timeout: 25)
        update.click() // updates the downloader and retries the download (DownloadsModel.updateAndRetry)
        waitForDone(timeout: 30)
    }
}

/// Base for the download suites: the fake engine with `scenario`, and helpers. (No tests of its own, so subclasses
/// don't inherit any.)
class CoverageDownloadsTestCase: CoverageTestCase {
    /// The fake engine's scenario for this suite's tests (see FakeDownloadEngine.Scenario).
    var scenario: String { "success" }

    override func makeApp() -> XCUIApplication {
        let app = UITest.makeApp(libraryFolder: "SMP_TEMP/CoverageDownloads-\(UUID().uuidString):\(UITest.fixtureFolder)")
        app.launchArguments += ["-SMPFakeDownloader", scenario]
        return app
    }

    /// ⇧⌘D, the link, Continue.
    func openSheet(link: String, file: StaticString = #filePath, line: UInt = #line) {
        app.typeKey("d", modifierFlags: [.command, .shift])
        let field = app.textFields["download.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the download sheet", file: file, line: line)
        field.click()
        field.typeText(link)
        app.buttons["download.continue"].click()
    }

    /// Opens the sheet for `link`, waits for the review step and starts the download; then shows Downloads.
    func download(link: String, file: StaticString = #filePath, line: UInt = #line) {
        openSheet(link: link, file: file, line: line)
        let start = app.buttons["download.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the review step", file: file, line: line)
        waitUntil("Download enabled", file: file, line: line) { start.isEnabled }
        start.click()
        waitForDisappearance(app.sheets.firstMatch, "the download sheet", file: file, line: line)
        openDownloads(file: file, line: line)
    }

    func openDownloads(file: StaticString = #filePath, line: UInt = #line) {
        let row = app.sidebar.item("Downloads")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the Downloads row in the sidebar", file: file, line: line)
        row.click()
        XCTAssertTrue(element("downloads.list").waitForExistence(timeout: 5), "the downloads list", file: file, line: line)
    }

    func waitForDone(timeout: TimeInterval = 25, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element("downloads.row.done").waitForExistence(timeout: timeout), "the download finishes", file: file, line: line)
    }

    /// A button inside the first download row (Cancel Download, Try Again, a recovery button).
    func rowButton(_ title: String) -> XCUIElement {
        element("downloads.row").buttons.matching(NSPredicate(format: "label == %@ OR title == %@", title, title)).firstMatch
    }
}
