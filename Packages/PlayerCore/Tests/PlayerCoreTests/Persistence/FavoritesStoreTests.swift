import Foundation
import GRDB
import Testing
@testable import PlayerCore

/// Favorites (parity FA-3).
@Suite("Favorites")
struct FavoritesStoreTests {
    func makeDatabase() async throws -> (AppDatabase, [Track.ID]) {
        let db = try AppDatabase.inMemory()
        try await db.applyScan(added: ["/m/a.mp3", "/m/b.mp3", "/m/c.mp3"].map { LibraryStoreTests.file($0) }, updated: [], removed: [])
        return (db, try await db.fetchAllTracks().map(\.id).sorted())
    }

    @Test func favoritingCreatesThePlaylistOnceAndKeepsEachSongOnce() async throws {
        let (db, ids) = try await makeDatabase()
        #expect(try await db.favoriteTrackIDs().isEmpty)
        try await db.setFavorite([ids[1], ids[0]], true)
        try await db.setFavorite([ids[0], ids[2]], true)
        #expect(try await db.favoriteTrackIDs() == Set(ids))
        let playlists = try await db.fetchPlaylists()
        #expect(playlists.filter(\.isFavorites).count == 1)
        let favorites = try #require(playlists.first)
        #expect(favorites.isFavorites, "listed first")
        #expect(favorites.name == AppDatabase.favoritesName)
        #expect(try await db.fetchEntries(of: favorites.id).map(\.trackID) == [ids[1], ids[0], ids[2]])

        try await db.setFavorite([ids[0]], false)
        #expect(try await db.favoriteTrackIDs() == [ids[1], ids[2]])
    }

    @Test func aUserPlaylistWithTheSameNameIsLeftAlone() async throws {
        let (db, ids) = try await makeDatabase()
        _ = try await db.createPlaylist(named: "favorite songs", trackIDs: [ids[0]])
        try await db.setFavorite([ids[1]], true)
        let favorites = try #require(try await db.fetchPlaylists().first(where: \.isFavorites))
        #expect(favorites.name == "Favorite Songs 2")
        #expect(try await db.favoriteTrackIDs() == [ids[1]])
    }

    @Test func deletingFavoritesUnfavoritesEverything() async throws {
        let (db, ids) = try await makeDatabase()
        try await db.setFavorite(ids, true)
        let favorites = try #require(try await db.fetchPlaylists().first(where: \.isFavorites))
        try await db.deletePlaylist(favorites.id)
        #expect(try await db.favoriteTrackIDs().isEmpty)
        try await db.setFavorite([ids[0]], true)
        #expect(try await db.fetchPlaylists().filter(\.isFavorites).count == 1, "recreated")
    }
}
