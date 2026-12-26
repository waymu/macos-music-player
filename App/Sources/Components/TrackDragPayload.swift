import CoreTransferable
import PlayerCore
import UniformTypeIdentifiers

extension UTType {
    /// In-app drag payload: a list of library track ids (declared in Info.plist).
    nonisolated static let trackIDs = UTType(exportedAs: "dev.simplemusicplayer.track-ids")
}

/// Songs being dragged between views (to playlists, the queue, reordering), and out to Finder.
///
/// In-app drop targets read the track ids. When a payload carries a `fileURL` (one song per payload; a
/// multi-row drag carries one payload per row), it also exports that file, so dropping on Finder copies it.
nonisolated struct TrackDragPayload: Codable, Transferable {
    var trackIDs: [Track.ID]
    /// The song's file, for drags to Finder. `nil` for containers (albums, folders) dragged as their songs.
    var fileURL: URL?

    init(trackIDs: [Track.ID], fileURL: URL? = nil) {
        self.trackIDs = trackIDs
        self.fileURL = fileURL
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .trackIDs)
        FileRepresentation(exportedContentType: .audio) { payload in
            guard let url = payload.fileURL else { throw CocoaError(.fileNoSuchFile) }
            return SentTransferredFile(url, allowAccessingOriginalFile: true)
        }
        .exportingCondition { $0.fileURL != nil }
    }
}
