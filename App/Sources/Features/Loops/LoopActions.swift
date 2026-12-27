import AppKit
import PlayerCore
import SwiftUI

/// Every user action on loops, with undo, selection hand-off and VoiceOver announcements.
///
/// Used by the panel (with the window's `UndoManager` from the environment) and by the Controls menu
/// (``forMenu(_:)``), so both behave the same.
@MainActor
struct LoopActions {
    let player: PlayerController
    let undoManager: UndoManager?

    private var session: LoopsSession { .shared }
    private var trackID: Track.ID? { player.currentTrack?.id }

    /// Actions for menu commands, which have no SwiftUI environment: they use the main window's undo manager.
    static func forMenu(_ player: PlayerController) -> LoopActions {
        LoopActions(player: player, undoManager: NSApp.mainWindow?.undoManager ?? NSApp.keyWindow?.undoManager)
    }

    /// The marked start, while Set Start → Set End is in progress.
    var markedStart: TimeInterval? {
        if case .marking(let start) = player.loopState { start } else { nil }
    }

    // MARK: On / off

    func setEnabled(_ enabled: Bool) {
        guard let trackID else { return }
        let before = player.loops(for: trackID)
        guard before?.isEnabled != enabled else { return }
        player.setLoopsEnabled(enabled)
        register(before, trackID, enabled ? .turnOn : .turnOff)
    }

    // MARK: Creating

    /// Set Start: marks 0.2 s before the playhead (pressing again moves the mark).
    func markStart() {
        session.clearTooShortHint()
        player.markLoopStart()
        if let markedStart { announce(LoopText.announcementStartMarked(markedStart)) }
    }

    /// Set End: creates the loop between the marks, or flashes the "too short" hint and keeps the start.
    @discardableResult
    func markEnd() -> LoopSection.ID? {
        guard let start = markedStart, let trackID else { return nil }
        guard abs(player.currentTime - start) >= LoopSection.minimumLength else {
            session.flashTooShortHint()
            return nil
        }
        let before = player.loops(for: trackID)
        guard let id = player.markLoopEnd() else { return nil }
        didCreate(id, in: trackID, before: before)
        return id
    }

    func cancelMarking() {
        session.clearTooShortHint()
        player.cancelLoopMarking()
    }

    /// "+": a 10 s loop at the playhead.
    @discardableResult
    func addLoop() -> LoopSection.ID? {
        guard let trackID else { return nil }
        let before = player.loops(for: trackID)
        guard let id = player.addLoop() else { return nil }
        didCreate(id, in: trackID, before: before)
        return id
    }

    /// A loop drawn on the timeline.
    @discardableResult
    func createLoop(from start: TimeInterval, to end: TimeInterval) -> LoopSection.ID? {
        guard let trackID, end - start >= LoopSection.minimumLength else { return nil }
        let before = player.loops(for: trackID)
        // Applies the remembered plays/pause defaults, turns Loops on and plays the new loop.
        guard let id = player.addLoop(from: start, to: end) else { return nil }
        didCreate(id, in: trackID, before: before)
        return id
    }

    // MARK: Playing

    /// Plays a loop from play 1 (turning Loops on).
    func play(_ id: LoopSection.ID) {
        guard let trackID else { return }
        let before = player.loops(for: trackID)
        player.playLoopSection(id)
        if before?.isEnabled == false { register(before, trackID, .turnOn) }
    }

    // MARK: Editing

    /// Changes one loop of `trackID` (the current song unless an edit is committed after a song change).
    /// - Parameter duration: the song length used to clamp the loop.
    func update(
        _ id: LoopSection.ID,
        in trackID: Track.ID,
        duration: TimeInterval,
        action: LoopUndoAction,
        coalescingKey: String? = nil,
        _ change: (inout LoopSection) -> Void
    ) {
        guard var loops = player.loops(for: trackID), let index = loops.index(of: id) else { return }
        let before = loops
        var section = loops.sections[index]
        change(&section)
        loops.upsert(section, duration: duration)
        guard loops != before else { return }
        player.setLoops(loops, for: trackID)
        register(before, trackID, action, coalescingKey: coalescingKey)
    }

    /// Turns one loop on or off; playback skips loops that are off (spec §2.1). Announced: "Loop 2 off".
    func setLoop(_ id: LoopSection.ID, enabled: Bool, in trackID: Track.ID, duration: TimeInterval) {
        update(id, in: trackID, duration: duration, action: enabled ? .turnLoopOn : .turnLoopOff) { $0.isEnabled = enabled }
        let name = LoopPhase.name(id, player.loops(for: trackID))
        announce(enabled ? String(localized: "\(name) on") : String(localized: "\(name) off"))
    }

    func setPauseBetweenLoops(_ seconds: TimeInterval, in trackID: Track.ID) {
        guard var loops = player.loops(for: trackID) else { return }
        let before = loops
        loops.pauseBetweenSections = min(max(seconds, LoopSection.pauseRange.lowerBound), LoopSection.pauseRange.upperBound)
        guard loops != before else { return }
        player.setLoops(loops, for: trackID)
        register(before, trackID, .changePause, coalescingKey: "pauseBetweenLoops")
    }

    // MARK: Deleting

    /// Deletes a loop without confirmation (undoable). Deleting the playing loop moves on to the next.
    func delete(_ id: LoopSection.ID) {
        guard let trackID, var loops = player.loops(for: trackID), let index = loops.index(of: id) else { return }
        let before = loops
        let wasPlaying = player.activeLoopSectionID == id
        loops.remove(id)
        player.setLoops(loops, for: trackID)
        if wasPlaying, loops.isActive, index < loops.sections.count {
            player.playLoopSection(loops.sections[index].id, autoplay: player.isPlaying)
        }
        register(before, trackID, .delete)
        announce(String(localized: "Loop deleted", comment: "VoiceOver announcement"))
    }

    /// Deletes every loop of the current song (after the caller confirmed). The song then plays normally.
    func deleteAll() {
        guard let trackID, let before = player.loops(for: trackID) else { return }
        var loops = before
        loops.removeAll()
        loops.isEnabled = false
        player.setLoops(loops, for: trackID)
        register(before, trackID, .deleteAll)
    }

    // MARK: Helpers

    private func didCreate(_ id: LoopSection.ID, in trackID: Track.ID, before: TrackLoops?) {
        register(before, trackID, .add)
        session.createdLoop = .init(trackID: trackID, loopID: id)
        if let section = player.loops(for: trackID)?.sections.first(where: { $0.id == id }) {
            announce(LoopText.announcementAdded(section))
        }
    }

    private func register(_ before: TrackLoops?, _ trackID: Track.ID, _ action: LoopUndoAction, coalescingKey: String? = nil) {
        session.undo.registerEdit(restoring: before, trackID: trackID, action: action, coalescingKey: coalescingKey, undoManager: undoManager, player: player)
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
