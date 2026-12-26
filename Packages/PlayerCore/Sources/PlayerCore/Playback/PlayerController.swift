import Foundation
import Observation

/// Owns playback: the play queue, the audio output, modes and audio settings.
///
/// Implements the Android app's queue/player rules (see `docs/research/android-features.md` §4–5):
/// play-now replaces the queue, "previous" restarts tracks played for more than 15 s, per-item resume
/// positions, repeat modes, skipping unplayable files, and never auto-playing on launch.
///
/// The playback position is intentionally not observable (it changes continuously); read
/// ``currentTime`` from a `TimelineView` or timer while visible.
@MainActor
@Observable
public final class PlayerController {
    /// Seconds after which "previous" restarts the current track instead of going back.
    public static let restartThreshold: TimeInterval = 15
    /// Step for skip forward/backward commands.
    public static let skipInterval: TimeInterval = 10
    public static let rateRange: ClosedRange<Float> = 0.25...2

    // MARK: Observable state

    public private(set) var queue = PlayQueue()
    /// The track of the current queue item (also set when it failed to load).
    public private(set) var currentTrack: Track?
    /// `true` while playing (or about to play).
    public private(set) var isPlaying = false
    public private(set) var repeatMode: RepeatMode = .off
    public private(set) var rate: Float = 1
    public private(set) var balance: Float = 0
    public private(set) var volume: Float = 1
    public private(set) var equalizer: EqualizerSettings = .flat
    /// Tracks that failed to play this session (shown with an error badge; skipped by "previous").
    public private(set) var unplayableTrackIDs: Set<Track.ID> = []
    /// The most recent playback problem, for display.
    public private(set) var lastFailure: PlaybackFailure?
    /// Incremented whenever a new queue starts, so queue views can scroll to the current item.
    public private(set) var queueGeneration = 0
    /// A-B repeat loops of the current track, if it has any.
    public private(set) var currentLoops: TrackLoops?
    /// The loop section playing now, while the current track's loops are active.
    public private(set) var activeLoopSectionID: LoopSection.ID?

    /// Pause when sound switches to the built-in speakers (headphones unplugged / Bluetooth gone).
    public var pausesWhenHeadphonesDisconnect = true

    public var isShuffled: Bool { queue.isShuffled }
    public var currentItem: QueueItem? { queue.currentItem }
    public var hasCurrentItem: Bool { queue.currentItemID != nil }

    /// Position in the current track, in seconds. Not observable.
    public var currentTime: TimeInterval { loadedItemID == nil ? 0 : output.currentTime }

    /// Progress through the active loop section (repeat number, pause countdown). Not observable.
    public var loopStatus: LoopStatus? { activeLoopSectionID == nil ? nil : output.loopStatus }

    /// Duration of the current track, in seconds.
    public var duration: TimeInterval {
        if loadedItemID != nil, output.duration > 0 { return output.duration }
        return currentTrack?.duration ?? 0
    }

    // MARK: Dependencies & private state

    @ObservationIgnored private let output: any AudioOutput
    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private let state: PlayerStateStore
    @ObservationIgnored private let isOutputBuiltInSpeaker: @MainActor () -> Bool
    @ObservationIgnored private var tracks: [Track.ID: Track] = [:]
    @ObservationIgnored private var resumePositions = ResumePositions()
    /// The queue item currently loaded into the output.
    @ObservationIgnored private var loadedItemID: QueueItem.ID?
    @ObservationIgnored private var loadedStamp: FileStamp?
    /// The queue item handed to the output for a gapless transition.
    @ObservationIgnored private var scheduledNextItemID: QueueItem.ID?
    @ObservationIgnored private var queueSaveTask: Task<Void, Never>?
    @ObservationIgnored private var loopsSaveTask: Task<Void, Never>?
    @ObservationIgnored private var loopsByTrack: [Track.ID: TrackLoops] = [:]
    @ObservationIgnored private var positionSaveTask: Task<Void, Never>?

    public init(
        output: any AudioOutput,
        database: AppDatabase,
        state: PlayerStateStore,
        isOutputBuiltInSpeaker: @escaping @MainActor () -> Bool = AudioDevices.isOutputBuiltInSpeaker
    ) {
        self.output = output
        self.database = database
        self.state = state
        self.isOutputBuiltInSpeaker = isOutputBuiltInSpeaker
        output.delegate = self
    }

    // MARK: Lifecycle

    /// Restores the persisted queue and settings and prepares the current item, paused.
    public func restore(library: [Track.ID: Track]) async {
        tracks = library
        repeatMode = state.repeatMode
        rate = state.rate.clamped(to: Self.rateRange)
        balance = state.balance.clamped(to: -1...1)
        volume = state.volume.clamped(to: 0...1)
        equalizer = state.equalizer
        resumePositions = state.resumePositions
        output.rate = rate
        output.balance = balance
        output.volume = volume
        output.apply(equalizer)

        do {
            loopsByTrack = try await database.fetchAllLoops()
        } catch {
            Log.playback.error("Failed to load loops: \(error)")
        }
        do {
            let stored = try await database.loadQueue()
            queue = PlayQueue(items: stored.items, shuffledItems: stored.shuffledItems, currentItemID: state.currentItemID, isShuffled: state.isShuffled)
        } catch {
            Log.playback.error("Failed to load the play queue: \(error)")
        }
        let unknown = Set(queue.items.map(\.trackID)).filter { library[$0] == nil }
        if !unknown.isEmpty {
            queue.removeTracks(unknown)
            scheduleQueueSave()
        }
        prepareCurrent(autoplay: false)
    }

    /// Call when the library changes: drops queue items whose tracks are gone and refreshes metadata.
    public func setLibrary(_ library: [Track.ID: Track]) {
        tracks = library
        let gone = Set(queue.items.map(\.trackID)).filter { library[$0] == nil }
        if !gone.isEmpty {
            let currentGone = queue.currentItem.map { gone.contains($0.trackID) } ?? false
            queue.removeTracks(gone)
            scheduleQueueSave()
            if currentGone {
                prepareCurrent(autoplay: isPlaying)
                return
            }
        }
        if let item = queue.currentItem, let track = library[item.trackID] {
            if loadedItemID == item.id, let loadedStamp, loadedStamp != track.stamp {
                // The file itself changed: reload it at the same position.
                prepareCurrent(autoplay: isPlaying, startAt: output.currentTime)
            } else {
                currentTrack = track
            }
        }
        updateNextItem()
    }

    /// Writes the current position and queue state. Call before the app terminates.
    public func saveState() async {
        if let id = loadedItemID { resumePositions.save(output.currentTime, for: id) }
        persistPlayerState()
        await flushQueueSave()
    }

    // MARK: Starting playback

    /// Replaces the queue with `trackIDs` (in display order) and plays from `index` (or the start).
    public func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil) {
        saveCurrentPositionWhenSkipping()
        do {
            try queue.replace(with: trackIDs, startIndex: index)
        } catch {
            report(error, track: nil)
            return
        }
        queueGeneration += 1
        scheduleQueueSave()
        prepareCurrent(autoplay: true, startAt: 0)
    }

    /// Turns shuffle on and plays `trackIDs` in a new random order.
    public func shuffleAndPlay(_ trackIDs: [Track.ID]) {
        guard !trackIDs.isEmpty else { return }
        queue.setShuffled(true)
        state.isShuffled = true
        play(trackIDs)
    }

    /// Inserts tracks right after the current one.
    public func playNext(_ trackIDs: [Track.ID]) {
        let wasEmpty = queue.isEmpty
        do { try queue.insertNext(trackIDs) } catch { report(error, track: nil); return }
        queueDidChange(wasEmpty: wasEmpty)
    }

    /// Appends tracks to the end of the queue.
    public func addToQueue(_ trackIDs: [Track.ID]) {
        let wasEmpty = queue.isEmpty
        do { try queue.append(trackIDs) } catch { report(error, track: nil); return }
        queueDidChange(wasEmpty: wasEmpty)
    }

    // MARK: Transport

    public func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    /// Starts or resumes playback of the current item.
    public func resume() {
        guard let current = queue.currentItemID else { return }
        guard loadedItemID == current else {
            prepareCurrent(autoplay: true)
            return
        }
        do {
            try output.play()
            isPlaying = true
            startPeriodicPositionSaving()
        } catch {
            report(error, track: currentTrack)
            isPlaying = false
        }
    }

    public func pause() {
        guard isPlaying else { return }
        output.pause()
        isPlaying = false
        stopPeriodicPositionSaving()
        if let id = loadedItemID { resumePositions.save(output.currentTime, for: id) }
        persistPlayerState()
    }

    /// Goes to the next item (wrapping to the first), keeping the play/pause state.
    public func next() {
        guard let next = queue.itemAfterCurrent() else { return }
        saveCurrentPositionWhenSkipping()
        queue.select(next.item.id)
        prepareCurrent(autoplay: isPlaying)
    }

    /// Restarts the track if it played for more than 15 s; otherwise goes to the previous playable item.
    public func previous() {
        guard let current = queue.currentItemID else { return }
        if loadedItemID == current, output.currentTime > Self.restartThreshold {
            seek(to: 0)
            return
        }
        resumePositions.save(0, for: current)
        guard let previous = queue.itemBeforeCurrent(where: { !unplayableTrackIDs.contains($0.trackID) }) else { return }
        queue.select(previous.id)
        prepareCurrent(autoplay: isPlaying)
    }

    /// Plays a specific queue item (e.g. double-clicked in the queue).
    public func skip(to itemID: QueueItem.ID) {
        guard queue.items.contains(where: { $0.id == itemID }) else { return }
        saveCurrentPositionWhenSkipping()
        queue.select(itemID)
        prepareCurrent(autoplay: true)
    }

    /// Seeks within the current track. While loops are active, seeking into a section makes it the
    /// active one, seeking between sections jumps to the next section, and seeking past the last
    /// section finishes the track.
    public func seek(to time: TimeInterval) {
        guard let id = loadedItemID else { return }
        var target = min(max(0, time), duration)
        if let loops = currentLoops, loops.isActive {
            guard let index = loops.indexOfSection(forPlaybackFrom: target) else {
                return finishCurrentItem()
            }
            if loops.sections[index].id != activeLoopSectionID {
                activateLoopSection(at: index, of: loops)
            }
            target = max(target, loops.sections[index].start)
        }
        output.seek(to: target)
        resumePositions.save(target, for: id)
    }

    /// Jumps 10 s ahead; ignored when that would pass the end of the track.
    public func skipForward() {
        let target = currentTime + Self.skipInterval
        guard duration <= 0 || target <= duration else { return }
        seek(to: target)
    }

    public func skipBackward() {
        seek(to: max(0, currentTime - Self.skipInterval))
    }

    // MARK: Modes & audio settings

    public func setRepeatMode(_ mode: RepeatMode) {
        repeatMode = mode
        state.repeatMode = mode
        updateNextItem()
    }

    public func cycleRepeatMode() { setRepeatMode(repeatMode.next) }

    public func setShuffled(_ shuffled: Bool) {
        queue.setShuffled(shuffled)
        state.isShuffled = shuffled
        scheduleQueueSave()
        updateNextItem()
    }

    public func toggleShuffle() { setShuffled(!isShuffled) }

    public func setRate(_ newRate: Float) {
        rate = ((newRate * 100).rounded() / 100).clamped(to: Self.rateRange)
        output.rate = rate
        state.rate = rate
    }

    public func setBalance(_ newBalance: Float) {
        balance = newBalance.clamped(to: -1...1)
        output.balance = balance
        state.balance = balance
    }

    public func setVolume(_ newVolume: Float) {
        volume = newVolume.clamped(to: 0...1)
        output.volume = volume
        state.volume = volume
    }

    public func setEqualizer(_ settings: EqualizerSettings) {
        equalizer = settings
        output.apply(settings)
        state.equalizer = settings
    }

    // MARK: A-B repeat

    /// Saved loops of a track.
    public func loops(for trackID: Track.ID) -> TrackLoops? {
        loopsByTrack[trackID]
    }

    /// Replaces the loops of a track, saves them, and applies them right away if it is playing.
    /// Editing the active section keeps playing it without a jump when the playhead is still inside.
    public func setLoops(_ loops: TrackLoops, for trackID: Track.ID) {
        loopsByTrack[trackID] = loops.sections.isEmpty && !loops.isEnabled ? nil : loops
        scheduleLoopsSave(loops, for: trackID)
        if trackID == currentTrack?.id {
            currentLoops = loopsByTrack[trackID]
            reapplyLoops()
        }
        updateNextItem()
    }

    /// Turns the current track's loops on or off (sections are kept).
    public func setLoopsEnabled(_ enabled: Bool) {
        guard let track = currentTrack else { return }
        var loops = loopsByTrack[track.id] ?? TrackLoops()
        loops.isEnabled = enabled
        setLoops(loops, for: track.id)
    }

    /// Jumps to a section of the current track and plays it from its first repeat.
    public func playLoopSection(_ id: LoopSection.ID) {
        guard let track = currentTrack, loadedItemID != nil else { return }
        var loops = loopsByTrack[track.id] ?? TrackLoops()
        guard let index = loops.index(of: id) else { return }
        if !loops.isEnabled {
            loops.isEnabled = true
            setLoops(loops, for: track.id)
        }
        activeLoopSectionID = nil // force a fresh region so the repeat count restarts
        activateLoopSection(at: index, of: loops)
        output.seek(to: loops.sections[index].start)
        if !isPlaying { resume() }
    }

    public func nextLoopSection() {
        guard let loops = currentLoops, loops.isActive, let id = activeLoopSectionID, let index = loops.index(of: id) else { return }
        if index + 1 < loops.sections.count {
            playLoopSection(loops.sections[index + 1].id)
        } else {
            finishCurrentItem()
        }
    }

    public func previousLoopSection() {
        guard let loops = currentLoops, loops.isActive, let id = activeLoopSectionID, let index = loops.index(of: id) else { return }
        playLoopSection(loops.sections[max(0, index - 1)].id)
    }

    // MARK: Queue editing

    /// Removes items from the queue. Returns undo information for ``restoreQueueItems(_:)``.
    @discardableResult
    public func removeFromQueue(_ itemIDs: Set<QueueItem.ID>) -> RemovedQueueItems {
        let currentRemoved = queue.currentItemID.map(itemIDs.contains) ?? false
        let removed = queue.remove(itemIDs)
        resumePositions.retain(only: Set(queue.items.map(\.id)))
        scheduleQueueSave()
        if currentRemoved {
            prepareCurrent(autoplay: isPlaying)
        } else {
            updateNextItem()
        }
        return removed
    }

    public func restoreQueueItems(_ removed: RemovedQueueItems) {
        let wasEmpty = queue.isEmpty
        queue.restore(removed)
        queueDidChange(wasEmpty: wasEmpty)
    }

    public func moveQueueItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
        scheduleQueueSave()
        updateNextItem()
    }

    public func clearQueue() {
        queue.clear()
        resumePositions = ResumePositions()
        scheduleQueueSave()
        unload()
    }

    /// Waits for any pending queue write to finish.
    public func flushQueueSave() async {
        await queueSaveTask?.value
    }

    // MARK: - Internals

    private func queueDidChange(wasEmpty: Bool) {
        scheduleQueueSave()
        if wasEmpty {
            prepareCurrent(autoplay: false)
        } else {
            updateNextItem()
        }
    }

    /// Loads the current item into the output. When an item can't be loaded it is marked unplayable and
    /// the next item is tried; at the end of the queue playback stops (no wrap-around, so a queue of
    /// broken files is walked once).
    private func prepareCurrent(autoplay: Bool, startAt: TimeInterval? = nil) {
        var startAt = startAt
        var attempts = 0
        while let item = queue.currentItem {
            let track = tracks[item.trackID]
            currentTrack = track
            do {
                guard let track else { throw PlaybackError.trackNotInLibrary }
                let position = startAt ?? resumePositions.position(for: item.id)
                try output.load(track.url, at: position)
                loadedItemID = item.id
                loadedStamp = track.stamp
                unplayableTrackIDs.remove(track.id)
                currentLoops = loopsByTrack[track.id]
                activeLoopSectionID = nil
                applyLoops(from: position)
                updateNextItem()
                persistPlayerState()
                if autoplay { resume() } else { setPaused() }
                return
            } catch {
                if let track { unplayableTrackIDs.insert(track.id) }
                report(error, track: track)
                attempts += 1
                guard attempts < queue.count, let next = queue.itemAfterCurrent(), !next.wrapped else { break }
                queue.select(next.item.id)
                startAt = 0
            }
        }
        unload(keepCurrentTrack: queue.currentItem != nil)
    }

    private func unload(keepCurrentTrack: Bool = false) {
        output.stop()
        loadedItemID = nil
        loadedStamp = nil
        scheduledNextItemID = nil
        activeLoopSectionID = nil
        if !keepCurrentTrack {
            currentTrack = nil
            currentLoops = nil
        }
        setPaused()
        persistPlayerState()
    }

    private func setPaused() {
        isPlaying = false
        stopPeriodicPositionSaving()
    }

    /// Tells the output which item follows the current one, honoring the repeat mode.
    private func updateNextItem() {
        guard loadedItemID != nil else { return }
        let next: QueueItem? = switch repeatMode {
        case .one: queue.currentItem
        case .stopAfterCurrent: nil
        case .off: queue.itemAfterCurrent().flatMap { $0.wrapped ? nil : $0.item }
        case .all: queue.itemAfterCurrent()?.item
        }
        let url = next.flatMap { item -> URL? in
            // Tracks with active loops must start through `prepareCurrent` so their first section applies.
            guard !unplayableTrackIDs.contains(item.trackID), loopsByTrack[item.trackID]?.isActive != true else { return nil }
            return tracks[item.trackID]?.url
        }
        scheduledNextItemID = url == nil ? nil : next?.id
        output.setNext(url)
    }

    private func saveCurrentPositionWhenSkipping() {
        guard let id = loadedItemID else { return }
        resumePositions.saveSkipping(output.currentTime, duration: duration, for: id)
    }

    private func report(_ error: any Error, track: Track?) {
        Log.playback.error("Playback error for \(track?.url.lastPathComponent ?? "-", privacy: .public): \(error)")
        lastFailure = PlaybackFailure(trackID: track?.id, message: error.localizedDescription)
    }

    // MARK: Loops

    /// Starts looping after a (re)load: the section containing `time`, else the next one, else the first.
    private func applyLoops(from time: TimeInterval) {
        guard let loops = currentLoops, loops.isActive else { return }
        activateLoopSection(at: loops.indexOfSection(forPlaybackFrom: time) ?? 0, of: loops)
    }

    /// Re-applies edited loops while playing.
    private func reapplyLoops() {
        guard loadedItemID != nil else { return }
        guard let loops = currentLoops, loops.isActive else {
            if activeLoopSectionID != nil {
                activeLoopSectionID = nil
                output.setLoopRegion(nil)
                updateNextItem()
            }
            return
        }
        let index = activeLoopSectionID.flatMap(loops.index(of:))
            ?? loops.indexOfSection(forPlaybackFrom: output.currentTime)
            ?? 0
        activateLoopSection(at: index, of: loops)
    }

    private func activateLoopSection(at index: Int, of loops: TrackLoops) {
        activeLoopSectionID = loops.sections[index].id
        output.setLoopRegion(loops.region(at: index))
    }

    private func scheduleLoopsSave(_ loops: TrackLoops, for trackID: Track.ID) {
        let previous = loopsSaveTask
        loopsSaveTask = Task { [database] in
            await previous?.value // keep writes ordered
            do {
                try await database.saveLoops(loops, for: trackID)
            } catch {
                Log.playback.error("Failed to save loops: \(error)")
            }
        }
    }

    /// Waits for pending loop writes (tests, termination).
    public func flushLoopsSave() async {
        await loopsSaveTask?.value
    }

    // MARK: Persistence

    private func persistPlayerState() {
        state.currentItemID = queue.currentItemID
        state.isShuffled = queue.isShuffled
        state.resumePositions = resumePositions
    }

    private func scheduleQueueSave() {
        persistPlayerState()
        let snapshot = StoredQueue(items: queue.items, shuffledItems: queue.shuffledItems)
        let previous = queueSaveTask
        previous?.cancel()
        queueSaveTask = Task { [database] in
            try? await Task.sleep(for: .milliseconds(250))
            await previous?.value // keep writes ordered
            do {
                try await database.saveQueue(snapshot)
            } catch {
                Log.playback.error("Failed to save the play queue: \(error)")
            }
        }
    }

    private func startPeriodicPositionSaving() {
        positionSaveTask?.cancel()
        positionSaveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled, let id = self.loadedItemID else { return }
                self.resumePositions.save(self.output.currentTime, for: id)
                self.state.resumePositions = self.resumePositions
            }
        }
    }

    private func stopPeriodicPositionSaving() {
        positionSaveTask?.cancel()
        positionSaveTask = nil
    }
}

// MARK: - AudioOutputDelegate

extension PlayerController: AudioOutputDelegate {
    public func audioOutputDidFinishItem(startedNext: Bool) {
        guard let finished = queue.currentItem else { return }
        resumePositions.save(0, for: finished.id)

        if startedNext, let nextID = scheduledNextItemID, queue.select(nextID), let track = tracks[queue.currentItem?.trackID ?? -1] {
            // The output already moved on gaplessly.
            resumePositions.save(0, for: nextID)
            loadedItemID = nextID
            loadedStamp = track.stamp
            currentTrack = track
            currentLoops = loopsByTrack[track.id]
            activeLoopSectionID = nil
            updateNextItem()
            persistPlayerState()
            return
        }

        finishCurrentItem()
    }

    public func audioOutputDidFinishLoopRegion() {
        guard let loops = currentLoops, loops.isActive,
              let id = activeLoopSectionID, let index = loops.index(of: id),
              index + 1 < loops.sections.count
        else { return finishCurrentItem() }
        activateLoopSection(at: index + 1, of: loops)
        if isPlaying { resume() }
    }

    /// The current item ended naturally (or its last loop section finished): apply the repeat mode.
    func finishCurrentItem() {
        if let finished = queue.currentItemID { resumePositions.save(0, for: finished) }
        activeLoopSectionID = nil
        switch repeatMode {
        case .stopAfterCurrent:
            prepareCurrent(autoplay: false, startAt: 0)
        case .one:
            prepareCurrent(autoplay: true, startAt: 0)
        case .off, .all:
            guard let next = queue.itemAfterCurrent() else { return unload() }
            queue.select(next.item.id)
            resumePositions.save(0, for: next.item.id)
            let stopsAtEnd = next.wrapped && repeatMode == .off
            prepareCurrent(autoplay: !stopsAtEnd, startAt: 0)
        }
    }

    public func audioOutputDidFail(_ error: any Error) {
        report(error, track: currentTrack)
        if let track = currentTrack { unplayableTrackIDs.insert(track.id) }
        guard let next = queue.itemAfterCurrent(), !next.wrapped else {
            return unload(keepCurrentTrack: true)
        }
        queue.select(next.item.id)
        prepareCurrent(autoplay: isPlaying, startAt: 0)
    }

    public func audioOutputDeviceDidChange() {
        if isPlaying, pausesWhenHeadphonesDisconnect, isOutputBuiltInSpeaker() {
            pause()
        }
    }
}

// MARK: - Supporting types

/// A playback problem to show to the user.
public struct PlaybackFailure: Equatable, Sendable {
    public let trackID: Track.ID?
    public let message: String
    public let date = Date()
}

public enum PlaybackError: LocalizedError, Equatable {
    case trackNotInLibrary

    public var errorDescription: String? {
        switch self {
        case .trackNotInLibrary: String(localized: "The song is no longer in the library.")
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
