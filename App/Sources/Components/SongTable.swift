import PlayerCore
import SwiftUI

/// Columns a ``SongTable`` can show. Date Added, Size and File Name start hidden (users can show them
/// from the header's context menu; the layout is saved per view).
struct SongColumns: OptionSet, Hashable {
    let rawValue: Int
    static let status = SongColumns(rawValue: 1 << 0)
    static let number = SongColumns(rawValue: 1 << 1)
    static let title = SongColumns(rawValue: 1 << 2)
    static let artist = SongColumns(rawValue: 1 << 3)
    static let album = SongColumns(rawValue: 1 << 4)
    static let time = SongColumns(rawValue: 1 << 5)
    static let dateAdded = SongColumns(rawValue: 1 << 6)
    static let size = SongColumns(rawValue: 1 << 7)
    static let fileName = SongColumns(rawValue: 1 << 8)

    /// Songs, genre detail.
    static let library: SongColumns = [.status, .title, .artist, .album, .time, .dateAdded, .size, .fileName]
    /// Playlists: position plus the library columns.
    static let playlist: SongColumns = library.union(.number)
}

/// The shared song list (UI spec B4.1): a native `Table` with multi-selection, header sorting, column
/// customization, the song context menu, double-click/Return to play, drag and drop.
struct SongTable: View {
    let rows: [SongTableRow]
    @Binding var selection: Set<SongTableRow.ID>
    /// `nil` disables header sorting (albums, playlists: their order is intrinsic).
    var sort: Binding<SongSort>?
    var columns: SongColumns
    /// Group rows into "Disc N" sections when they span several discs.
    var sectionsByDisc: Bool
    /// Row artwork, when the setting shows it. Album pages say no: every row would repeat the album's cover (#31).
    var showsRowArtwork: Bool
    /// Alternating row backgrounds. Detail pages say no, so a short list doesn't trail empty stripes (#20).
    var stripesRows: Bool
    var menuContext: SongMenuContext
    /// Double-click/Return: what to play. Pass `togglesIfCurrent` on to `AppModel.play`.
    var onPlay: (SongTablePlayRequest) -> Void
    /// ⌫ and "Remove from Playlist/Queue".
    var onDelete: ((Set<SongTableRow.ID>) -> Void)?
    /// Reordering by dragging rows within the table.
    var onMove: ((IndexSet, Int) -> Void)?
    /// Songs dropped onto the table from elsewhere, with the insertion row.
    var onInsert: (([Track.ID], Int) -> Void)?
    /// Scrolls the given row into view when it changes.
    var scrollRequest: ScrollRequest?

    // Read here, at the table level, and passed into cells and menus: content built for table rows can be
    // rendered where environment objects aren't available (docs/TEAM.md).
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @Environment(PlaylistsModel.self) private var playlists
    @Environment(\.requestTagEdit) private var requestTagEdit
    /// The column layout's key in the app's defaults store. Read and written directly, not through `@AppStorage`:
    /// each write would invalidate the table again, and a window resize changes the widths many times a second.
    private let columnsKey: String
    @State private var customization = TableColumnCustomization<SongTableRow>()
    @State private var hasLoadedColumns = false
    @State private var drag = DragSession()
    @State private var trashRequest: [Track.ID]?
    private let accessibilityID: String

    /// - Parameter viewID: Identifies the view for saving the column layout, e.g. `"songs"`; the table's
    ///   accessibility identifier is `"<viewID>.table"`.
    init(
        rows: [SongTableRow], selection: Binding<Set<SongTableRow.ID>>, sort: Binding<SongSort>? = nil,
        columns: SongColumns = .library, viewID: String, sectionsByDisc: Bool = false,
        showsRowArtwork: Bool = true, stripesRows: Bool = true,
        menuContext: SongMenuContext = .library, onPlay: @escaping (SongTablePlayRequest) -> Void,
        onDelete: ((Set<SongTableRow.ID>) -> Void)? = nil, onMove: ((IndexSet, Int) -> Void)? = nil,
        onInsert: (([Track.ID], Int) -> Void)? = nil, scrollRequest: ScrollRequest? = nil
    ) {
        self.rows = rows
        _selection = selection
        self.sort = sort
        self.columns = columns
        self.sectionsByDisc = sectionsByDisc
        self.showsRowArtwork = showsRowArtwork
        self.stripesRows = stripesRows
        self.menuContext = menuContext
        self.onPlay = onPlay
        self.onDelete = onDelete
        self.onMove = onMove
        self.onInsert = onInsert
        self.scrollRequest = scrollRequest
        columnsKey = "songTable.columns.\(viewID)"
        accessibilityID = "\(viewID).table"
    }

    var body: some View {
        ScrollViewReader { proxy in
            table
                .onChange(of: scrollRequest, initial: true) { _, request in
                    if let request { proxy.scrollTo(request.rowID, anchor: .center) }
                }
        }
    }

    private var table: some View {
        let showsArtwork = settings.showsArtworkInLists && showsRowArtwork
        let showsFileNames = settings.showsFileNames
        // The status (playing, broken) goes in the "#" cell when there is one, else in the title cell (#21, #30).
        let statusInNumber = columns.isSuperset(of: [.status, .number])
        return Table(of: SongTableRow.self, selection: $selection, sortOrder: sortOrder, columnCustomization: $customization) {
            if columns.contains(.number) {
                TableColumn("#") { row in
                    if statusInNumber {
                        SongNumberCell(number: row.number, track: row.track, player: player)
                    } else {
                        SongCellText(text: row.number.map(String.init) ?? "", track: row.track, player: player, secondary: true, monospaced: true)
                    }
                }
                .width(32)
                .alignment(.trailing)
                .customizationID("number")
            }
            if columns.contains(.title) {
                TableColumn("Title", value: \.sortTitle) { row in
                    SongTitleCell(
                        track: row.track, showsArtwork: showsArtwork, showsFileName: showsFileNames,
                        showsStatus: columns.contains(.status) && !statusInNumber, player: player, playlists: playlists
                    )
                }
                // Minimums small enough that the columns fit a narrow window and truncate with "…" (#28).
                .width(min: 120, ideal: 320)
                .disabledCustomizationBehavior(.visibility)
                .customizationID("title")
            }
            if columns.contains(.artist) {
                TableColumn("Artist", value: \.sortArtist) { row in ArtistCell(track: row.track, player: player) }
                    .width(min: 72, ideal: 180)
                    .customizationID("artist")
            }
            if columns.contains(.album) {
                TableColumn("Album", value: \.sortAlbum) { row in SongCellText(text: row.track.album ?? "", track: row.track, player: player) }
                    .width(min: 72, ideal: 180)
                    .customizationID("album")
            }
            if columns.contains(.time) {
                TableColumn("Time", value: \.sortDuration) { row in
                    SongCellText(text: row.time, track: row.track, player: player, secondary: true, monospaced: true)
                }
                .width(56)
                .alignment(.trailing)
                .customizationID("time")
            }
            if columns.contains(.dateAdded) {
                TableColumn("Date Added", value: \.sortDateAdded) { row in
                    SongCellText(text: row.track.dateAdded.formatted(date: .abbreviated, time: .omitted), track: row.track, player: player, secondary: true)
                }
                .width(110)
                .defaultVisibility(.hidden)
                .customizationID("dateAdded")
            }
            if columns.contains(.size) {
                TableColumn("Size", value: \.sortSize) { row in
                    SongCellText(text: Formatting.fileSize(row.track.stamp.size), track: row.track, player: player, secondary: true, monospaced: true)
                }
                .width(70)
                .alignment(.trailing)
                .defaultVisibility(.hidden)
                .customizationID("size")
            }
            if columns.contains(.fileName) {
                TableColumn("File Name", value: \.sortFileName) { row in SongCellText(text: row.track.fileName, track: row.track, player: player) }
                    .width(min: 120, ideal: 200)
                    .defaultVisibility(.hidden)
                    .customizationID("fileName")
            }
        } rows: {
            if sectionsByDisc, discSections.count > 1 {
                ForEach(discSections) { section in
                    Section(section.title) {
                        ForEach(section.rows) { row in TableRow(row).draggable(dragPayload(for: row)) }
                    }
                }
            } else if onInsert != nil || onMove != nil {
                ForEach(rows) { row in TableRow(row).draggable(dragPayload(for: row)) }
                    .dropDestination(for: TrackDragPayload.self) { offset, payloads in drop(payloads, at: offset) }
            } else {
                ForEach(rows) { row in TableRow(row).draggable(dragPayload(for: row)) }
            }
        }
        .contextMenu(forSelectionType: SongTableRow.ID.self) { ids in
            if !ids.isEmpty {
                SongContextMenu(
                    trackIDs: trackIDs(for: ids), context: menuContext,
                    onPlay: { if let request = SongListLogic.menuPlayRequest(rows: rows, selected: ids) { onPlay(request) } },
                    onRemove: onDelete.map { remove in { remove(ids) } }
                )
                    .menuEnvironment(app, trash: TrashAction { trashRequest = $0 }, tagEdit: requestTagEdit)
            }
        } primaryAction: { ids in
            if let request = SongListLogic.playRequest(rows: rows, selected: ids) { onPlay(request) }
        }
        // Only rows that are visible: a search may hide part of the selection.
        .onDeleteCommand(perform: onDelete.map { remove in { remove(selection.intersection(rows.map(\.id))) } })
        .onKeyPress(.delete, phases: .down) { press in
            guard press.modifiers.contains(.command), !selection.isEmpty else { return .ignored }
            trashRequest = trackIDs(for: selection)
            return .handled
        }
        // ⌥↩ Play Next, ⇧⌥↩ Add to Queue (Controls menu, T-L8). Handled here so Return's primary action (play the
        // selection) doesn't fire too.
        .onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.contains(.option), !selection.isEmpty else { return .ignored }
            let ids = trackIDs(for: selection.intersection(rows.map(\.id)))
            if press.modifiers.contains(.shift) { app.addToQueue(ids) } else { app.playNext(ids) }
            return .handled
        }
        .trashConfirmation($trashRequest)
        .focusedValue(\.selectedSongs, selection.isEmpty ? nil : trackIDs(for: selection))
        .alternatingRowBackgrounds(stripesRows ? .enabled : .disabled)
        .fixedRowHeight(settings.showsArtworkInLists ? 32 : 24) // the setting's height, also without row artwork
        .accessibilityIdentifier(accessibilityID)
        .onAppear(perform: loadColumns)
        // Saved once the layout settles (a new change restarts the wait), when the table goes away and when the app
        // quits: a 1.3 s window resize changed it 15 times (audit L2).
        .task(id: customization) {
            guard hasLoadedColumns, (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            saveColumns()
        }
        .onDisappear { if hasLoadedColumns { saveColumns() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            if hasLoadedColumns { saveColumns() }
        }
    }

    // MARK: Helpers

    private var discSections: [SongListLogic.DiscSection] { SongListLogic.discSections(rows) }

    /// Track ids of the given rows, in table order.
    private func trackIDs(for ids: Set<SongTableRow.ID>) -> [Track.ID] {
        rows.filter { ids.contains($0.id) }.map(\.track.id)
    }

    private func loadColumns() {
        guard !hasLoadedColumns else { return }
        if let data = app.defaults.data(forKey: columnsKey),
           let stored = try? JSONDecoder().decode(TableColumnCustomization<SongTableRow>.self, from: data) {
            customization = stored
        }
        hasLoadedColumns = true
    }

    private func saveColumns() {
        if let data = try? JSONEncoder().encode(customization) { app.defaults.set(data, forKey: columnsKey) }
    }

    /// Each row drags its own song and file (a multi-row drag carries one item per row, so Finder gets every
    /// file and in-app drops get every song once). Evaluated when the drag starts; remembers the dragged rows
    /// so a drop back onto this table is a move.
    private func dragPayload(for row: SongTableRow) -> TrackDragPayload {
        // A multi-row drag asks every dragged row for its payload at once: work out the dragged set once.
        if !drag.isSameDrag(containing: row.id, selection: selection) {
            let dragged = selection.contains(row.id) ? rows.filter { selection.contains($0.id) } : [row]
            drag.begin(rowIDs: Set(dragged.map(\.id)), trackIDs: dragged.map(\.track.id), selection: selection)
        }
        return TrackDragPayload(trackIDs: [row.track.id], fileURL: row.track.url)
    }

    private func drop(_ payloads: [TrackDragPayload], at offset: Int) {
        let trackIDs = payloads.flatMap(\.trackIDs)
        defer { drag.end() }
        if let onMove, drag.isRecent, SongListLogic.isMove(dropped: trackIDs, dragged: drag.trackIDs) {
            onMove(IndexSet(rows.indices.filter { drag.rowIDs.contains(rows[$0].id) }), offset)
        } else if !trackIDs.isEmpty {
            onInsert?(trackIDs, offset)
        }
    }

    private var sortOrder: Binding<[KeyPathComparator<SongTableRow>]> {
        guard let sort else { return .constant([]) }
        return Binding {
            [Self.comparator(for: sort.wrappedValue)]
        } set: { comparators in
            if let first = comparators.first, let key = Self.key(for: first) {
                sort.wrappedValue = SongSort(key, first.order)
            }
        }
    }

    private static let sortKeyPaths: [(SongSortKey, PartialKeyPath<SongTableRow>)] = [
        (.title, \.sortTitle), (.artist, \.sortArtist), (.album, \.sortAlbum), (.duration, \.sortDuration),
        (.dateAdded, \.sortDateAdded), (.size, \.sortSize), (.fileName, \.sortFileName),
    ]

    static func key(for comparator: KeyPathComparator<SongTableRow>) -> SongSortKey? {
        sortKeyPaths.first { $0.1 == comparator.keyPath }?.0
    }

    static func comparator(for sort: SongSort) -> KeyPathComparator<SongTableRow> {
        switch sort.key {
        case .title: KeyPathComparator(\.sortTitle, order: sort.order)
        case .artist: KeyPathComparator(\.sortArtist, order: sort.order)
        case .album: KeyPathComparator(\.sortAlbum, order: sort.order)
        case .duration: KeyPathComparator(\.sortDuration, order: sort.order)
        case .dateAdded: KeyPathComparator(\.sortDateAdded, order: sort.order)
        case .size: KeyPathComparator(\.sortSize, order: sort.order)
        case .fileName: KeyPathComparator(\.sortFileName, order: sort.order)
        }
    }
}

/// Asks a ``SongTable`` to scroll a row into view; a new request re-scrolls even to the same row.
struct ScrollRequest: Equatable {
    let rowID: SongTableRow.ID
    let token = UUID()
}

/// Artist column: "Unknown Artist" in secondary style when missing.
private struct ArtistCell: View {
    let track: Track
    let player: PlayerController

    var body: some View {
        SongCellText(text: Formatting.artistName(track.artist), track: track, player: player, secondary: track.artist == nil)
    }
}

/// Remembers which rows a drag from this table started with (without causing view updates), so a drop
/// back onto the same table can be told apart from songs dropped in from elsewhere.
@MainActor
private final class DragSession {
    private(set) var rowIDs: Set<SongTableRow.ID> = []
    private(set) var trackIDs: [Track.ID] = []
    private var selection: Set<SongTableRow.ID> = []
    private var startedAt = Date.distantPast

    func begin(rowIDs: Set<SongTableRow.ID>, trackIDs: [Track.ID], selection: Set<SongTableRow.ID>) {
        self.rowIDs = rowIDs
        self.trackIDs = trackIDs
        self.selection = selection
        startedAt = .now
    }

    /// The payload requests of one drag arrive together; a later drag starts a new session.
    func isSameDrag(containing rowID: SongTableRow.ID, selection: Set<SongTableRow.ID>) -> Bool {
        rowIDs.contains(rowID) && self.selection == selection && Date.now.timeIntervalSince(startedAt) < 1
    }

    /// A drag from this table that started recently (a stale one may have been dropped elsewhere).
    var isRecent: Bool { !rowIDs.isEmpty && Date.now.timeIntervalSince(startedAt) < 120 }

    func end() {
        rowIDs = []
        trackIDs = []
    }
}
