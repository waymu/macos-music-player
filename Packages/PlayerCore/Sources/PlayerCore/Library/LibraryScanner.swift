import Foundation

/// Finds audio files under the library folders and diffs them against the known library.
///
/// A scan is read-only: it returns a ``ScanResult`` for the caller to apply (e.g. with
/// `AppDatabase.applyScan`), so cancelling it never leaves partial state behind. Tags are read only for
/// new and changed files, with bounded concurrency. Behavior follows the Android app: files shorter than
/// the minimum duration are skipped (unknown durations are kept), ignored folders exclude their whole
/// subtree, empty files are skipped, and untagged files are kept with `nil` tags (the UI shows the file name).
public struct LibraryScanner: Sendable {
    public var reader: MetadataReader
    /// Maximum number of files whose tags are read at the same time.
    public var maxConcurrentReads: Int

    public init(reader: MetadataReader = MetadataReader(), maxConcurrentReads: Int = 6) {
        self.reader = reader
        self.maxConcurrentReads = max(1, maxConcurrentReads)
    }

    /// Scans the request's folders and returns what changed.
    /// - Parameter progress: Called from the scanning task (not the main actor), throttled.
    /// - Throws: `CancellationError` if the task is cancelled.
    public func scan(
        _ request: ScanRequest, progress: (@Sendable (ScanProgress) -> Void)? = nil
    ) async throws -> ScanResult {
        let started = ContinuousClock.now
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
        let scopePaths = request.paths == nil ? nil : scopes.map(\.libraryPath)
        var changed: [LibraryFileFinder.Found] = []
        for (path, stamp) in request.knownFiles {
            if let scopePaths, !scopePaths.contains(where: { path.isWithin(libraryPath: $0) }) { continue }
            if let found = disk[path] {
                if found.stamp.isEquivalent(to: stamp) { result.unchangedCount += 1 } else { changed.append(found) }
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
                result.unreadable.append(job.url)
                continue
            }
            let file = ScannedFile(url: job.url, stamp: job.stamp, metadata: tags, fileID: job.fileID)
            switch Self.classify(file, isNew: index < new.count, minimumDuration: request.minimumDuration) {
            case .add: result.added.append(file)
            case .update: result.updated.append(file)
            case .exclude: result.excluded.append(job.url.libraryPath)
            case .skip: continue
            case .transient: result.unreadable.append(job.url)
            }
        }
        result.added.sort { $0.url.path < $1.url.path }
        result.updated.sort { $0.url.path < $1.url.path }
        result.removed.sort()
        result.excluded.sort()
        result.unreadable.sort { $0.path < $1.path }

        Log.library.info("""
            Scanned \(disk.count) files in \(ContinuousClock.now - started, privacy: .public): \
            +\(result.added.count) ~\(result.updated.count) -\(result.removed.count) \
            excluded \(result.excluded.count), unreadable \(result.unreadable.count), unchanged \(result.unchangedCount)
            """)
        return result
    }

    // MARK: Steps

    /// Folders/files to walk: every available root, or the requested paths that lie inside one
    /// (not ignored, not hidden). Nested entries are dropped so nothing is walked twice.
    private static func scopes(for request: ScanRequest, availableRoots: [String], finder: LibraryFileFinder) -> [URL] {
        let candidates: [URL]
        if let paths = request.paths {
            candidates = paths.filter { url in
                let path = url.libraryPath
                guard let root = availableRoots.first(where: { path.isWithin(libraryPath: $0) }) else { return false }
                return !finder.isIgnored(path) && !LibraryFileFinder.isHidden(path, below: root)
            }
        } else {
            candidates = request.roots.filter { availableRoots.contains($0.libraryPath) }
        }
        var kept: [URL] = []
        for url in candidates.sorted(by: { $0.libraryPath.count < $1.libraryPath.count })
        where !kept.contains(where: { url.libraryPath.isWithin(libraryPath: $0.libraryPath) }) {
            kept.append(url)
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
        if finder.isIgnored(path) || LibraryFileFinder.isHidden(path, below: root) { return .excluded }
        switch finder.presence(of: URL(fileURLWithPath: path)) {
        case .missing: return .removed // gone (or unreachable): kept as missing, never deleted
        case .unsupportedType: return .excluded
        case .notAudioYet: return .keep // empty or replaced right now, e.g. while another app rewrites it
        case .qualifies:
            // Still a valid file, but the walk couldn't list its folder (e.g. a permission error): keep it.
            Log.library.error("Known file wasn't listed by the scan: \(path, privacy: .public)")
            return .keep
        }
    }

    enum Classification: Equatable { case add, update, exclude, skip, transient }

    /// What to do with a file whose tags were read. New files shorter than the minimum are skipped (Android).
    /// A known file is only excluded for being short when that reading is trustworthy: a known duration and a
    /// stamp that didn't change while reading. An unknown duration or a file still changing is transient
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
        return duration < minimumDuration ? .exclude : .update
    }

    /// Reads tags for `urls`, at most ``maxConcurrentReads`` at a time. `nil` entries couldn't be read.
    private func readMetadata(_ urls: [URL], onRead: () -> Void) async throws -> [TrackMetadata?] {
        var results = [TrackMetadata?](repeating: nil, count: urls.count)
        try await withThrowingTaskGroup(of: (Int, TrackMetadata?).self) { group in
            var next = 0
            func enqueue() {
                guard next < urls.count else { return }
                let (index, url, reader) = (next, urls[next], reader)
                next += 1
                group.addTask {
                    do {
                        return (index, try await reader.read(url))
                    } catch {
                        Log.library.error("\(error.localizedDescription, privacy: .public)")
                        return (index, nil)
                    }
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
