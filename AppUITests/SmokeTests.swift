import XCTest

/// The skeleton's paths end to end (the full v2 suite builds on these): the empty state, and a folder opened with
/// -SMPTestFolder, browsed into, played from and left with Back.
@MainActor
final class SmokeTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    func testFirstLaunchShowsTheEmptyState() {
        app = UITest.makeApp(folder: nil)
        app.launch()
        XCTAssertTrue(app.element("empty.openFolder").waitForExistence(timeout: 10), "the big Open a Folder button")
        XCTAssertFalse(app.element("bar.playPause").exists, "no practice bar yet")
    }

    func testBrowseIntoASubfolderPlayAFileAndGoBack() {
        app = UITest.makeApp()
        app.launch()
        let list = app.element("folder.list")
        XCTAssertTrue(list.waitForExistence(timeout: 10), "the folder list")
        let unsorted = list.item("Unsorted")
        XCTAssertTrue(unsorted.waitForExistence(timeout: 10), "a subfolder row")
        unsorted.doubleClick()
        XCTAssertTrue(app.element("header.back").waitForExistence(timeout: 5), "Back inside a subfolder")
        let file = list.item("untitled jam")
        XCTAssertTrue(file.waitForExistence(timeout: 10), "a file row, named without its extension")
        file.doubleClick()
        let title = app.element("bar.title")
        let playing = expectation(for: NSPredicate(format: "label == %@", "untitled jam"), evaluatedWith: title)
        wait(for: [playing], timeout: 10)
        app.element("header.back").click()
        XCTAssertTrue(list.item("Unsorted").waitForExistence(timeout: 5), "back in the opened folder")
        XCTAssertFalse(app.element("header.back").exists, "no Back at the top")
    }
}
