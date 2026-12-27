import Darwin
import DownloadCore
import DownloadService
import Foundation

/// The service's state: installed tools, running jobs, and the folders it owns.
actor ServiceEngine {
    static let shared = ServiceEngine()

    /// `~/Library/Application Support/dev.simplemusicplayer.mac.downloader`.
    static let supportFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appending(path: downloaderServiceName, directoryHint: .isDirectory)
    }()

    /// The service's own temporary folder (staging, downloads in progress, process records).
    static let temporaryFolder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: downloaderServiceName, directoryHint: .isDirectory)
    static var stagingFolder: URL { temporaryFolder.appending(path: "staging", directoryHint: .isDirectory) }

    let store = ToolStore(root: supportFolder.appending(path: "Tools", directoryHint: .isDirectory))
    private var jobs: [String: @Sendable () -> Void] = [:]
    private var cancelled: Set<String> = []
    /// The last queued tool operation (install, update, removal): they run one at a time, never interleaved.
    private var toolOperations: Task<Void, Never>?

    // MARK: Tools

    func status() -> ToolStatus {
        let runtimeVersion = store.executable(.runtime) == nil ? nil : store.currentVersion(.runtime)
        return ToolStatus(
            downloaderVersion: store.executable(.ytdlp) == nil ? nil : store.currentVersion(.ytdlp),
            runtimeName: PinnedRuntime.current.displayName,
            runtimeVersion: runtimeVersion,
            sizeBytes: store.size(),
            runtimeIsOutdated: runtimeVersion.map { $0 != PinnedRuntime.current.version } ?? false
        )
    }

    /// Installs yt-dlp (`version`, or the latest on `channel`) and the pinned runtime if missing, outdated or `force`d.
    /// Registered as job `jobID`, so it can be cancelled.
    func install(jobID: String, channel: UpdateChannel, version: String?, force: Bool,
                 progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) -> ToolStatus {
        try await runJob(jobID) { () async throws(DownloadError) -> ToolStatus in
            try await self.serializedToolOperation { () async throws(DownloadError) -> ToolStatus in
                try await self.performInstall(channel: channel, version: version, force: force, progress: progress)
            }
        }
    }

    private func performInstall(channel: UpdateChannel, version: String?, force: Bool,
                                progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) -> ToolStatus {
        let runtime = PinnedRuntime.current
        guard let runtimeAsset = runtime.assetForThisMac else { throw DownloadError(.setupFailed, details: .init(note: "No runtime for this Mac’s architecture")) }
        let needsRuntime = force || store.currentVersion(.runtime) != runtime.version || store.executable(.runtime) == nil
        let target = try await resolveVersion(channel: channel, requested: version)
        let needsDownloader = force || store.currentVersion(.ytdlp) != target || store.executable(.ytdlp) == nil
        let downloaderSize: Int64 = 38_000_000 // refined from Content-Length once the download starts
        let total = Totals(downloader: needsDownloader ? downloaderSize : 0, runtime: needsRuntime ? runtimeAsset.size : 0)
        if needsRuntime {
            try await installRuntime(runtime, asset: runtimeAsset) { bytes, _ in
                progress(total.progress(runtime: bytes))
            }
        }
        if needsDownloader {
            try await installDownloader(channel: channel, version: target) { bytes, expected in
                total.setDownloaderSize(expected)
                progress(total.progress(downloader: bytes))
            }
        }
        return status()
    }

    func checkForUpdate(channel: UpdateChannel, install: Bool) async throws(DownloadError) -> UpdateCheck {
        try await runJob("update-\(UUID().uuidString)") { () async throws(DownloadError) -> UpdateCheck in
            try await self.serializedToolOperation { () async throws(DownloadError) -> UpdateCheck in
                try await self.performUpdateCheck(channel: channel, install: install)
            }
        }
    }

    private func performUpdateCheck(channel: UpdateChannel, install: Bool) async throws(DownloadError) -> UpdateCheck {
        let latest = try await resolveVersion(channel: channel, requested: nil)
        var check = UpdateCheck(latestVersion: latest, installedVersion: store.currentVersion(.ytdlp), didInstall: false)
        guard install, store.executable(.ytdlp) != nil else { return check }
        // A newer app pins a newer runtime: bring it along with the update.
        if let asset = PinnedRuntime.current.assetForThisMac, store.currentVersion(.runtime) != PinnedRuntime.current.version || store.executable(.runtime) == nil {
            try await installRuntime(PinnedRuntime.current, asset: asset) { _, _ in }
            check.didInstall = true
        }
        if check.isUpdateAvailable {
            try await installDownloader(channel: channel, version: latest) { _, _ in }
            check.didInstall = true
            check.installedVersion = store.currentVersion(.ytdlp)
        }
        return check
    }

    func removeTools() async throws(DownloadError) -> ToolStatus {
        cancelAll()
        return try await serializedToolOperation { () async throws(DownloadError) -> ToolStatus in
            try await self.performRemoval()
        }
    }

    private func performRemoval() throws(DownloadError) -> ToolStatus {
        do {
            try store.removeAll()
            try? FileManager.default.removeItem(at: Self.supportFolder.appending(path: "Cache"))
        } catch {
            throw DownloadError(.unknown, title: String(localized: "Couldn’t Remove the Downloader Components"), details: .init(note: error.localizedDescription))
        }
        return status()
    }

    /// Runs tool operations one after another (an install never interleaves with an update or a removal).
    private func serializedToolOperation<T: Sendable>(_ operation: @escaping @Sendable () async throws(DownloadError) -> T) async throws(DownloadError) -> T {
        let previous = toolOperations
        let task = Task { () async -> Result<T, DownloadError> in
            await previous?.value
            if Task.isCancelled { return .failure(.cancelled) }
            do throws(DownloadError) { return .success(try await operation()) } catch { return .failure(error) }
        }
        toolOperations = Task { _ = await task.value }
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        return try result.get()
    }

    private func resolveVersion(channel: UpdateChannel, requested: String?) async throws(DownloadError) -> String {
        if let requested {
            guard ToolVersion(requested) != nil else { throw DownloadError(.setupFailed, details: .init(note: "Invalid version \(requested)")) }
            return requested
        }
        do {
            let url = try await Fetcher.resolveRedirect(channel.latestReleaseURL)
            guard let version = UpdateChannel.version(fromReleaseURL: url) else {
                throw DownloadError(.setupFailed, details: .init(url: url.absoluteString, note: "Unexpected release page"))
            }
            return version
        } catch let error as DownloadError {
            throw error
        } catch {
            throw DownloadError(.setupFailed, details: .init(url: channel.latestReleaseURL.absoluteString, note: error.localizedDescription))
        }
    }

    private func installDownloader(channel: UpdateChannel, version: String, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws(DownloadError) {
        guard let sumsURL = channel.assetURL(version: version, asset: "SHA2-256SUMS"),
              let binaryURL = channel.assetURL(version: version, asset: DownloaderTool.ytdlp.binaryName)
        else { throw DownloadError(.setupFailed) }
        let folder = Self.temporaryFolder.appending(path: "install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let sumsFile = try await Fetcher.download(sumsURL, into: folder) { _, _ in }
            let sums = SHA256Sums.parse(try String(contentsOf: sumsFile, encoding: .utf8))
            guard let expected = sums[DownloaderTool.ytdlp.binaryName] else {
                throw DownloadError(.setupFailed, details: .init(url: sumsURL.absoluteString, note: "No checksum listed for yt-dlp_macos"))
            }
            let binary = try await Fetcher.download(binaryURL, into: folder, progress: progress)
            try ToolStore.verify(binary, sha256: expected)
            log.notice("Installing yt-dlp \(version, privacy: .public) (\(channel.rawValue, privacy: .public))")
            try await store.install(.ytdlp, version: version, from: binary) { candidate in
                let output = try await Self.selfTest(candidate, arguments: ["--version"])
                guard output == version else { throw DownloadError(.setupFailed, details: .init(note: "Self-test printed “\(output)”, expected \(version)")) }
            }
        } catch {
            let mapped = Self.setupError(error, url: binaryURL)
            log.error("yt-dlp \(version, privacy: .public) not installed (\(mapped.kind.rawValue, privacy: .public)): \(mapped.details.note ?? "", privacy: .private)")
            throw mapped
        }
    }

    private func installRuntime(_ runtime: PinnedRuntime, asset: PinnedRuntime.Asset, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws(DownloadError) {
        let folder = Self.temporaryFolder.appending(path: "install-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            let file = try await Fetcher.download(asset.url, into: folder, progress: progress)
            try ToolStore.verify(file, sha256: asset.sha256) // pinned in the app
            log.notice("Installing \(runtime.displayName, privacy: .public) \(runtime.version, privacy: .public)")
            try await store.install(.runtime, version: runtime.version, from: file) { candidate in
                let output = try await Self.selfTest(candidate, arguments: ["-e", "print(6*7)"])
                guard output == "42" else { throw DownloadError(.setupFailed, details: .init(note: "Runtime self-test printed “\(output)”")) }
            }
        } catch {
            let mapped = Self.setupError(error, url: asset.url)
            log.error("Runtime not installed (\(mapped.kind.rawValue, privacy: .public)): \(mapped.details.note ?? "", privacy: .private)")
            throw mapped
        }
    }

    /// Runs a freshly downloaded tool and returns its trimmed stdout.
    static func selfTest(_ binary: URL, arguments: [String]) async throws -> String {
        let configuration = ProcessRunner.Configuration(
            executable: binary, arguments: arguments,
            environment: ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "TMPDIR": temporaryFolder.path, "LANG": "en_US.UTF-8"],
            timeout: .seconds(60), stdoutLimit: 4096
        )
        let result = try await ProcessRunner.run(configuration)
        guard result.succeeded else { throw DownloadError(.toolDamaged, details: .init(exitStatus: result.exitStatus, stderrTail: result.stderrText)) }
        return String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func setupError(_ error: any Error, url: URL) -> DownloadError {
        if let error = error as? DownloadError { return error }
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .cancelled }
        if case let ToolStore.StoreError.checksumMismatch(expected, actual) = error {
            return DownloadError(.setupFailed, detail: String(localized: "The downloaded file didn’t match its published checksum, so it wasn’t installed."),
                                 details: .init(url: url.absoluteString, note: "SHA-256 expected \(expected), got \(actual)"))
        }
        if case ToolStore.StoreError.selfTestFailed(let detail) = error {
            return DownloadError(.setupFailed, detail: String(localized: "The downloaded component didn’t start correctly, so it wasn’t installed."),
                                 details: .init(url: url.absoluteString, note: detail))
        }
        return DownloadError(.setupFailed, details: .init(url: url.absoluteString, note: error.localizedDescription))
    }

    // MARK: Jobs

    private func client() throws(DownloadError) -> YTDLPClient {
        guard let ytdlp = store.executable(.ytdlp), let runtime = store.executable(.runtime) else {
            throw DownloadError(.toolDamaged, details: .init(note: "The downloader components aren’t installed."))
        }
        let cache = Self.supportFolder.appending(path: "Cache/yt-dlp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: Self.temporaryFolder, withIntermediateDirectories: true)
        let invocation = YTDLPInvocation(ytdlp: ytdlp, runtime: runtime, cacheFolder: cache,
                                         home: URL(fileURLWithPath: NSHomeDirectory()), temporaryFolder: Self.temporaryFolder)
        return YTDLPClient(invocation: invocation, downloaderVersion: store.currentVersion(.ytdlp), runtimeVersion: "\(PinnedRuntime.current.displayName) \(store.currentVersion(.runtime) ?? "?")")
    }

    func fetchInfo(jobID: String, url: String, playlist: Bool) async throws(DownloadError) -> Data {
        guard YouTubeHosts.isPage(url) else {
            log.error("Refused a non-YouTube link")
            throw DownloadError(.invalidLink, details: .init(note: "The downloader only accepts YouTube links."))
        }
        let client = try client()
        return try await runJob(jobID) { () async throws(DownloadError) -> Data in
            try await client.fetchInfo(url: url, playlist: playlist)
        }
    }

    func download(jobID: String, infoJSON: Data, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws(DownloadError) -> (URL, URL) {
        guard YouTubeHosts.isYouTubeInfo(infoJSON) else {
            log.error("Refused video info that isn't a YouTube video with YouTube streams")
            throw DownloadError(.invalidLink, details: .init(note: "The downloader only downloads YouTube streams."))
        }
        let client = try client()
        let staging = Self.stagingFolder.appending(path: jobID.filter { $0.isLetter || $0.isNumber || $0 == "-" }, directoryHint: .isDirectory)
        do {
            let file = try await runJob(jobID) { () async throws(DownloadError) -> URL in
                try await client.download(infoJSON: infoJSON, staging: staging, url: nil, onProgress: progress)
            }
            return (file, staging)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    func cancel(jobID: String) {
        if let cancel = jobs[jobID] { cancel() } else { cancelled.insert(jobID) }
    }

    func cancelAll() {
        for cancel in jobs.values { cancel() }
    }

    /// Runs `work` as a job that ``cancel(jobID:)`` (or cancelling the caller) can end.
    private func runJob<T: Sendable>(_ jobID: String, _ work: @escaping @Sendable () async throws(DownloadError) -> T) async throws(DownloadError) -> T {
        if cancelled.remove(jobID) != nil { throw .cancelled }
        log.notice("Job \(jobID, privacy: .public) started")
        let task = Task { () async -> Result<T, DownloadError> in
            do throws(DownloadError) { return .success(try await work()) } catch { return .failure(error) }
        }
        jobs[jobID] = { task.cancel() }
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        jobs[jobID] = nil
        if cancelled.count > 100 { cancelled.removeAll() }
        switch result {
        case .success: log.notice("Job \(jobID, privacy: .public) finished")
        case .failure(let error): log.notice("Job \(jobID, privacy: .public) ended: \(error.kind.rawValue, privacy: .public)")
        }
        return try result.get()
    }

    // MARK: Lifecycle

    /// Deletes staging left by a crash and kills tool processes a crashed service left behind.
    nonisolated static func sweepLeftovers() {
        try? FileManager.default.removeItem(at: stagingFolder)
        // yt-dlp_macos (PyInstaller) unpacks itself into _MEI* folders in its TMPDIR and removes them when it exits;
        // a killed run leaves them (~40 MB each), as a killed install leaves install-*. Nothing runs yet at this point,
        // so they're all stale.
        let entries = (try? FileManager.default.contentsOfDirectory(at: temporaryFolder, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent.hasPrefix("_MEI") || entry.lastPathComponent.hasPrefix("install-") {
            try? FileManager.default.removeItem(at: entry)
        }
        let toolsRoot = supportFolder.appending(path: "Tools").path
        for pid in RunningTools.pids(under: toolsRoot) { kill(-pid, SIGKILL); kill(pid, SIGKILL) }
    }

    /// On SIGTERM (the app quit, launchd stops us), end every tool process group before exiting.
    nonisolated static func installTerminationHandler() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        source.setEventHandler {
            let toolsRoot = supportFolder.appending(path: "Tools").path
            for pid in RunningTools.pids(under: toolsRoot) { kill(-pid, SIGTERM) }
            // Up to 2 s for them to exit cleanly (PyInstaller removes its _MEI* folder on the way out).
            let deadline = Date.now + 2
            while Date.now < deadline, !RunningTools.pids(under: toolsRoot).isEmpty {
                Thread.sleep(forTimeInterval: 0.1) // blocking-ok: SIGTERM handler on a GCD queue, right before exit
            }
            for pid in RunningTools.pids(under: toolsRoot) { kill(-pid, SIGKILL); kill(pid, SIGKILL) }
            exit(0)
        }
        source.resume()
        terminationSource = source
    }

    nonisolated(unsafe) private static var terminationSource: (any DispatchSourceSignal)?
}

/// Install progress across the two downloads.
private final class Totals: @unchecked Sendable {
    // Safe: only touched under `lock`.
    private let lock = NSLock()
    private var downloaderTotal: Int64
    private let runtimeTotal: Int64
    private var runtimeDone: Int64 = 0

    init(downloader: Int64, runtime: Int64) {
        downloaderTotal = downloader
        runtimeTotal = runtime
    }

    func setDownloaderSize(_ size: Int64) {
        guard size > 0 else { return }
        lock.withLock { downloaderTotal = size }
    }

    func progress(runtime bytes: Int64) -> InstallProgress {
        lock.withLock {
            runtimeDone = bytes
            return InstallProgress(completedBytes: bytes, totalBytes: downloaderTotal + runtimeTotal)
        }
    }

    func progress(downloader bytes: Int64) -> InstallProgress {
        lock.withLock { InstallProgress(completedBytes: runtimeTotal + bytes, totalBytes: downloaderTotal + runtimeTotal) }
    }
}
