import Foundation

/// The downloader XPC service's interface (architecture B, docs/design/youtube-download.md §2). Payloads are JSON
/// (`Codable` types below) so the Objective-C protocol stays simple; the finished audio comes back as a `FileHandle`.
@objc public protocol DownloaderServiceProtocol {
    /// ``ToolStatus``.
    func status(reply: @escaping @Sendable (Data) -> Void)
    /// Downloads and verifies yt-dlp (latest on `channel`, or `version`) and the pinned runtime; `force` reinstalls
    /// what's there. Progress goes to the client as ``InstallProgress`` under `jobID`; ``cancel(jobID:)`` stops it.
    /// Installs, updates and removals run one at a time. Replies ``EngineReply`` of ``ToolStatus``.
    func install(jobID: String, channel: String, version: String?, force: Bool, reply: @escaping @Sendable (Data) -> Void)
    /// Looks up the latest yt-dlp on `channel`; installs it when `install` and it's newer. ``EngineReply`` of ``UpdateCheck``.
    func checkForUpdate(channel: String, install: Bool, reply: @escaping @Sendable (Data) -> Void)
    /// Deletes every installed component. ``EngineReply`` of ``ToolStatus``.
    func removeTools(reply: @escaping @Sendable (Data) -> Void)
    /// `yt-dlp -J`. ``EngineReply`` of the raw JSON (`Data`).
    func fetchInfo(jobID: String, url: String, playlist: Bool, reply: @escaping @Sendable (Data) -> Void)
    /// Downloads the AAC stream for `infoJSON`. Progress goes to the client as ``DownloadProgress``. Replies
    /// ``EngineReply`` of ``DownloadedFile`` plus a handle to the file (the service deletes its copy right after).
    func download(jobID: String, infoJSON: Data, reply: @escaping @Sendable (Data, FileHandle?) -> Void)
    /// Ends a job's yt-dlp process group (SIGTERM, then SIGKILL).
    func cancel(jobID: String)
}

/// Exported by the app so the service can report progress.
@objc public protocol DownloaderClientProtocol {
    func progress(jobID: String, payload: Data)
}

/// A reply: a value, or the error (``DownloadError/isCancellation`` for a cancelled job).
public struct EngineReply<Value: Codable & Sendable>: Codable, Sendable {
    public var value: Value?
    public var error: DownloadError?

    public init(value: Value) { self.value = value }
    public init(error: DownloadError) { self.error = error }

    public func get() throws(DownloadError) -> Value {
        if let value { return value }
        throw error ?? DownloadError(.serviceInterrupted)
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    public static func decode(_ data: Data) -> EngineReply {
        (try? JSONDecoder().decode(EngineReply.self, from: data)) ?? EngineReply(error: DownloadError(.serviceInterrupted, details: .init(note: "Unreadable reply from the downloader")))
    }
}

/// What's installed.
public struct ToolStatus: Codable, Sendable, Equatable {
    public var downloaderVersion: String?
    public var runtimeName: String
    public var runtimeVersion: String?
    public var sizeBytes: Int64
    /// The installed runtime isn't the version this app pins (a newer app version): set up again to replace it.
    public var runtimeIsOutdated: Bool
    /// `false` when the downloader service couldn't be reached at all (nothing is known about the components).
    public var isReachable: Bool

    public init(downloaderVersion: String?, runtimeName: String, runtimeVersion: String?, sizeBytes: Int64,
                runtimeIsOutdated: Bool = false, isReachable: Bool = true) {
        self.downloaderVersion = downloaderVersion; self.runtimeName = runtimeName
        self.runtimeVersion = runtimeVersion; self.sizeBytes = sizeBytes; self.runtimeIsOutdated = runtimeIsOutdated
        self.isReachable = isReachable
    }

    /// Ready to download: both components present and the runtime is the pinned version.
    public var isInstalled: Bool { downloaderVersion != nil && runtimeVersion != nil && !runtimeIsOutdated }

    public static let notInstalled = ToolStatus(downloaderVersion: nil, runtimeName: PinnedRuntime.current.displayName, runtimeVersion: nil, sizeBytes: 0)
    public static let unreachable = ToolStatus(downloaderVersion: nil, runtimeName: PinnedRuntime.current.displayName, runtimeVersion: nil,
                                               sizeBytes: 0, isReachable: false)
}

public struct UpdateCheck: Codable, Sendable, Equatable {
    public var latestVersion: String
    public var installedVersion: String?
    public var didInstall: Bool

    public init(latestVersion: String, installedVersion: String?, didInstall: Bool) {
        self.latestVersion = latestVersion; self.installedVersion = installedVersion; self.didInstall = didInstall
    }

    public var isUpdateAvailable: Bool {
        guard let latest = ToolVersion(latestVersion) else { return false }
        guard let installed = installedVersion.flatMap(ToolVersion.init) else { return true }
        return installed < latest
    }
}

/// Set-up progress.
public struct InstallProgress: Codable, Sendable, Equatable {
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(completedBytes: Int64, totalBytes: Int64) {
        self.completedBytes = completedBytes; self.totalBytes = totalBytes
    }

    public var fraction: Double { totalBytes > 0 ? min(1, Double(completedBytes) / Double(totalBytes)) : 0 }
}

public struct DownloadedFile: Codable, Sendable, Equatable {
    public var fileName: String
    public var size: Int64

    public init(fileName: String, size: Int64) {
        self.fileName = fileName; self.size = size
    }
}

/// The service's bundle identifier (also its XPC service name).
public let downloaderServiceName = "dev.simplemusicplayer.mac.downloader"
