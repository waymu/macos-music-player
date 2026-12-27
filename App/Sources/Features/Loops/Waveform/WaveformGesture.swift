import Foundation
import PlayerCore

/// The rules of a press on the waveform lane (docs/design/loop-waveform-editor.md §4.2–4.4), as a value the lane view
/// feeds with pointer times: what the press started on, what a drag previews, and what a click or a release does.
/// Pure, so the rules are unit tested; the view only translates events and the controller applies the outcome.
///
/// Nothing is written while a drag moves: the preview is drawn, and the one write (one undo step) happens on release.
struct WaveformGesture: Equatable {
    /// The draft (a dragged range that isn't a loop yet) goes through the loop hit-testing and dragging rules as a
    /// section with this reserved id (§4.3).
    static let draftID = UUID(uuidString: "00000000-0000-0000-0000-0000000D2AF7")!
    /// Pointer travel before a press becomes a drag (§4.2).
    static let dragThreshold: Double = 4
    /// Edge hit zone, in points (§4.3).
    static let edgeTolerance: Double = 6

    /// What the press started on.
    enum Target: Equatable {
        /// Empty lane: a click seeks, a drag draws a new draft.
        case empty
        /// A loop's edge or body.
        case loop(LoopHit)
        /// The draft's edge or body.
        case draft(LoopHit.Part)
    }

    /// What a release does.
    enum Outcome: Equatable {
        /// A click on empty lane: seek there and clear the draft.
        case seek(TimeInterval)
        /// A click on a loop: select it (and the edge, for an edge click).
        case select(LoopSection.ID, edge: LoopHit.Part?)
        /// A drag that drew, moved or resized the draft: the new draft (Add Loop creates the loop).
        case draft(ClosedRange<TimeInterval>)
        /// A drag of a loop's edge or body: write this range with this undo name.
        case update(LoopSection.ID, ClosedRange<TimeInterval>, LoopUndoAction)
        /// Nothing to do (a click on the selected loop's body or on the draft).
        case none
    }

    let target: Target
    let startX: Double
    let startTime: TimeInterval
    private(set) var currentTime: TimeInterval
    private(set) var isDragging = false

    /// A press at `x` (lane points, viewport space) over `time`, given what's on the lane.
    init(x: Double, time: TimeInterval, viewport: WaveformViewport, sections: [LoopSection], selected: LoopSection.ID?,
         draft: ClosedRange<TimeInterval>?) {
        startX = x
        startTime = time
        currentTime = time
        var candidates = sections
        if let draft { candidates.append(Self.section(for: draft)) }
        // The draft is the selection while it exists (one selection at a time, §4.2).
        let hit = viewport.hitTest(x: x, sections: candidates, selected: draft == nil ? selected : Self.draftID,
                                   edgeTolerance: Self.edgeTolerance)
        switch hit {
        case nil: target = .empty
        case let hit? where hit.sectionID == Self.draftID: target = .draft(hit.part)
        case let hit?: target = .loop(hit)
        }
    }

    /// The pointer moved to `x` over `time`; a drag starts after ``dragThreshold`` points.
    mutating func move(x: Double, time: TimeInterval) {
        currentTime = time
        if !isDragging, abs(x - startX) > Self.dragThreshold { isDragging = true }
    }

    /// While dragging: the range to draw for the new draft, the dragged loop or the dragged draft (`nil` before the
    /// drag starts, or when the loop is gone). `step` is the zoom's drag step (``WaveformSnap/dragStep(pointsPerSecond:)``).
    func preview(sections: [LoopSection], selected: LoopSection.ID?, draft: ClosedRange<TimeInterval>?, duration: TimeInterval,
                 step: TimeInterval?) -> ClosedRange<TimeInterval>? {
        guard isDragging else { return nil }
        if drawsNewDraft(selected: selected) { return newDraft(duration: duration, step: step) }
        switch target {
        case .empty:
            return newDraft(duration: duration, step: step)
        case .loop(let hit):
            guard let section = sections.first(where: { $0.id == hit.sectionID }) else { return nil }
            return dragged(section, part: hit.part, duration: duration, step: step)
        case .draft(let part):
            guard let draft else { return nil }
            return dragged(Self.section(for: draft), part: part, duration: duration, step: step)
        }
    }

    /// What releasing does now (§4.2): a click selects or seeks; a drag writes once.
    func outcome(sections: [LoopSection], selected: LoopSection.ID?, draft: ClosedRange<TimeInterval>?, duration: TimeInterval,
                 step: TimeInterval?) -> Outcome {
        guard isDragging else { return click(selected: selected) }
        if drawsNewDraft(selected: selected) {
            return newDraft(duration: duration, step: step).map(Outcome.draft) ?? .none
        }
        switch target {
        case .empty:
            return .none
        case .loop(let hit):
            guard let section = sections.first(where: { $0.id == hit.sectionID }),
                  let range = dragged(section, part: hit.part, duration: duration, step: step),
                  range != section.start...section.end else { return .none }
            let action: LoopUndoAction = switch hit.part {
            case .start: .changeStart
            case .end: .changeEnd
            case .body: .move
            }
            return .update(section.id, range, action)
        case .draft(let part):
            guard let draft, let range = dragged(Self.section(for: draft), part: part, duration: duration, step: step) else { return .none }
            return .draft(range)
        }
    }

    /// Whether a drag draws a new draft rather than editing what it started on: from empty lane, or from an unselected
    /// loop's body (overlaps are allowed); the selected loop's body moves it instead (§4.2).
    func drawsNewDraft(selected: LoopSection.ID?) -> Bool {
        switch target {
        case .empty: true
        case .loop(let hit): hit.part == .body && hit.sectionID != selected
        case .draft: false
        }
    }

    // MARK: Helpers

    private func click(selected: LoopSection.ID?) -> Outcome {
        switch target {
        case .empty: .seek(startTime)
        case .loop(let hit) where hit.part == .body: hit.sectionID == selected ? .none : .select(hit.sectionID, edge: nil)
        case .loop(let hit): .select(hit.sectionID, edge: hit.part)
        case .draft: .none
        }
    }

    /// The draft between the press and the pointer, in steps, inside the song.
    private func newDraft(duration: TimeInterval, step: TimeInterval?) -> ClosedRange<TimeInterval>? {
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

    static func section(for draft: ClosedRange<TimeInterval>) -> LoopSection {
        LoopSection(id: draftID, start: draft.lowerBound, end: draft.upperBound)
    }
}
