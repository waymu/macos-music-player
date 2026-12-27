import PlayerCore
import SwiftUI

/// A row in a folder's table: a sub-folder or a song (UI spec B4.6).
nonisolated enum FolderItem: Identifiable, Hashable, Sendable {
    case folder(FolderNode)
    case song(SongTableRow)

    enum ID: Hashable, Sendable {
        case folder(String)
        case song(Track.ID)
    }

    var id: ID {
        switch self {
        case .folder(let node): .folder(node.path)
        case .song(let row): .song(row.track.id)
        }
    }

    var track: Track? {
        if case .song(let row) = self { row.track } else { nil }
    }

    // Header-click proxies (sorting uses the index, see `FolderContent`).
    var sortName: String {
        switch self {
        case .folder(let node): node.name
        case .song(let row): row.track.fileName
        }
    }
    var sortArtist: String { track?.artist ?? "" }
    var sortAlbum: String { track?.album ?? "" }
    var sortDuration: TimeInterval { track?.duration ?? 0 }
}

/// Builds a folder's rows: sub-folders first, then songs, each group sorted (UI spec B4.6); with a search,
/// matching folders and songs anywhere below it, flattened (B3).
nonisolated enum FolderContent {
    static func items(in index: LibraryIndex, path: String, sort: SongSort, search: String) -> [FolderItem] {
        guard let node = index.folder(at: path) else { return [] }
        let folders: [FolderNode]
        let trackIDs: [Track.ID]
        if SearchQuery(search).isEmpty {
            folders = index.subfolders(of: node)
            trackIDs = node.trackIDs
        } else {
            (folders, trackIDs) = index.searchFolder(SearchQuery(search), under: path)
        }
        let sortedFolders = index.sortedFolders(folders, by: sort.key, order: sort.order).map(FolderItem.folder)
        let songs = index.tracks(index.sortedTrackIDs(trackIDs, by: sort.key, order: sort.order))
        return sortedFolders + songs.map { .song(SongTableRow(track: $0)) }
    }

    /// Search results across several roots (the Folders root view).
    static func searchItems(in index: LibraryIndex, roots: [String], sort: SongSort, search: String) -> [FolderItem] {
        var folders: [FolderNode] = []
        var trackIDs: [Track.ID] = []
        for root in roots {
            let result = index.searchFolder(SearchQuery(search), under: root)
            folders += result.folders
            trackIDs += result.trackIDs
        }
        let songs = index.tracks(index.sortedTrackIDs(trackIDs, by: sort.key, order: sort.order))
        return index.sortedFolders(folders, by: sort.key, order: sort.order).map(FolderItem.folder) + songs.map { .song(SongTableRow(track: $0)) }
    }
}

/// The table inside a folder: sub-folders (double-click opens) then songs (double-click plays the
/// folder's songs from there).
struct FolderTable: View {
    let items: [FolderItem]
    @Binding var selection: Set<FolderItem.ID>
    @Binding var sort: SongSort
    var scrollRequest: FolderItem.ID?
    let onOpen: (FolderNode) -> Void
    let onPlay: (SongTablePlayRequest) -> Void

    // Read at the table level and passed into cells and menus (docs/TEAM.md).
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(\.undoManager) private var undoManager
    @State private var trashRequest: [Track.ID]?

    var body: some View {
        ScrollViewReader { proxy in
            table.onChange(of: scrollRequest, initial: true) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
        }
    }

    private var table: some View {
        let showsArtwork = settings.showsArtworkInLists
        let showsFileNames = settings.showsFileNames
        return Table(of: FolderItem.self, selection: $selection, sortOrder: sortOrder) {
            TableColumn("") { item in
                if let track = item.track { SongStatusCell(track: track, player: player) }
            }
            .width(22)
            TableColumn("Name", value: \.sortName) { item in
                switch item {
                case .folder(let node):
                    Label(node.name, systemImage: "folder").lineLimit(1)
                        .accessibilityLabel(node.name)
                case .song(let row):
                    SongTitleCell(track: row.track, showsArtwork: showsArtwork, showsFileName: showsFileNames, player: player, playlists: playlists)
                }
            }
            .width(min: 180, ideal: 320)
            TableColumn("Artist", value: \.sortArtist) { item in
                switch item {
                case .folder(let node): Text(Formatting.songCount(node.recursiveTrackCount)).foregroundStyle(.secondary)
                case .song(let row): SongCellText(text: Formatting.artistName(row.track.artist), track: row.track, player: player, secondary: row.track.artist == nil)
                }
            }
            .width(min: 100, ideal: 180)
            TableColumn("Album", value: \.sortAlbum) { item in
                if let track = item.track { SongCellText(text: track.album ?? "", track: track, player: player) }
            }
            .width(min: 100, ideal: 180)
            TableColumn("Time", value: \.sortDuration) { item in
                if case .song(let row) = item { SongCellText(text: row.time, track: row.track, player: player, secondary: true, monospaced: true) }
            }
            .width(56)
            .alignment(.trailing)
        } rows: {
            ForEach(items) { item in
                TableRow(item).draggable(dragPayload(for: item))
            }
        }
        .contextMenu(forSelectionType: FolderItem.ID.self) { ids in
            menu(for: ids).menuEnvironment(app, trash: TrashAction { trashRequest = $0 })
        } primaryAction: { ids in
            open(ids)
        }
        .onKeyPress(.delete, phases: .down) { press in
            let songs = songIDs(in: selection)
            guard press.modifiers.contains(.command), !songs.isEmpty else { return .ignored }
            trashRequest = songs
            return .handled
        }
        // ⌥↩ Play Next, ⇧⌥↩ Add to Queue on the selected songs (T-L8), instead of Return's open/play.
        .onKeyPress(.return, phases: .down) { press in
            let songs = songIDs(in: selection)
            guard press.modifiers.contains(.option), !songs.isEmpty else { return .ignored }
            if press.modifiers.contains(.shift) { app.addToQueue(songs) } else { app.playNext(songs) }
            return .handled
        }
        .trashConfirmation($trashRequest)
        .focusedValue(\.selectedSongs, selection.isEmpty ? nil : songIDs(in: selection))
        .accessibilityIdentifier("folders.table")
    }

    @ViewBuilder
    private func menu(for ids: Set<FolderItem.ID>) -> some View {
        let folders = items.compactMap { item -> FolderNode? in
            if case .folder(let node) = item, ids.contains(item.id) { node } else { nil }
        }
        if folders.isEmpty, !ids.isEmpty {
            SongContextMenu(trackIDs: songIDs(in: ids), context: .folders, onPlay: { playFromMenu(ids) })
        } else if folders.count == 1, ids.count == 1, let folder = folders.first {
            FolderMenu(path: folder.path, url: folder.url, undoManager: undoManager)
        } else if !ids.isEmpty {
            ContainerPlayItems(source: QueueSource(key: nil, name: String(localized: "Selected Folders"))) { trackIDs(for: ids) }
        }
    }

    /// Double-click / Return: opens a folder, or plays songs (one: the folder's songs from it; several:
    /// the selection).
    private func open(_ ids: Set<FolderItem.ID>) {
        if ids.count == 1, case .folder(let path)? = ids.first, let node = library.index.folder(at: path) {
            onOpen(node)
            return
        }
        let songs = items.compactMap { item -> SongTableRow? in if case .song(let row) = item { row } else { nil } }
        if let request = SongListLogic.playRequest(rows: songs, selected: Set(ids.compactMap { id in
            if case .song(let trackID) = id { trackID } else { nil }
        })) {
            onPlay(request)
        }
    }

    /// The song menu's Play: one song alone in the folder's queue, several in a queue of their own.
    private func playFromMenu(_ ids: Set<FolderItem.ID>) {
        let songs = items.compactMap { item -> SongTableRow? in if case .song(let row) = item { row } else { nil } }
        let selected = Set(ids.compactMap { id -> Track.ID? in if case .song(let trackID) = id { trackID } else { nil } })
        if let request = SongListLogic.menuPlayRequest(rows: songs, selected: selected) { onPlay(request) }
    }

    /// A song drags itself and its file; a folder drags its songs (resolved when the drag starts). A multi-row
    /// drag carries one payload per selected row.
    private func dragPayload(for item: FolderItem) -> TrackDragPayload {
        switch item {
        case .song(let row): TrackDragPayload(trackIDs: [row.track.id], fileURL: row.track.url)
        case .folder(let node): TrackDragPayload(trackIDs: library.index.folderTrackIDs(node.path, sort: sort))
        }
    }

    private func songIDs(in ids: Set<FolderItem.ID>) -> [Track.ID] {
        items.compactMap { item in ids.contains(item.id) ? item.track?.id : nil }
    }

    /// Songs and folders (expanded recursively) in table order.
    private func trackIDs(for ids: Set<FolderItem.ID>) -> [Track.ID] {
        let index = library.index
        return items.filter { ids.contains($0.id) }.flatMap { item -> [Track.ID] in
            switch item {
            case .folder(let node): index.folderTrackIDs(node.path, sort: sort)
            case .song(let row): [row.track.id]
            }
        }
    }

    private var sortOrder: Binding<[KeyPathComparator<FolderItem>]> {
        Binding {
            [Self.comparator(for: sort)]
        } set: { comparators in
            guard let first = comparators.first, let key = Self.sortKeyPaths.first(where: { $0.1 == first.keyPath })?.0 else { return }
            sort = SongSort(key, first.order)
        }
    }

    private static let sortKeyPaths: [(SongSortKey, PartialKeyPath<FolderItem>)] = [
        (.fileName, \.sortName), (.artist, \.sortArtist), (.album, \.sortAlbum), (.duration, \.sortDuration),
    ]

    private static func comparator(for sort: SongSort) -> KeyPathComparator<FolderItem> {
        switch sort.key {
        case .artist: KeyPathComparator(\.sortArtist, order: sort.order)
        case .album: KeyPathComparator(\.sortAlbum, order: sort.order)
        case .duration: KeyPathComparator(\.sortDuration, order: sort.order)
        default: KeyPathComparator(\.sortName, order: sort.order)
        }
    }
}
