import Foundation

public extension URL {
    /// Canonical path string used as the key for a file or folder (saved loops, the last file): standardized,
    /// precomposed (NFC, as file names on disk usually are) and without a trailing slash.
    var libraryPath: String {
        var path = standardizedFileURL.path.precomposedStringWithCanonicalMapping
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
