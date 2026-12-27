import Foundation

/// What the A-B repeat ("Loops") system is doing for the current track.
public enum LoopPlaybackState: Equatable, Sendable {
    /// Loops are off, the track has none, or nothing is loaded.
    case inactive
    /// A loop is active: playing, pausing between plays, or leading in from before its start.
    case playing(LoopSection.ID)
    /// Playing freely after the last loop; the song ends normally.
    case pastLastLoop
    /// The user marked a loop start and playback runs straight through until they mark the end.
    case marking(start: TimeInterval)
}

/// Values used for new loops; updated whenever the user changes them on a loop.
public struct LoopDefaults: Codable, Equatable, Sendable {
    public var repeatCount: Int? = 3
    public var pauseBetweenRepeats: TimeInterval = 1
    public var pauseBetweenSections: TimeInterval = 2
    public init() {}
}

/// A-B repeat ("Loops") behavior. See `docs/design/ab-repeat.md` §7 for the transport rules.
public extension PlayerController {
    /// Marked starts are moved this much earlier to compensate for reaction time.
    static let loopMarkReactionTime: TimeInterval = 0.2
    /// Length of a loop added with ``addLoop(length:)``.
    static let defaultLoopLength: TimeInterval = 10
    /// "Previous Loop" restarts the current loop when more than this far into the current play.
    static let previousLoopRestartThreshold: TimeInterval = 2

    /// Saved loops of a track.
    func loops(for trackID: Track.ID) -> TrackLoops? {
        loopsByTrack[trackID]
    }

    /// `false` while the current song can't reach its end by itself: the loop playing now, or a later one,
    /// repeats forever (the song only "ends" after its last loop). The sleep timer pauses instead of
    /// waiting for such a song to finish.
    var currentSongCanEnd: Bool {
        guard let loops = currentLoops?.playback, loops.isActive else { return true }
        switch loopState {
        case .playing(let id):
            guard let index = loops.index(of: id) else { return true }
            return !loops.sections[index...].contains { $0.repeatCount == nil }
        case .inactive:
            return !loops.sections.contains { $0.repeatCount == nil }
        case .pastLastLoop, .marking:
            return true
        }
    }

    /// Replaces the loops of a track, saves them, and applies them right away if it is playing.
    ///
    /// Editing the active loop keeps playing it without a jump when the playhead is still inside.
    /// Turning loops on follows the "turn on" rules (inside a loop: keep playing; before or between
    /// loops: jump to the next; after the last: jump to the first).
    /// - Parameter learnsDefaults: Pass `false` for programmatic changes such as undo, so restored values
    ///   don't become the defaults for new loops.
    func setLoops(_ loops: TrackLoops, for trackID: Track.ID, learnsDefaults: Bool = true) {
        if learnsDefaults { learnLoopDefaults(from: loopsByTrack[trackID], to: loops) }
        loopsByTrack[trackID] = loops.sections.isEmpty && !loops.isEnabled ? nil : loops
        scheduleLoopsSave(loops, for: trackID)
        if trackID == currentTrack?.id {
            let wasActive = currentLoops?.isActive == true
            currentLoops = loopsByTrack[trackID]
            if case .marking = loopState {
                // Loops resume when marking ends.
            } else if !wasActive, currentLoops?.isActive == true {
                turnOnLoops()
            } else {
                reapplyLoops()
            }
        }
        updateNextItem()
    }

    /// Turns the current track's loops on or off (loops are kept either way).
    func setLoopsEnabled(_ enabled: Bool) {
        guard let track = currentTrack else { return }
        var loops = loopsByTrack[track.id] ?? TrackLoops(isEnabled: enabled, pauseBetweenSections: loopDefaults.pauseBetweenSections)
        loops.isEnabled = enabled
        setLoops(loops, for: track.id)
    }

    /// Jumps to a loop of the current track and plays it from play 1 (turning loops on if needed).
    func playLoopSection(_ id: LoopSection.ID, autoplay: Bool = true) {
        guard let track = currentTrack, loadedItemID != nil, var loops = loopsByTrack[track.id], let stored = loops.index(of: id) else { return }
        if case .marking = loopState { loopState = .inactive }
        // Playing a loop turns it (and loops) on.
        if !loops.isEnabled || !loops.sections[stored].isEnabled {
            loops.isEnabled = true
            var section = loops.sections[stored]
            section.isEnabled = true
            loops.upsert(section, duration: duration)
            loopsByTrack[track.id] = loops
            currentLoops = loops
            scheduleLoopsSave(loops, for: track.id)
        }
        let playing = loops.playback
        guard let index = playing.index(of: id) else { return }
        activateLoop(at: index, of: playing, fresh: true)
        output.seek(to: playing.sections[index].start)
        if autoplay, !isPlaying { resume() }
    }

    /// Goes to the next loop at play 1; on the last loop the song finishes.
    func nextLoopSection() {
        guard let loops = currentLoops?.playback, loops.isActive else { return }
        switch loopState {
        case .playing(let id):
            guard let index = loops.index(of: id) else { return }
            if output.loopStatus?.isLeadIn == true {
                playLoopSection(id, autoplay: isPlaying)
            } else if index + 1 < loops.sections.count {
                playLoopSection(loops.sections[index + 1].id, autoplay: isPlaying)
            } else {
                finishCurrentItem()
            }
        case .pastLastLoop:
            finishCurrentItem()
        case .inactive, .marking:
            break
        }
    }

    /// Restarts the current loop when more than 2 s into the current play; otherwise goes to the
    /// previous loop (the first loop restarts).
    func previousLoopSection() {
        guard let loops = currentLoops?.playback, loops.isActive else { return }
        switch loopState {
        case .playing(let id):
            guard let index = loops.index(of: id) else { return }
            let intoPlay = output.currentTime - loops.sections[index].start
            let target = intoPlay > Self.previousLoopRestartThreshold || output.loopStatus?.isLeadIn == true ? index : max(0, index - 1)
            playLoopSection(loops.sections[target].id, autoplay: isPlaying)
        case .pastLastLoop:
            if let last = loops.sections.last { playLoopSection(last.id, autoplay: isPlaying) }
        case .inactive, .marking:
            break
        }
    }

    // MARK: Creating loops

    /// Marks the start of a new loop at the current position (slightly earlier, for reaction time).
    /// Looping is suspended so playback runs straight through until ``markLoopEnd()``.
    func markLoopStart() {
        guard loadedItemID != nil else { return }
        loopState = .marking(start: max(0, output.currentTime - Self.loopMarkReactionTime))
        output.setLoopRegion(nil)
    }

    /// Completes the loop being marked at the current position, turns loops on and plays it.
    /// - Returns: The new loop's id, or `nil` when no start was marked or the loop would be shorter than
    ///   ``LoopSection/minimumLength`` (marking continues so the user can try again).
    @discardableResult
    func markLoopEnd() -> LoopSection.ID? {
        guard case .marking(let start) = loopState,
              abs(output.currentTime - start) >= LoopSection.minimumLength else { return nil }
        let section = LoopSection(start: start, end: output.currentTime, repeatCount: loopDefaults.repeatCount, pauseBetweenRepeats: loopDefaults.pauseBetweenRepeats)
        return insertLoopAndPlay(section)
    }

    func cancelLoopMarking() {
        guard case .marking = loopState else { return }
        loopState = .inactive
        reapplyLoops()
    }

    /// Adds a loop of `length` seconds at the current position, turns loops on and plays it.
    @discardableResult
    func addLoop(length: TimeInterval = PlayerController.defaultLoopLength) -> LoopSection.ID? {
        guard loadedItemID != nil else { return nil }
        let total = duration
        var start = output.currentTime
        if total > 0, start + length > total { start = max(0, total - length) }
        let section = LoopSection(start: start, end: start + length, repeatCount: loopDefaults.repeatCount, pauseBetweenRepeats: loopDefaults.pauseBetweenRepeats)
        return insertLoopAndPlay(section)
    }

    /// Adds a loop from `start` to `end` (e.g. drawn on a timeline), turns loops on and plays it.
    @discardableResult
    func addLoop(from start: TimeInterval, to end: TimeInterval) -> LoopSection.ID? {
        guard loadedItemID != nil, abs(end - start) >= LoopSection.minimumLength else { return nil }
        let section = LoopSection(start: start, end: end, repeatCount: loopDefaults.repeatCount, pauseBetweenRepeats: loopDefaults.pauseBetweenRepeats)
        return insertLoopAndPlay(section)
    }

    /// Waits for pending loop writes (tests, termination).
    func flushLoopsSave() async {
        await loopsSaveTask?.value
    }
}

// MARK: - Internals used by PlayerController

extension PlayerController {
    var loopDefaults: LoopDefaults {
        get { state.loopDefaults }
        set { state.loopDefaults = newValue }
    }

    /// After a (re)load the song starts at the loop containing `position`, else at the first loop.
    func startLoopsAfterLoad(from position: TimeInterval) {
        guard let loops = currentLoops?.playback, loops.isActive else { return }
        if let index = loops.indexOfSection(containing: position) {
            activateLoop(at: index, of: loops, fresh: true)
        } else {
            activateLoop(at: 0, of: loops, fresh: true)
            output.seek(to: loops.sections[0].start)
        }
    }

    /// Updates the loop state before seeking to `target` (seek rules in the type documentation).
    func prepareLoops(forSeekTo target: TimeInterval) {
        guard let loops = currentLoops?.playback, loops.isActive else { return }
        if case .marking = loopState { return }
        if let index = loops.indexOfSection(containing: target) {
            if loops.sections[index].id != activeLoopSectionID || output.loopStatus?.isLeadIn == true {
                activateLoop(at: index, of: loops, fresh: true)
            }
        } else if let next = loops.indexOfSection(startingAfter: target) {
            activateLoop(at: next, of: loops, fresh: true)
        } else {
            loopState = .pastLastLoop
            output.setLoopRegion(nil)
        }
    }

    /// With loops active, "Previous" restarts the first loop at play 1 unless the user is already in
    /// its first play (and less than 15 s in, or leading in) — then it goes to the previous song.
    /// - Returns: `true` when the loops were restarted.
    func restartLoopsInsteadOfGoingBack() -> Bool {
        guard let loops = currentLoops?.playback, loops.isActive, let first = loops.sections.first else { return false }
        if case .marking = loopState { return false }
        let status = output.loopStatus
        let inFirstPlay = activeLoopSectionID == first.id
            && (status?.repeatNumber ?? 1) <= 1
            && (status?.isLeadIn == true || output.currentTime - first.start < Self.restartThreshold)
        guard !inFirstPlay else { return false }
        playLoopSection(first.id, autoplay: isPlaying)
        return true
    }

    /// Re-applies loops after an edit (or a repeat-mode change) without jumping when possible.
    func reapplyLoops() {
        guard loadedItemID != nil else { return }
        if case .marking = loopState { return }
        guard let loops = currentLoops?.playback, loops.isActive else {
            if loopState != .inactive {
                loopState = .inactive
                output.setLoopRegion(nil)
            }
            return
        }
        if let id = activeLoopSectionID, let index = loops.index(of: id) {
            activateLoop(at: index, of: loops, fresh: false)
            return
        }
        let position = output.currentTime
        if let index = loops.indexOfSection(containing: position) ?? loops.indexOfSection(startingAfter: position) {
            activateLoop(at: index, of: loops, fresh: true)
        } else {
            loopState = .pastLastLoop
            output.setLoopRegion(nil)
        }
    }

    /// Hands the loop at `index` to the output. `fresh` restarts its count even if it is already set.
    func activateLoop(at index: Int, of loops: TrackLoops, fresh: Bool) {
        let id = loops.sections[index].id
        if fresh, activeLoopSectionID == id { output.setLoopRegion(nil) }
        loopState = .playing(id)
        let region = loopRegion(at: index, of: loops)
        Log.playback.info("Loop \(index + 1) of \(loops.sections.count): \(region.start, format: .fixed(precision: 2))–\(region.end, format: .fixed(precision: 2)) s, \(region.repeatCount.map(String.init) ?? "forever", privacy: .public) plays\(fresh ? "" : " (updated)", privacy: .public)")
        output.setLoopRegion(region)
    }

    func scheduleLoopsSave(_ loops: TrackLoops, for trackID: Track.ID) {
        let previous = loopsSaveTask
        loopsSaveTask = Task { [database] in
            await previous?.value // keep writes ordered
            do {
                try await database.saveLoops(loops, for: trackID)
            } catch {
                Log.playback.error("Failed to save loops: \(error, privacy: .public)")
            }
        }
    }

    // MARK: Private helpers

    /// The engine region for a loop. With Repeat One the last loop pauses before the sequence restarts.
    private func loopRegion(at index: Int, of loops: TrackLoops) -> LoopRegion {
        var region = loops.region(at: index)
        if repeatMode == .one, index == loops.sections.count - 1 {
            region.pauseAfter = loops.sections.count > 1 ? loops.pauseBetweenSections : loops.sections[index].pauseBetweenRepeats
        }
        return region
    }

    /// Turning loops on: inside a loop keep playing; before/between loops jump to the next; after the
    /// last loop jump to the first.
    private func turnOnLoops() {
        guard loadedItemID != nil, let loops = currentLoops?.playback, loops.isActive else { return }
        let position = output.currentTime
        if let index = loops.indexOfSection(containing: position) {
            activateLoop(at: index, of: loops, fresh: true)
        } else {
            let index = loops.indexOfSection(startingAfter: position) ?? 0
            activateLoop(at: index, of: loops, fresh: true)
            output.seek(to: loops.sections[index].start)
        }
    }

    private func insertLoopAndPlay(_ section: LoopSection) -> LoopSection.ID? {
        guard let track = currentTrack else { return nil }
        if case .marking = loopState { loopState = .inactive }
        var loops = loopsByTrack[track.id] ?? TrackLoops(pauseBetweenSections: loopDefaults.pauseBetweenSections)
        loops.isEnabled = true
        loops.upsert(section, duration: duration)
        setLoops(loops, for: track.id)
        playLoopSection(section.id)
        return section.id
    }

    /// New loops copy the values the user last changed.
    private func learnLoopDefaults(from old: TrackLoops?, to new: TrackLoops) {
        guard let old else { return }
        var defaults = loopDefaults
        for section in new.sections {
            guard let before = old.sections.first(where: { $0.id == section.id }) else { continue }
            if before.repeatCount != section.repeatCount { defaults.repeatCount = section.repeatCount }
            if before.pauseBetweenRepeats != section.pauseBetweenRepeats { defaults.pauseBetweenRepeats = section.pauseBetweenRepeats }
        }
        if old.pauseBetweenSections != new.pauseBetweenSections { defaults.pauseBetweenSections = new.pauseBetweenSections }
        if defaults != loopDefaults { loopDefaults = defaults }
    }
}

// MARK: - AudioOutputDelegate (loops)

extension PlayerController {
    public func audioOutputDidFinishLoopRegion() {
        guard let loops = currentLoops?.playback, loops.isActive,
              let id = activeLoopSectionID, let index = loops.index(of: id),
              index + 1 < loops.sections.count
        else { return finishCurrentItem() }
        // Only the loops play: jump over whatever lies between them.
        activateLoop(at: index + 1, of: loops, fresh: true)
        output.seek(to: loops.sections[index + 1].start)
        if isPlaying { resume() }
    }
}
