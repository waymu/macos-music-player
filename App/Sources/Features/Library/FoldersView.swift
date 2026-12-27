import PlayerCore
import SwiftUI

/// Folders root: the library folders (UI spec B4.6). Search looks inside all of them.
struct FoldersView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @Environment(\.undoManager) private var undoManager
    @AppStorage("folders.sort") private var sort = SongSort.folders
    @State private var search = SearchMemory.query(for: "folders")
    @State private var selection: String?
    @State private var tableSelection: Set<FolderItem.ID> = []
    @State private var results: [FolderItem]?
    /// The sort `results` is in (see `rebuiltWhenResorted`).
    @State private var resultsSort: SongSort?
    @State private var folderToRemove: LibraryModel.ResolvedFolder?

    var body: some View {
        LibraryContent {
            if search.isEmpty {
                roots
            } else if let results, results.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                FolderTable(
                    items: results ?? [], selection: $tableSelection, sort: $sort,
                    onOpen: { navigator.path = FolderPath.routes(to: $0.path, in: library.index) },
                    onPlay: { app.play($0, in: .folderSearch(search)) }
                )
                .rebuiltWhenResorted(resultsSort)
            }
        }
        .navigationTitle("Folders")
        .navigationSubtitle(Formatting.songCount(library.index.tracks.count))
        .searchable(text: $search, placement: .toolbar, prompt: "Search Folders")
        .toolbar {
            ToolbarItemGroup {
                Button("Add Folder…", systemImage: "plus") { FolderPicker.addFolder(to: library) }
                    .help("Add Folder…")
                    .accessibilityIdentifier("folders.addFolder")
                Button("Shuffle", systemImage: "shuffle") { app.shuffle(library.index.tracks.map(\.id), in: .songs) }
                    .help("Shuffle All")
                    .disabled(library.index.tracks.isEmpty)
            }
        }
        .derived($results, key: SearchKey(search: search, sort: sort, build: library.index.buildID), search: search, onUpdate: { [sort] _ in
            if resultsSort != sort { resultsSort = sort }
        }) {
            [index = library.index, search, sort] in
            FolderContent.searchItems(in: index, roots: index.rootFolders.map(\.path), sort: sort, search: search)
        }
        .onChange(of: search) { _, text in SearchMemory.set(text, for: "folders") }
        .alert(
            folderToRemove.map { LibraryText.removeFolderTitle($0.url.lastPathComponent) } ?? "",
            isPresented: Binding(get: { folderToRemove != nil }, set: { if !$0 { folderToRemove = nil } }),
            presenting: folderToRemove
        ) { folder in
            Button("Remove", role: .destructive) { Task { await library.removeFolder(folder) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(LibraryText.removeFolderMessage)
        }
    }

    nonisolated private struct SearchKey: Hashable, Sendable {
        let search: String
        let sort: SongSort
        let build: UUID
    }

    private var roots: some View {
        List(selection: $selection) {
            ForEach(library.folders) { folder in
                let path = folder.url.libraryPath
                RootFolderRow(folder: folder, trackCount: library.index.trackCount(inFolder: folder.url))
                    .tag(path)
                    .draggable(TrackDragPayload(trackIDs: library.index.folderTrackIDs(path, sort: sort)))
            }
        }
        .contextMenu(forSelectionType: String.self) { paths in
            if let path = paths.first, let folder = library.folders.first(where: { $0.url.libraryPath == path }) {
                FolderMenu(path: path, url: folder.url, undoManager: undoManager) { folderToRemove = folder }
                    .menuEnvironment(app)
            }
        } primaryAction: { paths in
            if let path = paths.first { navigator.path = [.folder(path: path)] }
        }
        .accessibilityIdentifier("folders.roots")
    }
}

/// A library folder at the Folders root: icon, display path, song count.
private struct RootFolderRow: View {
    let folder: LibraryModel.ResolvedFolder
    let trackCount: Int

    var body: some View {
        let isAvailable = folder.isAvailable
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(FolderPath.displayPath(folder.url)).lineLimit(1).truncationMode(.middle)
                Text(isAvailable ? Formatting.songCount(trackCount) : String(localized: "Not Connected"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: folder.url.path.hasPrefix("/Volumes/") ? "externaldrive" : "folder")
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .opacity(isAvailable ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }
}

/// A folder inside the library (pushed via `Route.folder`): sub-folders first, then songs.
struct FolderView: View {
    let path: String

    var body: some View {
        // Fresh state per folder: a navigation stack may reuse a destination's state when its path is replaced.
        FolderContentView(path: path).id(path)
    }
}

private struct FolderContentView: View {
    let path: String
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator
    @AppStorage("folders.sort") private var sort = SongSort.folders
    @State private var search: String
    @State private var items: [FolderItem]?
    /// The sort `items` is in (see `rebuiltWhenResorted`).
    @State private var itemsSort: SongSort?
    @State private var selection: Set<FolderItem.ID> = []
    @State private var scrollRequest: FolderItem.ID?
    @State private var pendingReveal: Track.ID?

    init(path: String) {
        self.path = path
        _search = State(initialValue: SearchMemory.query(for: Self.searchKey(path)))
    }

    /// Each folder keeps its own search for the session (M6).
    private static func searchKey(_ path: String) -> String { "folder:\(path)" }

    var body: some View {
        let index = library.index
        if let node = index.folder(at: path) {
            content(node)
                .navigationTitle(node.name)
                .navigationSubtitle(Formatting.songCount(node.recursiveTrackCount))
                .searchable(text: $search, placement: .toolbar, prompt: Text("Search in “\(node.name)”"))
                .toolbar {
                    ToolbarItemGroup {
                        // Everything below the folder in the visible sort (deep pass FD-3, NAV-5; T-L2).
                        Button("Play", systemImage: "play.fill") { app.play(index.folderTrackIDs(path, sort: sort), in: .folder(path: path)) }
                            .help("Play Folder")
                            .disabled(node.recursiveTrackCount == 0)
                            .accessibilityIdentifier("folder.play")
                        Button("Shuffle", systemImage: "shuffle") { app.shuffle(index.folderTrackIDs(path, sort: sort), in: .folder(path: path)) }
                            .help("Shuffle Folder")
                            .disabled(node.recursiveTrackCount == 0)
                    }
                }
                .toolbarTitleMenu {
                    Button("Folders") { navigator.path = [] }
                    ForEach(FolderPath.ancestors(of: path, in: index), id: \.path) { ancestor in
                        Button(ancestor.name) { navigator.path = FolderPath.routes(to: ancestor.path, in: index) }
                    }
                }
                .derived($items, key: ItemsKey(path: path, search: search, sort: sort, build: index.buildID), search: search, onUpdate: { [sort] _ in
                    if itemsSort != sort {
                        itemsSort = sort
                        scrollRequest = selection.first
                    }
                    revealIfNeeded()
                }) {
                    [index, path, sort, search] in FolderContent.items(in: index, path: path, sort: sort, search: search)
                }
                .onChange(of: search) { _, text in SearchMemory.set(text, for: Self.searchKey(path)) }
                .onChange(of: navigator.revealRequest, initial: true) { _, _ in revealIfNeeded() }
        } else {
            // The folder vanished (renamed, moved or deleted outside the app): go up to the nearest folder that's
            // still there, the Folders root at worst (deep pass FD-5). The message shows only until then.
            ContentUnavailableView("Folder Not Found", systemImage: "folder", description: Text("It’s no longer in your library."))
                .task(id: index.buildID) {
                    guard library.isLoaded else { return }
                    navigator.path = FolderPath.routesToNearestFolder(above: path, in: index)
                }
        }
    }

    nonisolated private struct ItemsKey: Hashable, Sendable {
        let path: String
        let search: String
        let sort: SongSort
        let build: UUID
    }

    @ViewBuilder
    private func content(_ node: FolderNode) -> some View {
        if node.recursiveTrackCount == 0 {
            ContentUnavailableView("No Songs in This Folder", systemImage: "folder")
        } else if let items, items.isEmpty, !search.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            FolderTable(
                // Until the off-main result arrives, show the unsearched contents right away (a folder's direct
                // contents are cheap): the table is never empty while it waits.
                items: items ?? (search.isEmpty ? FolderContent.items(in: library.index, path: path, sort: sort, search: "") : []),
                selection: $selection, sort: $sort, scrollRequest: scrollRequest,
                onOpen: { navigator.path = FolderPath.routes(to: $0.path, in: library.index) },
                onPlay: { request in
                    // A song double-clicked: everything below the folder (subfolders' songs first, as the folder's
                    // Play button queues it) from that song, in the folder's queue (deep pass FD-11/12; Q-D2).
                    // The song menu's Play and several selected songs keep their own rules (QM-15, SO-14).
                    if let whole = FolderContent.wholeFolder(for: request, in: library.index, path: path, sort: sort) {
                        app.play(whole.trackIDs, startingAt: whole.start, in: .folder(path: path), togglesIfCurrent: true)
                    } else {
                        app.play(request, in: .folder(path: path))
                    }
                }
            )
            .rebuiltWhenResorted(itemsSort)
        }
    }

    /// Show in Folders: selects the song once this folder's rows are loaded (clearing a search hiding it).
    private func revealIfNeeded() {
        guard let node = library.index.folder(at: path) else { return }
        if let id = RevealTracker.claim(navigator.revealRequest, if: { node.trackIDs.contains($0) }) {
            pendingReveal = id
            if items?.contains(where: { $0.id == .song(id) }) != true, !search.isEmpty { search = "" }
        }
        guard let id = pendingReveal, let items, items.contains(where: { $0.id == .song(id) }) else { return }
        pendingReveal = nil
        selection = [.song(id)]
        scrollRequest = .song(id)
    }
}

/// Folder path helpers for navigation.
enum FolderPath {
    /// The navigation routes from the root down to `path` (inclusive).
    static func routes(to path: String, in index: LibraryIndex) -> [Route] {
        (ancestors(of: path, in: index) + [index.folder(at: path)].compactMap { $0 }).map { .folder(path: $0.path) }
    }

    /// The routes to the deepest folder above `path` that's still in the library (`[]`: the Folders root), for a
    /// folder that has vanished. Walks the path itself, since a vanished folder has no node to ask.
    static func routesToNearestFolder(above path: String, in index: LibraryIndex) -> [Route] {
        var url = URL(fileURLWithPath: path)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if index.folder(at: url.libraryPath) != nil { return routes(to: url.libraryPath, in: index) }
        }
        return []
    }

    /// The folders above `path`, root first.
    static func ancestors(of path: String, in index: LibraryIndex) -> [FolderNode] {
        var chain: [FolderNode] = []
        var parent = index.folder(at: path)?.parentPath
        while let current = parent, let node = index.folder(at: current) {
            chain.append(node)
            parent = node.parentPath
        }
        return chain.reversed()
    }

    /// "~/Music" for folders in the user's home, otherwise the full path.
    /// The same text as Settings › Library shows for the folder (one helper: they used to differ, e.g. /private/tmp
    /// vs /tmp).
    static func displayPath(_ url: URL) -> String {
        FolderAccess.displayPath(url)
    }
}

extension FolderContent {
    /// A song double-clicked in a folder plays everything below the folder (subfolders' songs first, in the
    /// Folders sort, as the folder's Play button does) from that song (deep pass FD-11/12; Q-D2). `nil` for anything else: the song
    /// menu's Play (one song alone) and several selected songs keep their own queue rules.
    static func wholeFolder(
        for request: SongTablePlayRequest, in index: LibraryIndex, path: String, sort: SongSort = .folders
    ) -> (trackIDs: [Track.ID], start: Int?)? {
        guard request.togglesIfCurrent, !request.isSelection, request.rows.indices.contains(request.start) else { return nil }
        let all = index.folderTrackIDs(path, sort: sort)
        return (all, all.firstIndex(of: request.rows[request.start].track.id))
    }
}

extension LibraryIndex {
    /// Everything below the folder at `path`, in the Folders sort: each subfolder's songs first (depth-first), then
    /// the folder's own. What the folder's Play, Shuffle, menu, double-click and drags queue (deep pass FD-3/12).
    func folderTrackIDs(_ path: String, sort: SongSort) -> [Track.ID] {
        allTrackIDs(inFolder: path, sortedBy: sort.key, order: sort.order)
    }
}
