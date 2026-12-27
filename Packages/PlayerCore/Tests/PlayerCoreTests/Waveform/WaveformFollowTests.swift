import Foundation
import Testing
@testable import PlayerCore

/// Follow-playhead paging: the loop rule, the playhead rule, fitted views, clamping and stability.
@Suite("WaveformFollow")
struct WaveformFollowTests {
    /// A 5-minute track in a 1,000-point view at 100 pt/s (10 s visible), showing `startTime`…`startTime + 10`.
    private func viewport(startTime: TimeInterval = 100) -> WaveformViewport {
        var viewport = WaveformViewport(duration: 300, width: 1_000)
        viewport.zoom(toPointsPerSecond: 100, around: 0)
        viewport.scroll(toStartTime: startTime)
        return viewport
    }

    private func follow(_ playhead: TimeInterval, loop: ClosedRange<TimeInterval>? = nil, in viewport: WaveformViewport) -> TimeInterval? {
        WaveformFollow.startTime(playhead: playhead, activeLoop: loop.map { LoopSection(start: $0.lowerBound, end: $0.upperBound) }, viewport: viewport)
    }

    private func isClose(_ a: TimeInterval?, _ b: TimeInterval) -> Bool {
        a.map { abs($0 - b) < 1e-9 } ?? false
    }

    @Test func aFittedViewNeverMoves() {
        let fitted = WaveformViewport(duration: 300, width: 1_000)
        for playhead in [0.0, 150, 299, 400] {
            #expect(follow(playhead, in: fitted) == nil)
            #expect(follow(playhead, loop: 10...20, in: fitted) == nil)
        }
    }

    // MARK: Rule 2: the playhead

    @Test func thePlayheadMovesFreelyBetweenFiveAndNinetyPercent() {
        let viewport = viewport()
        for playhead in [100.5, 101, 105, 108.9, 109] {
            #expect(follow(playhead, in: viewport) == nil, "\(playhead)")
        }
    }

    @Test func leavingTheRangePagesSoThePlayheadSitsAtTenPercent() {
        let viewport = viewport()
        #expect(isClose(follow(109.1, in: viewport), 108.1), "playing past 90%")
        #expect(isClose(follow(100.4, in: viewport), 99.4), "behind the 5% line")
        #expect(isClose(follow(200, in: viewport), 199), "a seek ahead")
        #expect(isClose(follow(42, in: viewport), 41), "a seek back, or a loop wrap behind the view")
    }

    @Test func pagesStopAtTheEndsOfTheTrack() {
        // At the end, the playhead plays out to 100% without paging.
        #expect(follow(299.5, in: viewport(startTime: 290)) == nil)
        // A page that would pass the end stops there.
        #expect(follow(294.5, in: viewport(startTime: 285)) == 290)
        // At the start, a playhead in the first 5% stays put; a seek to 0 from later pages to 0.
        #expect(follow(0.2, in: viewport(startTime: 0)) == nil)
        #expect(follow(0, in: viewport(startTime: 50)) == 0)
        // Outside the track it counts as at the nearer end.
        #expect(follow(-5, in: viewport(startTime: 0)) == nil)
        #expect(follow(400, in: viewport(startTime: 50)) == 290)
    }

    // MARK: Rule 1: the active loop

    @Test func aLoopThatFitsHoldsTheViewStillThroughItsRepeats() {
        let viewport = viewport()
        let loop = 100.2...108.0 // 78% of the width
        // Anywhere in the loop, including spots where rule 2 would page (2%), and the end during a pause.
        for playhead in [100.2, 100.3, 104, 107.9, 108] {
            #expect(follow(playhead, loop: loop, in: viewport) == nil, "\(playhead)")
        }
        // The display extrapolates a little past the end before the wrap: still nothing.
        #expect(follow(108.05, loop: loop, in: viewport) == nil)
        // A loop of exactly 90% that fills the view to its right edge, with the same overshoot.
        #expect(follow(110.05, loop: 101...110, in: viewport) == nil)
    }

    @Test func aLoopPartlyOrWhollyOutOfViewIsPagedToStartAtTenPercent() {
        let viewport = viewport()
        #expect(isClose(follow(108.5, loop: 108...112, in: viewport), 107), "its end is cut off")
        #expect(isClose(follow(99.5, loop: 99...103, in: viewport), 98), "its start is cut off")
        // Next Loop jumps to a loop off-screen: the playhead lands at 10%, as rule 2 would put it.
        #expect(isClose(follow(200, loop: 200...205, in: viewport), 199))
        #expect(isClose(follow(200, in: viewport), 199))
    }

    @Test func aLoopWiderThanNinetyPercentFollowsThePlayhead() {
        let loop = 100.0...112 // 120% of the width
        #expect(follow(105, loop: loop, in: viewport()) == nil)
        #expect(isClose(follow(109.5, loop: loop, in: viewport()), 108.5))
        // Its wrap lands behind the paged view: back to the loop's start at 10%.
        #expect(isClose(follow(100, loop: loop, in: viewport(startTime: 108.5)), 99))
    }

    @Test func aLeadInIsKeptInViewWithItsLoopOnceBothFit() {
        let viewport = viewport()
        let loop = 115.0...118
        // From 108, the lead-in and the loop span 10 s, more than 90%: rule 2, and 108 is at 80%.
        #expect(follow(108, loop: loop, in: viewport) == nil)
        // From 109.5 they span 8.5 s: the view pages to show both, the playhead at 10%.
        let paged = follow(109.5, loop: loop, in: viewport)
        #expect(isClose(paged, 108.5))
        // From there, it holds still through the lead-in and the repeats.
        let moved = self.viewport(startTime: paged ?? 0)
        for playhead in [110.0, 114, 115, 117.9, 118, 115] {
            #expect(follow(playhead, loop: loop, in: moved) == nil, "\(playhead)")
        }
        // A lead-in from far away follows the playhead.
        #expect(follow(150, loop: 200...205, in: self.viewport(startTime: 145)) == nil)
    }

    @Test func aLoopPastTheEndOfTheTrackIsKeptWithinTheTrack() {
        let atEnd = follow(296, loop: 295...310, in: viewport(startTime: 285))
        #expect(atEnd == 290)
        #expect(follow(296, loop: 295...310, in: viewport(startTime: 290)) == nil)
    }

    @Test func degenerateInputStays() {
        #expect(follow(.nan, in: viewport()) == nil)
        #expect(follow(.infinity, in: viewport()) == nil)
        #expect(follow(5, in: WaveformViewport(duration: 0, width: 1_000)) == nil)
        #expect(follow(5, in: WaveformViewport(duration: 300, width: 0)) == nil)
        // A loop with non-finite or empty bounds is ignored (rule 2 applies).
        let viewport = viewport()
        #expect(isClose(WaveformFollow.startTime(playhead: 109.5, activeLoop: LoopSection(start: .nan, end: 105), viewport: viewport), 108.5))
        #expect(isClose(follow(109.5, loop: 105...105, in: viewport), 108.5))
    }

    /// Whatever the input, a page lands inside the track and somewhere the rules are satisfied: asking again from
    /// there says stay. Deterministic pseudo-random viewports, playheads and loops.
    @Test func pagesAreClampedAndStable() {
        var state: UInt64 = 7
        func random(_ range: ClosedRange<Double>) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double(state >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
        }
        for _ in 0..<2_000 {
            let duration = random(5...4_000)
            var viewport = WaveformViewport(duration: duration, width: random(100...2_000))
            viewport.zoom(by: random(1...500), around: random(0...viewport.width))
            let playhead = random(-10...(duration + 10))
            let start = random(-10...(duration + 10))
            let loop = random(0...1) < 0.5 ? LoopSection(start: start, end: start + random(0.5...120)) : nil
            guard let paged = WaveformFollow.startTime(playhead: playhead, activeLoop: loop, viewport: viewport) else { continue }
            #expect(paged >= 0 && paged <= max(0, duration - viewport.visibleDuration) + 1e-9)
            var moved = viewport
            moved.scroll(toStartTime: paged)
            #expect(WaveformFollow.startTime(playhead: playhead, activeLoop: loop, viewport: moved) == nil,
                    "duration \(duration), view \(viewport.startTime)+\(viewport.visibleDuration), playhead \(playhead), loop \(String(describing: loop))")
        }
    }
}
