import Foundation
import GRDB

/// Favorites (parity FA-3): liked songs, kept in the built-in Favorites playlist. It is created the first time a
/// song is favorited; deleting it simply un-favorites everything.
public extension AppDatabase {
    /// The Favorites playlist's name when it's created ("Favorite Songs 2" if a playlist already has the name).
    static let favoritesName = "Favorite Songs"

    /// Songs in the Favorites playlist.
    func favoriteTrackIDs() async throws -> Set<Track.ID> {
        try await writer.read(Self.favoriteTrackIDs)
    }

    /// Emits the favorite songs now and after every change.
    func observeFavoriteTrackIDs() -> AsyncThrowingStream<Set<Track.ID>, any Error> {
        Self.stream(ValueObservation.tracking(Self.favoriteTrackIDs), in: writer)
    }

    /// Adds songs to Favorites (each once, at the end) or removes every copy of them.
    func setFavorite(_ trackIDs: [Track.ID], _ isFavorite: Bool, now: Date = .now) async throws {
        guard !trackIDs.isEmpty else { return }
        try await writer.write { db in
            let existing = try Int64.fetchOne(db, sql: "SELECT id FROM playlist WHERE isFavorites")
            if isFavorite {
                let playlistID = try existing ?? Self.createFavorites(now: now, in: db)
                let present = Set(try Int64.fetchAll(db, sql: "SELECT trackId FROM playlistEntry WHERE playlistId = ?", arguments: [playlistID]))
                var seen = present
                let added = trackIDs.filter { seen.insert($0).inserted }
                guard !added.isEmpty else { return }
                try Self.append(added, to: playlistID, in: db)
                try Self.touch(playlistID, now: now, in: db)
            } else if let playlistID = existing {
                try PlaylistEntryRecord.filter(Column("playlistId") == playlistID && trackIDs.contains(Column("trackId"))).deleteAll(db)
                try Self.renumber(playlistID, in: db)
                try Self.touch(playlistID, now: now, in: db)
            }
        }
    }

    private static func favoriteTrackIDs(_ db: Database) throws -> Set<Track.ID> {
        Set(try Int64.fetchAll(db, sql: """
            SELECT e.trackId FROM playlistEntry e JOIN playlist p ON p.id = e.playlistId WHERE p.isFavorites
            """))
    }

    private static func createFavorites(now: Date, in db: Database) throws -> Playlist.ID {
        let names = Set(try String.fetchAll(db, sql: "SELECT name FROM playlist").map { $0.lowercased() })
        var name = favoritesName
        var number = 2
        while names.contains(name.lowercased()) {
            name = "\(favoritesName) \(number)"
            number += 1
        }
        var record = PlaylistRecord(id: nil, name: name, dateCreated: now, dateModified: now, isFavorites: true)
        try record.insert(db)
        return db.lastInsertedRowID
    }
}
