import AppKit
import Observation
import PlayerCore

/// Loops UI state shared by the panel, the Controls menu and the player bar.
///
/// One instance, because the Loops UI lives in the app's single main window and the menu commands
/// can't reach the window's view state. It only holds UI hand-offs; the loops themselves live in
/// `PlayerController`.
@MainActor
@Observable
final class LoopsSession {
    static let shared = LoopsSession()

    /// A loop that was just created (from the panel, the menu or the timeline).
    struct CreatedLoop: Equatable {
        let trackID: Track.ID
        let loopID: LoopSection.ID
    }

    /// The loop created last; the panel selects it and opens its editor (spec §3), then clears it.
    var createdLoop: CreatedLoop?

    /// The selected loop, shared by the panel's list, its waveform, the Edit Loops window and the Loops menu
    /// (docs/design/loop-waveform-editor.md §7.5). It belongs to one song: read it through ``selection(in:)``.
    private(set) var selection: CreatedLoop?
    /// A field to focus, in the surface it came from (a double-click on a loop in the waveform focuses its Start field,
    /// §4.2); with the panel and the Edit Loops window both open, only that surface takes it.
    var focusRequest: FocusRequest?

    struct FocusRequest: Equatable {
        let field: LoopField
        let surface: LoopsSurface
    }

    /// The current song changed: a selection of another song's loop is cleared (ab-repeat §8); a loop created for the
    /// new song selects itself afterwards. Called by the panel and the Edit Loops window.
    func songChanged(to trackID: Track.ID?) {
        if let selection, selection.trackID != trackID { clearSelection() }
    }

    /// The selected loop of `trackID`'s loops, if the selection belongs to that song.
    func selection(in trackID: Track.ID) -> LoopSection.ID? {
        selection?.trackID == trackID ? selection?.loopID : nil
    }

    func clearSelection() {
        if selection != nil { selection = nil }
    }

    /// Selects `loopID` (or nothing) in `trackID`'s loops.
    func select(_ loopID: LoopSection.ID?, in trackID: Track.ID) {
        let new = loopID.map { CreatedLoop(trackID: trackID, loopID: $0) }
        if new != selection { selection = new }
    }
    /// `true` for 3 s after Set End would have made a loop under half a second (spec §3 A.5).
    private(set) var showsTooShortHint = false

    /// Undo for loop edits (spec §6).
    @ObservationIgnored let undo = LoopUndoCoordinator()
    /// Whether a text field is being edited, so ⇧⌘←/→ reach it (spec §2).
    @ObservationIgnored let textInput = TextInputMonitor()
    @ObservationIgnored private var tooShortTask: Task<Void, Never>?

    private init() {
        textInput.start()
    }

    func flashTooShortHint() {
        showsTooShortHint = true
        tooShortTask?.cancel()
        tooShortTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.showsTooShortHint = false
        }
    }

    func clearTooShortHint() {
        tooShortTask?.cancel()
        showsTooShortHint = false
    }
}

/// The Edit › Undo names of loop edits (spec §6).
enum LoopUndoAction {
    case add, delete, deleteAll, rename, changeStart, changeEnd, move, changePlays, changePause, turnOn, turnOff

    var name: String {
        switch self {
        case .add: String(localized: "Add Loop", comment: "Undo action")
        case .delete: String(localized: "Delete Loop", comment: "Undo action")
        case .deleteAll: String(localized: "Delete All Loops", comment: "Undo action")
        case .rename: String(localized: "Rename Loop", comment: "Undo action")
        case .changeStart: String(localized: "Change Loop Start", comment: "Undo action")
        case .changeEnd: String(localized: "Change Loop End", comment: "Undo action")
        case .move: String(localized: "Move Loop", comment: "Undo action")
        case .changePlays: String(localized: "Change Plays", comment: "Undo action")
        case .changePause: String(localized: "Change Pause", comment: "Undo action")
        case .turnOn: String(localized: "Turn Loops On", comment: "Undo action")
        case .turnOff: String(localized: "Turn Loops Off", comment: "Undo action")
        }
    }
}

/// Registers loop undo steps that restore the `TrackLoops` snapshot from before each edit, coalesces
/// repeated nudges, and removes every loop step when the current song changes (spec §6, invariant f).
@MainActor
final class LoopUndoCoordinator {
    /// Nudges on the same field within this interval form one undo step.
    static let coalescingInterval: TimeInterval = 1

    private var managers: [WeakUndoManager] = []
    private weak var player: PlayerController?
    private var observedTrackID: Track.ID?
    private var lastCoalescing: (key: String, date: Date)?

    /// Records an edit of `trackID`'s loops whose previous value was `previous`.
    /// - Parameter coalescingKey: Edits with the same key within 1 s share one undo step.
    func registerEdit(
        restoring previous: TrackLoops?,
        trackID: Track.ID,
        action: LoopUndoAction,
        coalescingKey: String? = nil,
        undoManager: UndoManager?,
        player: PlayerController
    ) {
        guard let undoManager, player.currentTrack?.id == trackID else { return }
        observeSongChanges(of: player)
        let now = Date.now
        if let coalescingKey, let last = lastCoalescing, last.key == coalescingKey,
           now.timeIntervalSince(last.date) < Self.coalescingInterval,
           undoManager.canUndo, undoManager.undoActionName == action.name {
            lastCoalescing = (coalescingKey, now)
            return
        }
        lastCoalescing = coalescingKey.map { ($0, now) }
        claim(undoManager)
        registerRestore(previous, trackID: trackID, action: action, undoManager: undoManager, player: player)
    }

    /// Makes `undoManager` (the window being edited) the owner of loop undo: steps restore whole snapshots, so an old
    /// step left in another window would wipe this edit. Loop steps go from every other manager (the panel and the Edit
    /// Loops window each have one; docs/design/loop-waveform-editor.md §7.6).
    func claim(_ undoManager: UndoManager) {
        if !managers.contains(where: { $0.value === undoManager }) {
            managers.removeAll { $0.value == nil }
            managers.append(WeakUndoManager(value: undoManager))
        }
        for other in managers where other.value !== undoManager {
            other.value?.removeAllActions(withTarget: self)
        }
    }

    /// Removes every loop step from every undo manager used so far.
    func removeAllSteps() {
        lastCoalescing = nil
        for manager in managers { manager.value?.removeAllActions(withTarget: self) }
    }

    private func registerRestore(_ snapshot: TrackLoops?, trackID: Track.ID, action: LoopUndoAction, undoManager: UndoManager, player: PlayerController) {
        undoManager.registerUndo(withTarget: self) { [weak undoManager, weak player] coordinator in
            guard let undoManager, let player else { return }
            coordinator.restore(snapshot, trackID: trackID, action: action, undoManager: undoManager, player: player)
        }
        undoManager.setActionName(action.name)
    }

    /// Undo (or redo): puts the snapshot back and registers the opposite step.
    private func restore(_ snapshot: TrackLoops?, trackID: Track.ID, action: LoopUndoAction, undoManager: UndoManager, player: PlayerController) {
        guard player.currentTrack?.id == trackID else { return }
        lastCoalescing = nil
        let current = player.loops(for: trackID)
        // An absent snapshot means "no loops"; keep the pause so it isn't learned as a new default.
        let restored = snapshot ?? TrackLoops(isEnabled: false, pauseBetweenSections: current?.pauseBetweenSections ?? 0)
        player.setLoops(restored, for: trackID, learnsDefaults: false)
        registerRestore(current, trackID: trackID, action: action, undoManager: undoManager, player: player)
    }

    private func observeSongChanges(of player: PlayerController) {
        guard self.player !== player else { return }
        self.player = player
        observedTrackID = player.currentTrack?.id
        trackCurrentSong()
    }

    private func trackCurrentSong() {
        guard let player else { return }
        withObservationTracking {
            _ = player.currentTrack?.id
        } onChange: { [weak self] in
            Task { @MainActor in self?.currentSongMayHaveChanged() }
        }
    }

    private func currentSongMayHaveChanged() {
        guard let player else { return }
        let id = player.currentTrack?.id
        if id != observedTrackID {
            observedTrackID = id
            removeAllSteps()
        }
        trackCurrentSong()
    }

    private struct WeakUndoManager {
        weak var value: UndoManager?
    }
}
