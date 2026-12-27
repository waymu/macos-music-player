import DownloadCore
import Foundation

/// The installed tools on disk, one folder per version with a `current` pointer file and the previous version kept
/// for rollback:
///
/// ```
/// <root>/yt-dlp/2026.12.22.232701/yt-dlp_macos
/// <root>/yt-dlp/2026.12.12/yt-dlp_macos      ← previous
/// <root>/yt-dlp/current                       "2026.12.22.232701"
/// <root>/yt-dlp/previous                      "2026.12.12"
/// ```
///
/// A new version is self-tested before it's moved into place, and `current` is only switched after that, so a bad
/// download never replaces a working tool. Not thread-safe: the owner serializes calls.
public struct ToolStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public enum StoreError: Error, Equatable {
        case checksumMismatch(expected: String, actual: String)
        case selfTestFailed(String)
        case noPreviousVersion
        case invalidVersion(String)
    }

    public func folder(_ tool: DownloaderTool) -> URL { root.appending(path: tool.rawValue, directoryHint: .isDirectory) }

    public func currentVersion(_ tool: DownloaderTool) -> String? { pointer(tool, "current") }

    public func previousVersion(_ tool: DownloaderTool) -> String? { pointer(tool, "previous") }

    /// The current version's executable, if it's installed.
    public func executable(_ tool: DownloaderTool) -> URL? {
        guard let version = currentVersion(tool) else { return nil }
        let url = folder(tool).appending(path: version).appending(path: tool.binaryName)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// Installs `staged` (an executable already downloaded and checksum-verified) as `version` and makes it current.
    ///
    /// `selfTest` runs on the staged copy before anything is switched; throwing aborts the install and leaves the
    /// current version untouched. The staged file is moved (not copied).
    public func install(
        _ tool: DownloaderTool, version: String, from staged: URL,
        selfTest: (URL) async throws -> Void
    ) async throws {
        // The version becomes a folder name (and an existing one is replaced): only accept real versions.
        guard ToolVersion(version) != nil else { throw StoreError.invalidVersion(version) }
        let fileManager = FileManager.default
        let toolFolder = folder(tool)
        try fileManager.createDirectory(at: toolFolder, withIntermediateDirectories: true)
        let partial = toolFolder.appending(path: ".partial-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)
        let binary = partial.appending(path: tool.binaryName)
        do {
            try fileManager.moveItem(at: staged, to: binary)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
            removexattr(binary.path, "com.apple.quarantine", 0)
            do {
                try await selfTest(binary)
            } catch {
                throw StoreError.selfTestFailed(String(describing: error))
            }
            let destination = toolFolder.appending(path: version, directoryHint: .isDirectory)
            if fileManager.fileExists(atPath: destination.path) {
                let aside = toolFolder.appending(path: ".old-\(UUID().uuidString)", directoryHint: .isDirectory)
                try fileManager.moveItem(at: destination, to: aside)
                try? fileManager.removeItem(at: aside)
            }
            try fileManager.moveItem(at: partial, to: destination)
        } catch {
            try? fileManager.removeItem(at: partial)
            throw error
        }
        let old = currentVersion(tool)
        try setPointer(tool, "current", version)
        if let old, old != version { try setPointer(tool, "previous", old) }
        prune(tool)
    }

    /// Switches back to the previous version (after a failed update or self-test).
    @discardableResult
    public func rollback(_ tool: DownloaderTool) throws -> String {
        guard let previous = previousVersion(tool),
              FileManager.default.fileExists(atPath: folder(tool).appending(path: previous).path)
        else { throw StoreError.noPreviousVersion }
        let current = currentVersion(tool)
        try setPointer(tool, "current", previous)
        if let current { try setPointer(tool, "previous", current) }
        return previous
    }

    /// Deletes every installed tool.
    public func removeAll() throws {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }

    /// Total size on disk in bytes.
    public func size() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    /// Verifies a downloaded file's SHA-256 (lower-case hex).
    public static func verify(_ file: URL, sha256 expected: String) throws {
        let actual = try SHA256Digest.hex(of: file)
        guard actual == expected.lowercased() else { throw StoreError.checksumMismatch(expected: expected.lowercased(), actual: actual) }
    }

    // MARK: Private

    private func pointer(_ tool: DownloaderTool, _ name: String) -> String? {
        let url = folder(tool).appending(path: name)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let version = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return version.isEmpty || version.contains("/") || version.hasPrefix(".") ? nil : version
    }

    private func setPointer(_ tool: DownloaderTool, _ name: String, _ version: String) throws {
        try Data(version.utf8).write(to: folder(tool).appending(path: name), options: .atomic)
    }

    /// Removes versions other than current and previous, and leftovers of interrupted installs (in-progress folders
    /// younger than an hour are left alone, in case another install is still using them).
    private func prune(_ tool: DownloaderTool) {
        let keep = Set([currentVersion(tool), previousVersion(tool)].compactMap(\.self) + ["current", "previous"])
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder(tool).path)) ?? []
        for name in entries where !keep.contains(name) {
            let url = folder(tool).appending(path: name)
            if name.hasPrefix(".partial-"),
               let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               Date.now.timeIntervalSince(modified) < 3600 { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
