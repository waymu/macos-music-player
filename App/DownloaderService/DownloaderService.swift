import DownloadCore
import Foundation
import os

/// The object the app talks to over XPC. Each call hops into ``ServiceEngine`` and replies with JSON.
final class DownloaderService: NSObject, DownloaderServiceProtocol, Sendable {
    let engine: ServiceEngine
    let client: ClientLink

    init(engine: ServiceEngine, client: ClientLink) {
        self.engine = engine
        self.client = client
    }

    func status(reply: @escaping @Sendable (Data) -> Void) {
        Task { reply((try? JSONEncoder().encode(await engine.status())) ?? Data()) }
    }

    func install(jobID: String, channel: String, version: String?, force: Bool, reply: @escaping @Sendable (Data) -> Void) {
        let client = self.client
        Task {
            do throws(DownloadError) {
                let status = try await engine.install(jobID: jobID, channel: UpdateChannel(rawValue: channel) ?? .nightly,
                                                      version: version, force: force) { progress in
                    client.send(jobID, progress)
                }
                reply(EngineReply(value: status).encoded())
            } catch {
                reply(EngineReply<ToolStatus>(error: error).encoded())
            }
        }
    }

    func checkForUpdate(channel: String, install: Bool, reply: @escaping @Sendable (Data) -> Void) {
        Task {
            do throws(DownloadError) {
                let check = try await engine.checkForUpdate(channel: UpdateChannel(rawValue: channel) ?? .nightly, install: install)
                reply(EngineReply(value: check).encoded())
            } catch {
                reply(EngineReply<UpdateCheck>(error: error).encoded())
            }
        }
    }

    func removeTools(reply: @escaping @Sendable (Data) -> Void) {
        Task {
            do throws(DownloadError) {
                reply(EngineReply(value: try await engine.removeTools()).encoded())
            } catch {
                reply(EngineReply<ToolStatus>(error: error).encoded())
            }
        }
    }

    func fetchInfo(jobID: String, url: String, playlist: Bool, reply: @escaping @Sendable (Data) -> Void) {
        Task {
            do throws(DownloadError) {
                reply(EngineReply(value: try await engine.fetchInfo(jobID: jobID, url: url, playlist: playlist)).encoded())
            } catch {
                reply(EngineReply<Data>(error: error).encoded())
            }
        }
    }

    func download(jobID: String, infoJSON: Data, reply: @escaping @Sendable (Data, FileHandle?) -> Void) {
        let client = self.client
        Task {
            do throws(DownloadError) {
                let (file, staging) = try await engine.download(jobID: jobID, infoJSON: infoJSON) { progress in
                    client.send(jobID, progress)
                }
                let handle = try? FileHandle(forReadingFrom: file)
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                if let handle {
                    reply(EngineReply(value: DownloadedFile(fileName: file.lastPathComponent, size: size)).encoded(), handle)
                } else {
                    reply(EngineReply<DownloadedFile>(error: DownloadError(.processingFailed, details: .init(note: "The downloaded file couldn’t be opened."))).encoded(), nil)
                }
                // The reply has its own descriptor now; the staged copy can go.
                try? handle?.close()
                try? FileManager.default.removeItem(at: staging)
            } catch {
                reply(EngineReply<DownloadedFile>(error: error).encoded(), nil)
            }
        }
    }

    func cancel(jobID: String) {
        Task { await engine.cancel(jobID: jobID) }
    }
}

/// The app's progress receiver for one connection.
final class ClientLink: @unchecked Sendable {
    // Safe: `proxy` is only read and written under `lock`, and NSXPC remote proxies may be messaged from any thread.
    private let lock = OSAllocatedUnfairLock()
    private var proxy: (any DownloaderClientProtocol)?

    func attach(_ connection: NSXPCConnection) {
        let remote = connection.remoteObjectProxyWithErrorHandler { _ in } as? any DownloaderClientProtocol
        lock.withLockUnchecked { proxy = remote }
    }

    func send<T: Encodable>(_ jobID: String, _ value: T) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        let target = lock.withLockUnchecked { proxy }
        target?.progress(jobID: jobID, payload: data)
    }
}
