import CoreTransferable
import PlayerCore
import UniformTypeIdentifiers

extension UTType {
    /// In-app drag payload: a list of library track ids (declared in Info.plist).
    nonisolated static let trackIDs = UTType(exportedAs: "dev.simplemusicplayer.track-ids")
}

/// Songs being dragged between views (to playlists, the queue, reordering).
nonisolated struct TrackDragPayload: Codable, Transferable {
    var trackIDs: [Track.ID]

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .trackIDs)
    }
}
