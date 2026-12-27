import AppKit
import PlayerCore

/// The waveform's keys (docs/design/loop-waveform-editor.md §5.2) and the Loops-menu commands that act on a waveform
/// (§5.1). ``WaveformKeys`` decides; this performs, through ``LoopActions`` (undo, announcements, defaults learning).
extension LoopWaveformController {
    /// Playhead moves by keys seek at most this often; the playhead layer moves at once (§5.2).
    static let seekThrottle: TimeInterval = 0.05

    var keyState: WaveformKeys.State {
        WaveformKeys.State(selectedLoop: content.selection, selectedEdge: selectedEdge, hasDraft: draft != nil, isMarking: markedStart != nil)
    }

    /// Whether ⇥ / ⇧⇥ has a loop to select.
    func hasNeighbour(forward: Bool) -> Bool {
        WaveformKeys.neighbour(of: content.selection, in: playableSections, forward: forward) != nil
    }

    /// Performs a key's action; `false` lets the key go on (e.g. Tab past the last loop moves focus on).
    @discardableResult
    func perform(_ action: WaveformKeys.Action, undoManager: UndoManager?) -> Bool {
        let actions = actions(undoManager)
        let playhead = player.currentTime
        switch action {
        case .setEdgeToPlayhead(let id, let edge):
            setEdge(edge, of: id, to: playhead, actions: actions)
        case .moveDraftEdge(let edge):
            guard let current = draft else { return true }
            draft = edge == .start ? min(playhead, current.upperBound)...current.upperBound : current.lowerBound...max(playhead, current.lowerBound)
            onChange?(.pointer)
        case .markStart:
            actions.markStart()
        case .markEnd:
            actions.markEnd()
        case .nudgeEdge(let id, let edge, let delta):
            nudge(edge, of: id, by: delta, actions: actions)
        case .seek(let delta):
            seek(to: (pendingSeek ?? playhead) + delta) // repeats within the throttle add up
        case .selectNext, .selectPrevious:
            selectNeighbour(forward: action == .selectNext)
        case .addDraft:
            if addDraft(undoManager: undoManager) == nil { NSSound.beep() }
        case .playLoop(let id):
            actions.play(id)
        case .delete(let id):
            if let trackID = content.trackID { LoopsSession.shared.select(nil, in: trackID) }
            actions.delete(id)
        case .toggleFollow:
            if isFollowing {
                stopFollowing()
            } else {
                let now = CACurrentMediaTime()
                follow(playhead: playheadTime(at: now), at: now)
            }
        case .escape:
            return escape()
        case .passOn:
            return false
        case .beep:
            NSSound.beep()
        }
        return true
    }

    /// A / B with a loop selected: that edge goes to the playhead exactly, if the loop stays valid (beep otherwise).
    private func setEdge(_ edge: LoopHit.Part, of id: LoopSection.ID, to time: TimeInterval, actions: LoopActions) {
        guard let trackID = content.trackID, let section = playableSections.first(where: { $0.id == id }) else { return }
        let isValid = edge == .start ? time <= section.end - LoopSection.minimumLength : time >= section.start + LoopSection.minimumLength
        guard isValid else {
            NSSound.beep()
            return
        }
        actions.update(id, in: trackID, duration: viewport.duration, action: edge == .start ? .changeStart : .changeEnd) {
            if edge == .start { $0.start = time } else { $0.end = time }
        }
        selectedEdge = edge
        onChange?(.pointer)
    }

    /// ← / → on a selected edge: nudged within its limits, coalesced with the editor's steppers into one undo step per
    /// edge within a second (they share the coalescing key). A beep at a limit.
    private func nudge(_ edge: LoopHit.Part, of id: LoopSection.ID, by delta: TimeInterval, actions: LoopActions) {
        guard let trackID = content.trackID, let section = playableSections.first(where: { $0.id == id }) else { return }
        let moved = section.dragging(edge, by: delta, duration: viewport.duration)
        guard moved != section else {
            NSSound.beep()
            return
        }
        let key = "\(edge == .start ? "start" : "end")-\(id)"
        actions.update(id, in: trackID, duration: viewport.duration, action: edge == .start ? .changeStart : .changeEnd, coalescingKey: key) {
            $0.start = moved.start
            $0.end = moved.end
        }
    }

    /// Seeks, throttled: a burst of arrow presses seeks at most every 50 ms, the last one always.
    private func seek(to time: TimeInterval) {
        let target = min(max(0, time), max(0, viewport.duration))
        pendingSeek = target
        let now = CACurrentMediaTime()
        if now - lastKeySeek >= Self.seekThrottle {
            lastKeySeek = now
            pendingSeek = nil
            player.seek(to: target)
        } else if !isSeekScheduled {
            isSeekScheduled = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                self.isSeekScheduled = false
                if let pending = self.pendingSeek {
                    self.pendingSeek = nil
                    self.lastKeySeek = CACurrentMediaTime()
                    self.player.seek(to: pending)
                }
            }
        }
    }

    /// ⇥ / ⇧⇥: select the next or previous loop in time order; an off-screen loop is revealed (Follow turns off, §4.6).
    func selectNeighbour(forward: Bool) {
        guard let trackID = content.trackID,
              let id = WaveformKeys.neighbour(of: content.selection, in: playableSections, forward: forward),
              let section = playableSections.first(where: { $0.id == id }) else { return }
        draft = nil
        selectedEdge = nil
        LoopsSession.shared.select(id, in: trackID)
        if section.end < viewport.startTime || section.start > viewport.endTime {
            stopFollowing()
            var target = viewport
            target.center(on: (section.start + section.end) / 2)
            animate(to: target, duration: Self.pageDuration, at: CACurrentMediaTime())
        }
        onChange?(.pointer)
    }

    /// Loops › Add Loop: the draft if there is one, else 10 s at the playhead (like `+`).
    func addLoopFromMenu(undoManager: UndoManager?) {
        if draft != nil {
            if addDraft(undoManager: undoManager) == nil { NSSound.beep() }
        } else {
            actions(undoManager).addLoop()
        }
    }
}
