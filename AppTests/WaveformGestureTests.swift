import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// The waveform's press rules (docs/design/loop-waveform-editor.md §4.2–4.4): what a click or a drag does.
@Suite("Waveform gestures")
struct WaveformGestureTests {
    /// 100 s over 1000 pt: 10 pt per second, so the drag step is 0.1 s.
    private let viewport = WaveformViewport(duration: 100, width: 1000)
    private let loop = LoopSection(start: 20, end: 30)
    private var sections: [LoopSection] { [loop] }

    private func gesture(at x: Double, selected: LoopSection.ID? = nil, draft: ClosedRange<TimeInterval>? = nil) -> WaveformGesture {
        WaveformGesture(x: x, time: viewport.time(at: x), viewport: viewport, sections: sections, selected: selected, draft: draft)
    }

    private func outcome(_ gesture: WaveformGesture, selected: LoopSection.ID? = nil, draft: ClosedRange<TimeInterval>? = nil) -> WaveformGesture.Outcome {
        gesture.outcome(sections: sections, selected: selected, draft: draft, duration: 100, step: WaveformSnap.dragStep(pointsPerSecond: 10))
    }

    @Test func clickingEmptyLaneSeeks() {
        var press = gesture(at: 500)
        press.move(x: 503, time: viewport.time(at: 503)) // under the 4 pt threshold: still a click
        #expect(press.target == .empty)
        #expect(outcome(press) == .seek(50))
    }

    @Test func draggingEmptyLaneDrawsADraftInSteps() {
        var press = gesture(at: 501.3)
        press.move(x: 652.6, time: viewport.time(at: 652.6))
        #expect(press.isDragging)
        #expect(outcome(press) == .draft(50.1...65.3))
        var backwards = gesture(at: 652)
        backwards.move(x: 500, time: viewport.time(at: 500))
        #expect(outcome(backwards) == .draft(50...65.2))
    }

    @Test func clicksSelectLoopsAndEdges() {
        #expect(outcome(gesture(at: 250)) == .select(loop.id, edge: nil))
        #expect(outcome(gesture(at: 250, selected: loop.id), selected: loop.id) == .none) // the selected body: nothing
        #expect(outcome(gesture(at: 203)) == .select(loop.id, edge: .start))
        #expect(outcome(gesture(at: 305)) == .select(loop.id, edge: .end))
    }

    @Test func draggingTheSelectedBodyMovesIt() {
        var press = gesture(at: 250, selected: loop.id)
        press.move(x: 300, time: viewport.time(at: 300))
        #expect(outcome(press, selected: loop.id) == .update(loop.id, 25...35, .move))
    }

    @Test func draggingAnUnselectedBodyDrawsANewDraft() {
        var press = gesture(at: 250)
        press.move(x: 400, time: viewport.time(at: 400))
        #expect(press.drawsNewDraft(selected: nil))
        #expect(outcome(press) == .draft(25...40))
    }

    @Test func edgeDragsStopHalfASecondApartAndAtTheEnds() {
        var start = gesture(at: 200)
        start.move(x: 600, time: viewport.time(at: 600))
        #expect(outcome(start) == .update(loop.id, 29.5...30, .changeStart))
        var end = gesture(at: 300)
        end.move(x: 1200, time: min(100, viewport.time(at: 1200)))
        #expect(outcome(end) == .update(loop.id, 20...100, .changeEnd))
        var back = gesture(at: 300)
        back.move(x: 306, time: viewport.time(at: 306))
        back.move(x: 300, time: viewport.time(at: 300))
        #expect(outcome(back) == .none) // dragged back where it was: no write, no undo step
    }

    @Test func theDraftMovesAndResizesAndWinsTies() {
        let draft: ClosedRange<TimeInterval> = 50...60
        var body = gesture(at: 550, draft: draft)
        #expect(body.target == .draft(.body))
        body.move(x: 600, time: viewport.time(at: 600))
        #expect(outcome(body, draft: draft) == .draft(55...65))
        var edge = gesture(at: 600, draft: draft)
        #expect(edge.target == .draft(.end))
        edge.move(x: 700, time: viewport.time(at: 700))
        #expect(outcome(edge, draft: draft) == .draft(50...70))
        #expect(outcome(gesture(at: 550, draft: draft), draft: draft) == .none) // a click on the draft does nothing
    }

    @Test func previewsFollowTheDragAndNotBefore() {
        var press = gesture(at: 250, selected: loop.id)
        #expect(press.preview(sections: sections, selected: loop.id, draft: nil, duration: 100, step: 0.1) == nil)
        press.move(x: 280, time: viewport.time(at: 280))
        #expect(press.preview(sections: sections, selected: loop.id, draft: nil, duration: 100, step: 0.1) == 23...33)
    }
}
