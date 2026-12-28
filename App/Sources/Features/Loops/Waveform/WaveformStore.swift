import Foundation
import PlayerCore

/// The waveforms the practice bar shows (§1.4).
///
/// One analysis runs per song however many surfaces show it. A surface subscribes while it's visible and gets every
/// update: the peaks decoded so far while loading, then the whole waveform. When the last subscriber leaves before
/// the waveform is complete, its analysis is cancelled, so nothing decodes while no waveform is on screen. Complete
/// waveforms stay in memory for the current and the previous song (to switch back quickly), ≤ 2 × 5 MB, and are
/// dropped on memory pressure. The analyzer's disk cache makes reloading them cheap.
final class WaveformStore {
    /// What a surface draws.
    enum State: Equatable {
        /// Decoding: the peaks of the beginning so far (`nil` before the first update) and the fraction done (0...1).
        case loading(WaveformPeaks?, fractionCompleted: Double)
        case complete(WaveformPeaks)
        /// No waveform (the loop editing around it still works).
        case failed(WaveformError)
    }

    /// A file as it is now: a changed file gets its waveform loaded again.
    struct Key: Hashable {
        let url: URL
        let stamp: FileStamp

        init(_ track: Track) {
            url = track.url
            stamp = Self.stamp(of: track)
        }

        /// The last track's stamp: the strip asks on every update, and each read is a `stat` (§8). A file read again
        /// with another size is another track, so it's read anew.
        private static var last: (track: Track, stamp: FileStamp)?

        private static func stamp(of track: Track) -> FileStamp {
            if let last, last.track == track { return last.stamp }
            let stamp = FileStamp(contentsOf: track.url) ?? FileStamp(size: track.size ?? 0, modifiedAt: .distantPast)
            last = (track, stamp)
            return stamp
        }

        init(url: URL, stamp: FileStamp) {
            self.url = url
            self.stamp = stamp
        }
    }

    /// A surface's interest in one waveform; ends with ``cancel()`` or when released.
    final class Subscription {
        private weak var store: WaveformStore?
        private let key: Key
        private let id = UUID()

        fileprivate init(store: WaveformStore, key: Key) {
            self.store = store
            self.key = key
        }

        fileprivate var token: UUID { id }

        func cancel() {
            store?.unsubscribe(id, from: key)
            store = nil
        }

        isolated deinit {
            cancel()
        }
    }

    /// Makes the update stream for a file (``WaveformAnalyzer/updates(for:)``; tests pass fakes).
    typealias Updates = @Sendable (URL) -> AsyncThrowingStream<WaveformUpdate, any Error>

    /// Complete waveforms kept without subscribers: the previous song's, to switch back quickly.
    static let keptWaveforms = 2

    private struct Entry {
        var state: State
        var subscribers: [UUID: (State) -> Void] = [:]
        var task: Task<Void, Never>?
        var lastUsed: Int
        /// Tells this load's updates from those of a cancelled earlier load of the same file.
        let load = UUID()
    }

    private let updates: Updates
    private var entries: [Key: Entry] = [:]
    private var useCounter = 0
    private var memoryPressure: (any DispatchSourceMemoryPressure)?

    init(updates: @escaping Updates) {
        self.updates = updates
        watchMemoryPressure()
    }

    /// A store with its own analyzer, caching in `cacheDirectory` (see ``cacheDirectory(for:)``).
    convenience init(cacheDirectory: URL) {
        let analyzer = WaveformAnalyzer(cache: WaveformCache(directory: cacheDirectory))
        self.init(updates: { analyzer.updates(for: $0) })
    }

    /// `Caches/<bundle id>/Waveforms`; for test, demo and scratch runs a folder of this process's own in the temporary
    /// folder, so they start cold and never touch the user's cache (TEAM rule 6).
    static func cacheDirectory(for environment: LaunchEnvironment) -> URL {
        let throwaway = environment.usesEphemeralState || environment.scratchStateName != nil || environment.isHostingUnitTests
        if throwaway {
            let temporary = URL(fileURLWithPath: NSTemporaryDirectory())
            removeOldThrowawayCaches(in: temporary)
            return temporary
                .appending(path: "SimpleMusicPlayer-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
                .appending(path: "Waveforms", directoryHint: .isDirectory)
        }
        return URL.cachesDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? Log.subsystem, directoryHint: .isDirectory)
            .appending(path: "Waveforms", directoryHint: .isDirectory)
    }

    /// Earlier test and demo runs' folders (`SimpleMusicPlayer-<pid>`), older than a day, in the background.
    private static func removeOldThrowawayCaches(in temporary: URL) {
        let current = "SimpleMusicPlayer-\(ProcessInfo.processInfo.processIdentifier)"
        DispatchQueue.global(qos: .utility).async {
            let files = FileManager.default
            let folders = (try? files.contentsOfDirectory(at: temporary, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for folder in folders where folder.lastPathComponent.hasPrefix("SimpleMusicPlayer-") && folder.lastPathComponent != current {
                let modified = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if modified < Date.now.addingTimeInterval(-86_400) { try? files.removeItem(at: folder) }
            }
        }
    }

    /// The waveform of `key` as far as it's known, without loading it.
    func state(for key: Key) -> State? {
        entries[key]?.state
    }

    /// Calls `onChange` with the waveform of `key` now and on every change until the subscription ends; starts loading
    /// it if needed.
    func subscribe(_ key: Key, onChange: @escaping (State) -> Void) -> Subscription {
        let subscription = Subscription(store: self, key: key)
        useCounter += 1
        if entries[key] == nil {
            entries[key] = Entry(state: .loading(nil, fractionCompleted: 0), lastUsed: useCounter)
            start(key)
        }
        entries[key]?.subscribers[subscription.token] = onChange
        entries[key]?.lastUsed = useCounter
        onChange(entries[key]?.state ?? .loading(nil, fractionCompleted: 0))
        trim()
        return subscription
    }

    // MARK: Loading

    private func start(_ key: Key) {
        guard let load = entries[key]?.load else { return }
        let stream = updates(key.url)
        Log.waveform.debug("Waveform requested: \(key.url.lastPathComponent, privacy: .public)")
        entries[key]?.task = Task { [weak self] in
            do {
                for try await update in stream {
                    switch update {
                    case .partial(let peaks, let fraction): self?.set(.loading(peaks, fractionCompleted: fraction), for: key, load: load)
                    case .complete(let peaks): self?.set(.complete(peaks), for: key, load: load)
                    }
                }
            } catch let error as WaveformError where error != .cancelled {
                self?.set(.failed(error), for: key, load: load)
            } catch {
                // Cancelled: the entry is already gone (``unsubscribe(_:from:)``).
            }
        }
    }

    private func set(_ state: State, for key: Key, load: UUID) {
        guard var entry = entries[key], entry.load == load else { return }
        entry.state = state
        entries[key] = entry
        for onChange in entry.subscribers.values {
            onChange(state)
        }
        if case .complete = state { trim() }
    }

    fileprivate func unsubscribe(_ id: UUID, from key: Key) {
        guard entries[key]?.subscribers.removeValue(forKey: id) != nil, let entry = entries[key], entry.subscribers.isEmpty
        else { return }
        if case .complete = entry.state {
            trim()
        } else {
            // Nobody is looking: stop decoding. A later subscriber starts over (and may hit the disk cache).
            remove(key)
            Log.waveform.debug("Waveform no longer shown, analysis stopped: \(key.url.lastPathComponent, privacy: .public)")
        }
    }

    /// Drops the least recently used waveforms nobody shows, beyond ``keptWaveforms`` in total.
    private func trim() {
        let unused = entries.filter { $0.value.subscribers.isEmpty }.sorted { $0.value.lastUsed < $1.value.lastUsed }
        for (key, _) in unused.prefix(max(0, entries.count - Self.keptWaveforms)) {
            remove(key)
        }
    }

    private func remove(_ key: Key) {
        entries.removeValue(forKey: key)?.task?.cancel()
    }

    // MARK: Memory pressure

    private func watchMemoryPressure() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        // The handler runs on the main queue; it's nonisolated (TEAM rule 3) and asserts the main actor.
        source.setEventHandler { @Sendable [weak self] in
            MainActor.assumeIsolated { self?.dropUnshown() }
        }
        source.activate()
        memoryPressure = source
    }

    /// Frees the waveforms nobody shows.
    func dropUnshown() {
        let unused = entries.filter { $0.value.subscribers.isEmpty }.map(\.key)
        guard !unused.isEmpty else { return }
        for key in unused {
            remove(key)
        }
        Log.waveform.notice("Memory pressure: dropped \(unused.count) waveforms")
    }

    isolated deinit {
        memoryPressure?.cancel()
        for entry in entries.values {
            entry.task?.cancel()
        }
    }
}
