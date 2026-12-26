import Foundation
import PlayerCore

// TEMPORARY stub so the app shell compiles before PlayerCore.LibraryIndex lands. Delete when it does.
nonisolated struct LibraryIndex: Sendable {
    static let empty = LibraryIndex(tracks: [], roots: [])
    let tracks: [Track]
    init(tracks: [Track], roots: [URL]) { self.tracks = tracks }
    var missingTrackCount: Int { tracks.filter(\.isMissing).count }
    func folderChain(for track: Track) -> [URL] { [] }
    func trackCount(inFolder url: URL) -> Int { tracks.filter { $0.url.libraryPath.hasPrefix(url.libraryPath + "/") }.count }
}
