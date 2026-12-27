import Foundation

/// Everything the app remembers between launches (docs/design/v2-simple.md §6), saved by ``StateStore``.
///
/// Decoding is lenient: a missing field takes its default, so files written by an older version still load.
public struct SavedState: Codable, Equatable, Sendable {
    /// The folder the user opened, as a security-scoped bookmark.
    public var folderBookmark: Data?
    /// The subfolder being browsed (inside the opened folder), if any.
    public var browsedFolder: String?
    /// The file playing or paused last, and the place in it. The app reopens there, paused.
    public var lastFile: Track.ID?
    public var lastPosition: TimeInterval = 0
    public var rate: Float = 1
    public var volume: Float = 1
    /// Values for new loops: the ones the user set last.
    public var loopDefaults = LoopDefaults()
    /// Each file's loops, by path.
    public var loops: [Track.ID: SavedLoops] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SavedState()
        folderBookmark = try container.decodeIfPresent(Data.self, forKey: .folderBookmark)
        browsedFolder = try container.decodeIfPresent(String.self, forKey: .browsedFolder)
        lastFile = try container.decodeIfPresent(Track.ID.self, forKey: .lastFile)
        lastPosition = try container.decodeIfPresent(TimeInterval.self, forKey: .lastPosition) ?? defaults.lastPosition
        rate = try container.decodeIfPresent(Float.self, forKey: .rate) ?? defaults.rate
        volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? defaults.volume
        loopDefaults = try container.decodeIfPresent(LoopDefaults.self, forKey: .loopDefaults) ?? defaults.loopDefaults
        loops = try container.decodeIfPresent([Track.ID: SavedLoops].self, forKey: .loops) ?? [:]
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
