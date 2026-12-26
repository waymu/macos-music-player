import Foundation

public extension URL {
    /// Canonical path string used as the library key for a file or folder.
    ///
    /// `URL(fileURLWithPath:)` may decompose Unicode (NFD) while file names on disk are usually
    /// precomposed (NFC). Swift's `String` equality is normalization-insensitive but SQLite's is not,
    /// so every path stored in or queried against the database goes through this property.
    var libraryPath: String {
        var path = standardizedFileURL.path.precomposedStringWithCanonicalMapping
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
