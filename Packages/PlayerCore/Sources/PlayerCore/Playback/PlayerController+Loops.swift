import Foundation

/// What the A-B repeat ("Loops") system is doing for the current track.
public enum LoopPlaybackState: Equatable, Sendable {
    /// Loops are off, the track has none, or nothing is loaded.
    case inactive
    /// A loop is active: playing, pausing between plays, or leading in from before its start.
    case playing(LoopSection.ID)
    /// Playing freely after the last loop, on to the end of the file.
    case pastLastLoop
    /// The user marked a loop start and playback runs straight through until they mark the end.
    case marking(start: TimeInterval)
}

/// Values used for new loops; updated whenever the user changes them on a loop. The first time: 3 plays, 1 s between
/// plays, 2 s between loops (docs/design/v2-simple.md §2.2).
public struct LoopDefaults: Codable, Equatable, Sendable {
    public var repeatCount: Int? = 3
    public var pauseBetweenRepeats: TimeInterval = 1
    public var pauseBetweenSections: TimeInterval = 2
    public init() {}
}

/// A-B repeat ("Loops") behavior (docs/design/v2-simple.md §2.1): the loops that are on play in file order, each its
/// number of times with its pause between plays, the file's pause between loops, then the rest of the file.
public extension PlayerController {
    /// Marked starts are moved this much earlier to compensate for reaction time.
    static let loopMarkReactionTime: TimeInterval = 0.2
    /// "Previous Loop" restarts the current loop when more than this far into the current play.
    static let previousLoopRestartThreshold: TimeInterval = 2

    /// Saved loops of a file.
    func loops(for trackID: Track.ID) -> TrackLoops? {
        store.loops(for: track(trackID))
    }

    /// Replaces the loops of a file, saves them, and applies them right away if it is playing.
    ///
    /// Editing the active loop keeps playing it without a jump when the playhead is still inside.
    /// Turning loops on follows the "turn on" rules (inside a loop: keep playing; before or between
    /// loops: jump to the next; after the last: jump to the first).
    /// - Parameter learnsDefaults: Pass `false` for programmatic changes such as undo, so restored values
    ///   don't become the defaults for new loops.
    func setLoops(_ loops: TrackLoops, for trackID: Track.ID, learnsDefaults: Bool = true) {
        let track = track(trackID)
        if learnsDefaults { learnLoopDefaults(from: store.loops(for: track), to: loops) }
        store.setLoops(loops, for: track)
        if trackID == currentTrack?.id {
            let wasActive = currentLoops?.isActive == true
            currentLoops = store.loops(for: track)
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

    /// Turns the current file's loops on or off (loops are kept either way).
    func setLoopsEnabled(_ enabled: Bool) {
        guard let track = currentTrack else { return }
        var loops = store.loops(for: track) ?? TrackLoops(isEnabled: enabled, pauseBetweenSections: loopDefaults.pauseBetweenSections)
        loops.isEnabled = enabled
        setLoops(loops, for: track.id)
    }

    /// Jumps to a loop of the current track and plays it from play 1 (turning loops on if needed).
    func playLoopSection(_ id: LoopSection.ID, autoplay: Bool = true) {
        guard let track = currentTrack, isLoaded, var loops = store.loops(for: track), let stored = loops.index(of: id) else { return }
        if case .marking = loopState { loopState = .inactive }
        // Playing a loop turns it (and loops) on.
        if !loops.isEnabled || !loops.sections[stored].isEnabled {
            loops.isEnabled = true
            var section = loops.sections[stored]
            section.isEnabled = true
            loops.upsert(section, duration: duration)
            store.setLoops(loops, for: track)
            currentLoops = loops
        }
        let playing = loops.playback
        guard let index = playing.index(of: id) else { return }
        activateLoop(at: index, of: playing, from: playing.sections[index].start)
        if autoplay, !isPlaying { resume() }
    }

    /// Goes to the next loop at play 1; from the last loop, playback goes on past it to the end of the file.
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
                playPastLastLoop(from: loops.sections[index].end)
            }
        case .pastLastLoop, .inactive, .marking:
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
        guard isLoaded else { return }
        loopState = .marking(start: max(0, output.currentTime - Self.loopMarkReactionTime))
        output.setLoops(nil)
    }

    /// Completes the loop being marked at the current position, turns loops on and jumps to it (playing only if playback was).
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

    /// Adds a loop from `start` to `end` (e.g. drawn on a timeline), turns loops on and jumps to it (playing only if playback was).
    @discardableResult
    func addLoop(from start: TimeInterval, to end: TimeInterval) -> LoopSection.ID? {
        guard isLoaded, abs(end - start) >= LoopSection.minimumLength else { return nil }
        let section = LoopSection(start: start, end: end, repeatCount: loopDefaults.repeatCount, pauseBetweenRepeats: loopDefaults.pauseBetweenRepeats)
        return insertLoopAndPlay(section)
    }

    /// Writes pending loop changes (tests, termination).
    func flushLoopsSave() {
        store.flush()
    }
}

// MARK: - Internals used by PlayerController

extension PlayerController {
    /// The values new loops take (the ones the user last set); the bar uses its count when Forever is turned off.
    public internal(set) var loopDefaults: LoopDefaults {
        get { store.state.loopDefaults }
        set { store.update { $0.loopDefaults = newValue } }
    }

    /// The file `id` in the queue, or else the file at that path.
    func track(_ id: Track.ID) -> Track {
        files.first { $0.id == id } ?? Track(url: URL(fileURLWithPath: id))
    }

    /// After a (re)load the file starts at the loop containing `position`, else at the first loop.
    func startLoopsAfterLoad(from position: TimeInterval) {
        guard let loops = currentLoops?.playback, loops.isActive else { return }
        if let index = loops.indexOfSection(containing: position) {
            activateLoop(at: index, of: loops, from: position)
        } else {
            activateLoop(at: 0, of: loops, from: loops.sections[0].start)
        }
    }

    /// Seeks to `target` with loops on, in one reschedule: into another loop starts it at play 1, before a loop leads
    /// in to it, after the last plays on to the end of the file.
    /// - Returns: `false` for a seek the output makes as usual (no loops, marking, or within the loop playing).
    func seekLoops(to target: TimeInterval) -> Bool {
        guard let loops = currentLoops?.playback, loops.isActive else { return false }
        if case .marking = loopState { return false }
        if let index = loops.indexOfSection(containing: target) {
            guard loops.sections[index].id != activeLoopSectionID || output.loopStatus?.isLeadIn == true else { return false }
            activateLoop(at: index, of: loops, from: target)
        } else if let next = loops.indexOfSection(startingAfter: target) {
            activateLoop(at: next, of: loops, from: target)
        } else {
            loopState = .pastLastLoop
            output.setLoops(nil, from: target)
        }
        return true
    }

    /// With loops active, "Previous" restarts the first loop at play 1 unless the user is already in
    /// its first play (and less than 3 s in, or leading in): then it goes to the previous file.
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

    /// Re-applies loops after an edit without jumping when possible.
    func reapplyLoops() {
        guard isLoaded else { return }
        if case .marking = loopState { return }
        guard let loops = currentLoops?.playback, loops.isActive else {
            if loopState != .inactive {
                loopState = .inactive
                output.setLoops(nil)
            }
            return
        }
        if let id = activeLoopSectionID, let index = loops.index(of: id) {
            activateLoop(at: index, of: loops, from: nil)
            return
        }
        let position = output.currentTime
        if let index = loops.indexOfSection(containing: position) ?? loops.indexOfSection(startingAfter: position) {
            activateLoop(at: index, of: loops, from: position)
        } else {
            loopState = .pastLastLoop
            output.setLoops(nil)
        }
    }

    /// Hands the file's loops to the output, playing the one at `index` (the output goes on to the later ones by
    /// itself). With `time` it's a jump: playback goes there and the loop starts at play 1, even if it was playing, in
    /// one reschedule. Without, an update: playback goes on where it is.
    func activateLoop(at index: Int, of loops: TrackLoops, from time: TimeInterval?) {
        let id = loops.sections[index].id
        loopState = .playing(id)
        let sequence = LoopSequence(regions: loops.sections.indices.map(loops.region(at:)), index: index)
        let region = sequence.regions[index]
        Log.playback.info("Loop \(index + 1) of \(loops.sections.count): \(region.start, format: .fixed(precision: 2))–\(region.end, format: .fixed(precision: 2)) s, \(region.repeatCount.map(String.init) ?? "forever", privacy: .public) plays\(time == nil ? " (updated)" : "", privacy: .public)")
        output.setLoops(sequence, from: time)
        if time != nil { clock.seekRevision += 1 } // a jump: the paused times and slider follow it
    }

    // MARK: Private helpers

    /// After the last loop: playback goes on from its end to the end of the file.
    private func playPastLastLoop(from time: TimeInterval) {
        loopState = .pastLastLoop
        output.setLoops(nil, from: time)
        clock.seekRevision += 1
        if isPlaying { resume() }
    }

    /// Turning loops on: inside a loop keep playing; before/between loops jump to the next; after the
    /// last loop jump to the first.
    private func turnOnLoops() {
        guard isLoaded, let loops = currentLoops?.playback, loops.isActive else { return }
        let position = output.currentTime
        if let index = loops.indexOfSection(containing: position) {
            activateLoop(at: index, of: loops, from: position)
        } else {
            let index = loops.indexOfSection(startingAfter: position) ?? 0
            activateLoop(at: index, of: loops, from: loops.sections[index].start)
        }
    }

    private func insertLoopAndPlay(_ section: LoopSection) -> LoopSection.ID? {
        guard let track = currentTrack else { return nil }
        if case .marking = loopState { loopState = .inactive }
        var loops = store.loops(for: track) ?? TrackLoops(pauseBetweenSections: loopDefaults.pauseBetweenSections)
        loops.isEnabled = true
        loops.upsert(section, duration: duration)
        store.setLoops(loops, for: track)
        currentLoops = store.loops(for: track)
        updateNextItem()
        // One jump to the new loop (not a reapply first), playing only if playback was (v2-simple.md §2.2).
        playLoopSection(section.id, autoplay: isPlaying)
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
    /// The output went on to the next loop by itself (scheduled behind the previous one).
    public func audioOutputDidStartLoop(at index: Int) {
        guard let loops = currentLoops?.playback, loops.sections.indices.contains(index) else { return }
        loopState = .playing(loops.sections[index].id)
    }

    /// The last loop is done: the rest of the file plays on, then the next file (spec §2.1).
    public func audioOutputDidFinishLoops() {
        if loopState != .pastLastLoop { loopState = .pastLastLoop }
    }
}
