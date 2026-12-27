import AppKit
import PlayerCore

/// Pointer handling on a waveform surface (docs/design/loop-waveform-editor.md §4.2–4.4, §4.7, §7.6): clicks seek or
/// select, drags draw a draft or move and resize loops, the ruler scrubs. The rules live in ``WaveformGesture``; this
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

    /// The range a drag draws now, and whether it's a draft (new or dragged) rather than a loop.
    var dragPreview: (range: ClosedRange<TimeInterval>, loopID: LoopSection.ID?)? {
        guard let gesture, let range = gesture.preview(sections: playableSections, selected: content.selection, draft: draft,
                                                         duration: viewport.duration, step: dragStep) else { return nil }
        if gesture.drawsNewDraft(selected: content.selection) { return (range, nil) }
        switch gesture.target {
        case .loop(let hit): return (range, hit.sectionID)
        case .empty, .draft: return (range, nil)
        }
    }

    /// The draft as drawn now (with a drag's preview applied).
    var shownDraft: ClosedRange<TimeInterval>? {
        if let preview = dragPreview, preview.loopID == nil { return preview.range }
        return draft
    }

    // MARK: Pressing and dragging

    func press(atLaneX x: Double) {
        guard content.isInteractive, viewport.duration > 0 else { return }
        gesture = WaveformGesture(x: x, time: time(atLaneX: x), viewport: viewport, sections: playableSections,
                                  selected: content.selection, draft: draft)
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
        let outcome = gesture.outcome(sections: playableSections, selected: content.selection, draft: draft,
                                      duration: viewport.duration, step: dragStep)
        switch outcome {
        case .seek(let time):
            draft = nil
            player.seek(to: time)
        case .select(let id, let edge):
            draft = nil
            LoopsSession.shared.select(id, in: trackID)
            selectedEdge = edge
        case .draft(let range):
            draft = range
            LoopsSession.shared.select(nil, in: trackID) // one selection at a time: the draft
            selectedEdge = nil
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

    /// Double-click (§4.2): on a loop, select it and focus its Start field.
    func doubleClick(atLaneX x: Double) {
        gesture = nil
        guard content.isInteractive, let trackID = content.trackID,
              let hit = viewport.hitTest(x: x, sections: playableSections, selected: content.selection, edgeTolerance: WaveformGesture.edgeTolerance)
        else { return }
        draft = nil
        LoopsSession.shared.select(hit.sectionID, in: trackID)
        LoopsSession.shared.focusRequest = .init(field: .start(hit.sectionID), surface: surface)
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

    /// Esc (§5.2): cancel a drag → clear the selected edge → clear the draft → deselect the loop. `false` when there was
    /// nothing to back out of, so Esc goes on (cancel a marked start, close the editor).
    func escape() -> Bool {
        if cancelGesture() { return true }
        if selectedEdge != nil {
            selectedEdge = nil
            onChange?(.pointer)
            return true
        }
        if draft != nil {
            clearDraft()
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
        draft = nil
        selectedEdge = nil
        scrubTime = nil
    }

    // MARK: The draft

    /// Whether the draft can become a loop (at least half a second, §4.4).
    var canAddDraft: Bool {
        guard let draft else { return false }
        return draft.upperBound - draft.lowerBound >= LoopSection.minimumLength
    }

    /// Add Loop (the inline button, Return, the menu): the draft becomes a loop, which starts playing (ab-repeat §3).
    @discardableResult
    func addDraft(undoManager: UndoManager?) -> LoopSection.ID? {
        guard let draft, canAddDraft else { return nil }
        let id = actions(undoManager).createLoop(from: draft.lowerBound, to: draft.upperBound)
        if id != nil { clearDraft() }
        return id
    }

    func clearDraft() {
        guard draft != nil else { return }
        draft = nil
        onChange?(.pointer)
    }

    /// "Add Loop Here" (§4.7): a 10 s loop from `time`, clamped like `+`.
    func addLoop(at time: TimeInterval, undoManager: UndoManager?) {
        let length = PlayerController.defaultLoopLength
        let duration = viewport.duration
        let start = duration > 0 && time + length > duration ? max(0, duration - length) : time
        actions(undoManager).createLoop(from: start, to: min(duration > 0 ? duration : .infinity, start + length))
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
        if case .loop(let hit) = gesture.target, !gesture.drawsNewDraft(selected: content.selection) {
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
