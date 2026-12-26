import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testLaunches() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-SMPInMemoryDatabase", "YES", "-SMPEphemeralDefaults", "YES", "-SMPLibraryFolder", "/private/tmp/SimpleMusicPlayerFixtures"]
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.outlines.firstMatch.staticTexts["Songs"].waitForExistence(timeout: 5))
        app.terminate()
    }
}
