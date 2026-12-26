import Darwin
import DownloadCore
import Foundation

/// HTTPS downloads for the installer, with progress. Only `https` URLs are accepted.
enum Fetcher {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 15 * 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// The final URL after redirects (GitHub's `releases/latest` → `releases/tag/<version>`).
    static func resolveRedirect(_ url: URL) async throws -> URL {
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let final = http.url, final.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        return final
    }

    /// Downloads `url` into `folder` (created if needed) under its last path component.
    static func download(_ url: URL, into folder: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        guard url.scheme == "https" else { throw URLError(.unsupportedURL) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let delegate = ProgressDelegate(progress: progress)
        let (temporary, response) = try await session.download(for: URLRequest(url: url), delegate: delegate)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), http.url?.scheme == "https" else {
            try? FileManager.default.removeItem(at: temporary)
            throw DownloadError(.setupFailed, details: .init(url: url.absoluteString, note: "HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)"))
        }
        let destination = folder.appending(path: url.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }
}

private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, Sendable {
    let progress: @Sendable (Int64, Int64) -> Void

    init(progress: @escaping @Sendable (Int64, Int64) -> Void) {
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        progress(totalBytesWritten, max(totalBytesExpectedToWrite, 0))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

/// Finds tool processes (by executable path) so a restarted service can end what a crashed one left behind.
enum RunningTools {
    static func pids(under folder: String) -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return [] }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return pids.prefix(Int(filled)).filter { pid in
            guard pid > 0, pid != getpid(), proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
            let bytes = path.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self).hasPrefix(folder + "/")
        }
    }
}
