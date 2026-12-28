import XCTest

/// Cold launch to a usable window, for the budget in v2-simple.md §8 (< 0.5 s). Opt-in (`TEST_RUNNER_SMP_PERF=1`) and
/// meant for the Release build: the gate reads the median of the 5 launches from the result.
final class PracticePerfTests: XCTestCase {
    @MainActor
    func testColdLaunch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SMP_PERF"] == "1", "Opt-in: set TEST_RUNNER_SMP_PERF=1")
        // Its own state, not the Mac's: a first launch adds the course to the sidebar and quits (saving); the measured
        // launches reopen it.
        let seed = UITest.makeApp(folder: PracticeTestCase.course, scratch: "PracticePerfTests", resetScratch: true)
        seed.launch()
        XCTAssertTrue(seed.element("tracks.list").waitForExistence(timeout: 15), "the course, added")
        seed.typeKey("q", modifierFlags: .command)
        XCTAssertTrue(seed.wait(for: .notRunning, timeout: 15), "quit")
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
            UITest.makeApp(folder: nil, scratch: "PracticePerfTests").launch()
        }
    }
}
