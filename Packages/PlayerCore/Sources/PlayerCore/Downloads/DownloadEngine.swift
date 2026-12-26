import DownloadCore
import DownloadMetadata
import Foundation

/// The download engine: the XPC downloader service in the app, a scripted fake in tests and UI tests
/// (`-SMPFakeDownloader <scenario>`). Cancelling the calling task cancels the job.
public protocol DownloadEngine: Sendable {
    func status() async -> ToolStatus
    /// Installs the components (`force` reinstalls them). Cancelling the calling task stops it.
    func install(channel: UpdateChannel, version: String?, force: Bool, progress: @escaping @Sendable (InstallProgress) -> Void) async throws(DownloadError) -> ToolStatus
    func checkForUpdate(channel: UpdateChannel, install: Bool) async throws(DownloadError) -> UpdateCheck
    func removeTools() async throws(DownloadError) -> ToolStatus
    /// `yt-dlp -J` output for a video or (flat) playlist.
    func fetchInfo(jobID: String, url: String, playlist: Bool) async throws(DownloadError) -> Data
    /// Downloads the AAC stream; returns a handle to the raw file.
    func download(jobID: String, infoJSON: Data, progress: @escaping @Sendable (DownloadProgress) -> Void) async throws(DownloadError) -> FileHandle
}

/// Tags the user confirmed (or that were inferred for a playlist item), written to the saved file.
public struct DownloadTags: Sendable, Equatable, Codable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var genres: [String]
    public var comment: String?

    public init(title: String? = nil, artist: String? = nil, album: String? = nil, albumArtist: String? = nil, year: Int? = nil,
                trackNumber: Int? = nil, discNumber: Int? = nil, genres: [String] = [], comment: String? = nil) {
        self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist; self.year = year
        self.trackNumber = trackNumber; self.discNumber = discNumber; self.genres = genres; self.comment = comment
    }

    public init(_ inferred: InferredTags) {
        self.init(title: inferred.title, artist: inferred.artist, album: inferred.album, albumArtist: inferred.albumArtist,
                  year: inferred.year, trackNumber: inferred.trackNumber, discNumber: inferred.discNumber,
                  genres: inferred.genres, comment: inferred.comment)
    }

    /// A full edit: every field set (empty ones removed).
    var edit: TagEdit {
        TagEdit(title: .some(title), artist: .some(artist), album: .some(album), albumArtist: .some(albumArtist),
                genres: genres, trackNumber: .some(trackNumber), discNumber: .some(discNumber), year: .some(year),
                comment: .some(comment))
    }
}

/// One song to download.
public struct DownloadRequest: Sendable, Identifiable {
    public let id: UUID
    /// The canonical video link.
    public var url: String
    public var isMusicLink: Bool
    /// Info fetched by the sheet (re-fetched when older than ``DownloadPipeline/infoLifetime``).
    public var infoJSON: Data?
    public var infoFetchedAt: Date?
    public var tags: DownloadTags
    /// For playlist items: title and artist (and missing album fields) are inferred from the item's own info.
    public var infersItemTags: Bool
    /// Square JPEG artwork, or `nil` to fetch from ``VideoInfo`` thumbnails (playlist items) / save none.
    public var artwork: Data?
    public var fetchesArtwork: Bool
    /// The destination folder: a security-scoped bookmark (app builds) or a plain URL (tests, library override).
    public var destination: Destination

    public enum Destination: Sendable {
        case bookmark(Data)
        case url(URL)
    }

    public init(id: UUID = UUID(), url: String, isMusicLink: Bool, infoJSON: Data? = nil, infoFetchedAt: Date? = nil, tags: DownloadTags,
                infersItemTags: Bool = false, artwork: Data? = nil, fetchesArtwork: Bool = false, destination: Destination) {
        self.id = id; self.url = url; self.isMusicLink = isMusicLink; self.infoJSON = infoJSON; self.infoFetchedAt = infoFetchedAt
        self.tags = tags; self.infersItemTags = infersItemTags; self.artwork = artwork; self.fetchesArtwork = fetchesArtwork
        self.destination = destination
    }
}

/// What a job is doing.
public enum DownloadPhase: Sendable, Equatable {
    case queued
    case preparing
    case downloading(DownloadProgress?)
    case processing
    case saving
    case done(URL)
    case failed(DownloadError)
    case cancelled

    public var isFinished: Bool {
        switch self {
        case .done, .failed, .cancelled: true
        default: false
        }
    }
}
