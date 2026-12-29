import Foundation
import Observation

/// Plays the files of one folder in list order: the single queue (docs/design/v2-simple.md §1.3).
///
/// Playing a file plays it and then the files after it; after the last one, playback stops on it, paused at its
/// start. Files that can't be played are marked (``unplayable``) and skipped. A-B loops are in
/// PlayerController+Loops.swift.
///
/// The playback position is intentionally not observable (it changes continuously); read ``currentTime`` from a
/// `TimelineView` or timer while visible.
@MainActor
@Observable
public final class PlayerController {
    /// Previous restarts the file after this many seconds into it; before, it goes to the previous file.
    public static let restartThreshold: TimeInterval = 3
    /// Step for Back 5 Seconds / Forward 5 Seconds.
    public static let skipInterval: TimeInterval = 5
    /// The speed steps (the voice keeps its pitch).
    public static let speeds: [Float] = [0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.5]

    // MARK: Observable state

    /// The queue: the files of the folder the current file was played from, in list order.
    public private(set) var files: [Track] = []
    /// The current file's index in ``files`` (also set when it couldn't be loaded).
    public private(set) var currentIndex: Int?
    /// `true` while playing (or about to play).
    public private(set) var isPlaying = false
    public private(set) var rate: Float = 1
    public private(set) var volume: Float = 1
    /// Files that couldn't be played this session ("Can't play this file"): playback skips them.
    public private(set) var unplayable: Set<Track.ID> = []
    /// The most recent playback problem, for display.
    public private(set) var lastFailure: PlaybackFailure?
    /// The place in the file, as observers see it (seeks and loads), apart from the rest of the player.
    @ObservationIgnored public let clock = PlaybackClock()
    /// The current file's loops, if it has any.
    public internal(set) var currentLoops: TrackLoops?
    /// What the loop system is doing for the current file.
    public internal(set) var loopState: LoopPlaybackState = .inactive
    /// The last file was restored on its own at launch, and its folder's list hasn't come yet (``restore(_:at:)``).
    public private(set) var isWaitingForList = false

    public var currentTrack: Track? { currentIndex.map { files[$0] } }
    /// Whether there's a file after the current one (Next is dimmed on the last file; not while the list is awaited).
    public var hasNext: Bool { isWaitingForList || currentIndex.map { $0 + 1 < files.count } ?? false }

    /// Position in the current file, in seconds. Not observable.
    public var currentTime: TimeInterval { isLoaded ? output.currentTime : 0 }
    /// Duration of the current file, in seconds (0 until it's loaded).
    public var duration: TimeInterval { isLoaded ? output.duration : 0 }

    /// The loop playing now (also during its lead-in), while the current file's loops are on.
    public var activeLoopSectionID: LoopSection.ID? {
        if case .playing(let id) = loopState { id } else { nil }
    }

    /// Progress through the active loop (play number, pause countdown, lead-in). Not observable.
    public var loopStatus: LoopStatus? { activeLoopSectionID == nil ? nil : output.loopStatus }

    // MARK: Dependencies and private state
    // (Members without `private` are used by PlayerController+Loops.swift.)

    @ObservationIgnored let output: any AudioOutput
    @ObservationIgnored let store: StateStore
    @ObservationIgnored private let currentOutputRoute: @MainActor () -> OutputRoute
    /// The route before the latest device change, to tell "headphones went away" from other changes.
    @ObservationIgnored private var lastOutputRoute: OutputRoute
    /// `true` while ``currentTrack`` is loaded into the output.
    @ObservationIgnored var isLoaded = false
    /// The index in ``files`` handed to the output for a gapless transition.
    @ObservationIgnored private var scheduledNextIndex: Int?
    @ObservationIgnored private var positionSaveTask: Task<Void, Never>?
    /// While waiting for the list: Next (+1) and Previous (−1) presses to make when it comes.
    @ObservationIgnored private var movesWhileWaiting = 0
    /// While waiting for the list: the file played to its end (the move to the next file waits too).
    @ObservationIgnored private var endedWhileWaiting = false
    /// Play was pressed before the expected file was restored (``expectRestore()``): it plays once it's loaded.
    @ObservationIgnored private var playsWhenRestored = false

    public init(output: any AudioOutput, store: StateStore, outputRoute: @escaping @MainActor () -> OutputRoute = AudioDevices.currentRoute) {
        self.output = output
        self.store = store
        currentOutputRoute = outputRoute
        lastOutputRoute = outputRoute()
        output.delegate = self
        rate = Self.step(store.state.rate)
        volume = store.state.volume.clamped(to: 0...1)
        output.rate = rate
        output.volume = volume
    }

    // MARK: Starting playback

    /// Makes `files` the queue and plays the one at `index`, then the rest in order.
    public func play(_ files: [Track], startingAt index: Int = 0) {
        guard files.indices.contains(index) else { return }
        savePosition()
        stopWaitingForList()
        self.files = files
        currentIndex = index
        prepareCurrent(autoplay: true, startAt: 0)
    }

    /// Makes `files` the queue with the file `id` current, paused at `position`: the last file, at launch. It never
    /// starts playing by itself.
    public func load(_ files: [Track], current id: Track.ID, at position: TimeInterval) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        stopWaitingForList()
        self.files = files
        currentIndex = index
        prepareCurrent(autoplay: false, startAt: position, skipsUnplayable: false)
    }

    /// The last file at launch, before its folder is listed (decision 45): the queue is this file alone, paused at
    /// `position`, until ``updateFiles(_:isFinal:)`` brings the folder's list. Next, Previous and the file's end wait
    /// for that list, then happen. It never starts playing by itself.
    public func restore(_ track: Track, at position: TimeInterval) {
        let plays = playsWhenRestored
        playsWhenRestored = false
        files = [track]
        currentIndex = 0
        if !isWaitingForList { isWaitingForList = true }
        prepareCurrent(autoplay: plays, startAt: position, skipsUnplayable: false)
    }

    /// A relaunch is about to restore the last file (decision 45; the bar shows it already): until it's loaded, Play
    /// plays it once it is, Next waits for it and its list, and the rest does nothing.
    public func expectRestore() {
        guard currentIndex == nil else { return }
        isWaitingForList = true
    }

    /// The expected file won't be restored (it's gone): nothing waits for it any more.
    public func cancelRestore() {
        guard currentIndex == nil else { return }
        stopWaitingForList()
    }

    /// The queue's folder was read again (or, for a restored file, listed: the cached list, then the read one, which
    /// is final): new and removed files are taken in, the current one keeps playing. If the current file is gone from
    /// the folder, the queue is left as it is.
    public func updateFiles(_ files: [Track], isFinal: Bool = true) {
        // By path: a current file re-exported meanwhile (another size) is still the same file.
        let index = currentTrack.flatMap { current in files.firstIndex { $0.id == current.id } }
        if let index, files != self.files {
            self.files = files
            currentIndex = index
            updateNextItem()
        }
        if isWaitingForList, index != nil || isFinal { makeMovesWhileWaiting() }
    }

    /// The queue's sidebar folder was moved or renamed while the app was open (its bookmark followed it): the same files,
    /// at their new paths, so Next finds them and the place is saved under the new path. The current file keeps playing.
    public func followMove(from old: String, to new: String) {
        guard files.contains(where: { $0.id.isPath(within: old) }) else { return }
        files = files.map { track in
            guard track.id.isPath(within: old) else { return track }
            return Track(url: URL(fileURLWithPath: track.id.movingFolder(old, to: new)), size: track.size)
        }
        unplayable = Set(unplayable.map { $0.movingFolder(old, to: new) })
        updateNextItem()
    }

    // MARK: Transport

    public func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    /// Plays the current file. One that isn't loaded (it failed before, or playback stopped after it) is loaded again.
    public func resume() {
        guard currentIndex != nil else {
            if isWaitingForList { playsWhenRestored.toggle() } // before the restore lands
            return
        }
        endedWhileWaiting = false // played again: the list doesn't move it on
        guard isLoaded else { return prepareCurrent(autoplay: true, startAt: 0) }
        playOutput()
    }

    public func pause() {
        guard isPlaying else { return }
        output.pause()
        isPlaying = false
        Log.playback.info("Paused")
        stopPeriodicPositionSaving()
        savePosition()
    }

    /// The next file, keeping the play/pause state. Nothing after the last file.
    public func next() {
        if isWaitingForList { return waitToMove(by: 1) }
        guard let index = currentIndex, index + 1 < files.count else { return }
        currentIndex = nextIndex(after: index)
        prepareCurrent(autoplay: isPlaying, startAt: 0)
    }

    /// The file after `index` that isn't known to be unplayable, so moving on doesn't try one again (§3); the very next
    /// one if none is (it's tried, as a file you choose is).
    private func nextIndex(after index: Int) -> Int {
        files.indices.dropFirst(index + 1).first { !unplayable.contains(files[$0].id) } ?? index + 1
    }

    /// Back to the start of the file; in its first 3 seconds, to the previous file that can be played. With loops on,
    /// "the start" is the first loop (``restartLoopsInsteadOfGoingBack()``).
    public func previous() {
        guard let index = currentIndex else { return }
        if isLoaded {
            if restartLoopsInsteadOfGoingBack() { return }
            if currentLoops?.isActive != true, output.currentTime > Self.restartThreshold {
                return seek(to: 0)
            }
        }
        if isWaitingForList { return waitToMove(by: -1) }
        guard let previous = files[..<index].lastIndex(where: { !unplayable.contains($0.id) }) else { return seek(to: 0) }
        currentIndex = previous
        prepareCurrent(autoplay: isPlaying, startAt: 0)
    }

    /// Seeks within the current file. With loops on: seeking into a loop makes it active (keeping its count if it
    /// already was), seeking outside all loops plays from there into the next loop, and past the last loop the file
    /// plays to its end.
    public func seek(to time: TimeInterval) {
        guard isLoaded else { return }
        endedWhileWaiting = false
        let target = min(max(0, time), duration)
        if !seekLoops(to: target) { output.seek(to: target) }
        clock.seekRevision += 1
        savePosition()
    }

    /// Forward 5 seconds; ignored when that would pass the end of the file.
    public func skipForward() {
        let target = currentTime + Self.skipInterval
        guard duration <= 0 || target <= duration else { return }
        seek(to: target)
    }

    public func skipBackward() {
        seek(to: max(0, currentTime - Self.skipInterval))
    }

    // MARK: Speed and volume

    public func setRate(_ newRate: Float) {
        rate = Self.step(newRate)
        output.rate = rate
        store.update { $0.rate = rate }
    }

    /// One speed step slower or faster (``speeds``).
    public func slower() { setRate(Self.speeds.last { $0 < rate - 0.001 } ?? rate) }
    public func faster() { setRate(Self.speeds.first { $0 > rate + 0.001 } ?? rate) }

    public func setVolume(_ newVolume: Float) {
        volume = newVolume.clamped(to: 0...1)
        output.volume = volume
        store.update { $0.volume = volume }
    }

    /// The nearest speed step (a saved or typed value).
    static func step(_ rate: Float) -> Float {
        guard rate.isFinite else { return 1 }
        return speeds.min { abs($0 - rate) < abs($1 - rate) } ?? 1
    }

    // MARK: Saving

    /// Writes the current file and position. Call before the app quits (then flush the store).
    public func saveState() {
        savePosition()
    }

    /// - Parameter onlyIfMoved: skip it when the saved place is this file and within a second of it (the periodic save).
    func savePosition(onlyIfMoved: Bool = false) {
        guard let track = currentTrack else { return }
        let position = isLoaded ? output.currentTime : 0
        if onlyIfMoved, store.state.lastFile == track.id, abs(store.state.lastPosition - position) < 1 { return }
        store.update {
            $0.lastFile = track.id
            $0.lastPosition = position
        }
    }

    // MARK: - Internals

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

    /// Loads the current file into the output. A file that can't be loaded is marked unplayable and the next one is
    /// tried (unless `skipsUnplayable` is off); when none after it can be, playback stops with the broken file current.
    func prepareCurrent(autoplay: Bool, startAt: TimeInterval, skipsUnplayable: Bool = true) {
        var position = startAt
        while let index = currentIndex {
            let track = files[index]
            do {
                try output.load(track.url, at: position)
                Log.playback.notice("Loaded \(track.fileName, privacy: .public) (\(index + 1) of \(self.files.count)) at \(position, format: .fixed(precision: 1)) s\(autoplay ? ", playing" : "", privacy: .public)")
                isLoaded = true
                if unplayable.contains(track.id) { unplayable.remove(track.id) }
                let loops = store.loops(for: track)
                if currentLoops != loops { currentLoops = loops }
                if loopState != .inactive { loopState = .inactive }
                startLoopsAfterLoad(from: position)
                clock.seekRevision += 1
                updateNextItem()
                savePosition()
                if autoplay { playOutput() } else { setPaused() }
                return
            } catch {
                markFailed(track, after: error)
                guard skipsUnplayable, index + 1 < files.count else { break }
                currentIndex = index + 1
                position = 0
            }
        }
        unload()
    }

    /// Stops and unloads, keeping the current file (its loops still show).
    private func unload() {
        output.stop()
        isLoaded = false
        scheduledNextIndex = nil
        loopState = .inactive
        let loops = currentTrack.flatMap { store.loops(for: $0) }
        if currentLoops != loops { currentLoops = loops }
        setPaused()
    }

    private func setPaused() {
        if isPlaying { isPlaying = false }
        stopPeriodicPositionSaving()
    }

    // MARK: Waiting for the list (a restored file)

    /// Next or Previous before the list came: made when it comes, as many as were pressed.
    private func waitToMove(by step: Int) {
        movesWhileWaiting += step
        Log.playback.info("\(step > 0 ? "Next" : "Previous", privacy: .public) waits for the folder's list")
    }

    /// The list came (or the final one came without the file): the presses meanwhile happen now, in one move, keeping
    /// the play/pause state; a file that ended meanwhile (and was left where it stopped) moves on to the next one.
    private func makeMovesWhileWaiting() {
        // Only the end, no press since: it plays on into the next file, as it would have.
        let ended = endedWhileWaiting && movesWhileWaiting == 0
        let moves = ended ? 1 : movesWhileWaiting
        stopWaitingForList()
        guard moves != 0, let index = currentIndex else { return }
        var target = index
        if moves > 0 {
            for _ in 0..<moves where target + 1 < files.count { target = nextIndex(after: target) }
        } else {
            for _ in 0..<(-moves) {
                guard let previous = files[..<target].lastIndex(where: { !unplayable.contains($0.id) }) else { break }
                target = previous
            }
        }
        guard target != index else {
            // Nothing before it: Previous restarts the file. (Nothing after it: it stays, as on the last file.)
            if moves < 0 { seek(to: 0) }
            return
        }
        currentIndex = target
        prepareCurrent(autoplay: isPlaying || ended, startAt: 0)
    }

    private func stopWaitingForList() {
        if isWaitingForList { isWaitingForList = false }
        movesWhileWaiting = 0
        endedWhileWaiting = false
        playsWhenRestored = false
    }

    /// Tells the output which file follows the current one, for a gapless transition: the next one, unless it can't
    /// be played or has loops on (those start through ``prepareCurrent(autoplay:startAt:skipsUnplayable:)``).
    func updateNextItem() {
        guard isLoaded, let index = currentIndex else { return }
        let next = index + 1 < files.count ? index + 1 : nil
        let url = next.flatMap { next -> URL? in
            let track = files[next]
            guard !unplayable.contains(track.id), store.loops(for: track)?.isActive != true else { return nil }
            return track.url
        }
        scheduledNextIndex = url == nil ? nil : next
        output.setNext(url)
        // Next and Previous open their file off the main actor, ahead of time; two each way, so one that can't be
        // played is known before it's reached and the one after it is ready.
        output.openAhead([index + 1, index + 2, index - 1, index - 2].compactMap {
            files.indices.contains($0) && !unplayable.contains(files[$0].id) ? files[$0].url : nil
        })
    }

    /// The current file ended (or its loops finished): the next file plays; after the last one playback stops on it,
    /// paused at its start, so Play starts it again.
    func finishCurrentItem() {
        loopState = .inactive
        if isWaitingForList {
            // It stops on it at its start, as on a last file, until the list says what's next: then that plays.
            prepareCurrent(autoplay: false, startAt: 0, skipsUnplayable: false)
            endedWhileWaiting = true
            return
        }
        guard let index = currentIndex, index + 1 < files.count else {
            Log.playback.notice("Reached the end of the folder")
            return prepareCurrent(autoplay: false, startAt: 0, skipsUnplayable: false)
        }
        currentIndex = nextIndex(after: index)
        prepareCurrent(autoplay: true, startAt: 0)
    }

    func report(_ error: any Error, track: Track?) {
        Log.playback.error("Playback error for \(track?.fileName ?? "-", privacy: .public): \(error, privacy: .public)")
        let isMissing = if case .fileNotFound = error as? AudioEngineError { true } else { false }
        lastFailure = PlaybackFailure(trackID: track?.id, isMissing: isMissing)
    }

    /// A file failed to load or play: one that's gone is reported as such (the folder is read again); any other is
    /// marked "Can't play this file" for the session.
    private func markFailed(_ track: Track, after error: any Error) {
        report(error, track: track)
        if lastFailure?.isMissing != true { unplayable.insert(track.id) }
    }

    /// While playing, the place is also saved once a minute if it moved, so a crash or a power cut comes back close to it.
    /// Pause, seeks, file changes and quitting save it at once; this is only the fallback (it was every 10 s: 6 writes a
    /// minute while playing).
    static let periodicSaveInterval: Duration = .seconds(60)

    private func startPeriodicPositionSaving() {
        positionSaveTask?.cancel()
        positionSaveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.periodicSaveInterval)
                guard let self, !Task.isCancelled else { return }
                self.savePosition(onlyIfMoved: true)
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
        if startedNext, let next = scheduledNextIndex, files.indices.contains(next) {
            // The output already moved on gaplessly.
            Log.playback.notice("Continued gaplessly with \(self.files[next].fileName, privacy: .public)")
            currentIndex = next
            currentLoops = store.loops(for: files[next])
            loopState = .inactive
            updateNextItem()
            savePosition()
            return
        }
        finishCurrentItem()
    }

    /// The output couldn't start again (a device that went away or isn't ready yet). The file is fine, so it isn't
    /// marked: playback pauses on it, and Play tries the output again.
    public func audioOutputDidFail(_ error: any Error) {
        report(error, track: currentTrack)
        pause()
    }

    /// Pauses when personal listening ends (headphones unplugged, AirPods or Bluetooth gone), whatever takes over.
    /// Other route changes, like a sample-rate change, keep playing.
    public func audioOutputDeviceDidChange() {
        let route = currentOutputRoute()
        defer { lastOutputRoute = route }
        if isPlaying, lastOutputRoute.isPersonal, route != lastOutputRoute {
            Log.playback.notice("Personal listening ended (output route changed); pausing")
            pause()
        }
    }
}

/// A playback problem to show to the user (§3): a file that's no longer in the folder, or one that can't be played.
public struct PlaybackFailure: Equatable, Sendable {
    public let trackID: Track.ID?
    /// The file was moved or deleted ("isn't in the folder any more").
    public let isMissing: Bool
    public let date = Date()
}
