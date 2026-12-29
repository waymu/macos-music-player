import Foundation

public extension String {
    /// This path (absolute and standardized) as the key for a file or folder (saved loops, the last file, the sidebar):
    /// precomposed (NFC, as file names on disk usually are) and without a trailing slash. An ASCII path is its own NFC
    /// form: most course files skip the normalization.
    var libraryPath: String {
        let path = utf8.allSatisfy { $0 < 0x80 } ? self : precomposedStringWithCanonicalMapping
        return path.utf8.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
}

public extension URL {
    /// The standardized path's ``Swift/String/libraryPath``.
    var libraryPath: String { standardizedFileURL.path.libraryPath }
}
