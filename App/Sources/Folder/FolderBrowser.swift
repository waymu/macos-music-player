import Foundation
import Observation
import PlayerCore

/// The sidebar's folders and the track list (docs/design/v2-simple.md §1.2, §1.3, §3, §6).
///
/// Each sidebar folder is read whole, off the main actor: when it's added, at launch, when a folder in it is selected
/// and when the app becomes active (no live watching). That one scan gives its tree and the list of every folder in it.
/// Each read is saved (decision 45): at launch the saved one shows at once, and the read that follows re-reads only the
/// folders that changed. A list read for the first time fills in as files are found.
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
        fileprivate(set) var scan: ScannedFolder? { didSet { revision &+= 1 } }
        fileprivate(set) var problem: Problem?
        /// Counts the reads it took: the selected list is made again only for a new one.
        fileprivate(set) var revision = 0

        var id: String { saved.path }
        var name: String { saved.name }
    }

    private(set) var roots: [Root] = [] {
        didSet {
            if hasFolders == roots.isEmpty { hasFolders = !roots.isEmpty }
            updatePlayingFolder()
        }
    }
    /// Whether the sidebar has folders: the window reads this, not `roots`, which changes with every read.
    private(set) var hasFolders = false
    /// The sidebar has the keyboard focus (the window follows its first responder).
    var sidebarHasFocus = false
    /// The sidebar folder you added that's selected while the sidebar has focus: what File › Remove from Sidebar (⌫)
    /// removes, so ⌫ elsewhere doesn't.
    var focusedSidebarFolder: Root.ID? {
        guard sidebarHasFocus, let selection, roots.contains(where: { $0.id == selection }) else { return nil }
        return selection
    }
    /// The selected folder (a sidebar folder or one below it), by path.
    private(set) var selection: String?
    /// The selected folder's list: every audio file below it, in order.
    private(set) var tracks: [Track] = []
    /// The selected folder is being read for the first time (its list is filling in).
    private(set) var isReading = false
    /// Folders open in the sidebar, by path.
    var openFolders: Set<String> = [] {
        didSet {
            guard openFolders != oldValue else { return }
            store.update { $0.openFolders = openFolders.sorted() }
            updatePlayingFolder()
        }
    }
    /// The sidebar folder that shows the speaker: the playing file's folder, or the closed folder it's in. One value,
    /// so the sidebar's rows don't each read the player and what's open.
    private(set) var playingFolderPath: String?
    /// The playing file (see `follow(_:)`).
    @ObservationIgnored var playing: Track.ID? {
        didSet { updatePlayingFolder() }
    }
    /// A row the list should scroll to (a reveal, or the saved place at launch); the list clears it once it's there.
    var scrollTarget: Track.ID?
    /// The folder whose list is playing.
    private(set) var queueFolder: String?

    var selectedRoot: Root? { selection.flatMap(root(containing:)) }
    var selectedName: String? { selection.map { URL(fileURLWithPath: $0).lastPathComponent } }

    /// Told when a sidebar folder was found moved or renamed (old path, new path): the player's queue follows it.
    @ObservationIgnored var folderMoved: ((String, String) -> Void)?
    @ObservationIgnored private let store: StateStore
    /// Each sidebar folder's read in progress, until its result is in `roots`.
    @ObservationIgnored private var scans: [String: Task<Void, Never>] = [:]
    /// When each sidebar folder was last read: clicking around inside it doesn't read it again for a moment.
    @ObservationIgnored private var lastRead: [String: ContinuousClock.Instant] = [:]
    /// Each sidebar folder's saved read being loaded at launch, until its read is done (`cachedTracks(inFolder:)`).
    @ObservationIgnored private var cacheReads: [String: Task<ScannedFolder?, Never>] = [:]
    /// Reads a folder whole, comparing with and saving to a cache file if there's one, and giving back the last read
    /// if nothing changed (``FolderListing/scan(_:cache:previous:progressEvery:progress:)``); tests hold it.
    @ObservationIgnored var read: Read = { FolderListing.scan($0, cache: $1, previous: $2, progress: $3) }
    typealias Read = @Sendable (URL, URL?, ScannedFolder?, (([Track]) -> Void)?) -> ScannedFolder
    /// Where the sidebar folders' reads are saved, one file each; none: not saved.
    @ObservationIgnored private let listings: URL?
    /// While reads are held (launch, until the last file is restored): the sidebar folders waiting to be read.
    @ObservationIgnored private var heldReads: Set<Root.ID>?
    @ObservationIgnored private var readsStartedWaiters: [CheckedContinuation<Void, Never>] = []
    /// Launch: the saved reads being shown (``savedReadsShown(within:)``).
    @ObservationIgnored private var savedShows: [Task<Void, Never>] = []
    /// Whose list `tracks` holds (``updateList()``).
    @ObservationIgnored private var listSource: ListSource?

    init(store: StateStore, listings: URL? = nil) {
        self.store = store
        self.listings = listings
    }

    // MARK: The sidebar

    /// Reopens the saved sidebar, selection and queue at launch.
    func restore() {
        roots = store.state.folders.map { Root(saved: $0) }
        openRoots()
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
        // Sidebar folders inside the new one become part of its tree: it takes the first one's place.
        let inside = roots.indices.filter { roots[$0].id.isPath(within: path) }
        let place = inside.first ?? roots.count
        for index in inside.reversed() {
            scans.removeValue(forKey: roots[index].id)?.cancel()
            roots[index].url?.stopAccessingSecurityScopedResource()
            roots.remove(at: index)
        }
        roots.insert(Root(saved: SidebarFolder(path: path, bookmark: bookmark)), at: place)
        saveRoots()
        open(place)
        openFolders.insert(path)
        Log.folders.notice("Added a folder to the sidebar, holding \(inside.count) that were there (\(self.roots.count) now)")
        // A folder that was selected inside one it now holds stays selected (DEFAULT TAKEN); else the new one is.
        if let selection, !inside.isEmpty, selection.isPath(within: path) {
            openDown(to: selection)
            return show(URL(fileURLWithPath: selection, isDirectory: true))
        }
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
            listSource = nil
            if let first = roots.first { show(URL(fileURLWithPath: first.id, isDirectory: true)) }
        }
        Log.folders.notice("Removed a folder from the sidebar (\(self.roots.count) left)")
    }

    /// Locate…: a missing folder found again (or given again). Its place in the sidebar is kept.
    func locate(_ id: Root.ID, at url: URL) {
        // A folder that's in the sidebar already, or inside one that is: that one stays, without a second copy.
        let path = url.libraryPath
        if roots.contains(where: { $0.id != id && path.isPath(within: $0.id) }) {
            remove(id)
            return add(url)
        }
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
        }
        // Not again while it's being read (just added, opened at launch or located) or was read moments ago, unless the
        // folder isn't in the last read (made since).
        let recentlyRead = lastRead[root.id].map { ContinuousClock.now - $0 < .seconds(2) } ?? false
        let isUnread = root.scan.map { $0.folder(at: path) == nil } ?? false
        if scans[root.id] == nil, !recentlyRead || isUnread, let index = roots.firstIndex(where: { $0.id == root.id }) { scan(index) }
        updateList()
    }

    /// The app became active: sidebar folders that couldn't be found are looked for again (a drive plugged back in), and
    /// the selected folder is read again.
    func refresh() {
        openRoots { $0.problem != nil }
        guard let id = selectedRoot?.id, scans[id] == nil, let index = roots.firstIndex(where: { $0.id == id }),
              roots[index].problem == nil
        else { return }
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

    /// Launch: the sidebar folders are read only after ``releaseReads()``, so their reads (seconds of disk and CPU for
    /// a folder like Documents) don't slow restoring the last file (decision 45). Call before ``restore()``.
    func holdReads() {
        if heldReads == nil { heldReads = [] }
    }

    /// The reads held since ``holdReads()`` start, one at a time: the selected folder's first, then the queue's, then the
    /// others in the sidebar's order (each shows its saved read first), so their working sets don't overlap (decision
    /// 48). A read the user starts meanwhile (a folder selected, added or located) doesn't wait.
    func releaseReads() {
        guard let held = heldReads else { return }
        heldReads = nil
        let order = roots.map(\.id).filter(held.contains).enumerated()
            .sorted { (isWanted($0.element) ? 0 : 1, $0.offset) < (isWanted($1.element) ? 0 : 1, $1.offset) }.map(\.element)
        Task {
            for id in order {
                guard scans[id] == nil, let index = roots.firstIndex(where: { $0.id == id }) else { continue }
                scan(index)
                await scans[id]?.value
            }
        }
        let waiters = readsStartedWaiters
        readsStartedWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// Launch: returns once the sidebar folders' saved reads have been shown (their trees and the selected list), so the
    /// window's first frame has them (decision 45); after `limit` at most (a slow disk), at once without any (no saved
    /// read, or one that couldn't be read).
    func savedReadsShown(within limit: Duration) async {
        let shows = savedShows
        savedShows = []
        guard !shows.isEmpty else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(continuation)
            Task {
                for show in shows { await show.value }
                once.resume()
            }
            Task {
                try? await Task.sleep(for: limit)
                once.resume()
            }
        }
    }

    /// Returns once reads aren't held (at once, unless at launch).
    func readsStarted() async {
        guard heldReads != nil else { return }
        await withCheckedContinuation { readsStartedWaiters.append($0) }
    }

    /// The tracks under `folder` once its sidebar folder has been read (the queue at launch), or `[]`. A read that's
    /// held or replaced meanwhile (the app became active) is waited out, and so is the one that replaced it.
    func tracks(inFolder folder: String) async -> [Track] {
        await readsStarted()
        while let id = root(containing: folder)?.id, let scan = scans[id] { await scan.value }
        return list(of: folder, in: root(containing: folder)?.scan) ?? []
    }

    /// The tracks under `folder` from its sidebar folder's saved read, waiting only for that to be loaded (never for a
    /// read of the folder), or `nil` without a usable one: the queue at launch takes it before the read list (decision
    /// 45). Once the folder has been read, that read's.
    func cachedTracks(inFolder folder: String) async -> [Track]? {
        guard let id = root(containing: folder)?.id else { return nil }
        let scan = if let load = cacheReads[id] { await load.value } else { root(containing: folder)?.scan }
        return list(of: folder, in: scan)
    }

    /// `folder`'s list from `scan`: the shown list itself when it's that one (the queue and the list share their tracks).
    private func list(of folder: String, in scan: ScannedFolder?) -> [Track]? {
        guard let found = scan?.folder(at: folder) else { return nil }
        if let shown = listSource, shown.folder == folder, root(containing: folder)?.scan == scan { return tracks }
        return found.tracks
    }

    /// The list's top row, for reopening it there.
    func listScrolled(top: Track.ID) {
        if store.state.listTop != top { store.update { $0.listTop = top } }
    }

    // MARK: Names and marks

    /// ["Japanese Course", "Lesson 1"]: the folders from the track's sidebar folder down to its own; `[]` outside them.
    func folderNames(of track: Track) -> [String] {
        guard let root = root(containing: track.id) else { return [] }
        return [root.name] + components(of: track.folderPath, below: root.id)
    }

    /// Follows the playing file for `playingFolderPath`, from the window's appearance on.
    func follow(_ player: PlayerController) {
        withObservationTracking {
            playing = player.currentTrack?.id
        } onChange: {
            Task { @MainActor [weak self, weak player] in if let self, let player { self.follow(player) } }
        }
    }

    /// From the playing file's sidebar folder down to the file's own, stopping at the first closed one.
    private func updatePlayingFolder() {
        var path = playing.flatMap { root(containing: $0)?.id }
        if let playing, let root = path {
            for name in components(of: URL(fileURLWithPath: playing).deletingLastPathComponent().libraryPath, below: root) {
                guard let open = path, openFolders.contains(open) else { break }
                path = open == "/" ? "/" + name : open + "/" + name
            }
        }
        if path != playingFolderPath { playingFolderPath = path }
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
        if roots[index].url != url {
            roots[index].url?.stopAccessingSecurityScopedResource()
            _ = url.startAccessingSecurityScopedResource()
        }
        if url.libraryPath != roots[index].id { followMove(of: index, to: url.libraryPath) }
        if stale, let renewed = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            roots[index].saved.bookmark = renewed
            saveRoots()
        }
        roots[index].url = url
        roots[index].problem = nil
        guard let index = absorbOverlaps(of: index) else { return }
        scan(index)
    }

    /// A sidebar folder found moved into another one (or around one): the outer one keeps the place, or takes it, and
    /// the inner one goes, its folders part of the outer one's tree, as when adding (§1.2). What was open, selected or
    /// queued inside it stays valid. Returns the folder's index, `nil` if it went.
    private func absorbOverlaps(of index: Int) -> Int? {
        let id = roots[index].id
        if let outer = roots.first(where: { $0.id != id && id.isPath(within: $0.id) })?.id {
            Log.folders.notice("A sidebar folder was moved into another one; that one holds it now")
            drop(index)
            saveRoots()
            if scans[outer] == nil, let outerIndex = roots.firstIndex(where: { $0.id == outer }) { scan(outerIndex) }
            return nil
        }
        let inside = roots.indices.filter { $0 != index && roots[$0].id.isPath(within: id) }
        guard let first = inside.first else { return index }
        Log.folders.notice("A sidebar folder was moved around \(inside.count) others; it takes their place")
        let root = roots[index]
        for other in inside.reversed() { drop(other) }
        roots.removeAll { $0.id == id }
        let place = min(first, roots.count)
        roots.insert(root, at: place)
        saveRoots()
        return place
    }

    /// Takes a folder out of the sidebar: its read stops and its access ends.
    private func drop(_ index: Int) {
        scans.removeValue(forKey: roots[index].id)?.cancel()
        roots[index].url?.stopAccessingSecurityScopedResource()
        roots.remove(at: index)
    }

    /// Opens the sidebar folders that `isIncluded` picks; one can go while others open (``absorbOverlaps(of:)``).
    private func openRoots(where isIncluded: (Root) -> Bool = { _ in true }) {
        for bookmark in roots.filter(isIncluded).map(\.saved.bookmark) {
            if let index = roots.firstIndex(where: { $0.saved.bookmark == bookmark }) { open(index) }
        }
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
        if url.libraryPath != roots[index].id { followMove(of: index, to: url.libraryPath) }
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
        roots[index].scan = nil // its paths are the old ones; the read that follows brings the tree back
        if let scan = scans.removeValue(forKey: old) { scan.cancel() }
        openFolders = Set(openFolders.map(moved))
        selection = selection.map(moved)
        queueFolder = queueFolder.map(moved)
        scrollTarget = scrollTarget.map(moved)
        folderMoved?(old, new)
    }

    /// Reads a sidebar folder whole, off the main actor; one read at a time per folder. With nothing shown for it yet
    /// (at launch, or found again), its saved read shows first, also while reads are held; the read then runs in the
    /// background, re-reading only the folders that changed, unless there's nothing to show meanwhile.
    private func scan(_ index: Int) {
        guard let url = roots[index].url else { return }
        let id = roots[index].id
        let cache = listingFile(for: id)
        if roots[index].scan == nil, cacheReads[id] == nil, heldReads == nil || isWanted(id), let cache {
            let load = Task.detached(priority: .userInitiated) { FolderListing.cachedScan(of: url, in: cache) }
            cacheReads[id] = load
            let show = Task { await showSaved(load, for: id) }
            if heldReads != nil { savedShows.append(show) }
        }
        if heldReads != nil {
            heldReads?.insert(id)
            return
        }
        scans[id]?.cancel()
        let started = ContinuousClock.now
        let cacheRead = cacheReads[id]
        let readFolder = self.read
        scans[id] = Task {
            if let cacheRead { await showSaved(cacheRead, for: id) }
            let previous = roots.first { $0.id == id }?.scan
            let read = Task.detached(priority: previous == nil ? .userInitiated : .utility) { [weak self] () -> (ScannedFolder, changed: Bool)? in
                guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { return nil }
                let scan = readFolder(url, cache, previous) { found in
                    guard previous == nil else { return }
                    Task { @MainActor in self?.found(found, in: id) }
                }
                // Compared here, off the main actor: an unchanged folder changes nothing the sidebar or the list shows.
                return (scan, scan != previous)
            }
            let result = await withTaskCancellationHandler { await read.value } onCancel: { read.cancel() }
            guard !Task.isCancelled, let index = roots.firstIndex(where: { $0.id == id }) else { return }
            scans[id] = nil
            cacheReads[id] = nil
            lastRead[id] = .now
            if let (result, changed) = result {
                if changed { roots[index].scan = result }
                if roots[index].problem != nil { roots[index].problem = nil }
                let milliseconds = Int(((ContinuousClock.now - started) / .milliseconds(1)).rounded())
                Log.folders.notice("Listed \(result.trackCount) files in \(milliseconds) ms (\(result.folders.count) folders at the top\(changed ? "" : ", unchanged", privacy: .public))")
            } else if !FileManager.default.fileExists(atPath: url.path) {
                // Moved or renamed while the app was open: its bookmark may find it (§3); else it shows as not found.
                Log.folders.notice("A sidebar folder isn't where it was; looking for it")
                open(index)
            } else {
                roots[index].scan = nil
                roots[index].problem = .noAccess
                Log.folders.error("Couldn't read a sidebar folder (no access)")
            }
            // Its id is the new one if it moved. Found moved into another sidebar folder, it's gone (`open` dropped it, and
            // the read `open` started of the one holding it updates the list): `index` may be past the end.
            if roots.indices.contains(index), selection?.isPath(within: roots[index].id) == true { updateList() }
        }
    }

    /// A sidebar folder's saved read, once loaded, if nothing's shown for it yet.
    private func showSaved(_ load: Task<ScannedFolder?, Never>, for id: Root.ID) async {
        let started = ContinuousClock.now
        guard let saved = await load.value, let index = roots.firstIndex(where: { $0.id == id }), roots[index].scan == nil else { return }
        roots[index].scan = saved
        if selection?.isPath(within: id) == true { updateList() }
        Log.folders.notice("Showed the saved read of a sidebar folder: \(saved.trackCount) files, \(Int(((ContinuousClock.now - started) / .milliseconds(1)).rounded())) ms")
    }

    /// The first read of a sidebar folder found more files: the selected list fills in.
    private func found(_ found: [Track], in id: Root.ID) {
        guard let selection, selection.isPath(within: id), root(containing: selection)?.scan == nil else { return }
        let prefix = selection.hasSuffix("/") ? selection : selection + "/"
        tracks = found.filter { $0.id.hasPrefix(prefix) }
        listSource = nil
    }

    private func updateList() {
        guard let selection, let root = root(containing: selection) else { return }
        guard let scan = root.scan else {
            isReading = root.problem == nil
            listSource = nil
            return
        }
        isReading = false
        guard let folder = scan.folder(at: selection) else {
            listSource = nil
            guard selection != root.id else { return tracks = [] }
            // Not in the last read: the read under way decides (the folder may be new).
            if scans[root.id] != nil {
                isReading = true
                if !tracks.isEmpty { tracks = [] }
                return
            }
            // The selected folder is gone from its sidebar folder (moved, renamed or emptied since): that one is selected.
            Log.folders.notice("The selected folder isn't there any more; its sidebar folder is selected")
            return show(URL(fileURLWithPath: root.id, isDirectory: true))
        }
        // Made again only for another folder or a new read (10,000 files: ~4 ms), in this turn, with the title.
        let source = ListSource(folder: selection, root: root.id, revision: root.revision)
        guard source != listSource else { return }
        listSource = source
        let list = folder.tracks
        if list != tracks { tracks = list }
    }

    /// Whose list `tracks` is: a folder, from one read of its sidebar folder.
    private struct ListSource: Equatable {
        let folder: String
        let root: Root.ID
        let revision: Int
    }

    /// A sidebar folder that holds the selected folder or the queue's (the saved state's at launch): its saved read is
    /// shown before the window, and it's read first.
    private func isWanted(_ id: Root.ID) -> Bool {
        let state = store.state
        let selected = state.selectedFolder ?? roots.first?.id
        return [selected, state.queueFolder].contains { $0?.isPath(within: id) == true }
    }

    /// Opens the folders above `path` (inside its sidebar folder), so it shows in the tree.
    private func openDown(to path: String) {
        guard let root = root(containing: path)?.id else { return }
        var folder = URL(fileURLWithPath: path).deletingLastPathComponent().libraryPath
        var open = openFolders
        while folder.isPath(within: root) {
            open.insert(folder)
            let parent = URL(fileURLWithPath: folder).deletingLastPathComponent().libraryPath
            guard parent != folder else { break } // "/" is its own parent: a sidebar folder can be the whole disk
            folder = parent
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
        removeOtherListings()
    }

    /// The file a sidebar folder's read is saved in, named by a hash of its path.
    private func listingFile(for id: Root.ID) -> URL? {
        let hash = id.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return listings?.appending(path: String(hash, radix: 16) + ".listing", directoryHint: .notDirectory)
    }

    /// Deletes saved reads of folders no longer in the sidebar (removed, moved, or now inside another one), off the main
    /// actor.
    private func removeOtherListings() {
        guard let listings else { return }
        let kept = Set(roots.compactMap { listingFile(for: $0.id)?.lastPathComponent })
        Task.detached(priority: .utility) {
            let files = (try? FileManager.default.contentsOfDirectory(at: listings, includingPropertiesForKeys: nil)) ?? []
            for file in files where !kept.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// Resumes a continuation the first time it's asked to (a wait that ends with whichever comes first).
@MainActor
private final class ResumeOnce {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
