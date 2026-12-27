import DownloadCore
import Foundation
import PlayerCore

/// ``DownloadEngine`` backed by the downloader XPC service (architecture B, docs/design/youtube-download.md §2.3).
///
/// One connection, created on demand and re-created after it's invalidated. If the service dies mid-call, the call
/// fails with "The Downloader Stopped Unexpectedly"; the player is never involved.
nonisolated final class XPCDownloadEngine: DownloadEngine, @unchecked Sendable {
    // Safe: `connection` and `progressHandlers` are only touched under `lock`; NSXPCConnection and its proxies are
    // thread-safe.
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var progressHandlers: [String: @Sendable (Data) -> Void] = [:]

    func status() async -> ToolStatus {
        let data = await call(fallback: Data()) { service, reply in service.status(reply: reply) }
        do {
            return try JSONDecoder().decode(ToolStatus.self, from: data)
        } catch {
            Log.downloads.error("The downloader service didn't answer a status request")
            return .unreachable
        }
    }

    func install(channel: UpdateChannel, version: String?, force: Bool, progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) -> ToolStatus {
        let jobID = "install-\(UUID().uuidString)"
        return try await cancellable(jobID) { () async throws(DownloadError) -> ToolStatus in
            try await self.withProgress(jobID, progress) { () async throws(DownloadError) -> ToolStatus in
                try await self.reply(ToolStatus.self) { service, reply in
                    service.install(jobID: jobID, channel: channel.rawValue, version: version, force: force, reply: reply)
                }
            }
        }
    }

    func checkForUpdate(channel: UpdateChannel, install: Bool) async throws(DownloadError) -> UpdateCheck {
        try await reply(UpdateCheck.self) { service, reply in service.checkForUpdate(channel: channel.rawValue, install: install, reply: reply) }
    }

    func removeTools() async throws(DownloadError) -> ToolStatus {
        try await reply(ToolStatus.self) { service, reply in service.removeTools(reply: reply) }
    }

    func fetchInfo(jobID: String, url: String, playlist: Bool) async throws(DownloadError) -> Data {
        try await cancellable(jobID) { () async throws(DownloadError) -> Data in
            try await self.reply(Data.self) { service, reply in service.fetchInfo(jobID: jobID, url: url, playlist: playlist, reply: reply) }
        }
    }

    func download(jobID: String, infoJSON: Data, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws(DownloadError) -> FileHandle {
        try await cancellable(jobID) { () async throws(DownloadError) -> FileHandle in
            try await self.withProgress(jobID, progress) { () async throws(DownloadError) -> FileHandle in
                let (data, handle) = await self.callWithHandle { service, reply in service.download(jobID: jobID, infoJSON: infoJSON, reply: reply) }
                _ = try EngineReply<DownloadedFile>.decode(data).get()
                guard let handle else { throw DownloadError(.processingFailed, details: .init(note: "The downloader didn’t hand over the file.")) }
                return handle
            }
        }
    }

    // MARK: Plumbing

    private func proxy(onError: @escaping @Sendable (any Error) -> Void) -> (any DownloaderServiceProtocol)? {
        let connection = lock.withLock { () -> NSXPCConnection in
            if let connection = self.connection { return connection }
            let connection = NSXPCConnection(serviceName: downloaderServiceName)
            connection.remoteObjectInterface = NSXPCInterface(with: (any DownloaderServiceProtocol).self)
            connection.exportedInterface = NSXPCInterface(with: (any DownloaderClientProtocol).self)
            connection.exportedObject = ProgressReceiver { [weak self] jobID, payload in self?.deliver(jobID, payload) }
            connection.invalidationHandler = { @Sendable [weak self] in
                Log.downloads.notice("Downloader connection invalidated")
                self?.lock.withLock { self?.connection = nil }
            }
            connection.interruptionHandler = { @Sendable in Log.downloads.error("Downloader service was interrupted") }
            connection.resume()
            self.connection = connection
            return connection
        }
        return connection.remoteObjectProxyWithErrorHandler(onError) as? any DownloaderServiceProtocol
    }

    /// Sends one message and waits for its reply; a connection error resolves it with `fallback`.
    private func call<T: Sendable>(fallback: T, _ send: (any DownloaderServiceProtocol, @escaping @Sendable (T) -> Void) -> Void) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let once = Once()
            guard let service = proxy(onError: { error in
                Log.downloads.error("Downloader call failed: \(error.localizedDescription, privacy: .public)")
                if once.claim() { continuation.resume(returning: fallback) }
            }) else {
                if once.claim() { continuation.resume(returning: fallback) }
                return
            }
            send(service) { value in if once.claim() { continuation.resume(returning: value) } }
        }
    }

    private func callWithHandle(_ send: (any DownloaderServiceProtocol, @escaping @Sendable (Data, FileHandle?) -> Void) -> Void) async -> (Data, FileHandle?) {
        let interrupted = EngineReply<DownloadedFile>(error: DownloadError(.serviceInterrupted)).encoded()
        return await withCheckedContinuation { (continuation: CheckedContinuation<(Data, FileHandle?), Never>) in
            let once = Once()
            guard let service = proxy(onError: { _ in if once.claim() { continuation.resume(returning: (interrupted, nil)) } }) else {
                if once.claim() { continuation.resume(returning: (interrupted, nil)) }
                return
            }
            send(service) { data, handle in if once.claim() { continuation.resume(returning: (data, handle)) } }
        }
    }

    private func reply<T: Codable & Sendable>(_ type: T.Type, _ send: (any DownloaderServiceProtocol, @escaping @Sendable (Data) -> Void) -> Void) async throws(DownloadError) -> T {
        let interrupted = EngineReply<T>(error: DownloadError(.serviceInterrupted)).encoded()
        let data = await call(fallback: interrupted, send)
        return try EngineReply<T>.decode(data).get()
    }

    /// Tells the service to end `jobID` when the calling task is cancelled.
    private func cancellable<T: Sendable>(_ jobID: String, _ work: () async throws(DownloadError) -> T) async throws(DownloadError) -> T {
        let result = await withTaskCancellationHandler {
            do throws(DownloadError) { return Result<T, DownloadError>.success(try await work()) } catch { return .failure(error) }
        } onCancel: {
            self.proxy(onError: { _ in })?.cancel(jobID: jobID)
        }
        if Task.isCancelled, case .failure = result { throw .cancelled }
        return try result.get()
    }

    private func withProgress<T: Sendable, P: Decodable & SendableMetatype>(
        _ jobID: String, _ handler: @escaping @Sendable (P) -> Void, _ work: () async throws(DownloadError) -> T
    ) async throws(DownloadError) -> T {
        lock.withLock {
            progressHandlers[jobID] = { data in if let value = try? JSONDecoder().decode(P.self, from: data) { handler(value) } }
        }
        defer { lock.withLock { progressHandlers[jobID] = nil } }
        return try await work()
    }

    private func deliver(_ jobID: String, _ payload: Data) {
        let handler = lock.withLock { progressHandlers[jobID] }
        handler?(payload)
    }
}

/// The exported object the service reports progress to.
nonisolated private final class ProgressReceiver: NSObject, DownloaderClientProtocol, Sendable {
    let handler: @Sendable (String, Data) -> Void

    init(handler: @escaping @Sendable (String, Data) -> Void) {
        self.handler = handler
    }

    func progress(jobID: String, payload: Data) {
        handler(jobID, payload)
    }
}

/// Resolves a continuation exactly once (reply vs. connection error).
nonisolated private final class Once: @unchecked Sendable {
    // Safe: `done` is only touched under `lock`.
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            guard !done else { return false }
            done = true
            return true
        }
    }
}
