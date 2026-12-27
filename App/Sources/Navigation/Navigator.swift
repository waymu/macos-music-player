import Foundation
import Observation
import PlayerCore

/// A top-level destination in the sidebar.
enum SidebarItem: Hashable, Codable, Sendable {
    case songs, artists, albums, genres, folders
    case playlist(Playlist.ID)
    /// This session's YouTube downloads (shown once there are any).
    case downloads

    static let libraryItems: [SidebarItem] = [.songs, .artists, .albums, .genres, .folders]
}

/// A pushed destination inside a sidebar section.
enum Route: Hashable, Codable, Sendable {
    /// Album detail; albums are identified by (album artist, name).
    case album(artist: String?, name: String)
    /// A folder inside the Folders section, by ``URL/libraryPath``.
    case folder(path: String)
}

enum GetInfoTab: Hashable, Sendable { case details, artwork, lyrics, file }

enum InspectorTab: String, Hashable, Codable, CaseIterable, Sendable {
    case nowPlaying, queue, lyrics, loops

    var title: String {
        switch self {
        case .nowPlaying: String(localized: "Now Playing")
        case .queue: String(localized: "Queue")
        case .lyrics: String(localized: "Lyrics")
        case .loops: String(localized: "Loops")
        }
    }

    /// The tab's symbol: the inspector's segments and the player bar's toggles.
    var symbol: String {
        switch self {
        case .nowPlaying: "play.circle"
        case .queue: "list.bullet"
        case .lyrics: "quote.bubble"
        case .loops: "point.forward.to.point.capsulepath"
        }
    }
}

/// Window navigation state: sidebar selection, pushed routes, inspector, and one-off requests.
@MainActor
@Observable
final class Navigator {
    var selection: SidebarItem? = .songs {
        didSet {
            guard oldValue != selection else { return }
            path = []
            if pendingPath?.item != selection { pendingPath = nil }
            if listSelection?.item != selection { listSelection = nil }
        }
    }
    var path: [Route] = []
    var isInspectorPresented = true
    var inspectorTab: InspectorTab = .queue

    /// Asks the visible list to select and scroll to a track (Go to Current Song, Show in Folders).
    private(set) var revealRequest: RevealRequest?
    /// The song whose Get Info sheet is shown.
    var infoTrackID: Track.ID?
    /// The tab Get Info opens on (e.g. Lyrics for "Edit Lyrics…").
    var infoTab: GetInfoTab = .details
    /// A newly created playlist that should start inline renaming in the sidebar.
    var renamingPlaylistID: Playlist.ID?
    var isMissingFilesPresented = false
    /// Controls › Sleep Timer › Custom… (the sheet is hosted by the player bar).
    var isSleepTimerSheetPresented = false
    /// Queue to rename (Rename Queue…; the sheet is hosted by the player bar).
    var queueToRename: QueueSummary?
    /// The Queue inspector shows all queues instead of the active queue's songs (docs/design/queues.md).
    var showsQueueList = false
    /// Download from YouTube… (menu, toolbar, ⌘V or a dropped link), optionally with a link to fill in.
    var downloadSheetRequest: DownloadSheetRequest?

    /// Opens the download sheet, unless it's already open (a second request would replace it and lose its state).
    func showDownloadSheet(prefill: String? = nil) {
        guard downloadSheetRequest == nil else { return }
        downloadSheetRequest = DownloadSheetRequest(prefill: prefill)
    }

    /// A path waiting for its section to be shown (see ``show(_:path:)``).
    struct PendingPath {
        let item: SidebarItem
        let path: [Route]
    }

    @ObservationIgnored private(set) var pendingPath: PendingPath?

    /// An artist or genre for the Artists or Genres list to select (Show in Library), taken once by that list.
    private(set) var listSelection: ListSelection?

    struct ListSelection: Equatable {
        let item: SidebarItem
        let name: String
    }

    struct RevealRequest: Equatable {
        let trackID: Track.ID
        let token = UUID()
    }

    /// Shows `item` with `path` pushed inside it. In another section, the path waits for ``applyPendingPath()``:
    /// when the sidebar selection changes, NavigationSplitView pops the detail stack to its root in an action after
    /// that update, so a path set together with the selection was sometimes popped right away.
    func show(_ item: SidebarItem, path: [Route] = []) {
        if item == selection {
            self.path = path
        } else {
            pendingPath = path.isEmpty ? nil : PendingPath(item: item, path: path)
            selection = item
        }
    }

    /// Shows the Artists or Genres section with `name` selected in its list.
    func show(_ item: SidebarItem, selecting name: String) {
        listSelection = ListSelection(item: item, name: name)
        show(item)
    }

    /// The name `item`'s list should select, once (see ``show(_:selecting:)``).
    func takeListSelection(for item: SidebarItem) -> String? {
        guard let request = listSelection, request.item == item else { return nil }
        listSelection = nil
        return request.name
    }

    /// Pushes the path ``show(_:path:)`` left for the selected section. MainWindow calls it one main-queue turn
    /// after the update that handled the selection change, when the split view's own pop is done.
    func applyPendingPath() {
        guard let pending = pendingPath else { return }
        pendingPath = nil
        if pending.item == selection { path = pending.path }
    }

    /// The part of `routes` that still resolves in `index`, for reopening where the user was (deep pass NAV-8,
    /// PER-7): an album or folder gone since, and everything pushed on top of it, is dropped.
    static func resolved(_ routes: [Route], in index: LibraryIndex) -> [Route] {
        var result: [Route] = []
        for route in routes {
            switch route {
            case .album(let artist, let name): guard index.album(Album.ID(artist: artist, name: name)) != nil else { return result }
            case .folder(let path): guard index.folder(at: path) != nil else { return result }
            }
            result.append(route)
        }
        return result
    }

    func reveal(_ trackID: Track.ID) {
        revealRequest = RevealRequest(trackID: trackID)
    }

    /// Opens the inspector on the list of queues.
    func showQueueList() {
        inspectorTab = .queue
        isInspectorPresented = true
        showsQueueList = true
    }

    func toggleInspector(_ tab: InspectorTab) {
        if isInspectorPresented, inspectorTab == tab {
            isInspectorPresented = false
        } else {
            inspectorTab = tab
            isInspectorPresented = true
        }
    }
}

/// A request to present the download sheet.
struct DownloadSheetRequest: Identifiable {
    let id = UUID()
    var prefill: String?
}
