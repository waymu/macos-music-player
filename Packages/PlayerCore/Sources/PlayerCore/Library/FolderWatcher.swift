import CoreServices
import Foundation

/// Watches folders recursively with FSEvents and emits debounced batches of changed paths.
///
/// Each element of ``changes`` is a set of files or folders that were created, modified, renamed or
/// deleted; a folder means "something under here changed" (e.g. when FSEvents coalesced events or the
/// root itself moved). Hidden items (`.DS_Store`, `._*`, anything inside a hidden folder) and files with
/// non-audio extensions are filtered out. Paths are reported under the URLs you passed in, even when those
/// go through symbolic links (e.g. `/tmp` → `/private/tmp`).
///
/// Watching starts on init and stops on ``stop()``, when the consumer of ``changes`` is cancelled, or on
/// deinit; the stream then finishes.
public final class FolderWatcher: Sendable {
    /// Debounced batches of changed paths.
    public let changes: AsyncStream<Set<URL>>
    private let core: Core

    /// - Parameters:
    ///   - urls: Folders to watch (recursively).
    ///   - debounce: A batch is emitted once no new event arrived for this long…
    ///   - maxDelay: …or at the latest this long after its first event, so long copies still report progress.
    ///   - extensions: File extensions to report (lower-cased); `nil` reports every file.
    public init(
        urls: [URL], debounce: Duration = .seconds(1.5), maxDelay: Duration = .seconds(10),
        extensions: Set<String>? = AudioFileTypes.defaultExtensions
    ) {
        let (stream, continuation) = AsyncStream.makeStream(of: Set<URL>.self)
        changes = stream
        core = Core(
            roots: urls.map { WatchedRoot(url: $0) }, debounce: debounce, maxDelay: maxDelay,
            extensions: extensions, continuation: continuation
        )
        continuation.onTermination = { [core] _ in core.stop() }
        core.start()
    }

    deinit {
        core.stop()
    }

    /// Stops watching and finishes ``changes``. Safe to call more than once.
    public func stop() {
        core.stop()
    }
}

/// A watched folder: the URL as given plus its real path, which is what FSEvents reports.
struct WatchedRoot: Sendable {
    var url: URL
    var realPath: String

    init(url: URL) {
        self.url = url
        realPath = url.realPath ?? url.path
    }

    init(url: URL, realPath: String) {
        self.url = url
        self.realPath = realPath
    }

    /// Maps a real path reported by FSEvents back under ``url``, or `nil` if it isn't inside this root.
    func url(forRealPath path: String) -> URL? {
        guard path.isWithin(libraryPath: realPath) else { return nil }
        let relative = path.dropFirst(realPath.count).split(separator: "/").map(String.init)
        guard !relative.contains(where: { $0.hasPrefix(".") }) else { return nil }
        return relative.reduce(url) { $0.appending(path: $1) }
    }
}

/// Owns the FSEvents stream and the pending batch.
///
/// `@unchecked Sendable`: all mutable state (`stream`, `pending`, `firstEventAt`, `lastEventAt`,
/// `flushScheduled`, `isStopped`) is only touched on the private serial `queue`, which is also the queue
/// FSEvents delivers callbacks on. The `let` properties are immutable and Sendable.
private final class Core: @unchecked Sendable {
    let roots: [WatchedRoot]
    let debounce: DispatchTimeInterval
    let maxDelay: DispatchTimeInterval
    let extensions: Set<String>?
    let continuation: AsyncStream<Set<URL>>.Continuation
    let queue = DispatchQueue(label: "dev.simplemusicplayer.folder-watcher", qos: .utility)

    private var stream: FSEventStreamRef?
    private var pending = Set<URL>()
    private var firstEventAt: DispatchTime?
    private var lastEventAt = DispatchTime.now()
    private var flushScheduled = false
    private var isStopped = false

    init(roots: [WatchedRoot], debounce: Duration, maxDelay: Duration, extensions: Set<String>?,
         continuation: AsyncStream<Set<URL>>.Continuation) {
        self.roots = roots
        self.debounce = .nanoseconds(Int(debounce / .nanoseconds(1)))
        self.maxDelay = .nanoseconds(Int(maxDelay / .nanoseconds(1)))
        self.extensions = extensions
        self.continuation = continuation
    }

    func start() {
        queue.sync {
            guard !isStopped, !roots.isEmpty else { return }
            var context = FSEventStreamContext(
                version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                retain: { info in
                    guard let info else { return nil }
                    _ = Unmanaged<Core>.fromOpaque(info).retain()
                    return info
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<Core>.fromOpaque(info).release()
                },
                copyDescription: nil
            )
            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot
            )
            guard let stream = FSEventStreamCreate(
                nil, Core.callback, &context, roots.map(\.realPath) as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags
            ) else {
                Log.library.error("Couldn't create an FSEvents stream")
                return
            }
            FSEventStreamSetDispatchQueue(stream, queue)
            if FSEventStreamStart(stream) {
                self.stream = stream
                Log.library.info("Watching \(self.roots.count) library folders for changes")
            } else {
                Log.library.error("Couldn't start the FSEvents stream")
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
            }
        }
    }

    /// Asynchronous so it's safe from any thread, including `queue` itself (via `onTermination`).
    func stop() {
        queue.async { [self] in
            guard !isStopped else { return }
            isStopped = true
            if self.stream != nil { Log.library.info("Stopped watching library folders") }
            if let stream {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream) // Releases FSEvents' reference to `self`.
                self.stream = nil
            }
            pending.removeAll()
            continuation.finish()
        }
    }

    private static let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
        guard let info else { return }
        let core = Unmanaged<Core>.fromOpaque(info).takeUnretainedValue()
        let paths = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
        core.handle(paths: paths, flags: Array(UnsafeBufferPointer(start: flags, count: min(count, paths.count))))
    }

    /// Runs on `queue`.
    private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard !isStopped else { return }
        for (path, flag) in zip(paths, flags) {
            pending.formUnion(FolderWatcher.changedURLs(path: path, flags: flag, roots: roots, extensions: extensions))
        }
        guard !pending.isEmpty else { return }
        lastEventAt = .now()
        if firstEventAt == nil { firstEventAt = lastEventAt }
        scheduleFlush(at: lastEventAt + debounce)
    }

    private func scheduleFlush(at deadline: DispatchTime) {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: deadline) { [self] in
            flushScheduled = false
            guard !isStopped, !pending.isEmpty, let firstEventAt else { return }
            let quietDeadline = lastEventAt + debounce
            let latestDeadline = firstEventAt + maxDelay
            if DispatchTime.now() < min(quietDeadline, latestDeadline) {
                scheduleFlush(at: min(quietDeadline, latestDeadline))
                return
            }
            Log.library.info("Folder changes: \(self.pending.count) paths")
            continuation.yield(pending)
            pending.removeAll()
            self.firstEventAt = nil
        }
    }
}

extension FolderWatcher {
    /// What one FSEvents event means for the library: the changed file or folder under its root, or — when
    /// FSEvents dropped events, a root moved, or a volume was (un)mounted — whole roots to rescan (M3).
    static func changedURLs(path: String, flags: FSEventStreamEventFlags, roots: [WatchedRoot], extensions: Set<String>?) -> [URL] {
        func has(_ flag: Int) -> Bool { flags & FSEventStreamEventFlags(flag) != 0 }
        let dropped = has(kFSEventStreamEventFlagUserDropped) || has(kFSEventStreamEventFlagKernelDropped)
        let rescan = dropped || has(kFSEventStreamEventFlagMustScanSubDirs) || has(kFSEventStreamEventFlagRootChanged)
            || has(kFSEventStreamEventFlagMount) || has(kFSEventStreamEventFlagUnmount)
        if rescan {
            // Inside a root: rescan that subtree. Otherwise (e.g. "/" after dropped events, or a mount point
            // above the roots): rescan the roots it contains, or all of them when events were lost.
            let inside = roots.compactMap { $0.url(forRealPath: path) }
            if !inside.isEmpty { return inside }
            return roots.filter { dropped || $0.realPath.isWithin(libraryPath: path) }.map(\.url)
        }
        guard let url = roots.lazy.compactMap({ $0.url(forRealPath: path) }).first else { return [] }
        // Music.app writes its library database inside ~/Music/Music/… .musiclibrary all the time; never a song.
        if LibraryFileFinder.isInsideAppleMusicLibrary(path) { return [] }
        if has(kFSEventStreamEventFlagItemIsFile), let extensions, !extensions.contains(url.pathExtension.lowercased()) {
            return []
        }
        return [url]
    }
}
