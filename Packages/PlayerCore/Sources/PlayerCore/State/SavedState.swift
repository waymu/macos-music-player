import Foundation

/// Everything the app remembers between launches (docs/design/v2-simple.md §6), saved by ``StateStore``.
///
/// Decoding is lenient: a missing field takes its default, so files written by an older version still load. 2.0's
/// single open folder becomes the first sidebar folder, the subfolder it showed the selection, and the last file's
/// folder the queue's.
public struct SavedState: Codable, Equatable, Sendable {
    /// The sidebar's folders, in the order they were added, each with a security-scoped bookmark.
    public var folders: [SidebarFolder] = []
    /// The folders open in the sidebar (paths).
    public var openFolders: [String] = []
    /// The selected folder: a sidebar folder or one below it.
    public var selectedFolder: String?
    /// The row at the top of the track list when it was last scrolled.
    public var listTop: Track.ID?
    /// The folder whose list is playing (the queue).
    public var queueFolder: String?
    /// The file playing or paused last, and the place in it. The app reopens there, paused.
    public var lastFile: Track.ID?
    public var lastPosition: TimeInterval = 0
    public var rate: Float = 1
    public var volume: Float = 1
    /// Values for new loops: the ones the user set last.
    public var loopDefaults = LoopDefaults()
    /// Each file's loops, by path.
    public var loops: [Track.ID: SavedLoops] = [:]
    /// The sidebar's width (points), once the user changed it.
    public var sidebarWidth: Double?
    /// The sidebar was hidden (its toggle, ⌃⌘S, or dragged closed).
    public var sidebarHidden = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SavedState()
        folders = try container.decodeIfPresent([SidebarFolder].self, forKey: .folders) ?? []
        openFolders = try container.decodeIfPresent([String].self, forKey: .openFolders) ?? []
        selectedFolder = try container.decodeIfPresent(String.self, forKey: .selectedFolder)
        listTop = try container.decodeIfPresent(Track.ID.self, forKey: .listTop)
        queueFolder = try container.decodeIfPresent(String.self, forKey: .queueFolder)
        lastFile = try container.decodeIfPresent(Track.ID.self, forKey: .lastFile)
        lastPosition = try container.decodeIfPresent(TimeInterval.self, forKey: .lastPosition) ?? defaults.lastPosition
        rate = try container.decodeIfPresent(Float.self, forKey: .rate) ?? defaults.rate
        volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? defaults.volume
        loopDefaults = try container.decodeIfPresent(LoopDefaults.self, forKey: .loopDefaults) ?? defaults.loopDefaults
        loops = try container.decodeIfPresent([Track.ID: SavedLoops].self, forKey: .loops) ?? [:]
        sidebarWidth = try container.decodeIfPresent(Double.self, forKey: .sidebarWidth)
        sidebarHidden = try container.decodeIfPresent(Bool.self, forKey: .sidebarHidden) ?? false
        if folders.isEmpty { try migrate(from: decoder.container(keyedBy: Version2Keys.self)) }
    }

    /// A sidebar folder was moved or renamed (its bookmark found it at `new`): everything remembered inside it follows,
    /// its loops included.
    public mutating func moveFolder(from old: String, to new: String) {
        let moved = { (path: String) in path.movingFolder(old, to: new) }
        folders = folders.map { $0.path == old ? SidebarFolder(path: new, bookmark: $0.bookmark) : $0 }
        openFolders = openFolders.map(moved)
        selectedFolder = selectedFolder.map(moved)
        queueFolder = queueFolder.map(moved)
        listTop = listTop.map(moved)
        lastFile = lastFile.map(moved)
        loops = Dictionary(loops.map { (moved($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// 2.0 kept one open folder (and an Open Recent list, which isn't carried over).
    private enum Version2Keys: String, CodingKey {
        case folderBookmark, folderPath, browsedFolder
    }

    private mutating func migrate(from old: KeyedDecodingContainer<Version2Keys>) throws {
        guard let bookmark = try old.decodeIfPresent(Data.self, forKey: .folderBookmark),
              let path = try old.decodeIfPresent(String.self, forKey: .folderPath)
        else { return }
        folders = [SidebarFolder(path: path, bookmark: bookmark)]
        let browsed = try old.decodeIfPresent(String.self, forKey: .browsedFolder).flatMap { $0.isPath(within: path) ? $0 : nil }
        selectedFolder = browsed ?? path
        // The folder is open, and so are the ones down to the selection, so it shows in the tree.
        var open: [String] = []
        var folder = URL(fileURLWithPath: selectedFolder ?? path).deletingLastPathComponent().libraryPath
        while folder.isPath(within: path) {
            open.insert(folder, at: 0)
            let parent = URL(fileURLWithPath: folder).deletingLastPathComponent().libraryPath
            guard parent != folder else { break } // "/" is its own parent
            folder = parent
        }
        openFolders = open.first == path ? open : [path] + open
        if let lastFile, lastFile.isPath(within: path) {
            queueFolder = URL(fileURLWithPath: lastFile).deletingLastPathComponent().libraryPath
        }
    }
}

/// One file's loops, with its name and size, so they follow the file when its folder is moved or renamed.
public struct SavedLoops: Codable, Equatable, Sendable {
    public var fileName: String
    public var size: Int64?
    public var loops: TrackLoops

    public init(fileName: String, size: Int64?, loops: TrackLoops) {
        self.fileName = fileName
        self.size = size
        self.loops = loops
    }
}

/// A folder in the sidebar: its path, and a security-scoped bookmark to open it again.
public struct SidebarFolder: Codable, Equatable, Sendable {
    public var path: String
    public var bookmark: Data

    public init(path: String, bookmark: Data) {
        self.path = path
        self.bookmark = bookmark
    }

    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}

public extension String {
    /// Whether this path is `folder`'s or lies inside it (component-wise).
    func isPath(within folder: String) -> Bool {
        self == folder || hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// This path with the folder `old` (itself, or a folder it's in) moved to `new`.
    func movingFolder(_ old: String, to new: String) -> String {
        isPath(within: old) ? new + dropFirst(old.count) : self
    }
}
