import XCTest

/// Opt-in CPU budgets of the loop editor (docs/design/loop-waveform-editor.md §8): playback with the waveform visible
/// costs at most 0.5 percentage points more than with it hidden, and nothing runs while paused. Run with
/// `TEST_RUNNER_SMP_PERF=1 xcodebuild test-without-building … -only-testing:SimpleMusicPlayerUITests/LoopWaveformPerformanceTests`
/// and compare the "CPU Time" lines (10 s windows: 0.05 s of CPU time is 0.5 pp of one core).
final class LoopWaveformPerformanceTests: CoverageTestCase {
    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["SMP_PERF"] == "1" else { throw XCTSkip("opt-in: TEST_RUNNER_SMP_PERF=1") }
        try await super.setUp()
    }

    func testCPUPlayingWithTheWaveformHidden() {
        play("Polar Drift")
        showInspector(.queue)
        measureTenSeconds()
    }

    func testCPUPlayingWithTheWaveformVisible() {
        play("Polar Drift")
        showInspector(.loops)
        waitFor(element("loops.waveform"), "the waveform")
        sleep(2) // loaded
        measureTenSeconds()
    }

    func testCPUPausedWithTheWaveformVisible() {
        play("Polar Drift")
        showInspector(.loops)
        waitFor(element("loops.waveform"), "the waveform")
        sleep(2)
        app.typeKey(" ", modifierFlags: []) // pause
        measureTenSeconds()
    }

    /// Set Start pressed, Set End not yet: the growing band moves like the playhead (no display link; review P1-2).
    func testCPUPlayingWhileAStartIsMarked() {
        play("Polar Drift")
        showInspector(.loops)
        waitFor(element("loops.waveform"), "the waveform")
        sleep(2)
        element("loops.setStartEnd").click() // Set Start
        measureTenSeconds()
    }

    func testCPUPausedWithTheWaveformHidden() {
        play("Polar Drift")
        showInspector(.queue)
        app.typeKey(" ", modifierFlags: []) // pause
        measureTenSeconds()
    }

    private func measureTenSeconds() {
        let options = XCTMeasureOptions()
        options.iterationCount = 1
        measure(metrics: [XCTCPUMetric(application: app)], options: options) { sleep(10) }
    }
}
