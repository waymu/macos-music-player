import XCTest

/// The Songs table's column layout is remembered across relaunches, saved once it settles rather than on every
/// change (audit L2). Runs on scratch settings that survive a relaunch (not the user's).
final class ColumnLayoutTests: CoverageTestCase {
    private static let scratchState = "ColumnLayoutTests"

    override func makeApp() -> XCUIApplication {
        let app = UITest.makeApp()
        app.launchArguments += ["-SMPScratchState", Self.scratchState, "-SMPResetScratchState", "YES"]
        return app
    }

    func testAResizedColumnIsRememberedAcrossRelaunch() {
        let table = element("songs.table")
        let title = table.buttons["Title"]
        waitFor(title, "the Title column header")
        let start = title.frame.width
        let edge = title.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -1, dy: 0))
        edge.press(forDuration: 0.1, thenDragTo: edge.withOffset(CGVector(dx: -60, dy: 0)))
        waitUntil("the Title column narrower (\(start) → \(title.frame.width))") { title.frame.width < start - 30 }
        Thread.sleep(forTimeInterval: 1) // past the save's settle time
        // What the table shows when the app quits (after any adjustment of its own once the drag ended) is what it
        // must show again.
        let resized = title.frame.width
        let before = columnWidths(in: table)

        app.terminate()
        app = UITest.makeApp()
        app.launchArguments += ["-SMPScratchState", Self.scratchState]
        app.launch()
        waitForLibrary()
        let again = element("songs.table").buttons["Title"]
        waitFor(again, "the Title column header after relaunch")
        // The resize is kept, though not to the point: a narrowed column leaves the table room to spare, and the table
        // shares it out among its flexible columns when it lays out again at launch (measured on main 68d66a1 after a
        // 60 pt drag: Title, Artist and Album +20 pt each). A lost layout would bring back the original width.
        XCTAssertLessThan(
            again.frame.width, start - 30,
            "the Title column keeps its resize (\(start) → \(resized)); columns before quitting \(before), after relaunch \(columnWidths(in: element("songs.table")))"
        )
    }

    /// Every header's width, and the table's, for the failure message.
    private func columnWidths(in table: XCUIElement) -> String {
        let headers = table.buttons.allElementsBoundByIndex.map { button in
            "\(button.title.isEmpty ? button.label : button.title) \(button.frame.width)" // header cells carry their name as the title
        }
        return headers.joined(separator: ", ") + " (table \(table.frame.width))"
    }
}
