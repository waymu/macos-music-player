import XCTest

/// Open With from Finder (docs/design/open-with.md, deep pass T-P4). XCUITest can't hand several files to the app
/// the way Finder does, so the app opens them at launch through the Debug-only `-SMPOpenFiles` argument, which takes
/// the same path as Finder's open event (`AppModel.open`). That the queue is left alone is unit-tested
/// (PlayerCore `TransientPlaybackTests`); the in-memory library starts with an empty one.
@MainActor
final class OpenWithTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        waitOutTransientOverlays()
    }

    override func tearDown() async throws {
        app?.terminate()
    }

    /// Two files outside the library around one library song: all three play, in Finder's order, and Next past the
    /// last goes back to the queue (empty here: "Not Playing").
    func testLibraryAndOutsideFilesMixedPlayInFinderOrder() {
        let fixtures = UITest.fixtureFolder
        app = UITest.makeApp(libraryFolder: "\(fixtures)/Aurora Fields")
        app.launchArguments += ["-SMPOpenFiles", [
            "\(fixtures)/Night Owls/Midnight Sessions/01 Insomnia.mp3",
            "\(fixtures)/Aurora Fields/Northern Lights (2019)/02 Polar Drift.mp3",
            "\(fixtures)/Night Owls/Midnight Sessions/03 Afterglow.mp3",
        ].joined(separator: ":")]
        app.launch()

        expectNowPlaying("Insomnia", "From Finder · 1 of 3 · Night Owls", timeout: 15)
        let next = app.buttons["player.next"]
        next.click()
        expectNowPlaying("Polar Drift", "From Finder · 2 of 3 · Aurora Fields")
        next.click()
        expectNowPlaying("Afterglow", "From Finder · 3 of 3 · Night Owls")
        next.click()
        XCTAssertTrue(app.element("player.bar").staticTexts["Not Playing"].waitForExistence(timeout: 5), "back to the (empty) queue")
        XCTAssertFalse(app.element("player.fromFinder").exists)
    }

    private func expectNowPlaying(_ title: String, _ subtitle: String, timeout: TimeInterval = 5) {
        let shows = { (text: String) in NSPredicate(format: "value == %@ OR label == %@", text, text) }
        expectation(for: shows(title), evaluatedWith: app.element("player.title"))
        expectation(for: shows(subtitle), evaluatedWith: app.element("player.fromFinder"))
        waitForExpectations(timeout: timeout)
    }
}
