import AppKit
import Foundation
import Observation
import PlayerCore

/// Composition root: owns the database, library, player and UI state, and implements app-wide actions
/// on songs (play, queue, playlists, Finder, Trash, navigation).
@MainActor
@Observable
final class AppModel {
    let database: AppDatabase
    let settings: AppSettings
    let library: LibraryModel
    let playlists: PlaylistsModel
    let player: PlayerController
    let sleepTimer: SleepTimer
    let navigator = Navigator()
    let textInput = TextInputMonitor()
    @ObservationIgnored let artwork: ArtworkProvider
    /// How the app was launched (tests and demos use throwaway state).
    @ObservationIgnored let environment: LaunchEnvironment
    /// The defaults store for settings and UI state (a throwaway suite in test/demo runs).
    @ObservationIgnored let defaults: UserDefaults

    /// Set when the library database couldn't be opened and was moved aside (shown once after launch).
    var databaseRecoveryNote: String?

    /// Opens the library database. A damaged file is renamed (kept for recovery) and a fresh one created.
    private static func openDatabase(_ environment: LaunchEnvironment) -> (AppDatabase, String?) {
        do {
            if environment.usesInMemoryDatabase { return (try .inMemory(), nil) }
            if let scratch = try environment.scratchDatabaseURL() {
                try FileManager.default.createDirectory(at: scratch.deletingLastPathComponent(), withIntermediateDirectories: true)
                if environment.resetsScratchState {
                    for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: scratch.path + suffix) }
                }
                return (try .open(at: scratch), nil)
            }
            return (try .open(at: AppDatabase.defaultURL()), nil)
        } catch {
            Log.database.fault("Couldn't open the library database: \(error)")
        }
        do {
            let url = try AppDatabase.defaultURL()
            let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "-")
            let damaged = url.deletingLastPathComponent().appending(path: "Library (damaged \(stamp)).sqlite")
            try? FileManager.default.moveItem(at: url, to: damaged)
            for suffix in ["-wal", "-shm"] {
                try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + suffix))
            }
            let fresh = try AppDatabase.open(at: url)
            return (fresh, String(localized: "Your library database couldn’t be opened, so a new one was created. The old file was kept as “\(damaged.lastPathComponent)”. Your music files weren’t changed."))
        } catch {
            Log.database.fault("Couldn't create a new library database: \(error)")
            // Last resort: run without persistence rather than crash.
            // swiftlint:disable:next force_try
            return (try! AppDatabase.inMemory(), String(localized: "Your library couldn’t be saved to disk in this session."))
        }
    }

    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private var playlistBackup: PlaylistBackupService?
    @ObservationIgnored private var pendingOpenURLs: [URL] = []
    @ObservationIgnored private var started = false

    init(environment: LaunchEnvironment = .current) {
        self.environment = environment
        HangWatchdog.start(thresholdMilliseconds: environment.hangWatchdogMilliseconds)
        let defaults = environment.makeDefaults()
        self.defaults = defaults
        let (database, recoveryNote) = Self.openDatabase(environment)
        self.database = database
        databaseRecoveryNote = recoveryNote
        settings = AppSettings(defaults: defaults)
        library = LibraryModel(database: database, settings: settings, environment: environment, defaults: defaults)
        playlists = PlaylistsModel(database: database)
        player = PlayerController(output: AudioEngine(), database: database, state: PlayerStateStore(defaults: defaults))
        sleepTimer = SleepTimer(player: player, defaults: defaults)
        artwork = .shared
    }

    /// Loads everything and starts background work. Safe to call more than once.
    func start() async {
        guard !started else { return }
        started = true
        textInput.start()
        playlists.start()
        library.onTracksChanged = { [weak self] tracks in self?.player.setLibrary(tracks) }
        observeSettings()
        await library.prepare()
        await player.restore(library: library.tracksByID)
        nowPlaying = NowPlayingService(player: player, artwork: artwork)
        library.startMonitoring()
        startPlaylistBackup()
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs = []
            open(urls)
        }
    }

    /// Playlist backup files next to the library database (not for in-memory test runs).
    private func startPlaylistBackup() {
        guard !environment.usesInMemoryDatabase,
              let databaseURL = (try? environment.scratchDatabaseURL()) ?? (try? AppDatabase.defaultURL())
        else { return }
        // "Playlists" next to Library.sqlite; scratch databases (test runs) get their own folder.
        let name = databaseURL.deletingPathExtension().lastPathComponent
        let folder = databaseURL.deletingLastPathComponent().appending(path: name == "Library" ? "Playlists" : "\(name) Playlists")
        let backup = PlaylistBackup(folder: folder, database: database)
        playlistBackup = PlaylistBackupService(backup: backup, playlists: playlists, library: library)
        playlistBackup?.start()
    }

    /// Audio files opened from Finder ("Open With"). Held until the library has loaded on a cold launch.
    func open(_ urls: [URL]) {
        guard library.isLoaded else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        // Finder's order; the songs play next, so the queue the user built is kept (it used to be replaced).
        let idsByPath = Dictionary(library.tracksByID.values.map { ($0.url.libraryPath, $0.id) }, uniquingKeysWith: { first, _ in first })
        let ids = urls.compactMap { idsByPath[$0.libraryPath] }
        if !ids.isEmpty {
            player.insertAndPlay(ids)
        } else if let url = urls.first {
            playFromFinder(url)
        }
    }

    /// A file that isn't in the library plays on its own, leaving every queue as it was (parity M-9,
    /// docs/design/open-with.md). The player bar offers to add its folder.
    private func playFromFinder(_ url: URL) {
        Task {
            let metadata = (try? await MetadataReader().read(url)) ?? TrackMetadata(duration: 0)
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let stamp = FileStamp(size: Int64(values?.fileSize ?? 0), modifiedAt: values?.contentModificationDate ?? .now)
            player.playTransient(Track(id: -1, url: url, metadata: metadata, stamp: stamp, dateAdded: .now, dateModified: .now))
        }
    }

    /// "Add Folder to Library…" for the file playing from Finder: a folder picker opened on its folder.
    func addFolder(containing url: URL) {
        let folder = url.deletingLastPathComponent()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.prompt = String(localized: "Add Folder")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await library.addFolder(url) }
    }

    /// Saves playback state; call when the app terminates.
    func saveState() async {
        await player.saveState()
        await player.flushLoopsSave()
    }

    // MARK: Song actions

    func track(_ id: Track.ID) -> Track? { library.tracksByID[id] }

    /// Plays a list in its queue (docs/design/queues.md): the list's queue is created the first time and
    /// reused after that.
    /// - Parameter togglesIfCurrent: Pass `true` only for activating a single row (double-click/Return): if
    ///   that row's song is the current song of the list's queue, play/pause toggles instead (Android
    ///   behavior). Play buttons and menu items always play.
    func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil, in source: QueueSource, togglesIfCurrent: Bool = false) {
        if togglesIfCurrent, let index, trackIDs.indices.contains(index), player.hasCurrentItem,
           player.currentTrack?.id == trackIDs[index], player.activeQueue?.source == source.key {
            player.togglePlayPause()
            return
        }
        Task { await player.play(trackIDs, startingAt: index, in: source) }
    }

    /// A song table's double-click / Return: the list from that row, or only the selected rows, which get a
    /// queue of their own.
    func play(_ request: SongTablePlayRequest, in source: QueueSource) {
        let queue = request.isSelection ? QueueSource.selection(of: source, count: request.rows.count) : source
        play(request.trackIDs, startingAt: request.start, in: queue, togglesIfCurrent: request.togglesIfCurrent)
    }

    func shuffle(_ trackIDs: [Track.ID], in source: QueueSource) {
        Task { await player.play(trackIDs, in: source, shuffled: true) }
    }

    /// Save as Playlist… for any queue: its songs in play order.
    func saveQueueAsPlaylist(_ id: QueueSummary.ID) async {
        let trackIDs: [Track.ID]
        if id == player.activeQueueID {
            trackIDs = player.queue.activeItems.map(\.trackID)
        } else {
            guard let snapshot = try? await database.loadQueueSnapshot(id) else { return }
            trackIDs = (snapshot.state.isShuffled ? snapshot.queue.shuffledItems : snapshot.queue.items).map(\.trackID)
        }
        await newPlaylist(with: trackIDs)
    }

    func playNext(_ trackIDs: [Track.ID]) { player.playNext(trackIDs) }

    func addToQueue(_ trackIDs: [Track.ID]) { player.addToQueue(trackIDs) }

    /// Adds songs to a playlist, first warning about songs already in it (when that setting is on).
    func addToPlaylist(_ trackIDs: [Track.ID], playlist: Playlist.ID) async {
        var toAdd = trackIDs
        if settings.warnsAboutDuplicates {
            let existing = Set(await playlists.entries(of: playlist).map(\.trackID))
            let duplicates = trackIDs.filter(existing.contains)
            if !duplicates.isEmpty {
                switch await confirmDuplicates(duplicates, total: trackIDs.count, playlist: playlist) {
                case .addAnyway: break
                case .skipDuplicates: toAdd = trackIDs.filter { !existing.contains($0) }
                case .cancel: return
                }
            }
        }
        await playlists.add(toAdd, to: playlist, atStart: settings.addsSongsToPlaylistStart)
    }

    private enum DuplicateChoice { case addAnyway, skipDuplicates, cancel }

    /// "Some songs are already in “Chill”." (docs/research/android-ui.md B14)
    /// Shown as a window-modal sheet (not `runModal`), because this can be reached from a drop while
    /// AppKit is still finishing the drag session.
    private func confirmDuplicates(_ duplicates: [Track.ID], total: Int, playlist: Playlist.ID) async -> DuplicateChoice {
        let alert = NSAlert()
        let name = playlists.playlist(playlist)?.name ?? ""
        alert.messageText = duplicates.count == 1 && total == 1
            ? String(localized: "This song is already in “\(name)”.")
            : String(localized: "Some songs are already in “\(name)”.")
        let titles = duplicates.prefix(5).compactMap { track($0)?.displayTitle }
        var text = titles.joined(separator: "\n")
        if duplicates.count > 5 { text += "\n" + String(localized: "and \(duplicates.count - 5) more") }
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Add Anyway"))
        let canSkip = duplicates.count < total
        if canSkip { alert.addButton(withTitle: String(localized: "Skip Duplicates")) }
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Don’t warn me again")
        let response: NSApplication.ModalResponse
        let libraryWindow = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true && $0.isVisible }
        if let window = libraryWindow ?? NSApp.mainWindow {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        if alert.suppressionButton?.state == .on { settings.warnsAboutDuplicates = false }
        switch response {
        case .alertFirstButtonReturn: return .addAnyway
        case .alertSecondButtonReturn: return canSkip ? .skipDuplicates : .cancel
        default: return .cancel
        }
    }

    /// Creates "Untitled Playlist" (optionally with songs), selects it and starts renaming.
    func newPlaylist(with trackIDs: [Track.ID] = []) async {
        guard let id = await playlists.create(trackIDs: trackIDs) else { return }
        navigator.show(.playlist(id))
        navigator.renamingPlaylistID = id
    }

    func showInFinder(_ trackIDs: [Track.ID]) {
        let urls = trackIDs.compactMap { track($0)?.url }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Opens the song's folder in the Folders section and selects it.
    func showInFolders(_ trackID: Track.ID) {
        guard let track = track(trackID) else { return }
        let chain = library.index.folderChain(for: track).map { Route.folder(path: $0.libraryPath) }
        navigator.show(.folders, path: chain)
        navigator.reveal(trackID)
    }

    func getInfo(_ trackID: Track.ID, tab: GetInfoTab = .details) {
        navigator.infoTab = tab
        navigator.infoTrackID = trackID
    }

    /// Selects the view the queue was started from and reveals the current song (⌘L).
    func goToCurrentSong() {
        guard let current = player.currentTrack else { return }
        if !showInLibrary(player.activeQueue) { navigator.show(.songs) }
        navigator.reveal(current.id)
    }

    /// Shows the list a queue was started from (album, folder, playlist, …). Returns `false` when it has none
    /// or the list is gone.
    @discardableResult
    func showInLibrary(_ queue: QueueSummary?) -> Bool {
        guard let destination = QueueSource.destination(forKey: queue?.source) else { return false }
        if case .playlist(let id) = destination.item, playlists.playlist(id) == nil { return false }
        navigator.show(destination.item, path: destination.path)
        return true
    }

    /// Keeps engine-related settings in sync.
    private func observeSettings() {
        withObservationTracking {
            player.pausesWhenHeadphonesDisconnect = settings.pausesWhenHeadphonesDisconnect
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeSettings() }
        }
    }
}
