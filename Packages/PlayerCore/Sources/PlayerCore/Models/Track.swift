import Foundation

/// An audio file in the open folder. Its name is its title: there are no tags (docs/design/v2-simple.md §1.2).
public struct Track: Identifiable, Hashable, Sendable {
    /// The file's path (``Foundation/URL/libraryPath``): loops and the place to resume are saved under it.
    public typealias ID = String

    public let id: ID
    /// Absolute file URL.
    public let url: URL
    /// The file's size when the folder was read: with the name, it finds a file's loops again after the folder moved.
    public let size: Int64?

    public init(url: URL, size: Int64? = nil) {
        self.url = url
        self.size = size
        id = url.libraryPath
    }

    /// The name as shown: the file name without its extension, e.g. "02 At the Station".
    public var name: String { url.deletingPathExtension().lastPathComponent }
    /// The file name including its extension, e.g. "02 At the Station.mp3".
    public var fileName: String { url.lastPathComponent }
    /// The folder containing the file.
    public var folderURL: URL { url.deletingLastPathComponent() }
}
