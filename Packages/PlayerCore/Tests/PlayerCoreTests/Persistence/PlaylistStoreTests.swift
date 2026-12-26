import Foundation
import Testing
@testable import PlayerCore

@Suite("Playlists")
struct PlaylistStoreTests {
    let db = try! AppDatabase.inMemory()

    /// Inserts `count` tracks of 60 s each and returns their ids in order.
    func makeTracks(_ count: Int) async throws -> [Track.ID] {
        let files = (0..<count).map { LibraryStoreTests.file("/m/\($0).mp3") }
        try await db.applyScan(added: files, updated: [], removed: [])
        return try await db.fetchAllTracks().sorted { $0.url.path < $1.url.path }.map(\.id)
    }

    @Test func createWithTracksAndSummarize() async throws {
        let ids = try await makeTracks(3)
        let playlistID = try await db.createPlaylist(named: "Road Trip", trackIDs: ids + [ids[0]])
        let playlist = try #require(try await db.fetchPlaylists().first)
        #expect(playlist.id == playlistID)
        #expect(playlist.name == "Road Trip")
        #expect(playlist.trackCount == 4, "duplicates are allowed")
        #expect(playlist.totalDuration == 4 * 180)
    }

    @Test func emptyPlaylistHasZeroCounts() async throws {
        try await db.createPlaylist(named: "Empty")
        let playlist = try #require(try await db.fetchPlaylists().first)
        #expect(playlist.trackCount == 0)
        #expect(playlist.totalDuration == 0)
    }

    @Test func playlistsSortByNameCaseInsensitively() async throws {
        for name in ["beta", "Alpha", "gamma"] { try await db.createPlaylist(named: name) }
        #expect(try await db.fetchPlaylists().map(\.name) == ["Alpha", "beta", "gamma"])
    }

    @Test func addRemoveAndMoveEntries() async throws {
        let ids = try await makeTracks(4)
        let playlistID = try await db.createPlaylist(named: "P")
        try await db.addTracks(ids, toPlaylist: playlistID)
        var entries = try await db.fetchEntries(of: playlistID)
        #expect(entries.map(\.trackID) == ids)

        try await db.removeEntries([entries[1].id], fromPlaylist: playlistID)
        entries = try await db.fetchEntries(of: playlistID)
        #expect(entries.map(\.trackID) == [ids[0], ids[2], ids[3]])

        try await db.moveEntries(inPlaylist: playlistID, fromOffsets: [2], toOffset: 0)
        #expect(try await db.fetchEntries(of: playlistID).map(\.trackID) == [ids[3], ids[0], ids[2]])

        // Appending after a removal continues after the last position.
        try await db.addTracks([ids[1]], toPlaylist: playlistID)
        #expect(try await db.fetchEntries(of: playlistID).map(\.trackID) == [ids[3], ids[0], ids[2], ids[1]])
    }

    @Test func replaceAndInsertEntries() async throws {
        let ids = try await makeTracks(3)
        let playlistID = try await db.createPlaylist(named: "P", trackIDs: [ids[0]])
        try await db.replaceEntries(of: playlistID, with: [ids[2], ids[1]])
        #expect(try await db.fetchEntries(of: playlistID).map(\.trackID) == [ids[2], ids[1]])
        try await db.insertTracks([ids[0], ids[0]], intoPlaylist: playlistID, at: 1)
        #expect(try await db.fetchEntries(of: playlistID).map(\.trackID) == [ids[2], ids[0], ids[0], ids[1]])
        try await db.insertTracks([ids[1]], intoPlaylist: playlistID, at: 99)
        #expect(try await db.fetchEntries(of: playlistID).last?.trackID == ids[1])
    }

    @Test func renameAndDelete() async throws {
        let id = try await db.createPlaylist(named: "Old", now: Date(timeIntervalSince1970: 1))
        try await db.renamePlaylist(id, to: "New", now: Date(timeIntervalSince1970: 2))
        let renamed = try #require(try await db.fetchPlaylists().first)
        #expect(renamed.name == "New")
        #expect(renamed.dateModified == Date(timeIntervalSince1970: 2))
        try await db.deletePlaylist(id)
        #expect(try await db.fetchPlaylists().isEmpty)
    }

    @Test func deletingTrackRemovesItsEntries() async throws {
        let ids = try await makeTracks(2)
        let playlistID = try await db.createPlaylist(named: "P", trackIDs: ids)
        try await db.deleteTracks([ids[0]])
        #expect(try await db.fetchEntries(of: playlistID).map(\.trackID) == [ids[1]])
    }

    @Test func observationEmitsOnChange() async throws {
        var iterator = db.observePlaylists().makeAsyncIterator()
        #expect(try await iterator.next()?.isEmpty == true)
        try await db.createPlaylist(named: "Live")
        #expect(try await iterator.next()?.map(\.name) == ["Live"])
    }
}

@Suite("Array.moveElements")
struct ArrayMoveTests {
    @Test(arguments: [
        (IndexSet([0]), 3, [1, 2, 0, 3]),
        (IndexSet([3]), 0, [3, 0, 1, 2]),
        (IndexSet([0, 2]), 4, [1, 3, 0, 2]),
        (IndexSet([1, 2]), 0, [1, 2, 0, 3]),
        (IndexSet([1]), 1, [0, 1, 2, 3]),
        (IndexSet([1]), 2, [0, 1, 2, 3]),
    ])
    func matchesSwiftUISemantics(source: IndexSet, destination: Int, expected: [Int]) {
        var array = [0, 1, 2, 3]
        array.moveElements(fromOffsets: source, toOffset: destination)
        #expect(array == expected)
    }
}
