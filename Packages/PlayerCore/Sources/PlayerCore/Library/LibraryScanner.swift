import Foundation
import Synchronization

/// Finds audio files under the library folders and diffs them against the known library.
///
/// A scan is read-only: it returns a ``ScanResult`` for the caller to apply (e.g. with
/// `AppDatabase.applyScan`), so cancelling it never leaves partial state behind. Tags are read only for
/// new and changed files, with bounded concurrency. Behavior follows the Android app: files shorter than
/// the minimum duration are skipped (unknown durations are kept), ignored folders exclude their whole
/// subtree, empty files are skipped, untagged files are kept with `nil` tags (the UI shows the file name), and new
/// files whose tags can't be read at all are listed, flagged unreadable.
public struct LibraryScanner: Sendable {
    /// Maximum number of files whose tags are read at the same time.
    public var maxConcurrentReads: Int
    /// A read taking longer (a hung network volume, a damaged file) is abandoned and the file reported
    /// unreadable, so it can't stall a scan (Android: 6 s).
    public var readTimeout: Duration
    /// Reads one file's tags (injectable for tests).
    let readFile: @Sendable (URL) async throws -> TrackMetadata

    public init(reader: MetadataReader = MetadataReader(), maxConcurrentReads: Int = 6, readTimeout: Duration = .seconds(6)) {
        self.init(maxConcurrentReads: maxConcurrentReads, readTimeout: readTimeout) { try await reader.read($0) }
    }

    init(maxConcurrentReads: Int = 6, readTimeout: Duration = .seconds(6), readFile: @escaping @Sendable (URL) async throws -> TrackMetadata) {
        self.maxConcurrentReads = max(1, maxConcurrentReads)
        self.readTimeout = readTimeout
        self.readFile = readFile
    }

    /// Scans the request's folders and returns what changed.
    /// - Parameter progress: Called from the scanning task (not the main actor), throttled.
    /// - Throws: `CancellationError` if the task is cancelled.
    public func scan(
        _ request: ScanRequest, progress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> ScanResult {
        let started = ContinuousClock.now
        let signpost = Log.signposter.beginInterval("Scan", id: Log.signposter.makeSignpostID())
        defer { Log.signposter.endInterval("Scan", signpost) }
        Log.library.notice("Scan started: \(request.paths.map { "\($0.count) changed paths" } ?? "all folders", privacy: .public) in \(request.roots.count) folders, \(request.knownFiles.count) known files")
        var result = ScanResult()
        var reporter = ProgressReporter(handler: progress)
        let finder = LibraryFileFinder(ignoredPaths: request.ignoredFolders.map(\.libraryPath), extensions: request.extensions)

        // 1. Roots and scope.
        var availableRoots: [String] = []
        for root in request.roots {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue {
                availableRoots.append(root.libraryPath)
            } else {
                result.unavailableRoots.append(root)
            }
        }
        let unavailablePaths = result.unavailableRoots.map(\.libraryPath)
        for root in result.unavailableRoots {
            Log.library.notice("Library folder \(root.lastPathComponent, privacy: .public) isn't available (unmounted or moved?); its songs are left as they are")
        }
        let scopes = Self.scopes(for: request, availableRoots: availableRoots, finder: finder)

        // 2. Discover files on disk.
        var disk: [String: LibraryFileFinder.Found] = [:]
        reporter.report(ScanProgress(phase: .discovering, filesFound: 0, filesToRead: 0, filesRead: 0), force: true)
        for scope in scopes {
            try finder.collect(scope, isRoot: availableRoots.contains(scope.libraryPath), into: &disk) { count in
                reporter.report(ScanProgress(phase: .discovering, filesFound: count, filesToRead: 0, filesRead: 0))
            }
        }
        try Task.checkCancellation()

        // 3. Diff against the known files in scope.
        let scopePaths = request.paths == nil ? nil : PathSet(scopes.map(\.libraryPath))
        var changed: [LibraryFileFinder.Found] = []
        for (path, stamp) in request.knownFiles {
            if let scopePaths, !scopePaths.covers(path) { continue }
            if let found = disk[path] {
                if found.stamp.isEquivalent(to: stamp), !request.unreadableFiles.contains(path) {
                    result.unchangedCount += 1
                } else {
                    changed.append(found)
                }
                continue
            }
            if unavailablePaths.contains(where: { path.isWithin(libraryPath: $0) }) { continue }
            switch Self.disposition(ofMissing: path, availableRoots: availableRoots, finder: finder) {
            case .removed: result.removed.append(path)
            case .excluded: result.excluded.append(path)
            case .keep: result.unchangedCount += 1
            }
        }
        let new = disk.filter { request.knownFiles[$0.key] == nil }.map(\.value)

        // 4. Read tags of new and changed files.
        let jobs = new + changed
        var reading = ScanProgress(phase: .reading, filesFound: disk.count, filesToRead: jobs.count, filesRead: 0)
        reporter.report(reading, force: true)
        let metadata = try await readMetadata(jobs.map(\.url)) {
            reading.filesRead += 1
            reporter.report(reading, force: reading.filesRead == jobs.count)
        }

        // 5. Classify.
        for (index, job) in jobs.enumerated() {
            guard let tags = metadata[index] else {
                if index < new.count {
                    // Listed anyway, under its file name, so the user can see and trash it (Android, deep pass SO-5).
                    result.added.append(ScannedFile(url: job.url, stamp: job.stamp, metadata: TrackMetadata(), fileID: job.fileID, isUnreadable: true))
                } else {
                    result.unreadable.append(job.url) // a known file keeps its entry: maybe it's being rewritten
                }
                continue
            }
            let file = ScannedFile(url: job.url, stamp: job.stamp, metadata: tags, fileID: job.fileID)
            switch Self.classify(file, isNew: index < new.count, minimumDuration: request.minimumDuration) {
            case .add: result.added.append(file)
            case .update: result.updated.append(file)
            case .skip: continue
            case .transient: result.unreadable.append(job.url)
            }
        }
        result.added.sort { $0.url.path < $1.url.path }
        result.updated.sort { $0.url.path < $1.url.path }
        result.removed.sort()
        result.excluded.sort()
        result.unreadable.sort { $0.path < $1.path }

        Log.library.notice("""
            Scanned \(disk.count) files in \(ContinuousClock.now - started, privacy: .public): \
            +\(result.added.count) ~\(result.updated.count) -\(result.removed.count) \
            excluded \(result.excluded.count), unreadable \(result.unreadable.count), unchanged \(result.unchangedCount)
            """)
        return result
    }

    // MARK: Steps

    /// Folders/files to walk: every available root, or the requested paths that lie inside one (not ignored,
    /// not hidden, not inside a package — like full walks). Nested entries are dropped so nothing is walked
    /// twice. Linear in the number of paths (H7).
    static func scopes(for request: ScanRequest, availableRoots: [String], finder: LibraryFileFinder) -> [URL] {
        var candidates: [(url: URL, path: String)]
        if let paths = request.paths {
            var packageCache: [String: Bool] = [:]
            candidates = paths.compactMap { url in
                let path = url.libraryPath
                guard let root = availableRoots.first(where: { path.isWithin(libraryPath: $0) }),
                      !finder.isIgnored(path), !LibraryFileFinder.isHidden(path, below: root),
                      !LibraryFileFinder.isInsideAppleMusicLibrary(path),
                      !LibraryFileFinder.isInsidePackage(path, below: root, cache: &packageCache)
                else { return nil }
                return (url, path)
            }
        } else {
            candidates = request.roots.map { ($0, $0.libraryPath) }.filter { availableRoots.contains($0.1) }
        }
        candidates.sort { $0.path.utf8.count < $1.path.utf8.count }
        var kept: [URL] = []
        var keptPaths = PathSet([])
        for candidate in candidates where !keptPaths.covers(candidate.path) {
            kept.append(candidate.url)
            keptPaths.insert(candidate.path)
        }
        return kept
    }

    enum Disposition: Equatable { case removed, excluded, keep }

    /// What to do with a known file the walk didn't find. Only explicit choices exclude a file (an ignored
    /// folder, a hidden path, an extension no longer allowed); anything that may be transient keeps it.
    static func disposition(ofMissing path: String, availableRoots: [String], finder: LibraryFileFinder) -> Disposition {
        // Outside every root: never inferred from a scan (a bookmark may have resolved elsewhere, a root may
        // be about to be re-added). Removing a root is explicit (`removeLibraryFolder`).
        guard let root = availableRoots.first(where: { path.isWithin(libraryPath: $0) }) else { return .keep }
        var packageCache: [String: Bool] = [:]
        if finder.isIgnored(path) || LibraryFileFinder.isHidden(path, below: root)
            || LibraryFileFinder.isInsidePackage(path, below: root, cache: &packageCache) {
            return .excluded
        }
        switch finder.presence(of: URL(fileURLWithPath: path)) {
        case .missing: return .removed // gone (or unreachable): kept as missing, never deleted
        case .unsupportedType: return .excluded
        case .notAudioYet: return .keep // empty or replaced right now, e.g. while another app rewrites it
        case .qualifies:
            // Still a valid file, but the walk couldn't list its folder (e.g. a permission error): keep it.
            Log.library.error("Known file wasn't listed by the scan: \(path, privacy: .private(mask: .hash))")
            return .keep
        }
    }

    enum Classification: Equatable { case add, update, skip, transient }

    /// What to do with a file whose tags were read. New files shorter than the minimum are skipped (Android).
    /// A known file is never dropped for being short: filters hide, never delete (docs/design/playlist-safety.md).
    /// It's updated, and the library's minimum-length filter hides it, so lowering the minimum brings back the same
    /// song with its playlist entries, favorite and loops. The update needs a trustworthy reading: a known duration
    /// and a stamp that didn't change while reading. An unknown duration or a file still changing is transient
    /// (reported unreadable, its entry kept) — e.g. a file being rewritten by a tag editor or still copying.
    static func classify(
        _ file: ScannedFile, isNew: Bool, minimumDuration: TimeInterval,
        currentStamp: (URL) -> FileStamp? = { FileStamp(contentsOf: $0) }
    ) -> Classification {
        let duration = file.metadata.duration
        if isNew {
            return duration > 0 && duration < minimumDuration ? .skip : .add
        }
        guard duration > 0, currentStamp(file.url).map({ $0.isEquivalent(to: file.stamp) }) == true else {
            return .transient
        }
        return .update
    }

    /// Reads tags for `urls`, at most ``maxConcurrentReads`` at a time. `nil` entries couldn't be read.
    func readMetadata(_ urls: [URL], onRead: () -> Void = {}) async throws -> [TrackMetadata?] {
        var results = [TrackMetadata?](repeating: nil, count: urls.count)
        try await withThrowingTaskGroup(of: (Int, TrackMetadata?).self) { group in
            var next = 0
            func enqueue() {
                guard next < urls.count else { return }
                let (index, url, readFile, timeout) = (next, urls[next], readFile, readTimeout)
                next += 1
                group.addTask {
                    (index, await Self.read(url, with: readFile, timeout: timeout))
                }
            }
            for _ in 0..<maxConcurrentReads { enqueue() }
            while let (index, metadata) = try await group.next() {
                try Task.checkCancellation()
                results[index] = metadata
                onRead()
                enqueue()
            }
        }
        return results
    }
}

extension LibraryScanner {
    /// Tracks for audio files that aren't in the library (Open With), in the order given, read like a scan: at most
    /// ``maxConcurrentReads`` at a time, each giving up after ``readTimeout``. Their ids are -1, -2, … so they never
    /// match a library song. A file that can't be read gets no tags (its title falls back to the file name); playing
    /// it then reports why.
    public func tracksOutsideLibrary(_ urls: [URL]) async -> [Track] {
        let metadata = (try? await readMetadata(urls)) ?? []
        return urls.enumerated().map { index, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let stamp = FileStamp(size: Int64(values?.fileSize ?? 0), modifiedAt: values?.contentModificationDate ?? .now)
            let tags = metadata.indices.contains(index) ? metadata[index] : nil
            return Track(id: -Int64(index) - 1, url: url, metadata: tags ?? TrackMetadata(duration: 0), stamp: stamp, dateAdded: .now, dateModified: .now)
        }
    }

    /// Reads `url`, giving up after `timeout` (the abandoned read is cancelled and left to finish on its own,
    /// so a read that ignores cancellation can't hold up the scan). `nil` if it failed or timed out.
    static func read(
        _ url: URL, with readFile: @escaping @Sendable (URL) async throws -> TrackMetadata, timeout: Duration
    ) async -> TrackMetadata? {
        let gate = ReadGate()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<TrackMetadata?, Never>) in
                gate.start(continuation, work: Task {
                    do {
                        gate.finish(try await readFile(url))
                    } catch {
                        Log.library.error("Couldn't read \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                        gate.finish(nil)
                    }
                })
                gate.setTimer(Task {
                    do { try await Task.sleep(for: timeout) } catch { return } // cancelled: the read finished
                    if gate.finish(nil) {
                        Log.library.error("Reading \(url.lastPathComponent, privacy: .public) timed out")
                        gate.cancelWork()
                    }
                })
            }
        } onCancel: {
            gate.finish(nil)
            gate.cancelWork()
        }
    }
}

/// Resumes a read's continuation exactly once: with the result, or `nil` on timeout or cancellation.
private final class ReadGate: Sendable {
    private struct State {
        var continuation: CheckedContinuation<TrackMetadata?, Never>?
        var work: Task<Void, Never>?
        var timer: Task<Void, Never>?
        var result: TrackMetadata??
    }
    private let state = Mutex(State())

    func start(_ continuation: CheckedContinuation<TrackMetadata?, Never>, work: Task<Void, Never>) {
        // Cancellation can win before the continuation exists: resume right away then.
        let early: TrackMetadata?? = state.withLock { state in
            state.work = work
            if let result = state.result { return result }
            state.continuation = continuation
            return nil
        }
        if let early { continuation.resume(returning: early) }
    }

    /// The timeout timer; cancelled as soon as there's an outcome, so finished reads leave no sleeping tasks.
    func setTimer(_ timer: Task<Void, Never>) {
        let isFinished = state.withLock { state in
            state.timer = timer
            return state.result != nil
        }
        if isFinished { timer.cancel() }
    }

    /// - Returns: `true` if this call delivered the outcome.
    @discardableResult
    func finish(_ value: TrackMetadata?) -> Bool {
        let delivered: (continuation: CheckedContinuation<TrackMetadata?, Never>?, timer: Task<Void, Never>?)? = state.withLock { state in
            guard state.result == nil else { return nil }
            state.result = .some(value)
            defer { state.continuation = nil }
            return (state.continuation, state.timer)
        }
        guard let delivered else { return false }
        delivered.timer?.cancel()
        delivered.continuation?.resume(returning: value)
        return true
    }

    func cancelWork() {
        state.withLock { $0.work }?.cancel()
    }
}

/// Throttles progress callbacks to about ten per second.
private struct ProgressReporter {
    let handler: (@Sendable (ScanProgress) -> Void)?
    private var lastReport: ContinuousClock.Instant?

    init(handler: (@Sendable (ScanProgress) -> Void)?) {
        self.handler = handler
    }

    mutating func report(_ progress: ScanProgress, force: Bool = false) {
        guard let handler else { return }
        let now = ContinuousClock.now
        if !force, let lastReport, now - lastReport < .milliseconds(100) { return }
        lastReport = now
        handler(progress)
    }
}
