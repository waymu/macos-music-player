import Foundation
import PlayerCore

/// The rules of a press on the waveform (docs/design/v2-simple.md §2.2), as a value the lane view feeds with pointer
/// times: what the press started on, what a drag previews, and what a click or a release does. Pure, so the rules
/// are unit tested; the view only translates events and the controller applies the outcome.
///
/// Nothing is written while a drag moves: the preview is drawn, and the one write (one undo step) happens on release.
struct WaveformGesture: Equatable {
    /// Pointer travel before a press becomes a drag.
    static let dragThreshold: Double = 4
    /// Edge hit zone, in points.
    static let edgeTolerance: Double = 6

    /// What the press started on.
    enum Target: Equatable {
        /// Empty waveform: a click seeks, a drag makes a new loop.
        case empty
        /// A loop's edge or body.
        case loop(LoopHit)
    }

    /// What a release does.
    enum Outcome: Equatable {
        /// A click on empty waveform, or a drag too short for a loop: move the playhead there.
        case seek(TimeInterval)
        /// A click on a loop: select it (and the edge, for an edge click).
        case select(LoopSection.ID, edge: LoopHit.Part?)
        /// A drag across the waveform: make this loop now (no Add step, an rc.1 lesson).
        case create(ClosedRange<TimeInterval>)
        /// A drag of a loop's edge or body: write this range with this undo name.
        case update(LoopSection.ID, ClosedRange<TimeInterval>, LoopUndoAction)
        /// Nothing to do (a click on the selected loop's body).
        case none
    }

    let target: Target
    let startX: Double
    let startTime: TimeInterval
    private(set) var currentTime: TimeInterval
    private(set) var isDragging = false

    /// A press at `x` (lane points, viewport space) over `time`, given the loops on the waveform.
    init(x: Double, time: TimeInterval, viewport: WaveformViewport, sections: [LoopSection], selected: LoopSection.ID?) {
        startX = x
        startTime = time
        currentTime = time
        target = viewport.hitTest(x: x, sections: sections, selected: selected, edgeTolerance: Self.edgeTolerance).map(Target.loop) ?? .empty
    }

    /// The pointer moved to `x` over `time`; a drag starts after ``dragThreshold`` points.
    mutating func move(x: Double, time: TimeInterval) {
        currentTime = time
        if !isDragging, abs(x - startX) > Self.dragThreshold { isDragging = true }
    }

    /// While dragging: the range to draw for the new loop or the dragged one (`nil` before the drag starts, or when
    /// the loop is gone). `step` is the zoom's drag step (``WaveformSnap/dragStep(pointsPerSecond:)``).
    func preview(sections: [LoopSection], selected: LoopSection.ID?, duration: TimeInterval, step: TimeInterval?) -> ClosedRange<TimeInterval>? {
        guard isDragging else { return nil }
        guard !makesNewLoop(selected: selected), case .loop(let hit) = target else { return newRange(duration: duration, step: step) }
        guard let section = sections.first(where: { $0.id == hit.sectionID }) else { return nil }
        return dragged(section, part: hit.part, duration: duration, step: step)
    }

    /// What releasing does now: a click selects or seeks; a drag writes once.
    func outcome(sections: [LoopSection], selected: LoopSection.ID?, duration: TimeInterval, step: TimeInterval?) -> Outcome {
        guard isDragging else { return click(selected: selected) }
        guard !makesNewLoop(selected: selected), case .loop(let hit) = target else {
            guard let range = newRange(duration: duration, step: step) else { return .none }
            return range.upperBound - range.lowerBound >= LoopSection.minimumLength ? .create(range) : .seek(range.lowerBound)
        }
        guard let section = sections.first(where: { $0.id == hit.sectionID }),
              let range = dragged(section, part: hit.part, duration: duration, step: step),
              range != section.start...section.end else { return .none }
        let action: LoopUndoAction = switch hit.part {
        case .start: .changeStart
        case .end: .changeEnd
        case .body: .move
        }
        return .update(section.id, range, action)
    }

    /// Whether a drag makes a new loop rather than editing what it started on: from empty waveform, or from an
    /// unselected loop's body (loops may overlap); the selected loop's body moves it instead.
    func makesNewLoop(selected: LoopSection.ID?) -> Bool {
        switch target {
        case .empty: true
        case .loop(let hit): hit.part == .body && hit.sectionID != selected
        }
    }

    // MARK: Helpers

    private func click(selected: LoopSection.ID?) -> Outcome {
        switch target {
        case .empty: .seek(startTime)
        case .loop(let hit) where hit.part == .body: hit.sectionID == selected ? .none : .select(hit.sectionID, edge: nil)
        case .loop(let hit): .select(hit.sectionID, edge: hit.part)
        }
    }

    /// The range between the press and the pointer, in steps, inside the file.
    private func newRange(duration: TimeInterval, step: TimeInterval?) -> ClosedRange<TimeInterval>? {
        let limit = duration > 0 ? duration : .infinity
        let a = min(max(0, WaveformSnap.snapped(startTime, step: step)), limit)
        let b = min(max(0, WaveformSnap.snapped(currentTime, step: step)), limit)
        return min(a, b)...max(a, b)
    }

    /// `section` with `part` dragged by the pointer's travel, the edge (or the start, for a move) landing on a step.
    private func dragged(_ section: LoopSection, part: LoopHit.Part, duration: TimeInterval, step: TimeInterval?) -> ClosedRange<TimeInterval>? {
        let anchor: TimeInterval = switch part {
        case .start, .body: section.start
        case .end: section.end
        }
        let delta = WaveformSnap.snapped(anchor + (currentTime - startTime), step: step) - anchor
        let moved = section.dragging(part, by: delta, duration: duration)
        return moved.start...moved.end
    }
}
