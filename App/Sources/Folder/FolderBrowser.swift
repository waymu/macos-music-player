import AVFoundation
import Observation
import PlayerCore

/// The folder the user opened and the subfolder being browsed (docs/design/v2-simple.md §1.1, §1.2, §3, §6).
///
/// Folders are read off the main actor and again when the app becomes active (no live watching). File lengths load
/// only for rows that come into view, a batch at a time (§8).
@MainActor
@Observable
final class FolderBrowser {
    enum Problem: Equatable {
        /// Moved, renamed, or its drive isn't connected.
        case missing(name: String)
        /// The Mac no longer lets the app read it.
        case noAccess(name: String)
    }

    /// The folder the user opened. Browsing can't go above it.
    private(set) var root: URL?
    /// The folder shown: the root or a subfolder of it.
    private(set) var folder: URL?
    private(set) var contents = FolderContents()
    private(set) var problem: Problem?
    /// The folder shown is being read for the first time (its list is still empty).
    private(set) var isReading = false
    /// File lengths, as they load.
    private(set) var durations: [Track.ID: TimeInterval] = [:]
    /// Files whose length couldn't be read: listed as "Can't play this file".
    private(set) var unreadable: Set<Track.ID> = []
    /// "8 files" on a subfolder's row.
    private(set) var fileCounts: [URL: Int] = [:]
    /// Open Recent, most recent first.
    private(set) var recentFolders: [RecentFolder]

    /// From the root down to the folder shown.
    var path: [URL] {
        guard let root, let folder else { return [] }
        var chain = [folder]
        while let last = chain.last, last.libraryPath != root.libraryPath, last.pathComponents.count > root.pathComponents.count {
            chain.append(last.deletingLastPathComponent())
        }
        return chain.reversed()
    }

    var isInSubfolder: Bool { path.count > 1 }

    @ObservationIgnored private let store: StateStore
    /// The root whose security scope this browser holds open.
    @ObservationIgnored private var accessedRoot: URL?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Rows that came into view and need their length, and the task loading them.
    @ObservationIgnored private var lengthsWanted: [Track] = []
    @ObservationIgnored private var lengthsAsked: Set<Track.ID> = []
    @ObservationIgnored private var lengths: Task<Void, Never>?

    init(store: StateStore) {
        self.store = store
        recentFolders = store.state.recentFolders
    }

    // MARK: Opening

    /// Reopens the saved folder (and subfolder) at launch.
    func restore() {
        guard let bookmark = store.state.folderBookmark else { return }
        let name = store.state.folderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? String(localized: "the folder")
        guard let url = resolve(bookmark) else {
            Log.folders.notice("The saved folder can't be found")
            return setProblem(.missing(name: name))
        }
        let subfolder = store.state.browsedFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
        setRoot(url)
        show(subfolder.flatMap { $0.libraryPath.isWithin(url) ? $0 : nil } ?? url)
    }

    /// A folder the user chose (Open Folder…, a drop, Open Recent, a test folder): remembered with a bookmark.
    func open(_ url: URL) {
        setRoot(url)
        let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        if bookmark == nil { Log.folders.error("Couldn't make a bookmark for the folder; it won't reopen at launch") }
        store.update { state in
            state.folderBookmark = bookmark
            state.folderPath = url.libraryPath
            if let bookmark {
                state.recentFolders.removeAll { $0.path == url.libraryPath }
                state.recentFolders.insert(RecentFolder(path: url.libraryPath, bookmark: bookmark), at: 0)
                state.recentFolders = Array(state.recentFolders.prefix(8))
            }
        }
        recentFolders = store.state.recentFolders
        show(url)
    }

    func openRecent(_ recent: RecentFolder) {
        guard let url = resolve(recent.bookmark) else {
            store.update { $0.recentFolders.removeAll { $0.path == recent.path } }
            recentFolders = store.state.recentFolders
            return setProblem(.missing(name: recent.name))
        }
        open(url)
    }

    // MARK: Browsing

    /// Shows `folder` (the root or a subfolder of it), read off the main actor.
    func show(_ folder: URL) {
        guard root != nil else { return }
        if self.folder?.libraryPath != folder.libraryPath {
            self.folder = folder
            contents = FolderContents()
            durations = [:]
            unreadable = []
            fileCounts = [:]
            lengths?.cancel()
            lengths = nil
            lengthsWanted = []
            lengthsAsked = []
            store.update { $0.browsedFolder = folder.libraryPath }
        }
        read(folder)
    }

    func goBack() {
        let chain = path
        guard chain.count > 1 else { return }
        show(chain[chain.count - 2])
    }

    /// Reads the folder shown again (the app became active).
    func refresh() {
        if let folder { read(folder) }
    }

    /// The audio files of `folder`, read off the main actor (the queue for the last file at launch).
    nonisolated static func files(in folder: URL) async -> [Track] {
        (try? await Task.detached(priority: .userInitiated) { try FolderListing.contents(of: folder) }.value)?.files ?? []
    }

    // MARK: Internals

    private func read(_ folder: URL) {
        reading?.cancel()
        let started = ContinuousClock.now
        if contents.isEmpty { isReading = true }
        reading = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<(FolderContents, [URL: Int]), any Error> in
                Result {
                    let contents = try FolderListing.contents(of: folder)
                    var counts: [URL: Int] = [:]
                    for subfolder in contents.folders { counts[subfolder] = FolderListing.audioFileCount(in: subfolder) ?? 0 }
                    return (contents, counts)
                }
            }.value
            guard !Task.isCancelled, self.folder?.libraryPath == folder.libraryPath else { return }
            isReading = false
            switch result {
            case .success(let (contents, counts)):
                if problem != nil { problem = nil }
                if contents != self.contents { self.contents = contents }
                if counts != fileCounts { fileCounts = counts }
                let milliseconds = Int(((ContinuousClock.now - started) / .milliseconds(1)).rounded())
                Log.folders.notice("Listed \(contents.files.count) files in \(milliseconds) ms (\(contents.folders.count) folders)")
            case .failure(let error):
                let name = (root ?? folder).lastPathComponent
                let noAccess = (error as? CocoaError)?.code == .fileReadNoPermission
                Log.folders.error("Couldn't read the folder: \(error, privacy: .public)")
                setProblem(noAccess ? .noAccess(name: name) : .missing(name: name))
            }
        }
    }

    /// A file's row came into view: its length loads off the main actor, with the other rows that appeared meanwhile.
    func wantsLength(of file: Track) {
        guard lengthsAsked.insert(file.id).inserted else { return }
        lengthsWanted.append(file)
        guard lengths == nil else { return }
        lengths = Task {
            while !lengthsWanted.isEmpty, !Task.isCancelled {
                await Task.yield() // rows appearing in the same pass join this batch
                let batch = Array(lengthsWanted.prefix(32))
                lengthsWanted.removeFirst(batch.count)
                let found = await Self.lengths(of: batch)
                guard !Task.isCancelled else { return }
                for (id, length) in found {
                    if let length { durations[id] = length } else { unreadable.insert(id) }
                }
            }
            if !Task.isCancelled { lengths = nil }
        }
    }

    nonisolated private static func lengths(of files: [Track]) async -> [(Track.ID, TimeInterval?)] {
        await withTaskGroup(of: (Track.ID, TimeInterval?).self) { group in
            for file in files {
                group.addTask {
                    let asset = AVURLAsset(url: file.url)
                    guard let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0,
                          (try? await asset.loadTracks(withMediaType: .audio).isEmpty) == false
                    else { return (file.id, nil) }
                    return (file.id, duration.seconds)
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    private func setRoot(_ url: URL) {
        if let accessedRoot, accessedRoot.libraryPath != url.libraryPath {
            accessedRoot.stopAccessingSecurityScopedResource()
            self.accessedRoot = nil
        }
        if accessedRoot == nil, url.startAccessingSecurityScopedResource() { accessedRoot = url }
        root = url
        folder = nil
        problem = nil
    }

    private func setProblem(_ problem: Problem) {
        self.problem = problem
        contents = FolderContents()
    }

    /// A bookmark's folder, if it's there; a stale bookmark is renewed.
    private func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let renewed = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                store.update { $0.folderBookmark = renewed }
            }
        }
        return url
    }
}

private extension String {
    /// Whether this path is `folder`'s or lies inside it (component-wise).
    func isWithin(_ folder: URL) -> Bool {
        let root = folder.libraryPath
        return self == root || hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}
