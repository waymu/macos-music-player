import Foundation
import Testing
@testable import PlayerCore

/// Playlist backup files (parity PL-16, docs/design/playlist-safety.md).
@Suite("Playlist backup")
struct PlaylistBackupTests {
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "smp-playlist-backup-\(UUID().uuidString)")

    func makeDatabase() async throws -> (AppDatabase, [Track]) {
        let db = try AppDatabase.inMemory()
        try await db.applyScan(added: ["/m/a.mp3", "/m/b.mp3", "/m/c.mp3"].map { LibraryStoreTests.file($0) }, updated: [], removed: [])
        return (db, try await db.fetchAllTracks().sorted { $0.id < $1.id })
    }

    @Test func writesEachPlaylistAndRemovesDeletedOnes() async throws {
        let (db, tracks) = try await makeDatabase()
        defer { try? FileManager.default.removeItem(at: folder) }
        let mix = try await db.createPlaylist(named: "Mix: Night/Day", trackIDs: [tracks[2].id, tracks[0].id, tracks[2].id])
        _ = try await db.createPlaylist(named: "Empty")
        let backup = PlaylistBackup(folder: folder, database: db)
        try await backup.sync()

        let file = folder.appending(path: "Mix_ Night_Day.m3u8")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text == "#EXTM3U\n#PLAYLIST:Mix: Night/Day\n/m/c.mp3\n/m/a.mp3\n/m/c.mp3\n", "order and duplicates kept")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "Empty.m3u8").path))

        try await db.deletePlaylist(mix)
        try await backup.sync()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try await backup.orphans().isEmpty, "every file has its playlist")
    }

    @Test func hiddenSongsStayInTheBackup() async throws {
        let (db, tracks) = try await makeDatabase()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await db.createPlaylist(named: "P", trackIDs: tracks.map(\.id))
        try await db.ignoreFolder(URL(fileURLWithPath: "/m"))
        try await PlaylistBackup(folder: folder, database: db).sync()
        #expect(try String(contentsOf: folder.appending(path: "P.m3u8"), encoding: .utf8).contains("/m/b.mp3"))
    }

    @Test func aLostDatabaseLeavesOrphansToImport() async throws {
        let (db, tracks) = try await makeDatabase()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await db.createPlaylist(named: "Road Trip", trackIDs: [tracks[1].id, tracks[0].id])
        try await PlaylistBackup(folder: folder, database: db).sync()

        let (fresh, freshTracks) = try await makeDatabase() // e.g. a damaged library was moved aside
        let orphans = try await PlaylistBackup(folder: folder, database: fresh).orphans()
        #expect(orphans == [PlaylistBackup.Orphan(name: "Road Trip", entries: ["/m/b.mp3", "/m/a.mp3"])])
        let match = M3U.match(orphans[0].entries, relativeTo: folder, in: freshTracks)
        #expect(match.trackIDs == [freshTracks[1].id, freshTracks[0].id], "the import matches by path")
    }

    /// OUR-FAV-1: the Favorites playlist comes back as Favorites, not as a plain playlist (after which the next
    /// like would create "Favorite Songs 2").
    @Test func favoritesComeBackAsFavorites() async throws {
        let (db, tracks) = try await makeDatabase()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await db.setFavorite([tracks[2].id, tracks[0].id], true)
        try await PlaylistBackup(folder: folder, database: db).sync()
        let text = try String(contentsOf: folder.appending(path: "\(AppDatabase.favoritesName).m3u8"), encoding: .utf8)
        #expect(text == "#EXTM3U\n#PLAYLIST:\(AppDatabase.favoritesName)\n#SMP-FAVORITES\n/m/c.mp3\n/m/a.mp3\n")
        #expect(M3U.entries(from: text) == ["/m/c.mp3", "/m/a.mp3"], "the marker isn't an entry")

        let (fresh, freshTracks) = try await makeDatabase()
        let orphan = try #require(try await PlaylistBackup(folder: folder, database: fresh).orphans().first)
        #expect(orphan.isFavorites)
        let match = M3U.match(orphan.entries, relativeTo: folder, in: freshTracks)
        let restored = try await fresh.createPlaylist(named: orphan.name, trackIDs: match.trackIDs, isFavorites: orphan.isFavorites)
        #expect(try await fresh.favoriteTrackIDs() == [freshTracks[2].id, freshTracks[0].id])
        try await fresh.setFavorite([freshTracks[1].id], true)
        #expect(try await fresh.fetchPlaylists().map(\.name) == [AppDatabase.favoritesName], "the next like adds to it")
        #expect(try await fresh.fetchEntries(of: restored).count == 3)
    }

    @Test func aSecondFavoritesBackupRestoresAsAPlainPlaylist() async throws {
        let (db, tracks) = try await makeDatabase()
        try await db.setFavorite([tracks[0].id], true)
        let restored = try await db.createPlaylist(named: "Old Favorites", trackIDs: [tracks[1].id], isFavorites: true)
        #expect(try await db.favoriteTrackIDs() == [tracks[0].id], "one Favorites playlist")
        #expect(try await db.fetchPlaylists().first { $0.id == restored }?.isFavorites == false)
    }
}
