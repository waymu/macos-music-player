import Foundation

/// An audio file in the open folder. Its name is its title: there are no tags (docs/design/v2-simple.md §1.3).
///
/// Light: a list keeps one per file (10,000 for a big sidebar folder), so it holds its path and size, and makes the URL
/// only when asked (opening the file, once per file); its names come from the path string.
public struct Track: Identifiable, Hashable, Sendable {
    /// The file's path (``Foundation/URL/libraryPath``): loops and the place to resume are saved under it.
    public typealias ID = String

    public let id: ID
    /// The file's size when the folder was read: with the name, it finds a file's loops again after the folder moved.
    public let size: Int64?
    /// The path on disk, when it isn't `id`: a name stored decomposed (NFD), as some drives keep them.
    private let diskPath: String?

    public init(url: URL, size: Int64? = nil) {
        self.init(path: url.standardizedFileURL.path, size: size)
    }

    /// A file at `path` on disk (absolute and standardized, as a folder read finds it), with no URL made.
    public init(path: String, size: Int64? = nil) {
        // An ASCII path is its own NFC form: most course files skip the normalization.
        let id = path.utf8.allSatisfy { $0 < 0x80 } ? path : path.precomposedStringWithCanonicalMapping
        self.id = id.utf8.count > 1 && id.hasSuffix("/") ? String(id.dropLast()) : id
        self.size = size
        diskPath = path.utf8.elementsEqual(self.id.utf8) ? nil : path
    }

    /// A file whose id and disk path are already worked out (a folder's list: ``ScannedFolder/tracks``).
    init(id: ID, diskPath: String?, size: Int64?) {
        self.id = id
        self.diskPath = diskPath
        self.size = size
    }

    /// The path on disk.
    public var path: String { diskPath ?? id }
    /// Absolute file URL, made on each call: for opening the file, not for every row.
    public var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
    /// The file name including its extension, e.g. "02 At the Station.mp3".
    public var fileName: String { Self.lastComponent(of: path) }
    /// The name as shown: the file name without its extension, e.g. "02 At the Station" (as URL drops one: not a
    /// leading dot, nor a trailing one).
    public var name: String {
        let file = fileName
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex, file.index(after: dot) != file.endIndex else { return file }
        return String(file[..<dot])
    }

    /// The folder containing the file, as a ``Foundation/URL/libraryPath``.
    public var folderPath: String { Self.parent(of: id) }
    /// The name of the folder containing the file, as it's spelled on disk.
    public var folderName: String { Self.lastComponent(of: Self.parent(of: path)) }

    private static func lastComponent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return String(path[path.index(after: slash)...])
    }

    private static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return path }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }
}
