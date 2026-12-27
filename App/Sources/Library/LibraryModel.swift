import Foundation
import Observation
import PlayerCore

/// The music library as the app sees it: tracks loaded from the database, kept in sync with the music
/// folders by scanning and watching them.
@MainActor
@Observable
final class LibraryModel {
    /// All tracks (including missing ones), keyed by id.
    private(set) var tracksByID: [Track.ID: Track] = [:]
    /// Immutable, indexed snapshot (albums, artists, genres, folders, search keys) for the views.
    private(set) var index = LibraryIndex.empty
    /// Library folders as stored, with the URL usable in this session (bookmark resolved).
    private(set) var folders: [ResolvedFolder] = []
    private(set) var ignoredFolders: [URL] = []
    /// `true` while a scan runs.
    private(set) var isScanning = false
    /// Latest progress of the running scan, if reported yet.
    private(set) var scanProgress: ScanProgress?
    /// `false` until the first load from the database finished.
    private(set) var isLoaded = false
    private(set) var loadError: String?

    var missingTrackCount: Int { index.missingTrackCount }
    var hasFolders: Bool { !folders.isEmpty }

    /// Called after every change to the set of tracks.
    @ObservationIgnored var onTracksChanged: (([Track.ID: Track]) -> Void)?

    @ObservationIgnored private let database: AppDatabase
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let environment: LaunchEnvironment
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let access = FolderAccess()
    @ObservationIgnored private let scanner = LibraryScanner()
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pendingScan: PendingScan?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchTask: Task<Void, Never>?
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    /// Bumped whenever folders or exclusions change; a scan started before is discarded and redone.
    @ObservationIgnored private var foldersGeneration = 0
    /// Only the latest reload's result is applied (reloads can finish out of order).
    @ObservationIgnored private var reloadGeneration = 0

    struct ResolvedFolder: Identifiable, Hashable {
        let folder: LibraryFolder
        let url: URL
        var id: Int64 { folder.id }
        var isAvailable: Bool { FileManager.default.fileExists(atPath: url.path) }
    }

    private enum PendingScan {
        case full
        case paths(Set<URL>)
    }

    init(database: AppDatabase, settings: AppSettings, environment: LaunchEnvironment, defaults: UserDefaults) {
        self.database = database
        self.settings = settings
        self.environment = environment
        self.defaults = defaults
    }

    // MARK: Lifecycle

    /// Loads folders and the cached library (fast; no disk scanning).
    func prepare() async {
        await setUpDefaultFolderIfNeeded()
        await reloadFolders()
        await reloadTracks()
    }

    /// Starts watching the music folders and scans them for changes since the last launch.
    func startMonitoring() {
        startWatching()
        scan()
    }

    func reloadTracks() async {
        reloadGeneration += 1
        let generation = reloadGeneration
        do {
            // Tracks in excluded folders, and songs shorter than the minimum duration, are kept in the database
            // (so undoing either restores them with their playlists and loops) but are not visible.
            let minimum = TimeInterval(settings.minimumSongDuration)
            let tracks = try await database.fetchAllTracks().filter { track in
                !track.isExcluded && (track.duration <= 0 || track.duration >= minimum)
            }
            guard generation == reloadGeneration else { return } // a newer reload is in flight
            tracksByID = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
            loadError = nil
            rebuildIndex(tracks)
            onTracksChanged?(tracksByID)
        } catch {
            Log.library.error("Failed to load the library: \(error, privacy: .public)")
            loadError = error.localizedDescription
        }
        isLoaded = true
    }

    // MARK: Scanning

    /// Returns once no scan is running or queued (e.g. after the launch scan).
    func waitUntilIdle() async {
        while let task = scanTask { await task.value }
    }

    /// Scans all music folders, or only `paths` (e.g. reported by the folder watcher).
    /// Requests made while a scan runs are coalesced into one follow-up scan.
    func scan(paths: Set<URL>? = nil) {
        guard scanTask == nil else {
            pendingScan = Self.merge(pendingScan, with: paths)
            return
        }
        scanTask = Task { [weak self] in
            await self?.runScan(paths: paths)
            guard let self else { return }
            self.scanTask = nil
            if let pending = self.pendingScan {
                self.pendingScan = nil
                switch pending {
                case .full: self.scan()
                case .paths(let paths): self.scan(paths: paths)
                }
            }
        }
    }

    private func runScan(paths: Set<URL>?) async {
        let roots = folders.map(\.url)
        guard !roots.isEmpty else { return }
        let generation = foldersGeneration
        isScanning = true
        defer {
            isScanning = false
            scanProgress = nil
        }
        do {
            let request = ScanRequest(
                roots: roots,
                ignoredFolders: ignoredFolders,
                knownFiles: try await database.fetchFileStamps(),
                minimumDuration: TimeInterval(settings.minimumSongDuration),
                paths: paths.map { Array($0) }
            )
            let result = try await scanner.scan(request) { [weak self] progress in
                Task { @MainActor in
                    if self?.isScanning == true { self?.scanProgress = progress }
                }
            }
            guard result.hasChanges else { return }
            guard generation == foldersGeneration else {
                // Folders changed while scanning (removed/excluded/added): this result is stale.
                Log.library.info("Folders changed during the scan; discarding its result and scanning again")
                pendingScan = .full
                return
            }
            try await database.apply(result)
            await reloadTracks()
        } catch is CancellationError {
            return
        } catch {
            Log.library.error("Library scan failed: \(error, privacy: .public)")
        }
    }

    private static func merge(_ pending: PendingScan?, with paths: Set<URL>?) -> PendingScan {
        switch (pending, paths) {
        case (.full, _), (_, nil): .full
        case (.paths(let existing), .some(let new)): .paths(existing.union(new))
        case (nil, .some(let new)): .paths(new)
        }
    }

    private func startWatching() {
        watchTask?.cancel()
        watcher?.stop()
        let roots = folders.map(\.url)
        guard !roots.isEmpty else { return }
        let watcher = FolderWatcher(urls: roots)
        self.watcher = watcher
        watchTask = Task { [weak self] in
            for await changed in watcher.changes {
                self?.scan(paths: changed)
            }
        }
    }

    /// The "Ignore songs shorter than" setting changed: re-filter immediately, then scan for files that
    /// now qualify.
    func minimumDurationDidChange() {
        Task {
            await reloadTracks()
            scan()
        }
    }

    // MARK: Folders

    /// Adds a folder the user picked, then scans it.
    func addFolder(_ url: URL) async {
        let bookmark = access.makeBookmark(for: url)
        do {
            try await database.addLibraryFolder(url, bookmark: bookmark)
            Log.library.notice("Added library folder \(url.lastPathComponent, privacy: .public) (bookmark: \(bookmark != nil))")
            await logged("include \(url.lastPathComponent) again") { try await database.unignoreFolder(url) }
        } catch {
            Log.library.error("Couldn't add folder \(url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
            return
        }
        await reloadFolders()
        await reloadTracks() // songs that were hidden under this folder show again even if no file changed
        startWatching()
        scan()
    }

    /// Removes a folder (and its songs) from the library. Files stay on disk.
    func removeFolder(_ folder: ResolvedFolder) async {
        do {
            try await database.removeLibraryFolder(folder.id)
            Log.library.notice("Removed library folder \(folder.url.lastPathComponent, privacy: .public)")
        } catch {
            Log.library.error("Couldn't remove folder \(folder.url.lastPathComponent, privacy: .public): \(error, privacy: .public)")
        }
        access.stopAccessing(folder.url)
        await reloadFolders()
        await reloadTracks()
        startWatching()
    }

    /// Excludes a folder inside the library ("Exclude from Library"); its songs are removed.
    func exclude(_ url: URL) async {
        foldersGeneration += 1
        Log.library.notice("Excluding folder \(url.lastPathComponent, privacy: .public)")
        await logged("exclude \(url.lastPathComponent)") { try await database.ignoreFolder(url) }
        ignoredFolders = await logged("read excluded folders") { try await database.fetchIgnoredFolders() } ?? ignoredFolders
        await reloadTracks()
    }

    /// Includes a previously excluded folder again and rescans it.
    func include(_ url: URL) async {
        foldersGeneration += 1
        Log.library.notice("Including folder \(url.lastPathComponent, privacy: .public) again")
        await logged("include \(url.lastPathComponent)") { try await database.unignoreFolder(url) }
        ignoredFolders = await logged("read excluded folders") { try await database.fetchIgnoredFolders() } ?? ignoredFolders
        // Unhiding changes no file, so the scan below finds nothing new and wouldn't reload: show the
        // songs (with their playlists and loops) right away.
        await reloadTracks()
        scan(paths: [url])
    }

    // MARK: Files

    /// Moves files to the Trash and removes them from the library.
    /// - Returns: Error messages for files that couldn't be moved.
    @discardableResult
    func moveToTrash(_ ids: [Track.ID]) async -> [String] {
        var failures: [String] = []
        var trashed: [Track.ID] = []
        for id in ids {
            guard let track = tracksByID[id] else { continue }
            do {
                try FileManager.default.trashItem(at: track.url, resultingItemURL: nil)
                trashed.append(id)
            } catch {
                Log.library.error("Couldn't move \(track.url.lastPathComponent, privacy: .public) to the Trash: \(error, privacy: .public)")
                failures.append(String(localized: "Couldn’t move “\(track.displayTitle)” to the Trash. \(error.localizedDescription)"))
            }
        }
        Log.library.notice("Moved \(trashed.count) songs to the Trash, \(failures.count) failed")
        await logged("remove trashed songs from the library") { try await database.deleteTracks(trashed) }
        await reloadTracks()
        return failures
    }

    /// Removes missing songs from the library (Missing Files › Remove from Library).
    func removeMissingTracks() async {
        let missing = tracksByID.values.filter(\.isMissing).map(\.id)
        Log.library.notice("Removing \(missing.count) missing songs from the library")
        await logged("remove missing songs") { try await database.deleteTracks(missing) }
        await reloadTracks()
    }

    // MARK: Private

    private func rebuildIndex(_ tracks: [Track]) {
        let roots = folders.map(\.url)
        indexTask?.cancel()
        indexTask = Task { [weak self] in
            let started = ContinuousClock.now
            let index = await Task.detached(priority: .userInitiated) { LibraryIndex(tracks: tracks, roots: roots) }.value
            guard !Task.isCancelled else { return }
            Log.library.info("Built the library index (\(tracks.count) songs, \(index.albums.count) albums) in \(ContinuousClock.now - started, privacy: .public)")
            self?.index = index
        }
    }

    private func reloadFolders() async {
        foldersGeneration += 1
        if !environment.libraryFolderOverrides.isEmpty {
            folders = environment.libraryFolderOverrides.enumerated().map { index, url in
                ResolvedFolder(folder: LibraryFolder(id: Int64(-1 - index), url: url, bookmark: nil, dateAdded: .distantPast), url: url)
            }
        } else {
            let stored = await logged("read library folders") { try await database.fetchLibraryFolders() } ?? []
            var resolved: [ResolvedFolder] = []
            var seen: Set<String> = []
            for folder in stored {
                let (url, refreshed) = access.startAccessing(folder)
                if let refreshed {
                    await logged("save the refreshed bookmark of \(url.lastPathComponent)") { try await database.updateBookmark(refreshed, forFolder: folder.id) }
                }
                // Two bookmarks can resolve to the same folder (moved/renamed drive): keep one root.
                guard seen.insert(url.libraryPath).inserted else { continue }
                resolved.append(ResolvedFolder(folder: folder, url: url))
            }
            folders = resolved
        }
        ignoredFolders = await logged("read excluded folders") { try await database.fetchIgnoredFolders() } ?? []
    }

    /// On first launch, add ~/Music (readable via the Music entitlement), like Android scanning the device.
    private func setUpDefaultFolderIfNeeded() async {
        let key = "library.didSetUpDefaultFolder"
        guard environment.libraryFolderOverride == nil, !environment.isHostingUnitTests, !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        let music = FolderAccess.userMusicFolder
        let folders = await logged("read library folders") { try await database.fetchLibraryFolders() }
        guard folders?.isEmpty == true, FileManager.default.isReadableFile(atPath: music.path) else { return }
        await logged("add the Music folder") { try await database.addLibraryFolder(music, bookmark: nil) }
        Log.library.notice("First launch: added the Music folder to the library")
    }

    /// `try?` that logs: for database calls whose failure the UI doesn't report. Returns `nil` on failure.
    @discardableResult
    private func logged<T>(_ action: String, _ body: () async throws -> T) async -> T? {
        do {
            return try await body()
        } catch {
            Log.library.error("Couldn't \(action, privacy: .public): \(error, privacy: .public)")
            return nil
        }
    }
}
