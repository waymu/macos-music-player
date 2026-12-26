import AppKit
import XCTest

/// YouTube downloads end to end with the offline fake engine (`-SMPFakeDownloader <scenario>`): no network, no XPC.
/// Downloads go to a writable library folder inside the app's own temporary folder (`SMP_TEMP/…`).
@MainActor
final class DownloadTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    private func launch(_ scenario: String, folders: String = "SMP_TEMP/UITestDownloads-\(UUID().uuidString)", extra: [String] = []) {
        app = UITest.makeApp(libraryFolder: folders)
        app.launchArguments += ["-SMPFakeDownloader", scenario] + extra
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
    }

    private var sheet: XCUIElement { app.sheets.firstMatch }

    /// ⇧⌘D, type the link, Continue.
    private func openSheet(link: String) {
        app.typeKey("d", modifierFlags: [.command, .shift])
        let field = app.textFields["download.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the download sheet opens on ⇧⌘D")
        field.click()
        field.typeText(link)
        app.buttons["download.continue"].click()
    }

    /// A tag field by its identifier (`tag.title`, `tag.artist`, `tag.album`, …).
    private func field(_ identifier: String) -> XCUIElement {
        sheet.textFields[identifier].firstMatch
    }

    private func replace(_ element: XCUIElement, with text: String) {
        element.click()
        element.typeKey("a", modifierFlags: .command)
        element.typeText(text)
    }

    private func openDownloads() {
        let row = app.sidebar.item("Downloads")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the Downloads row appears once there's a download")
        row.click()
    }

    // MARK: Tests

    func testDownloadReviewDoneAndGetInfoEditPersists() {
        launch("success")
        openSheet(link: "https://youtu.be/dQw4w9WgXcQ?si=uitest")
        let title = field("tag.title")
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the review step shows the tag fields")
        XCTAssertEqual(title.value as? String, "Test Song", "the title is inferred from “Test Artist - Test Song (Official Video)”")
        XCTAssertEqual(field("tag.artist").value as? String, "Test Artist")
        XCTAssertTrue(app.element("download.source").exists, "the source line shows what was inferred")
        replace(title, with: "UI Test Song")
        app.buttons["download.start"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Download closes the sheet right away")

        openDownloads()
        XCTAssertTrue(app.element("downloads.row.done").waitForExistence(timeout: 20), "the download finishes")
        // The saved song shows up in the library and can be edited with Get Info like any other file.
        app.element("downloads.row").rightClick()
        app.menuItems["downloads.menu.getInfo"].click()
        let album = sheet.textFields["tag.album"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10), "Get Info opens for the downloaded song")
        XCTAssertEqual(sheet.textFields["tag.title"].firstMatch.value as? String, "UI Test Song")
        replace(album, with: "UI Album")
        sheet.buttons["OK"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        app.element("downloads.row").rightClick()
        app.menuItems["downloads.menu.getInfo"].click()
        XCTAssertTrue(sheet.textFields["tag.album"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(sheet.textFields["tag.album"].firstMatch.value as? String, "UI Album", "the Get Info edit was written to the file")
        sheet.buttons["Cancel"].click()
    }

    func testErrorCalloutWithDetailsAndCopy() {
        launch("private")
        openSheet(link: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let callout = app.element("download.error")
        XCTAssertTrue(callout.waitForExistence(timeout: 10), "the error shows inline in the sheet")
        XCTAssertTrue(app.anyItem("This Video Is Private").exists, "a plain title, not yt-dlp's raw ERROR line")
        XCTAssertFalse(app.anyItem("ERROR: [youtube] dQw4w9WgXcQ: Private video. Sign in if you've been granted access to this video").exists)
        XCTAssertTrue(app.buttons["Open on YouTube"].exists, "the recovery button")
        app.element("download.error.details").click()
        let copy = app.buttons["download.error.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "Show Details reveals the details and Copy Details")
        NSPasteboard.general.clearContents()
        copy.click()
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        XCTAssertTrue(copied.contains("Private video"), "Copy Details puts the details on the pasteboard: \(copied)")
        XCTAssertTrue(copied.contains("URL: "))
    }

    func testPlaylistChecklist() {
        launch("success")
        openSheet(link: "https://music.youtube.com/playlist?list=OLAK5uy_fakeAlbumForUITests0000000000000")
        let items = app.checkBoxes.matching(identifier: "download.playlist.item")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 10), "a playlist link shows the checklist")
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(field("tag.album").value as? String, "Test Album", "album fields are prefilled")
        items.element(boundBy: 1).click()
        XCTAssertTrue(app.anyItem("2 of 3 selected").waitForExistence(timeout: 2))
        app.buttons["download.start"].click()
        openDownloads()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "downloads.row").count, 2)
        let done = app.descendants(matching: .any).matching(identifier: "downloads.row.done")
        expectation(for: NSPredicate(format: "count == 2"), evaluatedWith: done)
        waitForExpectations(timeout: 30)
    }

    func testFirstUseSetUpThenReview() {
        launch("setup")
        openSheet(link: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        let setUp = app.buttons["download.setup"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 10), "first use asks to set up the downloader")
        XCTAssertTrue(app.anyItem("Set Up YouTube Downloads").exists)
        setUp.click()
        XCTAssertTrue(field("tag.title").waitForExistence(timeout: 15), "after setup the info is fetched and the review shows")
    }

    /// Save To remembers the last folder across relaunches (test-scoped persistent state, not the user's).
    func testSaveToIsRememberedAcrossRelaunch() {
        let id = UUID().uuidString.prefix(8)
        let folders = "SMP_TEMP/SaveToA-\(id):SMP_TEMP/SaveToB-\(id)"
        app = XCUIApplication()
        app.launchArguments = ["-SMPScratchState", "DownloadSaveTo", "-SMPResetScratchState", "YES", "-SMPLibraryFolder", folders,
                               "-SMPFakeDownloader", "success", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        openSheet(link: "https://youtu.be/dQw4w9WgXcQ")
        let saveTo = app.popUpButtons["download.saveTo"]
        XCTAssertTrue(saveTo.waitForExistence(timeout: 10))
        XCTAssertTrue((saveTo.value as? String ?? "").hasPrefix("SaveToA"), "the first library folder is preselected")
        saveTo.click()
        app.menuItems["SaveToB-\(id)"].click()
        app.buttons["download.start"].click()
        openDownloads()
        XCTAssertTrue(app.element("downloads.row.done").waitForExistence(timeout: 20))
        app.terminate()

        app.launchArguments = ["-SMPScratchState", "DownloadSaveTo", "-SMPLibraryFolder", folders,
                               "-SMPFakeDownloader", "success", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        openSheet(link: "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertTrue(saveTo.waitForExistence(timeout: 10))
        XCTAssertEqual(saveTo.value as? String, "SaveToB-\(id)", "the last used folder is remembered")
        app.buttons["Cancel"].click()
    }
}

/// Release-artifact check for the downloader (opt-in, like ReleaseArtifactTests: SMP_RELEASE_APP names a Release
/// build). The Release service is built -Osize, fully stripped and without exported symbols, so this proves it still
/// launches and answers: Settings › Downloads asks it for the components' status. Throwaway state; no network.
@MainActor
final class ReleaseDownloaderTests: XCTestCase {
    func testDownloaderServiceAnswersInTheReleaseBuild() throws {
        guard let path = ProcessInfo.processInfo.environment["SMP_RELEASE_APP"], !path.isEmpty else {
            throw XCTSkip("Set SMP_RELEASE_APP to a Release build to run this check")
        }
        continueAfterFailure = false
        waitOutTransientOverlays()
        let app = XCUIApplication(url: URL(fileURLWithPath: path))
        app.launchArguments = ["-SMPInMemoryDatabase", "YES", "-SMPEphemeralDefaults", "YES", "-ApplePersistenceIgnoreState", "YES"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30), "the main window opens")
        // Right after launch the window can still be off screen for event synthesis (no display for its frame), so
        // open Settings from the menu bar rather than with ⌘, (which then goes nowhere).
        app.activate()
        let appMenu = app.menuBars.menuBarItems.element(boundBy: 1)
        XCTAssertTrue(appMenu.waitForExistence(timeout: 10))
        appMenu.click()
        let settingsItem = app.menuItems.matching(NSPredicate(format: "title BEGINSWITH %@", "Settings")).firstMatch
        XCTAssertTrue(settingsItem.waitForExistence(timeout: 5), "the app menu has Settings…")
        settingsItem.click()
        let tab = app.toolbars.buttons["Downloads"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Settings has a Downloads tab")
        tab.click()
        let components = app.descendants(matching: .any)["downloads.settings.components"].firstMatch
        XCTAssertTrue(components.waitForExistence(timeout: 10))
        let answered = NSPredicate { element, _ in
            let text = ((element as? XCUIElement)?.value as? String) ?? (element as? XCUIElement)?.label ?? ""
            return !text.isEmpty && !text.contains("Checking") && !text.contains("couldn’t be started")
        }
        expectation(for: answered, evaluatedWith: components)
        waitForExpectations(timeout: 20)
        XCTAssertEqual(app.state, .runningForeground)
    }
}

