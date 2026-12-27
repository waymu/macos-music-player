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
    case queue, lyrics, loops
}

/// Window navigation state: sidebar selection, pushed routes, inspector, and one-off requests.
@MainActor
@Observable
final class Navigator {
    var selection: SidebarItem? = .songs {
        didSet { if oldValue != selection { path = [] } }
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

    struct RevealRequest: Equatable {
        let trackID: Track.ID
        let token = UUID()
    }

    func show(_ item: SidebarItem, path: [Route] = []) {
        selection = item
        self.path = path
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
