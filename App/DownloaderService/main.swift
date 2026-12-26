import DownloadCore
import Foundation
import os

/// The downloader XPC service (docs/design/youtube-download.md §2, architecture B).
///
/// It runs outside the app sandbox so it can execute the tools it downloads, and owns everything about them:
/// installs and updates in its own Application Support folder, the yt-dlp and runtime processes, and a staging
/// folder in its own temporary directory. Finished audio goes back to the app as a file handle; the app never
/// touches this process's paths (and this process never touches the app's container).
let log = Logger(subsystem: "dev.simplemusicplayer", category: "downloads")

final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: (any DownloaderServiceProtocol).self)
        connection.remoteObjectInterface = NSXPCInterface(with: (any DownloaderClientProtocol).self)
        let client = ClientLink()
        connection.exportedObject = DownloaderService(engine: ServiceEngine.shared, client: client)
        connection.invalidationHandler = { @Sendable in
            log.info("App connection closed; cancelling its jobs")
            Task { await ServiceEngine.shared.cancelAll() }
        }
        connection.resume()
        client.attach(connection)
        return true
    }
}

ServiceEngine.sweepLeftovers()
ServiceEngine.installTerminationHandler()
let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
