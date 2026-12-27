import AppKit
import PlayerCore

/// Pointer handling on the waveform (docs/design/v2-simple.md §2.2): clicks seek or select, a drag makes a loop or
/// moves and resizes one. The rules live in ``WaveformGesture``; this
/// applies them. Every edit goes through ``LoopActions`` (one write and one undo step per gesture, at release).
extension LoopWaveformController {
    /// The time at `x` in the lane's time area, clamped to the song.
    func time(atLaneX x: Double) -> TimeInterval {
        min(max(0, viewport.time(at: x)), max(0, viewport.duration))
    }

    /// The loops that can be drawn and edited (loops past the song's end only show in the list, ab-repeat §8).
    var playableSections: [LoopSection] {
        (content.loops?.sections ?? []).filter { !LoopText.isPastEnd($0, duration: viewport.duration) }
    }

    /// The zoom's drag step (§4.4).
    var dragStep: TimeInterval? { WaveformSnap.dragStep(pointsPerSecond: viewport.pointsPerSecond) }

    /// The range a drag draws now: a new loop (`loopID` nil) or the dragged loop.
    var dragPreview: (range: ClosedRange<TimeInterval>, loopID: LoopSection.ID?)? {
        guard let gesture, let range = gesture.preview(sections: playableSections, selected: content.selection,
                                                         duration: viewport.duration, step: dragStep) else { return nil }
        if gesture.makesNewLoop(selected: content.selection) { return (range, nil) }
        guard case .loop(let hit) = gesture.target else { return (range, nil) }
        return (range, hit.sectionID)
    }

    /// The new loop being dragged out, while the drag lasts.
    var newLoopPreview: ClosedRange<TimeInterval>? {
        guard let preview = dragPreview, preview.loopID == nil else { return nil }
        return preview.range
    }

    // MARK: Pressing and dragging

    func press(atLaneX x: Double) {
        guard content.isInteractive, viewport.duration > 0 else { return }
        gesture = WaveformGesture(x: x, time: time(atLaneX: x), viewport: viewport, sections: playableSections,
                                  selected: content.selection)
        gestureTrackID = content.trackID
    }

    func drag(toLaneX x: Double) {
        guard gesture != nil else { return }
        let wasAutoscrolling = autoscrollDepth != 0
        dragX = x
        gesture?.move(x: x, time: time(atLaneX: x))
        if gesture?.isDragging == true { onChange?(.pointer) }
        if !wasAutoscrolling, autoscrollDepth != 0 { onChange?(.motion) } // near a side: the display link scrolls
    }

    /// Ends the press: one write at most (§4.2 "Commits").
    func release(undoManager: UndoManager?) {
        guard let gesture else { return }
        self.gesture = nil
        dragX = nil
        defer { onChange?(.pointer) }
        // The song changed or the dragged loop went away meanwhile: nothing to write (TEAM rule 4).
        guard let trackID = gestureTrackID, trackID == content.trackID else { return }
        let outcome = gesture.outcome(sections: playableSections, selected: content.selection, duration: viewport.duration, step: dragStep)
        switch outcome {
        case .seek(let time):
            player.seek(to: time)
        case .select(let id, let edge):
            LoopsSession.shared.select(id, in: trackID)
            selectedEdge = edge
        case .create(let range):
            selectedEdge = nil
            actions(undoManager).createLoop(from: range.lowerBound, to: range.upperBound)
        case .update(let id, let range, let action):
            if case .loop(let hit) = gesture.target, hit.part != .body { selectedEdge = hit.part }
            LoopsSession.shared.select(id, in: trackID)
            actions(undoManager).update(id, in: trackID, duration: viewport.duration, action: action) {
                $0.start = range.lowerBound
                $0.end = range.upperBound
            }
        case .none:
            break
        }
    }

    /// Double-click on a loop: select it and play it from its start (docs/design/v2-simple.md §2.2).
    func doubleClick(atLaneX x: Double) {
        gesture = nil
        guard content.isInteractive, let trackID = content.trackID,
              let hit = viewport.hitTest(x: x, sections: playableSections, selected: content.selection, edgeTolerance: WaveformGesture.edgeTolerance)
        else { return }
        LoopsSession.shared.select(hit.sectionID, in: trackID)
        player.playLoopSection(hit.sectionID)
        onChange?(.pointer)
    }

    /// Cancels a drag without writing (Esc, a song change, the loop deleted elsewhere). `true` if there was one.
    @discardableResult
    func cancelGesture() -> Bool {
        let wasDragging = gesture?.isDragging == true || scrubTime != nil
        gesture = nil
        dragX = nil
        scrubTime = nil
        if wasDragging { onChange?(.pointer) }
        return wasDragging
    }

    /// Esc: cancel a drag → clear the selected edge → deselect the loop. `false` when there was nothing to back out of,
    /// so Esc goes on (e.g. cancel a marked start).
    func escape() -> Bool {
        if cancelGesture() { return true }
        if selectedEdge != nil {
            selectedEdge = nil
            onChange?(.pointer)
            return true
        }
        if let trackID = content.trackID, content.selection != nil {
            LoopsSession.shared.select(nil, in: trackID)
            return true
        }
        return false
    }

    func resetPointer() {
        gesture = nil
        gestureTrackID = nil
        selectedEdge = nil
        scrubTime = nil
    }

    // MARK: The ruler

    /// Scrubbing in the ruler: the ghost playhead follows; the seek happens at ``endScrub()``.
    func scrub(toLaneX x: Double) {
        guard viewport.duration > 0 else { return }
        scrubTime = time(atLaneX: x)
        onChange?(.pointer)
    }

    func endScrub() {
        guard let time = scrubTime else { return }
        scrubTime = nil
        player.seek(to: time)
        onChange?(.pointer)
    }

    // MARK: Helpers

    /// Loop actions with the surface's undo manager (the SwiftUI one), else `fallback` (the window's).
    func actions(_ fallback: UndoManager?) -> LoopActions {
        LoopActions(player: player, undoManager: undoManager ?? fallback)
    }

    /// The chip text while dragging (§4.2): "Start 0:42.31", "End 1:05.50" or "0:42.3 – 1:05.5 · 23.2 sec".
    var dragChipText: String? {
        guard let gesture, gesture.isDragging, let preview = dragPreview else { return nil }
        if case .loop(let hit) = gesture.target, !gesture.makesNewLoop(selected: content.selection) {
            switch hit.part {
            case .start: return String(localized: "Start \(LoopText.preciseTime(preview.range.lowerBound))", comment: "Waveform drag chip")
            case .end: return String(localized: "End \(LoopText.preciseTime(preview.range.upperBound))", comment: "Waveform drag chip")
            case .body: break
            }
        }
        let length = preview.range.upperBound - preview.range.lowerBound
        return String(localized: "\(LoopText.preciseRange(preview.range.lowerBound, preview.range.upperBound)) · \(LoopText.pause(length))",
                      comment: "Waveform drag chip: range · length")
    }
}
