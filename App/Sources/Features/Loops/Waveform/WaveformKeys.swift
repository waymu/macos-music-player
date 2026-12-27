import Foundation
import PlayerCore

/// What a key does in the waveform (docs/design/loop-waveform-editor.md §5.2), as a pure function of the key and the
/// editing state, so the rules are unit tested. These keys are handled only by the lane's `keyDown` while it's the
/// first responder, never as menu key equivalents, so they can't swallow typing anywhere else (reviewer).
enum WaveformKeys {
    enum Key: Equatable {
        case a, b, f, tab, backTab, delete, left, right, enter, escape
    }

    /// How far an arrow moves.
    enum Size: Equatable {
        /// No modifier.
        case normal
        /// ⌥: finer.
        case fine
        /// ⇧: coarser.
        case coarse
    }

    /// The editing state the keys depend on.
    struct State: Equatable {
        var selectedLoop: LoopSection.ID?
        var selectedEdge: LoopHit.Part?
        var hasDraft = false
        var isMarking = false
    }

    enum Action: Equatable {
        /// Set the selected loop's start/end to the playhead (exact), selecting that edge.
        case setEdgeToPlayhead(LoopSection.ID, LoopHit.Part)
        /// Move the draft's start/end to the playhead.
        case moveDraftEdge(LoopHit.Part)
        /// Set Loop Start / Set Loop End (the marking path).
        case markStart, markEnd
        /// Nudge the selected edge by this many seconds.
        case nudgeEdge(LoopSection.ID, LoopHit.Part, TimeInterval)
        /// Move the playhead by this many seconds.
        case seek(by: TimeInterval)
        case selectNext, selectPrevious
        case addDraft, playLoop(LoopSection.ID), delete(LoopSection.ID)
        case toggleFollow
        case escape
        /// Not for the waveform: let the key go on (Tab moves focus on).
        case passOn
        case beep
    }

    /// Edge nudges: 0.1 s, ⌥ 0.01 s, ⇧ 1 s. Playhead moves: 1 s, ⌥ 0.1 s, ⇧ 5 s.
    static func nudge(_ size: Size) -> TimeInterval {
        switch size {
        case .normal: 0.1
        case .fine: 0.01
        case .coarse: 1
        }
    }

    static func playheadStep(_ size: Size) -> TimeInterval {
        switch size {
        case .normal: 1
        case .fine: 0.1
        case .coarse: 5
        }
    }

    /// The action for `key` (first match wins, §5.2). `hasNext`/`hasPrevious`: whether ⇥/⇧⇥ have a loop to go to.
    static func action(for key: Key, size: Size = .normal, state: State, hasNext: Bool = true, hasPrevious: Bool = true) -> Action {
        switch key {
        case .a:
            if let id = state.selectedLoop { return .setEdgeToPlayhead(id, .start) }
            if state.hasDraft { return .moveDraftEdge(.start) }
            return .markStart
        case .b:
            if let id = state.selectedLoop { return .setEdgeToPlayhead(id, .end) }
            if state.isMarking { return .markEnd }
            if state.hasDraft { return .moveDraftEdge(.end) }
            return .beep
        case .left, .right:
            let sign: TimeInterval = key == .left ? -1 : 1
            if let id = state.selectedLoop, let edge = state.selectedEdge, edge != .body {
                return .nudgeEdge(id, edge, sign * nudge(size))
            }
            return .seek(by: sign * playheadStep(size))
        case .tab:
            return hasNext ? .selectNext : .passOn
        case .backTab:
            return hasPrevious ? .selectPrevious : .passOn
        case .enter:
            if state.hasDraft { return .addDraft }
            if let id = state.selectedLoop { return .playLoop(id) }
            return .beep
        case .delete:
            if let id = state.selectedLoop { return .delete(id) }
            return .beep
        case .f:
            return .toggleFollow
        case .escape:
            return .escape
        }
    }

    /// The loop ⇥ (`forward`) or ⇧⇥ selects in time order from `selected` (no selection: the first or last), or `nil`
    /// at the end.
    static func neighbour(of selected: LoopSection.ID?, in sections: [LoopSection], forward: Bool) -> LoopSection.ID? {
        guard !sections.isEmpty else { return nil }
        guard let selected, let index = sections.firstIndex(where: { $0.id == selected }) else {
            return forward ? sections.first?.id : sections.last?.id
        }
        let next = index + (forward ? 1 : -1)
        return sections.indices.contains(next) ? sections[next].id : nil
    }
}
