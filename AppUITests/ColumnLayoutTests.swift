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
        let title = element("songs.table").buttons["Title"]
        waitFor(title, "the Title column header")
        let start = title.frame.width
        let edge = title.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -1, dy: 0))
        edge.press(forDuration: 0.1, thenDragTo: edge.withOffset(CGVector(dx: -60, dy: 0)))
        waitUntil("the Title column narrower (\(start) → \(title.frame.width))") { title.frame.width < start - 30 }
        let resized = title.frame.width
        Thread.sleep(forTimeInterval: 1) // past the save's settle time

        app.terminate()
        app = UITest.makeApp()
        app.launchArguments += ["-SMPScratchState", Self.scratchState]
        app.launch()
        waitForLibrary()
        let again = element("songs.table").buttons["Title"]
        waitFor(again, "the Title column header after relaunch")
        XCTAssertEqual(again.frame.width, resized, accuracy: 2, "the Title column keeps its width")
    }
}
