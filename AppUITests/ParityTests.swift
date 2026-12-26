import XCTest

/// Parity review regressions and features (docs/review/android-parity.md).
@MainActor
final class ParityTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
        app = UITest.makeApp()
        app.launch()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    // MARK: Helpers

    private func play(_ title: String) {
        let row = app.songRow(title)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "“\(title)” in Songs")
        row.doubleClick()
        let playerTitle = app.element("player.title")
        expectation(for: NSPredicate(format: "label == %@", title), evaluatedWith: playerTitle)
        waitForExpectations(timeout: 5)
    }

    // MARK: ⌘I on the selection (P0)

    func testGetInfoShortcutOpensTheSelectedSongNotThePlayingOne() {
        play("Morning Light")
        let other = app.songRow("Polar Drift")
        other.click()
        app.typeKey("i", modifierFlags: .command)
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "Get Info sheet")
        let title = sheet.textFields.firstMatch // Details › Title
        XCTAssertTrue(title.waitForExistence(timeout: 5), "Title field")
        XCTAssertEqual(title.value as? String, "Polar Drift")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }
}
