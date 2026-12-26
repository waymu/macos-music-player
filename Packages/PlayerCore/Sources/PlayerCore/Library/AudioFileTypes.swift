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
    /// `/Music/Rockabilly` is not inside `/Music/Rock`).
    func isWithin(libraryPath folder: String) -> Bool {
        guard hasPrefix(folder) else { return false }
        if count == folder.count || folder == "/" { return true }
        return self[index(startIndex, offsetBy: folder.count)] == "/"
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
    /// Reads the stamp of a regular file, or `nil` if it doesn't exist or isn't a regular file.
    init?(contentsOf url: URL) {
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
