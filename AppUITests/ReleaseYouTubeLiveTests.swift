import XCTest

/// The v1.1.0 gate's live YouTube check (step 4) on the installed Release build: real network, the real downloader
/// service. Skipped unless SMP_RELEASE_APP names the app bundle and SMP_LIVE_YOUTUBE=1; run it with
/// `scripts/release-youtube-check.sh`, which moves the downloader components aside first (so first-use setup runs),
/// checks for leftover processes afterwards and puts the components back.
///
/// The app runs with an in-memory database, ephemeral defaults and a library folder inside its own temporary folder,
/// so the user's library and settings aren't touched. Optional: SMP_LIVE_PRIVATE_URL, a private video's link.
@MainActor
final class ReleaseYouTubeLiveTests: XCTestCase {
    private var app: XCUIApplication!
    private var sheet: XCUIElement { app.sheets.firstMatch }
    private var rows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "downloads.row") }
    private var doneRows: XCUIElementQuery { app.descendants(matching: .any).matching(identifier: "downloads.row.done") }

    static let musicLink = "https://music.youtube.com/watch?v=raBobo3GZYA&si=gate"
    static let videoLink = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
    static let shortLink = "https://youtu.be/hTWKbfoikeg?si=gateCheck123"
    static let albumLink = "https://music.youtube.com/browse/MPREb_dcYZhAh5urI" // a batch: songs wait their turn
    static let unavailableLink = "https://www.youtube.com/watch?v=aaaaaaaaaaa"

    // A failed assertion ends the test without running `defer`, so the app is quit here (left running, it would keep
    // downloading and the script's leftover-process check would see its tools).
    override func tearDown() async throws {
        if let app, app.state != .notRunning { app.terminate() }
    }

    func testLiveYouTubeOnTheReleaseBuild() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SMP_RELEASE_APP"], !path.isEmpty, environment["SMP_LIVE_YOUTUBE"] == "1" else {
            throw XCTSkip("Set SMP_RELEASE_APP and SMP_LIVE_YOUTUBE=1 (scripts/release-youtube-check.sh)")
        }
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchArguments = ["-SMPInMemoryDatabase", "YES", "-SMPEphemeralDefaults", "YES", "-ApplePersistenceIgnoreState", "YES",
                               "-SMPLibraryFolder", "SMP_TEMP/GateYouTube-\(UUID().uuidString.prefix(8))"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the main window opens")

        // 1. First use: Set Up fetches and verifies the components, then the review step shows.
        openSheet(link: Self.musicLink)
        let setUp = app.buttons["download.setup"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 30), "first use offers Set Up (are the components still installed?)")
        let started = Date()
        setUp.click()
        XCTAssertTrue(field("tag.title").waitForExistence(timeout: 180), "after setup the info is fetched and the review shows")
        report("setup + first info: \(Int(Date().timeIntervalSince(started))) s")
        report("YT Music review: \(tags())")
        XCTAssertFalse(value("tag.album").isEmpty, "a YouTube Music song has its album")
        startDownload()

        // 2–3. A music video and a short link.
        for link in [Self.videoLink, Self.shortLink] {
            openSheet(link: link)
            XCTAssertTrue(field("tag.title").waitForExistence(timeout: 90), "the review step for \(link)")
            report("review \(link): \(tags())")
            XCTAssertFalse(value("tag.title").isEmpty)
            XCTAssertFalse(value("tag.artist").isEmpty)
            startDownload()
        }
        openDownloads()
        expectation(for: NSPredicate(format: "count == 3"), evaluatedWith: doneRows)
        waitForExpectations(timeout: 300)

        // 4. Tags in Get Info: every saved song has its tags, and an edit is written to the file.
        for index in 0..<3 {
            let read = getInfo(row: index) { [self] in tags() }
            report("Get Info row \(index): \(read)")
        }
        _ = getInfo(row: 0) { [self] () -> String in
            replace(field("tag.album"), with: "Gate Album")
            return ""
        }
        let edited = getInfo(row: 0, confirm: false) { [self] in value("tag.album") }
        XCTAssertEqual(edited, "Gate Album", "the Get Info edit was written to the file")

        // 5–6. Errors: an unavailable video, and a private one when a link is given.
        expectError(link: Self.unavailableLink, title: "Video Unavailable")
        if let privateLink = environment["SMP_LIVE_PRIVATE_URL"], !privateLink.isEmpty {
            expectError(link: privateLink, title: "This Video Is Private")
        } else {
            report("private video: skipped (set SMP_LIVE_PRIVATE_URL)")
        }

        // 7. Cancel: an album downloads as a batch, so some of its songs are still waiting or downloading; cancel one.
        openSheet(link: Self.albumLink)
        let items = app.checkBoxes.matching(identifier: "download.playlist.item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 90), "the album's checklist")
        report("album: \(items.count) songs")
        startDownload()
        openDownloads()
        let cancel = rows.buttons.matching(NSPredicate(format: "label == %@ OR title == %@", "Cancel Download", "Cancel Download")).firstMatch
        if !cancel.waitForExistence(timeout: 20) {
            for row in rows.allElementsBoundByIndex { report("row: \(texts(of: row))") }
            XCTFail("no download was still running to cancel")
            return
        }
        report("cancel button: hittable \(cancel.isHittable), frame \(cancel.frame)")
        cancel.click()
        // (Row texts carry their string in `value`, not `label`; the subscript matches either.)
        let cancelled = rows.staticTexts["Cancelled"].firstMatch
        if !cancelled.waitForExistence(timeout: 10) {
            for row in rows.allElementsBoundByIndex { report("row after the click: \(texts(of: row))") }
            // Diagnose: the row's context menu has Cancel too.
            if let running = rows.allElementsBoundByIndex.first(where: { $0.buttons["Cancel Download"].exists }) {
                running.rightClick()
                app.menuItems["Cancel"].firstMatch.click()
                report("cancelled from the context menu instead: \(cancelled.waitForExistence(timeout: 10))")
            }
            XCTFail("clicking Cancel Download didn't cancel")
        }
        report("cancelled one album song")

        // 8. Quit while the rest of the album downloads: the app asks, cancels them and quits. The script then checks
        // that no yt-dlp or QuickJS process is left.
        app.typeKey("q", modifierFlags: .command)
        let quit = app.buttons["Quit"].firstMatch // the alert's button ("Cancel N downloads and quit?")
        XCTAssertTrue(quit.waitForExistence(timeout: 10), "quitting with downloads running asks first")
        quit.click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 20), "the app quits after cancelling its downloads")
        report("quit with downloads running: done")
        // Leftover processes are checked by the script after the app quits.
    }

    // MARK: Steps

    /// ⇧⌘D, type the link, Continue.
    private func openSheet(link: String) {
        app.typeKey("d", modifierFlags: [.command, .shift])
        let field = app.textFields["download.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the download sheet opens on ⇧⌘D")
        field.click()
        field.typeText(link)
        app.buttons["download.continue"].click()
    }

    private func startDownload() {
        app.buttons["download.start"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10), "Download closes the sheet")
    }

    private func expectError(link: String, title: String) {
        openSheet(link: link)
        XCTAssertTrue(app.element("download.error").waitForExistence(timeout: 90), "an error for \(link)")
        XCTAssertTrue(app.anyItem(title).exists, "the error says “\(title)”")
        report("error \(link): \(title)")
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
    }

    private func openDownloads() {
        let row = app.sidebar.item("Downloads")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the Downloads row in the sidebar")
        row.click()
    }

    /// Opens Get Info for a Downloads row, reads (or edits) it, then OK or Cancel.
    private func getInfo(row index: Int, confirm: Bool = true, _ body: () -> String) -> String {
        openDownloads()
        rows.element(boundBy: index).rightClick()
        app.menuItems["downloads.menu.getInfo"].click()
        XCTAssertTrue(field("tag.title").waitForExistence(timeout: 15), "Get Info opens for download row \(index)")
        let result = body()
        sheet.buttons[confirm ? "OK" : "Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 15))
        return result
    }

    // MARK: Helpers

    private func field(_ identifier: String) -> XCUIElement { sheet.textFields[identifier].firstMatch }

    private func value(_ identifier: String) -> String { field(identifier).value as? String ?? "" }

    private func tags() -> String {
        ["title", "artist", "album", "albumArtist", "year", "genre"].map { "\($0)=\(value("tag.\($0)"))" }.joined(separator: " | ")
    }

    private func texts(of row: XCUIElement) -> [String] {
        row.staticTexts.allElementsBoundByIndex.map { ($0.value as? String) ?? $0.label }
    }

    private func replace(_ element: XCUIElement, with text: String) {
        element.click()
        element.typeKey("a", modifierFlags: .command)
        element.typeText(text)
    }

    private func report(_ line: String) {
        print("GATE-YT \(line)")
    }
}
