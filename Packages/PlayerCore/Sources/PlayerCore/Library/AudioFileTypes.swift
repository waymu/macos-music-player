import Foundation

/// Audio file types the library picks up.
public enum AudioFileTypes {
    /// Lower-cased extensions AVFoundation can decode on macOS 26 (verified, including Ogg Vorbis and Opus).
    public static let defaultExtensions: Set<String> = [
        "aac", "aif", "aifc", "aiff", "caf", "flac", "m4a", "m4b", "mp3", "oga", "ogg", "opus", "wav",
    ]
}

extension String {
    /// Whether this ``URL/libraryPath`` equals `folder` or lies inside it (component-wise, so
    /// `/Music/Rockabilly` is not inside `/Music/Rock`). Compares UTF-8 bytes: library paths are NFC.
    public func isWithin(libraryPath folder: String) -> Bool {
        let path = utf8
        let prefix = folder.utf8
        guard path.starts(with: prefix) else { return false }
        if path.count == prefix.count || folder == "/" { return true }
        return path[path.index(path.startIndex, offsetBy: prefix.count)] == UInt8(ascii: "/")
    }
}

/// Library paths that answer "is this path one of them, or inside one?" by walking up the path's parents:
/// O(depth) per query instead of O(count), for scans scoped to thousands of watcher paths.
struct PathSet {
    private var paths: Set<String>

    init(_ paths: some Sequence<String>) {
        self.paths = Set(paths)
    }

    var isEmpty: Bool { paths.isEmpty }

    mutating func insert(_ path: String) {
        paths.insert(path)
    }

    /// `path` equals a member or lies inside one (component-wise).
    func covers(_ path: String) -> Bool {
        var current = Substring(path)
        while true {
            if paths.contains(String(current)) { return true }
            guard let slash = current.lastIndex(of: "/") else { return false }
            if slash == current.startIndex { return paths.contains("/") }
            current = current[..<slash]
        }
    }
}

extension URL {
    /// The path with all symbolic links resolved (`realpath(3)`), e.g. `/tmp/x` → `/private/tmp/x`;
    /// `nil` if the item doesn't exist. Unlike `resolvingSymlinksInPath()`, keeps `/private`.
    var realPath: String? {
        withUnsafeFileSystemRepresentation { pointer in
            guard let pointer, let resolved = Darwin.realpath(pointer, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }
}

extension FileStamp {
    /// Reads the stamp of a regular file as it is on disk now, or `nil` if it doesn't exist or isn't a regular file.
    ///
    /// Always fresh: `URL` caches resource values per instance (its copies share them) until a run-loop pass on the
    /// reading thread, and Swift's concurrency threads never get one. A reused URL (a scan walk's, with its values
    /// prefetched, or a library track's) would keep reporting the size and date it had first, so the scanner's
    /// "changed while reading" check passed for a file being rewritten, and a short reading of it could exclude
    /// (delete) a known track. Clearing the cache costs one `stat`.
    init?(contentsOf url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true, let size = values.fileSize, let date = values.contentModificationDate
        else { return nil }
        self.init(size: Int64(size), modifiedAt: date)
    }

    /// Equality that tolerates the sub-millisecond rounding of dates stored in the database.
    func isEquivalent(to other: FileStamp) -> Bool {
        size == other.size && abs(modifiedAt.timeIntervalSince(other.modifiedAt)) < 0.001
    }
}
