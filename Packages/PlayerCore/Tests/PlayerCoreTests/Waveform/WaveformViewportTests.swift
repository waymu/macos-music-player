import Foundation
import Testing
@testable import PlayerCore

/// Viewport math: mapping, anchored zoom, clamping, level choice and visible buckets.
@Suite("WaveformViewport")
struct WaveformViewportTests {
    private func isClose(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
        abs(a - b) <= tolerance * max(1, abs(a), abs(b))
    }

    /// A 5-minute track in an 1,000-point view, zoomed to `pointsPerSecond` with `startTime` at the left.
    private func viewport(pointsPerSecond: Double = 100, startTime: TimeInterval = 100) -> WaveformViewport {
        var viewport = WaveformViewport(duration: 300, width: 1_000)
        viewport.zoom(toPointsPerSecond: pointsPerSecond, around: 0)
        viewport.scroll(toStartTime: startTime)
        return viewport
    }

    @Test func startsFittedToTheWholeTrack() {
        let viewport = WaveformViewport(duration: 300, width: 1_000)
        #expect(viewport.pointsPerSecond == 1_000.0 / 300)
        #expect(viewport.minimumPointsPerSecond == viewport.pointsPerSecond)
        #expect(viewport.startTime == 0 && viewport.endTime == 300)
        #expect(viewport.isZoomedToFit)
        #expect(viewport.x(for: 150) == 500)
    }

    @Test(arguments: [0.0, 1, 250, 500, 999, 1_000])
    func zoomKeepsTheTimeUnderTheAnchor(anchorX: Double) {
        for factor in [1.01, 1.5, 2, 10, 0.9, 0.5] {
            var viewport = viewport(pointsPerSecond: 50, startTime: 120) // 120…140 s, far from both ends
            let anchored = viewport.time(at: anchorX)
            viewport.zoom(by: factor, around: anchorX)
            #expect(isClose(viewport.pointsPerSecond, 50 * factor))
            #expect(isClose(viewport.time(at: anchorX), anchored), "factor \(factor) at x \(anchorX)")
        }
    }

    @Test func zoomIsClampedBetweenFitAndTheMaximum() {
        var viewport = viewport()
        viewport.zoom(by: 1e6, around: 500)
        #expect(viewport.pointsPerSecond == WaveformViewport.defaultMaximumPointsPerSecond)
        viewport.zoom(by: 1e-6, around: 500)
        #expect(viewport.pointsPerSecond == viewport.minimumPointsPerSecond)
        #expect(viewport.isZoomedToFit && viewport.startTime == 0)
        for bad in [0, -2, Double.nan, .infinity] {
            let before = viewport
            viewport.zoom(by: bad, around: 500)
            #expect(viewport == before)
        }
    }

    @Test func scrollingStopsAtBothEnds() {
        var viewport = viewport()
        viewport.scroll(by: 500) // +5 s
        #expect(viewport.startTime == 105)
        viewport.scroll(by: -1e9)
        #expect(viewport.startTime == 0)
        viewport.scroll(by: 1e9)
        #expect(viewport.startTime == 290 && viewport.endTime == 300)
        viewport.scroll(toStartTime: -3)
        #expect(viewport.startTime == 0)
        viewport.scroll(by: .nan)
        #expect(viewport.startTime == 0)
    }

    // MARK: Limits and rubber band

    // MARK: Peaks

    private let fiveMinutes = WaveformPeaks(
        sampleRate: 44_100, frameCount: 13_230_000,
        minimums: [Float](repeating: -0.5, count: 51_680), maximums: [Float](repeating: 0.5, count: 51_680)
    )

}
