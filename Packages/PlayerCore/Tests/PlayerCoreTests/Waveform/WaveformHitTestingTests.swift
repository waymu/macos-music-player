import Foundation
import Testing
@testable import PlayerCore

/// Which loop part a point hits, and dragging edges and bodies.
@Suite("Waveform hit testing")
struct WaveformHitTestingTests {
    /// 10 points per second from 0 s: x = 10 × time.
    private let viewport: WaveformViewport = {
        var viewport = WaveformViewport(duration: 100, width: 1_000)
        viewport.zoom(toPointsPerSecond: 10, around: 0)
        return viewport
    }()

    private let a = LoopSection(start: 10, end: 20) // x 100…200
    private let b = LoopSection(start: 20, end: 30) // x 200…300, touching a
    private let c = LoopSection(start: 50, end: 51) // x 500…510, narrow

    private func hit(_ x: Double, _ sections: [LoopSection], selected: LoopSection.ID? = nil) -> LoopHit? {
        viewport.hitTest(x: x, sections: sections, selected: selected)
    }

    @Test func edgesWithinToleranceThenBodyThenNothing() {
        #expect(hit(96, [a]) == LoopHit(sectionID: a.id, part: .start))
        #expect(hit(100, [a]) == LoopHit(sectionID: a.id, part: .start))
        #expect(hit(104, [a]) == LoopHit(sectionID: a.id, part: .start))
        #expect(hit(105, [a]) == LoopHit(sectionID: a.id, part: .body))
        #expect(hit(150, [a]) == LoopHit(sectionID: a.id, part: .body))
        #expect(hit(196, [a]) == LoopHit(sectionID: a.id, part: .end))
        #expect(hit(204, [a]) == LoopHit(sectionID: a.id, part: .end))
        #expect(hit(95.9, [a]) == nil)
        #expect(hit(204.1, [a]) == nil)
        #expect(hit(400, [a, b, c]) == nil)
    }

    @Test func toleranceIsConfigurable() {
        #expect(viewport.hitTest(x: 92, sections: [a], edgeTolerance: 8) == LoopHit(sectionID: a.id, part: .start))
        #expect(viewport.hitTest(x: 101, sections: [a], edgeTolerance: 0) == LoopHit(sectionID: a.id, part: .body))
        #expect(viewport.hitTest(x: 100, sections: [a], edgeTolerance: .nan) == LoopHit(sectionID: a.id, part: .start))
    }

    @Test func narrowSectionsKeepABodyToDrag() {
        // 10 points wide: edge zones reach 10/3 points inside.
        #expect(hit(503, [c]) == LoopHit(sectionID: c.id, part: .start))
        #expect(hit(505, [c]) == LoopHit(sectionID: c.id, part: .body))
        #expect(hit(507, [c]) == LoopHit(sectionID: c.id, part: .end))
        #expect(hit(497, [c]) == LoopHit(sectionID: c.id, part: .start), "the full tolerance outside")
        #expect(hit(513, [c]) == LoopHit(sectionID: c.id, part: .end))
    }

    @Test func touchingSectionsSplitTheSharedEdgeBySide() {
        #expect(hit(198, [a, b]) == LoopHit(sectionID: a.id, part: .end))
        #expect(hit(202, [a, b]) == LoopHit(sectionID: b.id, part: .start))
        // Exactly on the shared edge, the selected section wins.
        #expect(hit(200, [a, b], selected: b.id) == LoopHit(sectionID: b.id, part: .start))
        #expect(hit(200, [a, b], selected: a.id) == LoopHit(sectionID: a.id, part: .end))
        #expect(hit(198, [a, b], selected: b.id) == LoopHit(sectionID: b.id, part: .start), "a tie is decided by selection first")
    }

    @Test func theNearestEdgeWinsWhenEdgesAreClose() {
        let near = LoopSection(start: 20.5, end: 40) // starts 5 points after a ends
        #expect(hit(201, [a, near]) == LoopHit(sectionID: a.id, part: .end))
        #expect(hit(203.5, [a, near]) == LoopHit(sectionID: near.id, part: .start))
        #expect(hit(202, [a, near], selected: near.id) == LoopHit(sectionID: a.id, part: .end), "nearer beats selected")
    }

    @Test func edgesWinOverBodies() {
        let long = LoopSection(start: 0, end: 90)
        #expect(hit(101, [long, a]) == LoopHit(sectionID: a.id, part: .start))
        #expect(hit(101, [long, a], selected: long.id) == LoopHit(sectionID: a.id, part: .start))
    }

    @Test func overlappingBodiesPreferTheNarrower() {
        let long = LoopSection(start: 0, end: 90)
        let wide = LoopSection(start: 12, end: 40)
        #expect(hit(150, [long, a]) == LoopHit(sectionID: a.id, part: .body))
        #expect(hit(150, [long, wide, a]) == LoopHit(sectionID: a.id, part: .body))
        #expect(hit(350, [long, wide, a]) == LoopHit(sectionID: wide.id, part: .body))
        #expect(hit(700, [long, wide, a]) == LoopHit(sectionID: long.id, part: .body))
        // Equal width: selected, then the later one.
        let twin = LoopSection(start: 11, end: 21)
        #expect(hit(150, [a, twin]) == LoopHit(sectionID: twin.id, part: .body))
        #expect(hit(150, [a, twin], selected: a.id) == LoopHit(sectionID: a.id, part: .body))
    }

    @Test func hitTestingFollowsTheViewport() {
        var zoomed = viewport
        zoomed.zoom(toPointsPerSecond: 100, around: 0)
        zoomed.scroll(toStartTime: 15) // x = 100 × (time − 15)
        #expect(zoomed.hitTest(x: 500, sections: [a]) == LoopHit(sectionID: a.id, part: .end))
        #expect(zoomed.hitTest(x: 300, sections: [a]) == LoopHit(sectionID: a.id, part: .body))
        #expect(zoomed.hitTest(x: .nan, sections: [a]) == nil)
    }

    // MARK: Dragging

    @Test func draggingAnEdgeStopsShortOfTheOtherEdgeAndAtTheEnds() {
        #expect(a.dragging(.start, by: -4, duration: 100).start == 6)
        #expect(a.dragging(.start, by: -40, duration: 100).start == 0)
        #expect(a.dragging(.start, by: 40, duration: 100).start == 20 - LoopSection.minimumLength)
        #expect(a.dragging(.end, by: 5, duration: 100).end == 25)
        #expect(a.dragging(.end, by: 500, duration: 100).end == 100)
        #expect(a.dragging(.end, by: -40, duration: 100).end == 10 + LoopSection.minimumLength)
        let moved = a.dragging(.start, by: 3, duration: 100)
        #expect(moved.end == 20 && moved.id == a.id && moved.repeatCount == a.repeatCount)
    }

    @Test func draggingTheBodyKeepsTheLengthWithinTheTrack() {
        let right = a.dragging(.body, by: 30, duration: 100)
        #expect(right.start == 40 && right.end == 50)
        let pastEnd = a.dragging(.body, by: 500, duration: 100)
        #expect(pastEnd.start == 90 && pastEnd.end == 100)
        let pastStart = a.dragging(.body, by: -500, duration: 100)
        #expect(pastStart.start == 0 && pastStart.end == 10)
    }

    @Test func draggingWithUnknownDurationOrBadInput() {
        #expect(a.dragging(.end, by: 1_000, duration: 0).end == 1_020)
        #expect(a.dragging(.body, by: .nan, duration: 100) == a)
        // A section past the end of a file that got shorter: clamped without trapping.
        let stale = LoopSection(start: 120, end: 130)
        let dragged = stale.dragging(.body, by: 5, duration: 100)
        #expect(dragged.end - dragged.start == 10)
        _ = stale.dragging(.end, by: 1, duration: 100)
        _ = stale.dragging(.start, by: 1, duration: 100)
    }
}
