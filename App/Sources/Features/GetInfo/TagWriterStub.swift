import Foundation

// TEMPORARY stub matching the pinned PlayerCore TagWriter API. Delete when PlayerCore/Editing lands.
nonisolated struct TagEdit: Equatable, Sendable {
    var title: String??; var artist: String??; var album: String??; var albumArtist: String??
    var genres: [String]?
    var trackNumber: Int??; var discNumber: Int??
    var comment: String??; var lyrics: String??
    var artwork: ArtworkChange = .unchanged
    var isEmpty: Bool { self == TagEdit() }
}
nonisolated enum ArtworkChange: Equatable, Sendable { case unchanged, remove, replace(Data) }
nonisolated struct TagWriter: Sendable {
    static func canEdit(_ url: URL) -> Bool { false }
    func write(_ edit: TagEdit, to url: URL) async throws {}
}
