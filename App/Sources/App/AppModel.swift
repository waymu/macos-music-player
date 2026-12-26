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

    /// Where the current queue was started from, for "Go to Current Song".
    private(set) var queueSource: SidebarItem?

    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private var started = false

    init(environment: LaunchEnvironment = .current) {
        let defaults = environment.makeDefaults()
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
        artwork = ArtworkProvider()
    }

    /// Loads everything and starts background work. Safe to call more than once.
    func start() async {
        guard !started else { return }
        started = true
        textInput.start()
        playlists.start()
        library.onTracksChanged = { [weak self] tracks in self?.player.setLibrary(tracks) }
        observeSettings()
        await library.reloadTracks()
        await player.restore(library: library.tracksByID)
        nowPlaying = NowPlayingService(player: player, artwork: artwork)
        await library.start()
    }

    /// Saves playback state; call when the app terminates.
    func saveState() async {
        await player.saveState()
        await player.flushLoopsSave()
    }

    // MARK: Song actions

    func track(_ id: Track.ID) -> Track? { library.tracksByID[id] }

    /// Plays `trackIDs` as the new queue, starting at `index` (or toggles play/pause if that song is
    /// already current, as in the Android app).
    func play(_ trackIDs: [Track.ID], startingAt index: Int? = nil, from source: SidebarItem? = nil) {
        if let index, trackIDs.indices.contains(index), player.currentTrack?.id == trackIDs[index], player.hasCurrentItem {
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

    func addToPlaylist(_ trackIDs: [Track.ID], playlist: Playlist.ID) async {
        await playlists.add(trackIDs, to: playlist, atStart: settings.addsSongsToPlaylistStart)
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

    func getInfo(_ trackID: Track.ID) {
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
