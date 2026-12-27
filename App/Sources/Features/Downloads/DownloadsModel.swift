import AppKit
import DownloadCore
import DownloadMetadata
import Observation
import PlayerCore
import SwiftUI

/// A folder downloads can be saved to: a library folder, the last used one, or one chosen in an open panel.
struct SaveFolder: Hashable, Identifiable {
    let url: URL
    /// Security-scoped bookmark (nil for folders the sandbox can reach without one, e.g. `~/Music` or test folders).
    let bookmark: Data?

    var id: String { url.libraryPath }
    var name: String { FileManager.default.displayName(atPath: url.path) }

    var destination: DownloadRequest.Destination {
        bookmark.map { .bookmark($0) } ?? .url(url)
    }
}

/// One row of the Downloads list (session only).
struct DownloadItem: Identifiable {
    let id: UUID
    var title: String
    var artist: String?
    var artwork: Data?
    var folderName: String
    var folderURL: URL
    var phase: DownloadPhase
    var request: DownloadRequest
    var savedURL: URL?
}

/// The downloads feature's façade for the UI: setup, info fetching, the queue and its rows, the save folder and the
/// downloader's updates. All engine work happens off the main actor.
@MainActor
@Observable
final class DownloadsModel {
    private(set) var items: [DownloadItem] = []
    private(set) var toolStatus: ToolStatus?
    private(set) var lastUpdateCheck: Date?
    private(set) var isUpdating = false
    /// The result of the last Check Now / Update Downloader, for Settings.
    private(set) var updateMessage: String?
    /// The folder last downloaded to, if it can still be reached (resolved at start and on change).
    private(set) var lastFolder: SaveFolder?
    var channel: UpdateChannel { didSet { defaults.set(channel.rawValue, forKey: Key.channel) } }
    var updatesAutomatically: Bool { didSet { defaults.set(updatesAutomatically, forKey: Key.autoUpdate) } }

    var hasSessionDownloads: Bool { !items.isEmpty }
    var activeCount: Int { items.count { !$0.phase.isFinished } }
    var failedCount: Int { items.count { if case .failed = $0.phase { true } else { false } } }

    @ObservationIgnored let engine: any DownloadEngine
    @ObservationIgnored let isFake: Bool
    @ObservationIgnored private let queue: DownloadQueue
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let library: LibraryModel
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored static let stagingRoot = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "SMPDownloads", directoryHint: .isDirectory)

    enum Key {
        static let lastFolderBookmark = "downloads.lastFolderBookmark"
        static let channel = "downloads.channel"
        static let autoUpdate = "downloads.updatesAutomatically"
        static let lastCheck = "downloads.lastUpdateCheck"
        /// Debug/QA only: install this yt-dlp version instead of the latest (the "outdated downloader" test).
        static let pinnedVersion = "downloads.debugPinnedVersion"
    }

    /// The yt-dlp version to install instead of the latest: Debug builds only (live tests and QA).
    private var pinnedVersion: String? {
        #if DEBUG
        defaults.string(forKey: Key.pinnedVersion)
        #else
        nil
        #endif
    }

    init(environment: LaunchEnvironment, defaults: UserDefaults, library: LibraryModel) {
        self.defaults = defaults
        self.library = library
        #if DEBUG
        // UI tests: 12 s songs, longer than the default "ignore songs shorter than" filter (10 s), so they show in the library.
        let fake: (any DownloadEngine)? = environment.fakeDownloader.map {
            FakeDownloadEngine(scenario: FakeDownloadEngine.Scenario(rawValue: $0) ?? .success, duration: 12)
        }
        #else
        let fake: (any DownloadEngine)? = nil
        #endif
        engine = fake ?? XPCDownloadEngine()
        isFake = fake != nil
        queue = DownloadQueue(pipeline: DownloadPipeline(engine: engine, stagingRoot: Self.stagingRoot, fetchArtwork: Self.fetchArtwork))
        channel = UpdateChannel(rawValue: defaults.string(forKey: Key.channel) ?? "") ?? .nightly
        updatesAutomatically = defaults.object(forKey: Key.autoUpdate) as? Bool ?? true
        lastUpdateCheck = defaults.object(forKey: Key.lastCheck) as? Date
    }

    /// Cleans up after a crash and starts following the queue. Doesn't touch the downloader service.
    func start() {
        guard eventsTask == nil else { return }
        lastFolder = resolveLastFolder()
        let root = Self.stagingRoot
        Task.detached(priority: .utility) { DownloadPipeline.sweepStaging(root) }
        let queue = self.queue
        eventsTask = Task { [weak self] in
            for await event in queue.events { self?.apply(event) }
        }
    }

    // MARK: Tools

    func refreshStatus() async {
        toolStatus = await engine.status()
    }

    /// First-use setup: downloads and verifies the components (`force`: set up again over damaged ones).
    func setUp(force: Bool = false, progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) {
        Log.downloads.notice("Setting up the downloader components (channel \(self.channel.rawValue, privacy: .public), force \(force, privacy: .public))")
        let status: ToolStatus
        do throws(DownloadError) {
            status = try await engine.install(channel: channel, version: pinnedVersion, force: force, progress: progress)
        } catch {
            Log.downloads.error("Setup failed: \(error.kind.rawValue, privacy: .public) \(error.details.note ?? "", privacy: .private)")
            throw error
        }
        Log.downloads.notice("Set up: yt-dlp \(status.downloaderVersion ?? "?", privacy: .public), \(status.runtimeName, privacy: .public) \(status.runtimeVersion ?? "?", privacy: .public)")
        toolStatus = status
        markChecked()
    }

    /// The feature was used (sheet opened, download started): check for a yt-dlp update if one is due.
    func featureUsed() {
        guard updatesAutomatically, !isUpdating, pinnedVersion == nil,
              UpdatePolicy.isCheckDue(lastCheck: lastUpdateCheck) else { return }
        Task {
            if toolStatus == nil { await refreshStatus() }
            guard toolStatus?.isInstalled == true, activeCount == 0 else { return }
            await update(install: true, quiet: true)
        }
    }

    /// Check Now (Settings), or Update Downloader (error recovery) with `install`.
    func update(install: Bool, quiet: Bool = false) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        do throws(DownloadError) {
            let check = try await engine.checkForUpdate(channel: channel, install: install)
            markChecked()
            if !quiet {
                updateMessage = check.didInstall
                    ? String(localized: "Updated to \(check.installedVersion ?? check.latestVersion).")
                    : check.isUpdateAvailable ? String(localized: "Version \(check.latestVersion) is available.")
                    : String(localized: "The downloader is up to date.")
            }
            await refreshStatus()
        } catch {
            Log.downloads.error("Update check failed: \(error.kind.rawValue, privacy: .public)")
            if !quiet { updateMessage = error.title }
        }
    }

    func removeComponents() async {
        do throws(DownloadError) {
            toolStatus = try await engine.removeTools()
        } catch {
            updateMessage = error.title
        }
    }

    private func markChecked() {
        lastUpdateCheck = .now
        defaults.set(lastUpdateCheck, forKey: Key.lastCheck)
    }

    // MARK: Info

    func fetchInfo(url: String, playlist: Bool) async throws(DownloadError) -> Data {
        try await engine.fetchInfo(jobID: "info-\(UUID().uuidString)", url: url, playlist: playlist)
    }

    /// Square artwork for the review step (first candidate that downloads).
    func artwork(for urls: [URL]) async -> Data? {
        for url in urls.prefix(4) {
            if let data = await Self.fetchArtwork(url), let square = await Task.detached(operation: { ArtworkCropper.squareJPEG(from: data) }).value {
                return square
            }
        }
        return nil
    }

    nonisolated static func fetchArtwork(_ url: URL) async -> Data? {
        guard url.scheme == "https" else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, data.count < 20_000_000 else {
                Log.downloads.info("Artwork not used (HTTP \(status, privacy: .public), \(data.count, privacy: .public) bytes)")
                return nil
            }
            return data
        } catch {
            Log.downloads.info("Artwork download failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// A library song already downloaded from this video (its comment holds the link).
    func existingTrack(videoID: String) -> Track? {
        library.tracksByID.values.first { YouTubeLink.videoID(inComment: $0.metadata.comment) == videoID }
    }

    // MARK: Queue

    func enqueue(_ request: DownloadRequest, title: String, artist: String?, artwork: Data?, folder: SaveFolder) {
        Log.downloads.info("Queued \(request.id, privacy: .public) (music: \(request.isMusicLink, privacy: .public), playlist item: \(request.infersItemTags, privacy: .public))")
        items.insert(DownloadItem(id: request.id, title: title, artist: artist, artwork: artwork, folderName: folder.name,
                                  folderURL: folder.url, phase: .queued, request: request), at: 0)
        remember(folder)
        featureUsed()
        let queue = self.queue
        Task { await queue.enqueue(request) }
    }

    func cancel(_ id: UUID) {
        let queue = self.queue
        Task { await queue.cancel(id) }
    }

    func retry(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].phase.isFinished else { return }
        var request = items[index].request
        if case .failed(let error) = items[index].phase, error.needsFreshInfo { request.infoJSON = nil }
        items[index].request = request
        items[index].phase = .queued
        items[index].savedURL = nil
        let queue = self.queue
        Task { await queue.enqueue(request) }
    }

    /// Update Downloader, then retry the item that needed it.
    func updateAndRetry(_ id: UUID) {
        Task {
            await update(install: true)
            retry(id)
        }
    }

    func clearFinished() {
        items.removeAll { $0.phase.isFinished }
    }

    /// At quit: cancel everything and give the running job a moment to stop (bounded by the caller's quit cap).
    func cancelAllForQuit() async {
        let queue = self.queue
        await queue.cancelAll()
        await Deadline.run(atMost: .seconds(1.5)) { await queue.waitUntilIdle() }
    }

    /// Removes hidden partial saves (`.<id>.smp-download`) a crash during saving left in the library folders or the
    /// last download folder. Call once the library folders are known.
    func sweepPartialSaves() {
        let folders = libraryFolders.map(\.url)
        let last = lastFolder
        Task.detached(priority: .utility) {
            DownloadPipeline.sweepPartialSaves(in: folders)
            if let last {
                let accessing = last.url.startAccessingSecurityScopedResource()
                DownloadPipeline.sweepPartialSaves(in: [last.url])
                if accessing { last.url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    private func apply(_ event: DownloadQueue.Event) {
        // Events for rows that were cleared meanwhile are ignored.
        guard let index = items.firstIndex(where: { $0.id == event.id }) else { return }
        items[index].phase = event.phase
        switch event.phase {
        case .done(let url):
            Log.downloads.info("Done \(event.id, privacy: .public): \(url.lastPathComponent, privacy: .private)")
            items[index].savedURL = url
            // A finished row can't be retried: free the video info and artwork it kept for that.
            items[index].request.infoJSON = nil
            items[index].request.artwork = nil
            if isInLibrary(url.deletingLastPathComponent()) { library.scan(paths: [url]) }
            announce(String(localized: "Downloaded “\(items[index].title)”"))
        case .failed(let error):
            Log.downloads.error("Failed \(event.id, privacy: .public): \(error.kind.rawValue, privacy: .public) (exit \(error.details.exitStatus.map(String.init) ?? "-", privacy: .public)) \(error.details.note ?? "", privacy: .private)")
            announce(String(localized: "Couldn’t download “\(items[index].title)”: \(error.title)"))
        default:
            break
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: Folders

    var libraryFolders: [SaveFolder] {
        library.folders.map { SaveFolder(url: $0.url, bookmark: $0.folder.bookmark) }
    }

    private func resolveLastFolder() -> SaveFolder? {
        guard let bookmark = defaults.data(forKey: Key.lastFolderBookmark) else { return nil }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &stale)
        } catch {
            Log.downloads.error("The last download folder can't be resolved: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        if stale { Log.downloads.notice("The last download folder's bookmark was stale; refreshed") }
        if stale, let fresh = makeBookmark(url) { defaults.set(fresh, forKey: Key.lastFolderBookmark) }
        return SaveFolder(url: url, bookmark: stale ? makeBookmark(url) ?? bookmark : bookmark)
    }

    /// The pre-selected Save To folder: the last used one, else the first library folder.
    var defaultFolder: SaveFolder? { lastFolder ?? libraryFolders.first }

    func isInLibrary(_ folder: URL) -> Bool {
        library.folders.contains { folder.libraryPath.isWithin(libraryPath: $0.url.libraryPath) }
    }

    /// A folder chosen in an open panel (access granted for this session), made persistent with a bookmark.
    func folder(fromPanel url: URL) -> SaveFolder {
        SaveFolder(url: url, bookmark: makeBookmark(url))
    }

    func remember(_ folder: SaveFolder) {
        if let bookmark = makeBookmark(folder.url) ?? folder.bookmark {
            defaults.set(bookmark, forKey: Key.lastFolderBookmark)
            lastFolder = SaveFolder(url: folder.url, bookmark: bookmark)
        }
    }

    func addToLibrary(_ folder: SaveFolder) {
        Task { await library.addFolder(folder.url) }
    }

    private func makeBookmark(_ url: URL) -> Data? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            Log.downloads.error("Couldn't bookmark \(url.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
