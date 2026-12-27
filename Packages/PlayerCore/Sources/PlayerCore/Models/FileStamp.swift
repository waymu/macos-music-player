import Foundation

/// Cheap change-detection fingerprint of a file on disk (the waveform cache checks it).
public struct FileStamp: Sendable, Hashable, Codable {
    public var size: Int64
    public var modifiedAt: Date

    public init(size: Int64, modifiedAt: Date) {
        self.size = size
        self.modifiedAt = modifiedAt
    }
}

public extension FileStamp {
    /// Reads the stamp of a regular file as it is on disk now, or `nil` if it doesn't exist or isn't a regular file.
    ///
    /// Always fresh: `URL` caches resource values per instance (its copies share them) until a run-loop pass on the
    /// reading thread, and Swift's concurrency threads never get one, so a reused URL would keep reporting the size
    /// and date it had first. Clearing the cache costs one `stat`.
    init?(contentsOf url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, let size = values.fileSize, let date = values.contentModificationDate
        else { return nil }
        self.init(size: Int64(size), modifiedAt: date)
    }
}
