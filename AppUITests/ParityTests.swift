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

    private func clickMenu(_ menu: String, _ path: String...) {
        var container = app.menuBars.menuBarItems[menu]
        container.click()
        for (index, title) in path.enumerated() {
            let item = container.menuItems[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "menu item \(title)")
            if index == path.count - 1 { item.click() } else { item.hover(); container = item }
        }
    }

    // MARK: Stop After Current Song / sleep timer

    func testStopAfterCurrentSongShowsTheChipAndTurnOffClearsIt() {
        play("Morning Light")
        clickMenu("Controls", "Stop After Current Song")
        let chip = app.buttons["player.sleepTimer"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the stop chip appears")
        XCTAssertEqual(chip.label, "Stop After Current Song")
        chip.click()
        XCTAssertTrue(app.popovers.staticTexts["Playback stops after this song"].waitForExistence(timeout: 5))
        app.popovers.buttons["Turn Off"].click()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: chip)
        waitForExpectations(timeout: 5)
    }

    func testFinishCurrentSongIsOfferedInTheMenuAndTheSheet() {
        clickMenu("Controls", "Sleep Timer", "Finish Current Song")
        clickMenu("Controls", "Sleep Timer", "Custom…")
        let checkbox = app.sheets.checkBoxes["Finish the current song"]
        XCTAssertTrue(checkbox.waitForExistence(timeout: 5), "sleep timer sheet")
        XCTAssertEqual(checkbox.value as? Int, 1, "the menu toggle and the sheet share one setting")
        checkbox.click()
        XCTAssertEqual(checkbox.value as? Int, 0)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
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
