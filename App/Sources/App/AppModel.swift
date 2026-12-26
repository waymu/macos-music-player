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

    /// Where the current queue was started from, for "Go to Current Song".
    private(set) var queueSource: SidebarItem?

    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private var pendingOpenURLs: [URL] = []
    @ObservationIgnored private var started = false

    init(environment: LaunchEnvironment = .current) {
        self.environment = environment
        let defaults = environment.makeDefaults()
        self.defaults = defaults
        let database: AppDatabase
        do {
            database = environment.usesInMemoryDatabase ? try .inMemory() : try .open(at: AppDatabase.defaultURL())
        } catch {
            Log.database.fault("Couldn't open the library database, using a temporary one: \(error)")
            database = (try? .inMemory())!
        }
        self.database = database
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
        if !pendingOpenURLs.isEmpty {
            let urls = pendingOpenURLs
            pendingOpenURLs = []
            open(urls)
        }
    }

    /// Audio files opened from Finder ("Open With"). Held until the library has loaded on a cold launch.
    func open(_ urls: [URL]) {
        guard library.isLoaded else {
            pendingOpenURLs.append(contentsOf: urls)
            return
        }
        let paths = Set(urls.map(\.libraryPath))
        let ids = library.tracksByID.values.filter { paths.contains($0.url.libraryPath) }.map(\.id)
        if ids.isEmpty {
            Log.ui.info("Opened files are not in the library; add their folder to play them.")
        } else {
            play(ids)
        }
    }

    /// Saves playback state; call when the app terminates.
    func saveState() async {
        await player.saveState()
        await player.flushLoopsSave()
    }

    // MARK: Song actions

    func track(_ id: Track.ID) -> Track? { library.tracksByID[id] }

    /// Plays `trackIDs` as the new queue, starting at `index`.
    /// - Parameter togglesIfCurrent: Pass `true` only for activating a single row (double-click/Return):
    ///   if that row's song is already current, play/pause toggles instead (Android behavior). Play
    ///   buttons and menu items always start the new queue.
    func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil, from source: SidebarItem? = nil, togglesIfCurrent: Bool = false) {
        if togglesIfCurrent, let index, trackIDs.indices.contains(index), player.currentTrack?.id == trackIDs[index], player.hasCurrentItem {
            player.togglePlayPause()
            return
        }
        player.play(trackIDs, startingAt: index)
        queueSource = source ?? navigator.selection
    }

    func shuffle(_ trackIDs: [Track.ID], from source: SidebarItem? = nil) {
        player.shuffleAndPlay(trackIDs)
        queueSource = source ?? navigator.selection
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
        if let window = NSApp.mainWindow ?? NSApp.keyWindow {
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
        if let source = queueSource, isAvailable(source) {
            navigator.selection = source
        } else {
            navigator.selection = .songs
        }
        navigator.reveal(current.id)
    }

    private func isAvailable(_ item: SidebarItem) -> Bool {
        if case .playlist(let id) = item { return playlists.playlist(id) != nil }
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
