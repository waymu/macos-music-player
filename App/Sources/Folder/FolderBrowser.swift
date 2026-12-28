import AVFoundation
import Observation
import PlayerCore

/// The sidebar's folders and the track list (docs/design/v2-simple.md §1.2, §1.3, §3, §6).
///
/// Each sidebar folder is read whole, off the main actor: when it's added, at launch, when a folder in it is selected
/// and when the app becomes active (no live watching). That one scan gives its tree and the list of every folder in it.
/// A list read for the first time fills in as files are found. File lengths load only for rows that come into view, a
/// batch at a time (§8).
@MainActor
@Observable
final class FolderBrowser {
    /// A folder the user added (the sidebar's top level).
    struct Root: Identifiable, Equatable {
        enum Problem: Equatable {
            /// Moved, renamed, or its drive isn't connected.
            case missing
            /// The Mac no longer lets the app read it.
            case noAccess
        }

        fileprivate(set) var saved: SidebarFolder
        fileprivate(set) var url: URL?
        fileprivate(set) var scan: ScannedFolder?
        fileprivate(set) var problem: Problem?

        var id: String { saved.path }
        var name: String { saved.name }
    }

    private(set) var roots: [Root] = []
    /// The selected folder (a sidebar folder or one below it), by path.
    private(set) var selection: String?
    /// The selected folder's list: every audio file below it, in order.
    private(set) var tracks: [Track] = []
    /// The selected folder is being read for the first time (its list is filling in).
    private(set) var isReading = false
    /// Folders open in the sidebar, by path.
    var openFolders: Set<String> = [] {
        didSet { if openFolders != oldValue { store.update { $0.openFolders = openFolders.sorted() } } }
    }
    /// A row the list should scroll to (a reveal, or the saved place at launch); the list clears it once it's there.
    var scrollTarget: Track.ID?
    /// The folder whose list is playing.
    private(set) var queueFolder: String?
    /// File lengths, as they load.
    private(set) var durations: [Track.ID: TimeInterval] = [:]
    /// Files whose length couldn't be read: listed as "Can't play this file".
    private(set) var unreadable: Set<Track.ID> = []

    var selectedRoot: Root? { selection.flatMap(root(containing:)) }
    var selectedName: String? { selection.map { URL(fileURLWithPath: $0).lastPathComponent } }

    @ObservationIgnored private let store: StateStore
    @ObservationIgnored private var scans: [String: Task<ScannedFolder?, Never>] = [:]
    /// When each sidebar folder was last read: clicking around inside it doesn't read it again for a moment.
    @ObservationIgnored private var lastRead: [String: ContinuousClock.Instant] = [:]
    /// Rows that came into view and need their length, and the task loading them.
    @ObservationIgnored private var lengthsWanted: [Track] = []
    @ObservationIgnored private var lengthsAsked: Set<Track.ID> = []
    @ObservationIgnored private var lengths: Task<Void, Never>?

    init(store: StateStore) {
        self.store = store
    }

    // MARK: The sidebar

    /// Reopens the saved sidebar, selection and queue at launch.
    func restore() {
        roots = store.state.folders.map { Root(saved: $0) }
        for index in roots.indices { open(index) }
        let state = store.state // after the folders are opened: a moved one has taken its paths along
        openFolders = Set(state.openFolders)
        queueFolder = state.queueFolder
        scrollTarget = state.listTop
        let selected = state.selectedFolder.flatMap { root(containing: $0) != nil ? $0 : nil } ?? roots.first?.id
        if let selected { show(URL(fileURLWithPath: selected, isDirectory: true)) }
    }

    /// A folder the user added (+, Add Folder…, a drop, the Dock icon, a test folder): remembered with a bookmark and
    /// selected. One that's already in the sidebar, or inside a folder that is, is selected instead; a sidebar folder
    /// added again gets a new bookmark ("Add “Japanese Course” again", §3), so it can be read after a relaunch too.
    func add(_ url: URL) {
        let path = url.libraryPath
        if let index = roots.firstIndex(where: { $0.id == path }) {
            renew(index, at: url)
            return show(url)
        }
        if roots.contains(where: { path.isPath(within: $0.id) }) {
            openDown(to: path)
            return show(url)
        }
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            Log.folders.error("Couldn't make a bookmark for the folder; it can't be added")
            return
        }
        roots.append(Root(saved: SidebarFolder(path: path, bookmark: bookmark)))
        saveRoots()
        open(roots.count - 1)
        openFolders.insert(path)
        Log.folders.notice("Added a folder to the sidebar (\(self.roots.count) now)")
        show(url)
    }

    /// Remove from Sidebar: the folder and what's open in it are forgotten. Its files are never touched.
    func remove(_ id: Root.ID) {
        guard let index = roots.firstIndex(where: { $0.id == id }) else { return }
        scans.removeValue(forKey: id)?.cancel()
        roots[index].url?.stopAccessingSecurityScopedResource()
        roots.remove(at: index)
        saveRoots()
        openFolders = openFolders.filter { !$0.isPath(within: id) }
        if selection?.isPath(within: id) == true {
            selection = nil
            tracks = []
            if let first = roots.first { show(URL(fileURLWithPath: first.id, isDirectory: true)) }
        }
        Log.folders.notice("Removed a folder from the sidebar (\(self.roots.count) left)")
    }

    /// Locate…: a missing folder found again (or given again). Its place in the sidebar is kept.
    func locate(_ id: Root.ID, at url: URL) {
        guard let index = roots.firstIndex(where: { $0.id == id }), renew(index, at: url) else { return }
        openFolders.insert(url.libraryPath)
        show(url)
    }

    // MARK: The list

    /// Selects `folder` (a sidebar folder or one below it) and shows its list. The folder is read again.
    func show(_ folder: URL) {
        let path = folder.libraryPath
        guard let root = root(containing: path) else { return }
        if selection != path {
            selection = path
            store.update { $0.selectedFolder = path }
            durations = [:]
            unreadable = []
            lengths?.cancel()
            lengths = nil
            lengthsWanted = []
            lengthsAsked = []
        }
        updateList()
        let recentlyRead = lastRead[root.id].map { ContinuousClock.now - $0 < .seconds(2) } ?? false
        if !recentlyRead, let index = roots.firstIndex(where: { $0.id == root.id }) { scan(index) }
    }

    /// The app became active: sidebar folders that couldn't be found are looked for again (a drive plugged back in), and
    /// the selected folder is read again.
    func refresh() {
        for index in roots.indices where roots[index].problem != nil { open(index) }
        guard let id = selectedRoot?.id, let index = roots.firstIndex(where: { $0.id == id }), roots[index].problem == nil else { return }
        scan(index)
    }

    /// The list playback started from becomes the queue's (§1.3).
    func startedPlayingSelection() {
        guard let selection, queueFolder != selection else { return }
        queueFolder = selection
        store.update { $0.queueFolder = selection }
    }

    /// Clicking the bar's title: the playing track's list is selected (the queue's folder) and scrolled to it.
    func reveal(_ track: Track) {
        let folder = queueFolder.flatMap { track.id.isPath(within: $0) ? $0 : nil } ?? root(containing: track.id)?.id
        guard let folder else { return }
        openDown(to: folder)
        show(URL(fileURLWithPath: folder, isDirectory: true))
        scrollTarget = track.id
    }

    /// The tracks under `folder` once its sidebar folder has been read (the queue at launch), or `[]`.
    func tracks(inFolder folder: String) async -> [Track] {
        guard let id = root(containing: folder)?.id else { return [] }
        if let scan = scans[id] { _ = await scan.value }
        return root(containing: folder)?.scan?.folder(at: folder)?.tracks ?? []
    }

    /// The list's top row, for reopening it there.
    func listScrolled(top: Track.ID) {
        if store.state.listTop != top { store.update { $0.listTop = top } }
    }

    // MARK: Names and marks

    /// "Japanese Course › Lesson 1": the track's folder, from its sidebar folder down (the bar's title line).
    func displayPath(of track: Track) -> String {
        folderNames(of: track).joined(separator: " › ")
    }

    /// ["Japanese Course", "Lesson 1"]: the folders from the track's sidebar folder down to its own; `[]` outside them.
    func folderNames(of track: Track) -> [String] {
        guard let root = root(containing: track.id) else { return [] }
        return [root.name] + components(of: track.folderURL.libraryPath, below: root.id)
    }

    /// The Folder column: the track's folder below the selected one ("Unit 2 › Lesson 3"), or "" directly in it.
    func folderColumn(of track: Track) -> String {
        guard let selection else { return "" }
        return components(of: track.folderURL.libraryPath, below: selection).joined(separator: " › ")
    }

    /// Whether `folder` shows the speaker: it holds the playing file, or it's the nearest closed folder above it.
    func showsPlayingMark(_ folder: ScannedFolder, playing: Track?) -> Bool {
        guard let playing else { return false }
        let path = folder.url.libraryPath
        guard playing.id.isPath(within: path) else { return false }
        return playing.folderURL.libraryPath == path || !openFolders.contains(path)
    }

    // MARK: Lengths

    /// A row came into view: its length loads off the main actor, with the other rows that appeared meanwhile.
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

    // MARK: Internals

    func root(containing path: String) -> Root? {
        roots.first { path.isPath(within: $0.id) }
    }

    /// Resolves a sidebar folder's bookmark, opens its security scope and reads it. A folder moved or renamed since (the
    /// bookmark found it elsewhere) takes everything remembered inside it along, and its bookmark is renewed. A drive
    /// that isn't connected isn't mounted for it (that could wait on a network share): the folder shows as not found
    /// until the app is active again with the drive back.
    private func open(_ index: Int) {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: roots[index].saved.bookmark, options: [.withSecurityScope, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path)
        else {
            Log.folders.notice("A sidebar folder can't be found")
            roots[index].scan = nil // its row shows "Folder not found", not the tree it had
            roots[index].problem = .missing
            return
        }
        if roots[index].url != url { _ = url.startAccessingSecurityScopedResource() }
        if url.libraryPath != roots[index].id { followMove(of: index, to: url.libraryPath) }
        if stale, let renewed = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            roots[index].saved.bookmark = renewed
            saveRoots()
        }
        roots[index].url = url
        roots[index].problem = nil
        scan(index)
    }

    /// A sidebar folder given again by the user (Locate…, or added again): a new bookmark, opened. One found somewhere
    /// else takes what's remembered inside it along. Returns false if it can't be bookmarked.
    @discardableResult
    private func renew(_ index: Int, at url: URL) -> Bool {
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            Log.folders.error("Couldn't make a new bookmark for a sidebar folder")
            return false
        }
        scans.removeValue(forKey: roots[index].id)?.cancel()
        roots[index].url?.stopAccessingSecurityScopedResource()
        roots[index].url = nil
        if url.libraryPath != roots[index].id {
            followMove(of: index, to: url.libraryPath)
            roots[index].scan = nil
        }
        roots[index].saved.bookmark = bookmark
        saveRoots()
        open(index)
        return true
    }

    /// A sidebar folder found at `new`: its paths, and what's remembered and open inside it, follow (§3).
    private func followMove(of index: Int, to new: String) {
        let old = roots[index].id
        Log.folders.notice("A sidebar folder was moved or renamed; its state follows it")
        let moved = { (path: String) in path.movingFolder(old, to: new) }
        store.update { $0.moveFolder(from: old, to: new) }
        roots[index].saved = SidebarFolder(path: new, bookmark: roots[index].saved.bookmark)
        if let scan = scans.removeValue(forKey: old) { scan.cancel() }
        openFolders = Set(openFolders.map(moved))
        selection = selection.map(moved)
        queueFolder = queueFolder.map(moved)
        scrollTarget = scrollTarget.map(moved)
    }

    /// Reads a sidebar folder whole, off the main actor; one read at a time per folder.
    private func scan(_ index: Int) {
        guard let url = roots[index].url else { return }
        let id = roots[index].id
        scans[id]?.cancel()
        let started = ContinuousClock.now
        let firstRead = roots[index].scan == nil
        let scan = Task.detached(priority: .userInitiated) { [weak self] () -> ScannedFolder? in
            guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { return nil }
            return FolderListing.scan(url) { found in
                guard firstRead else { return }
                Task { @MainActor in self?.found(found, in: id) }
            }
        }
        scans[id] = scan
        Task {
            let result = await scan.value
            guard !scan.isCancelled, let index = roots.firstIndex(where: { $0.id == id }) else { return }
            scans[id] = nil
            lastRead[id] = .now
            if let result {
                roots[index].scan = result
                roots[index].problem = nil
                let milliseconds = Int(((ContinuousClock.now - started) / .milliseconds(1)).rounded())
                Log.folders.notice("Listed \(result.trackCount) files in \(milliseconds) ms (\(result.folders.count) folders at the top)")
            } else {
                roots[index].scan = nil
                roots[index].problem = FileManager.default.fileExists(atPath: url.path) ? .noAccess : .missing
                Log.folders.error("Couldn't read a sidebar folder (\(String(describing: self.roots[index].problem), privacy: .public))")
            }
            if selection?.isPath(within: id) == true { updateList() }
        }
    }

    /// The first read of a sidebar folder found more files: the selected list fills in.
    private func found(_ found: [Track], in id: Root.ID) {
        guard let selection, selection.isPath(within: id), root(containing: selection)?.scan == nil else { return }
        let prefix = selection.hasSuffix("/") ? selection : selection + "/"
        tracks = found.filter { $0.id.hasPrefix(prefix) }
    }

    private func updateList() {
        guard let selection, let root = root(containing: selection) else { return }
        guard let scan = root.scan else {
            isReading = root.problem == nil
            return
        }
        isReading = false
        guard let folder = scan.folder(at: selection) else {
            guard selection != root.id else { return tracks = [] }
            // The selected folder is gone from its sidebar folder (moved, renamed or emptied since): that one is selected.
            Log.folders.notice("The selected folder isn't there any more; its sidebar folder is selected")
            return show(URL(fileURLWithPath: root.id, isDirectory: true))
        }
        if folder.tracks != tracks { tracks = folder.tracks }
    }

    /// Opens the folders above `path` (inside its sidebar folder), so it shows in the tree.
    private func openDown(to path: String) {
        guard let root = root(containing: path)?.id else { return }
        var folder = URL(fileURLWithPath: path).deletingLastPathComponent().libraryPath
        var open = openFolders
        while folder.isPath(within: root) {
            open.insert(folder)
            folder = URL(fileURLWithPath: folder).deletingLastPathComponent().libraryPath
        }
        openFolders = open
    }

    private func components(of path: String, below folder: String) -> [String] {
        guard path.isPath(within: folder), path != folder else { return [] }
        return String(path.dropFirst(folder.count)).split(separator: "/").map(String.init)
    }

    private func saveRoots() {
        let folders = roots.map(\.saved)
        store.update { $0.folders = folders }
    }
}
