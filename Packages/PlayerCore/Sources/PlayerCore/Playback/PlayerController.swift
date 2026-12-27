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

    public internal(set) var queue = PlayQueue()
    /// Every queue, most recently used first, with counts as last saved; ``activeQueueID`` is the one playing
    /// (docs/design/queues.md).
    public internal(set) var queues: [QueueSummary] = []
    public internal(set) var activeQueueID: QueueSummary.ID = 1
    /// The track of the current queue item (also set when it failed to load).
    public internal(set) var currentTrack: Track?
    /// Files from outside the library playing on their own (Open With), in Finder's order, leaving every queue as
    /// it was; the queue's song comes back, paused, after the last one (docs/design/open-with.md).
    public internal(set) var transient: TransientTracks?
    /// The file from outside the library playing now, if any (``transient``'s current file).
    public var transientTrack: Track? { transient?.current }
    /// `true` while playing (or about to play).
    public private(set) var isPlaying = false
    public private(set) var repeatMode: RepeatMode = .off
    public private(set) var rate: Float = 1
    public private(set) var balance: Float = 0
    public private(set) var volume: Float = 1
    public private(set) var equalizer: EqualizerSettings = .flat
    /// Songs that can't be played, and why (shown on their rows; skipped by "previous"): files the library couldn't
    /// read, and files that failed to load. A format failure is saved, so it survives a relaunch and a rescan
    /// (Android, deep pass SO-5, SO-15); a successful load or a changed file clears it.
    public private(set) var fileErrors: [Track.ID: TrackFileError] = [:]
    /// The songs in ``fileErrors``.
    public var unplayableTrackIDs: Set<Track.ID> { Set(fileErrors.keys) }
    /// The most recent playback problem, for display.
    public private(set) var lastFailure: PlaybackFailure?
    /// A queue action's outcome the user needs to know that no song shows (a full queue, a failed save), for an
    /// alert; cleared with ``dismissQueueNotice()``.
    public private(set) var queueNotice: QueueNotice?
    /// Incremented whenever a new queue starts, so queue views can scroll to the current item.
    public internal(set) var queueGeneration = 0
    /// Incremented on every explicit seek, so observers (e.g. Now Playing) can resync the elapsed time.
    public private(set) var seekRevision = 0
    /// A-B repeat loops of the current track, if it has any.
    public internal(set) var currentLoops: TrackLoops?
    /// What the loop system is doing for the current track.
    public internal(set) var loopState: LoopPlaybackState = .inactive

    /// Pause when sound switches to the built-in speakers (headphones unplugged / Bluetooth gone).
    public var pausesWhenHeadphonesDisconnect = true

    /// One-shot "Stop After Current Song": when the current song ends, playback stops on that song, paused at its
    /// start. Clears itself when it fires; not persisted. Also set by the sleep timer's "Finish Current Song"
    /// (docs/design/sleep-timer.md).
    public var stopsAfterCurrentSong = false {
        didSet { if stopsAfterCurrentSong != oldValue { updateNextItem() } }
    }

    /// Playback stops when the current song ends: the one-shot flag or the "Stop After Each Song" repeat mode.
    /// Both end the same way (``finishCurrentItem()``).
    var stopsAtEndOfCurrentItem: Bool { stopsAfterCurrentSong || repeatMode == .stopAfterCurrent }

    public var isShuffled: Bool { queue.isShuffled }
    public var currentItem: QueueItem? { queue.currentItem }
    public var hasCurrentItem: Bool { queue.currentItemID != nil || transientTrack != nil }

    /// Position in the current track, in seconds. Not observable.
    public var currentTime: TimeInterval { loadedItemID == nil && transientTrack == nil ? 0 : output.currentTime }

    /// The loop playing now (also during its lead-in), while the current track's loops are active.
    public var activeLoopSectionID: LoopSection.ID? {
        if case .playing(let id) = loopState { id } else { nil }
    }

    /// Progress through the active loop (repeat number, pause countdown, lead-in). Not observable.
    public var loopStatus: LoopStatus? { activeLoopSectionID == nil ? nil : output.loopStatus }

    /// Duration of the current track, in seconds.
    public var duration: TimeInterval {
        if loadedItemID != nil || transientTrack != nil, output.duration > 0 { return output.duration }
        return currentTrack?.duration ?? 0
    }

    // MARK: Dependencies & private state
    // (Members without `private` are used by the extensions in PlayerController+Loops.swift.)

    @ObservationIgnored let output: any AudioOutput
    @ObservationIgnored let database: AppDatabase
    @ObservationIgnored let state: PlayerStateStore
    @ObservationIgnored private let currentOutputRoute: @MainActor () -> OutputRoute
    /// The route before the latest device change, to tell "headphones went away" from other changes.
    @ObservationIgnored private var lastOutputRoute: OutputRoute
    @ObservationIgnored var tracks: [Track.ID: Track] = [:]
    @ObservationIgnored var resumePositions = ResumePositions()
    /// Serializes queue switches (each one awaits the previous).
    @ObservationIgnored var queueSwitchTask: Task<Void, Never>?
    /// The queue item currently loaded into the output.
    @ObservationIgnored var loadedItemID: QueueItem.ID?
    @ObservationIgnored private var loadedStamp: FileStamp?
    /// The queue item handed to the output for a gapless transition.
    @ObservationIgnored private var scheduledNextItemID: QueueItem.ID?
    /// The same for the files from Finder: the index in ``transient`` handed to the output.
    @ObservationIgnored private var scheduledTransientIndex: Int?
    @ObservationIgnored var queueSaveTask: Task<Void, Never>?
    @ObservationIgnored var loopsSaveTask: Task<Void, Never>?
    @ObservationIgnored var fileErrorSaveTask: Task<Void, Never>?
    @ObservationIgnored var loopsByTrack: [Track.ID: TrackLoops] = [:]
    @ObservationIgnored private var positionSaveTask: Task<Void, Never>?
    @ObservationIgnored private var equalizerSaveTask: Task<Void, Never>?

    public init(
        output: any AudioOutput,
        database: AppDatabase,
        state: PlayerStateStore,
        outputRoute: @escaping @MainActor () -> OutputRoute = AudioDevices.currentRoute
    ) {
        self.output = output
        self.database = database
        self.state = state
        self.currentOutputRoute = outputRoute
        self.lastOutputRoute = outputRoute()
        output.delegate = self
    }

    // MARK: Lifecycle

    /// Restores the persisted queue and settings and prepares the current item, paused.
    public func restore(library: [Track.ID: Track]) async {
        tracks = library
        fileErrors = library.compactMapValues(\.fileError)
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
            Log.playback.error("Failed to load loops: \(error, privacy: .public)")
        }
        do {
            queues = try await database.fetchQueues()
            activeQueueID = try await database.activeQueueID()
            let stored = try await database.loadQueue(id: activeQueueID)
            // The saved current item, shuffle and resume points belong to the queue that was active when they
            // were written; after a database swap (e.g. damaged-library recovery) they don't apply.
            let saved = state.activeQueueID == activeQueueID
                ? SavedQueueState(currentItemID: state.currentItemID, isShuffled: state.isShuffled, resumePositions: state.resumePositions)
                : (try await database.loadQueueSnapshot(activeQueueID))?.state
            queue = PlayQueue(items: stored.items, shuffledItems: stored.shuffledItems, currentItemID: saved?.currentItemID, isShuffled: saved?.isShuffled ?? false)
            resumePositions = saved?.resumePositions ?? ResumePositions()
        } catch {
            Log.playback.error("Failed to load the play queue: \(error, privacy: .public)")
        }
        state.activeQueueID = activeQueueID
        dropUnknownTracksFromQueue()
        Log.playback.notice("Restored the queue: \(self.queue.count) songs, \(self.loopsByTrack.count) songs with loops")
        prepareCurrent(autoplay: false)
    }

    /// Call when the library changes: drops queue items whose tracks are gone and refreshes metadata.
    public func setLibrary(_ library: [Track.ID: Track]) {
        updateFileErrors(from: library)
        tracks = library
        let gone = Self.missingTracks(of: queue, in: library)
        if !gone.isEmpty {
            let currentGone = queue.currentItem.map { gone.contains($0.trackID) } ?? false
            queue.removeTracks(gone)
            scheduleQueueSave()
            if currentGone, transientTrack == nil {
                prepareCurrent(autoplay: isPlaying)
                return
            }
        }
        if transientTrack == nil, let item = queue.currentItem, let track = library[item.trackID] {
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
        equalizerSaveTask?.cancel()
        state.equalizer = equalizer
        await flushQueueSave()
    }

    // MARK: Starting playback

    /// Replaces the queue with `trackIDs` (in display order) and plays from `index` (or the start).
    ///
    /// A list longer than ``PlayQueue/maxItems`` plays the songs around `index` (``PlayQueue/window(count:startingAt:limit:)``),
    /// and ``queueNotice`` says so.
    public func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil) {
        // Views may hold ids of tracks removed by a concurrent rescan; keep only known tracks.
        let known = knownTracks(trackIDs)
        var start: Int?
        if let index, trackIDs.indices.contains(index), tracks[trackIDs[index]] != nil {
            start = trackIDs[..<index].reduce(0) { count, id in tracks[id] != nil ? count + 1 : count }
        }
        saveCurrentPositionWhenSkipping()
        let queued: Range<Int>
        do {
            queued = try queue.replace(with: known, startIndex: start)
        } catch {
            reportQueueFailure(error)
            return
        }
        if queued.count < known.count {
            Log.playback.notice("Queued songs \(queued.lowerBound + 1)–\(queued.upperBound) of a \(known.count)-song list")
            queueNotice = .listShortened(queued: queued, total: known.count)
        }
        queueGeneration += 1
        scheduleQueueSave()
        prepareCurrent(autoplay: true, startAt: 0)
    }

    /// Turns shuffle on and plays `trackIDs` in a new random order.
    public func shuffleAndPlay(_ trackIDs: [Track.ID]) {
        guard !knownTracks(trackIDs).isEmpty else { return }
        queue.setShuffled(true)
        state.isShuffled = true
        play(trackIDs)
    }

    /// Inserts tracks right after the current one.
    public func playNext(_ trackIDs: [Track.ID]) {
        let wasEmpty = queue.isEmpty
        do { try queue.insertNext(knownTracks(trackIDs)) } catch { reportQueueFailure(error); return }
        markQueueEdited()
        queueDidChange(wasEmpty: wasEmpty)
    }

    /// Inserts tracks after the current one and plays the first of them, keeping the rest of the queue
    /// (Open With from Finder). With an empty queue it simply plays them.
    public func insertAndPlay(_ trackIDs: [Track.ID]) {
        let known = knownTracks(trackIDs)
        guard !known.isEmpty else { return }
        guard queue.currentItemID != nil else { return play(known) }
        saveCurrentPositionWhenSkipping()
        let inserted: [QueueItem]
        do { inserted = try queue.insertNext(known) } catch { reportQueueFailure(error); return }
        guard let first = inserted.first else { return }
        queue.select(first.id)
        markQueueEdited()
        scheduleQueueSave()
        prepareCurrent(autoplay: true, startAt: 0)
    }

    /// Audio files opened from Finder (Open With, or dropped on the Dock icon), in Finder's order
    /// (docs/design/open-with.md). If they're all library songs, they're inserted after the current song and the
    /// first one plays, keeping the rest of the queue. Otherwise all of them, library songs included, play on their
    /// own (``playTransient(_:)``): every queue stays as it was and none of the files is left out.
    public func playFromFinder(_ urls: [URL], reader: LibraryScanner = LibraryScanner()) async {
        guard !urls.isEmpty else { return }
        let idsByPath = Dictionary(tracks.values.map { ($0.url.libraryPath, $0.id) }, uniquingKeysWith: { first, _ in first })
        let ids = urls.compactMap { idsByPath[$0.libraryPath] }
        Log.playback.notice("Opened \(urls.count) files from Finder; \(ids.count) are in the library")
        if ids.count == urls.count { return insertAndPlay(ids) }
        playTransient(await reader.tracksOutsideLibrary(urls))
    }

    /// Appends tracks to the end of the queue.
    public func addToQueue(_ trackIDs: [Track.ID]) {
        let wasEmpty = queue.isEmpty
        do { try queue.append(knownTracks(trackIDs)) } catch { reportQueueFailure(error); return }
        markQueueEdited()
        queueDidChange(wasEmpty: wasEmpty)
    }

    // MARK: Transport

    public func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    /// Starts or resumes playback of the current item. One that isn't loaded (it failed before) is loaded
    /// again; if it still can't be played, the songs after it are tried (``prepareCurrent(autoplay:startAt:)``).
    public func resume() {
        if transientTrack != nil { return playOutput() }
        guard let current = queue.currentItemID else { return }
        guard loadedItemID == current else {
            prepareCurrent(autoplay: true)
            return
        }
        playOutput()
    }

    private func playOutput() {
        do {
            try output.play()
            if !isPlaying {
                isPlaying = true
                Log.playback.info("Playing")
            }
            startPeriodicPositionSaving()
        } catch {
            report(error, track: currentTrack)
            isPlaying = false
        }
    }

    /// Plays files that aren't in the library (Open With) in order, without touching any queue
    /// (docs/design/open-with.md):
    /// - Next and Previous step through them (Previous restarts a file played for more than 15 s); past either end,
    ///   or playing anything else, the queue's song comes back, keeping the play state.
    /// - When a file ends, Repeat One plays it again and Stop After (either kind) goes back to the queue, paused;
    ///   otherwise the next file plays, and after the last one the queue's song comes back, paused.
    /// - Files that can't be played are skipped (with their error in ``lastFailure``). Not persisted.
    public func playTransient(_ tracks: [Track]) {
        if let id = loadedItemID { resumePositions.save(output.currentTime, for: id) }
        guard loadTransient(tracks, at: 0, step: 1) else { return }
        if stopsAfterCurrentSong { stopsAfterCurrentSong = false }
        playOutput()
    }

    /// Plays one file that isn't in the library (see ``playTransient(_:)``).
    public func playTransient(_ track: Track) { playTransient([track]) }

    /// Leaves the Finder files and goes back to the queue's song.
    public func endTransient(autoplay: Bool = false) {
        guard transient != nil else { return }
        prepareCurrent(autoplay: autoplay)
    }

    /// Loads the Finder file at `index`, or else the nearest one in the direction of `step` that can be loaded.
    /// `false` when none can (nothing changed then, apart from the errors reported).
    private func loadTransient(_ tracks: [Track], at index: Int, step: Int) -> Bool {
        var index = index
        while tracks.indices.contains(index) {
            let track = tracks[index]
            do {
                try output.load(track.url, at: 0)
            } catch {
                report(error, track: track)
                index += step
                continue
            }
            Log.playback.notice("Loaded file \(index + 1) of \(tracks.count) from Finder (\(track.url.lastPathComponent, privacy: .public))")
            loadedItemID = nil
            loadedStamp = nil
            scheduledNextItemID = nil
            if loopState != .inactive { loopState = .inactive }
            if currentLoops != nil { currentLoops = nil }
            transient = TransientTracks(tracks: tracks, index: index)
            currentTrack = track
            seekRevision += 1
            updateNextItem()
            return true
        }
        return false
    }

    /// Moves to another Finder file (see ``loadTransient(_:at:step:)``); `false`, with nothing changed, when there's
    /// none to move to.
    private func moveTransient(to index: Int, step: Int, autoplay: Bool) -> Bool {
        guard let tracks = transient?.tracks, loadTransient(tracks, at: index, step: step) else { return false }
        if autoplay { playOutput() } else { setPaused() }
        return true
    }

    public func pause() {
        guard isPlaying else { return }
        output.pause()
        isPlaying = false
        Log.playback.info("Paused")
        stopPeriodicPositionSaving()
        if let id = loadedItemID { resumePositions.save(output.currentTime, for: id) }
        persistPlayerState()
    }

    /// Goes to the next item (wrapping to the first), keeping the play/pause state.
    public func next() {
        if let transient {
            let playing = isPlaying
            if !moveTransient(to: transient.index + 1, step: 1, autoplay: playing) { endTransient(autoplay: playing) }
            return
        }
        guard let next = queue.itemAfterCurrent() else { return }
        saveCurrentPositionWhenSkipping()
        queue.select(next.item.id)
        prepareCurrent(autoplay: isPlaying)
    }

    /// Restarts the track if it played for more than 15 s; otherwise goes to the previous playable item.
    /// With loops active, "restart" means the first loop at play 1 (see ``restartLoopsInsteadOfGoingBack()``).
    public func previous() {
        if let transient {
            if output.currentTime > Self.restartThreshold { return seek(to: 0) }
            let playing = isPlaying
            if !moveTransient(to: transient.index - 1, step: -1, autoplay: playing) { endTransient(autoplay: playing) }
            return
        }
        guard let current = queue.currentItemID else { return }
        if loadedItemID == current {
            if restartLoopsInsteadOfGoingBack() { return }
            if currentLoops?.isActive != true, output.currentTime > Self.restartThreshold {
                seek(to: 0)
                return
            }
        }
        resumePositions.save(0, for: current)
        guard let previous = queue.itemBeforeCurrent(where: { fileErrors[$0.trackID] == nil }) else { return }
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

    /// Seeks within the current track. While loops are active: seeking into a loop makes it active
    /// (keeping the count if it already was), seeking outside all loops plays from there into the next
    /// loop, and past the last loop the song plays to its end.
    public func seek(to time: TimeInterval) {
        let target = min(max(0, time), duration)
        if transientTrack != nil {
            output.seek(to: target)
            seekRevision += 1
            return
        }
        guard let id = loadedItemID else { return }
        prepareLoops(forSeekTo: target)
        output.seek(to: target)
        resumePositions.save(target, for: id)
        seekRevision += 1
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
        reapplyLoops() // the last loop's trailing pause depends on Repeat One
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

    /// Applies equalizer settings immediately; persisting is debounced so slider drags don't write
    /// to disk on every change.
    public func setEqualizer(_ settings: EqualizerSettings) {
        equalizer = settings
        output.apply(settings)
        equalizerSaveTask?.cancel()
        equalizerSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.state.equalizer = self.equalizer
        }
    }

    // MARK: Queue editing

    /// Removes items from the queue. Returns undo information for ``restoreQueueItems(_:)``.
    @discardableResult
    public func removeFromQueue(_ itemIDs: Set<QueueItem.ID>) -> RemovedQueueItems {
        let currentRemoved = queue.currentItemID.map(itemIDs.contains) ?? false
        let removed = queue.remove(itemIDs)
        resumePositions.retain(only: Set(queue.items.map(\.id)))
        markQueueEdited()
        scheduleQueueSave()
        if currentRemoved, transientTrack == nil {
            prepareCurrent(autoplay: isPlaying)
        } else {
            updateNextItem()
        }
        return removed
    }

    public func restoreQueueItems(_ removed: RemovedQueueItems) {
        let wasEmpty = queue.isEmpty
        queue.restore(removed)
        let gone = Self.missingTracks(of: queue, in: tracks)
        if !gone.isEmpty { queue.removeTracks(gone) }
        queueDidChange(wasEmpty: wasEmpty)
    }

    public func moveQueueItems(fromOffsets source: IndexSet, toOffset destination: Int) {
        queue.move(fromOffsets: source, toOffset: destination)
        markQueueEdited()
        scheduleQueueSave()
        updateNextItem()
    }

    public func clearQueue() {
        queue.clear()
        resumePositions = ResumePositions()
        markQueueEdited()
        scheduleQueueSave()
        unload()
    }

    /// Waits for any pending queue write to finish.
    public func flushQueueSave() async {
        await queueSaveTask?.value
    }

    // MARK: - Internals

    /// Marks the active queue Edited: playing its list again then keeps it and makes a new queue
    /// (docs/design/queues.md). Only the user's own edits call this, not shuffle, renames or library changes.
    /// The mark is written with the next queue save.
    func markQueueEdited() {
        guard let index = queues.firstIndex(where: { $0.id == activeQueueID }) else { return }
        queues[index].dateModified = .now
    }

    /// Removes items whose tracks aren't in the library (deleted, or hidden by an excluded folder).
    func dropUnknownTracksFromQueue() {
        let unknown = Self.missingTracks(of: queue, in: tracks)
        guard !unknown.isEmpty else { return }
        Log.playback.notice("Dropped \(unknown.count) queued songs that are no longer in the library")
        queue.removeTracks(unknown)
        scheduleQueueSave()
    }

    /// The queue's songs that aren't in `library`. One pass, no copies: it runs on every library change, and a
    /// queue can hold `PlayQueue.maxItems` songs.
    static func missingTracks(of queue: PlayQueue, in library: [Track.ID: Track]) -> Set<Track.ID> {
        var missing: Set<Track.ID> = []
        for item in queue.items where library[item.trackID] == nil { missing.insert(item.trackID) }
        return missing
    }

    /// `trackIDs` without ids that are no longer in the library (order and duplicates kept).
    func knownTracks(_ trackIDs: [Track.ID]) -> [Track.ID] {
        trackIDs.filter { tracks[$0] != nil }
    }

    private func queueDidChange(wasEmpty: Bool) {
        scheduleQueueSave()
        if wasEmpty {
            prepareCurrent(autoplay: false)
        } else {
            updateNextItem()
        }
    }

    /// Loads the current item into the output. When an item can't be loaded it is marked unplayable and
    /// the next item is tried; at the end of the queue playback stops with the broken song current (no
    /// wrap-around, so a queue of broken files is walked once). One rule for every start, as on Android
    /// (parity PM-8): a song the user starts directly is skipped like one that playback reaches.
    func prepareCurrent(autoplay: Bool, startAt: TimeInterval? = nil) {
        if transient != nil { transient = nil } // anything from a queue ends the Finder files
        var startAt = startAt
        var attempts = 0
        while let item = queue.currentItem {
            let track = tracks[item.trackID]
            currentTrack = track
            do {
                guard let track else { throw PlaybackError.trackNotInLibrary }
                let position = startAt ?? resumePositions.position(for: item.id)
                try output.load(track.url, at: position)
                Log.playback.notice("Loaded track \(track.id) (\(track.url.lastPathComponent, privacy: .public)) at \(position, format: .fixed(precision: 1)) s\(autoplay ? ", playing" : "", privacy: .public)")
                loadedItemID = item.id
                loadedStamp = track.stamp
                // Observable writes only when something changes: every visible song row reads these.
                if fileErrors[track.id] != nil { clearFileError(of: track) }
                if currentLoops != loopsByTrack[track.id] { currentLoops = loopsByTrack[track.id] }
                if loopState != .inactive { loopState = .inactive }
                startLoopsAfterLoad(from: position)
                updateNextItem()
                persistPlayerState()
                if autoplay { resume() } else { setPaused() }
                return
            } catch {
                if let track { setFileError(for: track, after: error) }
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
        if transient != nil { transient = nil }
        output.stop()
        loadedItemID = nil
        loadedStamp = nil
        scheduledNextItemID = nil
        loopState = .inactive
        if keepCurrentTrack {
            // The current song couldn't be played: show its own loops, not those of the song loaded before it.
            let loops = currentTrack.flatMap { loopsByTrack[$0.id] }
            if currentLoops != loops { currentLoops = loops }
        } else {
            currentTrack = nil
            currentLoops = nil
            if stopsAfterCurrentSong { stopsAfterCurrentSong = false }
        }
        setPaused()
        persistPlayerState()
    }

    private func setPaused() {
        if isPlaying { isPlaying = false }
        stopPeriodicPositionSaving()
    }

    /// Tells the output which item follows the current one, honoring the repeat mode.
    func updateNextItem() {
        if let transient {
            // Finder files: the next one in Finder's order, or the same one with Repeat One. Repeat All repeats the
            // queue, which is what comes back after the last file.
            let next: Int? = if stopsAtEndOfCurrentItem {
                nil
            } else if repeatMode == .one {
                transient.index
            } else {
                transient.index + 1 < transient.tracks.count ? transient.index + 1 : nil
            }
            scheduledTransientIndex = next
            output.setNext(next.map { transient.tracks[$0].url })
            return
        }
        guard loadedItemID != nil else { return }
        let next: QueueItem? = if stopsAtEndOfCurrentItem { nil } else {
            switch repeatMode {
            case .one: queue.currentItem
            case .off, .stopAfterCurrent: queue.itemAfterCurrent().flatMap { $0.wrapped ? nil : $0.item }
            case .all: queue.itemAfterCurrent()?.item
            }
        }
        let url = next.flatMap { item -> URL? in
            // Tracks with active loops must start through `prepareCurrent` so their first section applies.
            guard fileErrors[item.trackID] == nil, loopsByTrack[item.trackID]?.isActive != true else { return nil }
            return tracks[item.trackID]?.url
        }
        scheduledNextItemID = url == nil ? nil : next?.id
        output.setNext(url)
    }

    private func saveCurrentPositionWhenSkipping() {
        guard let id = loadedItemID else { return }
        resumePositions.saveSkipping(output.currentTime, duration: duration, for: id)
    }

    func report(_ error: any Error, track: Track?) {
        Log.playback.error("Playback error for \(track?.url.lastPathComponent ?? "-", privacy: .public): \(error, privacy: .public)")
        lastFailure = PlaybackFailure(trackID: track?.id, message: error.localizedDescription)
    }

    // MARK: File errors

    /// A song failed to load or play. A decoding failure of a file that's there is saved as "Unsupported format";
    /// anything else (the file vanished, no output device) is for this session only.
    func setFileError(for track: Track, after error: any Error) {
        let kind: TrackFileError = switch error as? AudioEngineError {
        case .unsupportedFormat, .unreadableFile: .unsupportedFormat
        default: .playbackFailed
        }
        guard fileErrors[track.id] != kind else { return }
        if kind == .playbackFailed, fileErrors[track.id] != nil { return } // keep the more specific saved reason
        fileErrors[track.id] = kind
        saveFileError(kind, for: track.id)
    }

    /// The song loaded after all. A saved "Unsupported format" is cleared; an unreadable file keeps its saved mark,
    /// so the next scan reads its tags again.
    private func clearFileError(of track: Track) {
        let previous = fileErrors.removeValue(forKey: track.id)
        if previous == .unsupportedFormat { saveFileError(nil, for: track.id) }
    }

    private func saveFileError(_ error: TrackFileError?, for trackID: Track.ID) {
        guard error != .playbackFailed else { return }
        let previous = fileErrorSaveTask
        fileErrorSaveTask = Task { [database] in
            await previous?.value // keep writes ordered
            do {
                try await database.setFileError(error, for: trackID)
            } catch {
                Log.playback.error("Failed to save a song's file error: \(error, privacy: .public)")
            }
        }
    }

    /// Waits for saved file errors to be written (tests).
    func flushFileErrorSaves() async {
        await fileErrorSaveTask?.value
    }

    /// Takes the library's word for songs whose saved mark or file changed (a scan listed an unreadable file, read
    /// one again, or saw it change); keeps this session's own findings for the rest.
    private func updateFileErrors(from library: [Track.ID: Track]) {
        var errors = fileErrors.filter { library[$0.key] != nil }
        for (id, track) in library where track.fileError != nil || errors[id] != nil {
            guard let old = tracks[id] else {
                errors[id] = track.fileError
                continue
            }
            if old.fileError != track.fileError || old.stamp != track.stamp { errors[id] = track.fileError }
        }
        if errors != fileErrors { fileErrors = errors }
    }

    /// A queue action failed, changing nothing. No song can show the error, so it goes to ``queueNotice``.
    func reportQueueFailure(_ error: any Error) {
        report(error, track: nil)
        queueNotice = .failed(message: error.localizedDescription)
    }

    /// The app showed ``queueNotice``.
    public func dismissQueueNotice() {
        queueNotice = nil
    }

    // MARK: Persistence

    func persistPlayerState() {
        state.currentItemID = queue.currentItemID
        state.isShuffled = queue.isShuffled
        state.resumePositions = resumePositions
    }

    func scheduleQueueSave() {
        persistPlayerState()
        let snapshot = StoredQueue(queueID: activeQueueID, items: queue.items, shuffledItems: queue.shuffledItems)
        let summary = activeQueue // its Edited mark goes with the items (unknown only if the list failed to load)
        let previous = queueSaveTask
        previous?.cancel()
        queueSaveTask = Task { [database] in
            await previous?.value // keep writes ordered
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return } // superseded: a newer save follows
            do {
                if let summary {
                    try await database.saveQueue(snapshot, dateModified: summary.dateModified)
                } else {
                    try await database.saveQueue(snapshot)
                }
            } catch {
                Log.playback.error("Failed to save the play queue: \(error, privacy: .public)")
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
        if let transient { return finishTransientItem(transient, startedNext: startedNext) }
        guard let finished = queue.currentItem else { return }
        resumePositions.save(0, for: finished.id)

        if startedNext, let nextID = scheduledNextItemID, queue.select(nextID), let track = tracks[queue.currentItem?.trackID ?? -1] {
            // The output already moved on gaplessly.
            Log.playback.notice("Continued gaplessly with track \(track.id) (\(track.url.lastPathComponent, privacy: .public))")
            resumePositions.save(0, for: nextID)
            loadedItemID = nextID
            loadedStamp = track.stamp
            currentTrack = track
            currentLoops = loopsByTrack[track.id]
            loopState = .inactive
            updateNextItem()
            persistPlayerState()
            return
        }

        finishCurrentItem()
    }


    /// The current item ended naturally (or its last loop section finished): apply the repeat mode.
    func finishCurrentItem() {
        if let finished = queue.currentItemID { resumePositions.save(0, for: finished) }
        loopState = .inactive
        if stopsAtEndOfCurrentItem {
            // Stop on the song that just ended, paused at its start (Android's "Play once"); the next Play plays it
            // again. One rule for Stop After Current Song, Stop After Each Song and the sleep timer's Finish Current
            // Song, whatever the repeat mode and wherever the song is in the queue (docs/design/sleep-timer.md).
            prepareCurrent(autoplay: false, startAt: 0)
            if stopsAfterCurrentSong {
                stopsAfterCurrentSong = false // after loading, so the song's gapless successor gets planned again
                Log.playback.notice("Stopped after the current song")
            }
            return
        }
        switch repeatMode {
        case .stopAfterCurrent:
            break // handled above
        case .one:
            prepareCurrent(autoplay: true, startAt: 0)
        case .off, .all:
            guard let next = queue.itemAfterCurrent() else {
                Log.playback.notice("Reached the end of the queue")
                return unload()
            }
            queue.select(next.item.id)
            resumePositions.save(0, for: next.item.id)
            let stopsAtEnd = next.wrapped && repeatMode == .off
            prepareCurrent(autoplay: !stopsAtEnd, startAt: 0)
        }
    }

    /// A Finder file ended (``playTransient(_:)``).
    private func finishTransientItem(_ finished: TransientTracks, startedNext: Bool) {
        if startedNext, let next = scheduledTransientIndex, finished.tracks.indices.contains(next) {
            // The output already moved on gaplessly.
            Log.playback.notice("Continued gaplessly with file \(next + 1) of \(finished.tracks.count) from Finder")
            transient?.index = next
            currentTrack = finished.tracks[next]
            updateNextItem()
            return
        }
        if stopsAtEndOfCurrentItem {
            endTransient()
            if stopsAfterCurrentSong { stopsAfterCurrentSong = false }
            return
        }
        let next = repeatMode == .one ? finished.index : finished.index + 1
        if !moveTransient(to: next, step: 1, autoplay: true) { endTransient() }
    }

    public func audioOutputDidFail(_ error: any Error) {
        report(error, track: currentTrack)
        if let transient {
            if !moveTransient(to: transient.index + 1, step: 1, autoplay: isPlaying) { endTransient() }
            return
        }
        if let track = currentTrack { setFileError(for: track, after: error) }
        guard let next = queue.itemAfterCurrent(), !next.wrapped else {
            return unload(keepCurrentTrack: true)
        }
        queue.select(next.item.id)
        prepareCurrent(autoplay: isPlaying, startAt: 0)
    }

    /// Pauses when personal listening ends — headphones unplugged, AirPods or Bluetooth gone — whatever takes
    /// over (speakers, a display, USB). Other route changes, like a sample-rate change, keep playing.
    public func audioOutputDeviceDidChange() {
        let route = currentOutputRoute()
        defer { lastOutputRoute = route }
        if isPlaying, pausesWhenHeadphonesDisconnect, lastOutputRoute.isPersonal, route != lastOutputRoute {
            Log.playback.notice("Personal listening ended (output route changed); pausing")
            pause()
        }
    }
}

// MARK: - Supporting types

/// Files from outside the library playing on their own, in Finder's order (``PlayerController/transient``).
public struct TransientTracks: Equatable, Sendable {
    public let tracks: [Track]
    /// The file playing.
    public internal(set) var index: Int
    public var current: Track { tracks[index] }
}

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

