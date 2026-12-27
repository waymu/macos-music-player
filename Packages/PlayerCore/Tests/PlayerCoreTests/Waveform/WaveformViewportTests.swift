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

    @Test func timeAndXAreInverses() {
        let viewport = viewport()
        #expect(viewport.x(for: 100) == 0 && viewport.x(for: 110) == 1_000)
        #expect(viewport.visibleDuration == 10 && viewport.endTime == 110)
        for x in [-50.0, 0, 1, 333.3, 999.9, 1_200] {
            #expect(isClose(viewport.x(for: viewport.time(at: x)), x))
        }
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

    @Test func repeatedPinchingIsStable() {
        var viewport = viewport(pointsPerSecond: 50, startTime: 120)
        let anchored = viewport.time(at: 400)
        for _ in 0..<100 { viewport.zoom(by: 1.02, around: 400) }
        for _ in 0..<100 { viewport.zoom(by: 1 / 1.02, around: 400) }
        #expect(isClose(viewport.pointsPerSecond, 50, tolerance: 1e-6))
        #expect(isClose(viewport.time(at: 400), anchored, tolerance: 1e-6))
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

    @Test func zoomingOutNearAnEndStopsAtTheEnd() {
        var viewport = viewport(pointsPerSecond: 100, startTime: 0.5)
        viewport.zoom(by: 0.5, around: 500) // would start before 0
        #expect(viewport.startTime == 0)
        var atEnd = self.viewport(pointsPerSecond: 100, startTime: 289)
        atEnd.zoom(by: 0.5, around: 500) // would end after 300
        #expect(isClose(atEnd.endTime, 300))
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

    @Test func centeringFollowsThePlayheadWithinTheEnds() {
        var viewport = viewport()
        viewport.center(on: 200)
        #expect(viewport.startTime == 195)
        viewport.center(on: 1)
        #expect(viewport.startTime == 0)
        viewport.center(on: 299)
        #expect(viewport.startTime == 290)
    }

    @Test func zoomToShowARangeWithMargins() {
        var viewport = WaveformViewport(duration: 300, width: 1_000)
        viewport.zoom(toShow: 60...70, margin: 0.1) // 12 s visible: 59…71
        #expect(isClose(viewport.visibleDuration, 12))
        #expect(isClose(viewport.startTime, 59))
        viewport.zoom(toShow: 0...0.01) // tiny: limited by the maximum zoom, kept in the track
        #expect(viewport.pointsPerSecond == WaveformViewport.defaultMaximumPointsPerSecond)
        #expect(viewport.startTime == 0)
        viewport.zoom(toShow: -100...1_000) // more than the track: fitted
        #expect(viewport.isZoomedToFit)
    }

    @Test func resizingKeepsAFittedViewFitted() {
        var fitted = WaveformViewport(duration: 300, width: 1_000)
        fitted.resize(width: 600)
        #expect(fitted.isZoomedToFit && fitted.endTime == 300)

        var zoomed = viewport(pointsPerSecond: 100, startTime: 295 - 10) // 285…295
        zoomed.resize(width: 2_000) // 20 s at the same zoom would pass the end
        #expect(zoomed.pointsPerSecond == 100)
        #expect(zoomed.startTime == 280 && zoomed.endTime == 300)

        var tooWide = viewport(pointsPerSecond: 10, startTime: 0)
        tooWide.resize(width: 10_000) // the zoom is now below fit: fitted
        #expect(tooWide.pointsPerSecond == tooWide.minimumPointsPerSecond)
    }

    @Test func aTrackShorterThanTheMaximumZoomStillFits() {
        var viewport = WaveformViewport(duration: 0.1, width: 1_000) // fit = 10,000 pt/s
        #expect(viewport.pointsPerSecond == 10_000)
        viewport.zoom(by: 2, around: 0)
        #expect(viewport.pointsPerSecond == 10_000 && viewport.startTime == 0)
    }

    @Test func degenerateViewportsAreSafe() {
        for (duration, width) in [(0.0, 1_000.0), (300, 0), (.nan, 500), (-5, .infinity)] {
            var viewport = WaveformViewport(duration: duration, width: width)
            viewport.zoom(by: 2, around: 10)
            viewport.scroll(by: 100)
            viewport.center(on: 50)
            viewport.zoom(toShow: 1...2)
            #expect(viewport.startTime == 0)
            #expect(viewport.x(for: 10).isFinite && viewport.time(at: 10).isFinite)
            #expect(viewport.hitTest(x: 0, sections: [LoopSection(start: 0, end: 1)]) == nil)
        }
    }

    // MARK: Limits and rubber band

    @Test func theZoomLimitIsFourPointsPerLevelZeroBucket() {
        #expect(WaveformViewport.maximumPointsPerSecond(sampleRate: 44_100, bucketSize: 256) == 689.0625)
        #expect(abs(WaveformViewport.defaultMaximumPointsPerSecond - 689.0625) < 1, "the default is the 44.1 kHz limit")
        #expect(WaveformViewport.maximumPointsPerSecond(sampleRate: 48_000, bucketSize: 256) == 750)
        #expect(WaveformViewport.maximumPointsPerSecond(sampleRate: 44_100, bucketSize: 1_024) == 172.265625, "a long track's doubled buckets")
        for (sampleRate, bucketSize) in [(0.0, 256), (-44_100, 256), (.nan, 256), (.infinity, 256), (44_100, 0), (44_100, -256)] {
            #expect(WaveformViewport.maximumPointsPerSecond(sampleRate: sampleRate, bucketSize: bucketSize) == 690)
        }
        // It limits a viewport like any maximum.
        var viewport = WaveformViewport(duration: 300, width: 1_000,
                                        maximumPointsPerSecond: WaveformViewport.maximumPointsPerSecond(sampleRate: 48_000, bucketSize: 512))
        viewport.zoom(by: 1e6, around: 0)
        #expect(viewport.pointsPerSecond == 375)
    }

    @Test func rubberBandFollowsTheCurve() {
        #expect(WaveformViewport.rubberBand(0, dimension: 500) == 0)
        #expect(isClose(WaveformViewport.rubberBand(100, dimension: 100), 0.55 * 100 * 100 / (100 + 0.55 * 100)))
        #expect(abs(WaveformViewport.rubberBand(1e-6, dimension: 500) / 1e-6 - 0.55) < 1e-6, "1 : 0.55 at first")
        // Odd: pulling past the start mirrors pulling past the end.
        for overscroll in [0.1, 1, 37, 500, 12_345] {
            #expect(WaveformViewport.rubberBand(-overscroll, dimension: 500) == -WaveformViewport.rubberBand(overscroll, dimension: 500))
        }
    }

    @Test func rubberBandIsMonotonicAndStaysBelowTheDimension() {
        for dimension in [1.0, 236, 1_000] {
            var previous = 0.0
            for step in 1...2_000 {
                let overscroll = Double(step) * dimension / 100 // up to 20 widths
                let offset = WaveformViewport.rubberBand(overscroll, dimension: dimension)
                #expect(offset > previous && offset < dimension, "\(overscroll) in \(dimension)")
                previous = offset
            }
            #expect(WaveformViewport.rubberBand(1e6 * dimension, dimension: dimension) < dimension)
            #expect(WaveformViewport.rubberBand(1e300, dimension: dimension) <= dimension, "no overflow")
            #expect(WaveformViewport.rubberBand(.greatestFiniteMagnitude, dimension: dimension) <= dimension)
        }
    }

    @Test func rubberBandIgnoresInvalidInput() {
        for (overscroll, dimension) in [(Double.nan, 500.0), (.infinity, 500), (-Double.infinity, 500), (50, 0), (50, -500), (50, .nan), (50, .infinity)] {
            #expect(WaveformViewport.rubberBand(overscroll, dimension: dimension) == 0, "\(overscroll), \(dimension)")
        }
    }

    // MARK: Peaks

    private let fiveMinutes = WaveformPeaks(
        sampleRate: 44_100, frameCount: 13_230_000,
        minimums: [Float](repeating: -0.5, count: 51_680), maximums: [Float](repeating: 0.5, count: 51_680)
    )

    @Test func levelIsTheCoarsestWithBucketsNoWiderThanAPixel() {
        let fitted = WaveformViewport(duration: 300, width: 1_000)
        // 13,230 frames per point: 8,192-frame buckets (level 5) fit, 16,384 don't.
        #expect(fitted.level(in: fiveMinutes) == 5)
        #expect(fitted.level(in: fiveMinutes, displayScale: 2) == 4, "Retina: twice the pixels, one level finer")
        var zoomed = fitted
        zoomed.zoom(toPointsPerSecond: 2_000, around: 0) // capped at 690 pt/s, 64 frames per point: finer than level 0
        #expect(zoomed.pointsPerSecond == WaveformViewport.defaultMaximumPointsPerSecond)
        #expect(zoomed.level(in: fiveMinutes) == 0)
        zoomed.zoom(toPointsPerSecond: 44_100.0 / 1_024, around: 0) // exactly 1,024 frames per point
        #expect(zoomed.level(in: fiveMinutes) == 2)
        #expect(fitted.level(in: fiveMinutes, displayScale: .nan) == 5)
    }

    @Test func visibleBucketsCoverTheVisibleTime() {
        var viewport = WaveformViewport(duration: 300, width: 1_000)
        #expect(viewport.visibleBuckets(in: fiveMinutes, level: 0) == 0..<51_680)
        #expect(viewport.visibleBuckets(in: fiveMinutes, level: 16) == 0..<1)
        viewport.zoom(toPointsPerSecond: 100, around: 0)
        viewport.scroll(toStartTime: 100) // 100…110 s = frames 4,410,000…4,851,000
        #expect(viewport.visibleBuckets(in: fiveMinutes, level: 0) == 17_226..<18_950) // ⌊4,410,000/256⌋ … ⌈4,851,000/256⌉
        #expect(viewport.visibleBuckets(in: fiveMinutes, level: 3) == 2_153..<2_369)
        #expect(viewport.visibleBuckets(in: fiveMinutes, level: 99) == 0..<0)
        // Partial peaks (still loading) clamp to what's there.
        let partial = WaveformPeaks(sampleRate: 44_100, frameCount: 256 * 1_000,
                                    minimums: [Float](repeating: 0, count: 1_000), maximums: [Float](repeating: 0, count: 1_000))
        #expect(viewport.visibleBuckets(in: partial, level: 0) == 1_000..<1_000)
    }
}
