import Foundation
import GRDB

/// A user playlist with summary information.
public struct Playlist: Identifiable, Hashable, Sendable {
    public typealias ID = Int64
    public let id: ID
    public var name: String
    public var dateCreated: Date
    public var dateModified: Date
    public var trackCount: Int
    public var totalDuration: TimeInterval
    /// The built-in Favorites playlist (liked songs).
    public var isFavorites = false
}

/// One position in a playlist. The same track may appear more than once.
public struct PlaylistEntry: Identifiable, Hashable, Sendable {
    public typealias ID = Int64
    public let id: ID
    public let trackID: Track.ID

    public init(id: ID, trackID: Track.ID) {
        self.id = id
        self.trackID = trackID
    }
}

struct PlaylistRecord: Codable, FetchableRecord, MutablePersistableRecord, Sendable {
    static let databaseTableName = "playlist"
    var id: Int64?
    var name: String
    var dateCreated: Date
    var dateModified: Date
    var isFavorites = false
    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

struct PlaylistEntryRecord: Codable, FetchableRecord, MutablePersistableRecord, Sendable {
    static let databaseTableName = "playlistEntry"
    var id: Int64?
    var playlistId: Int64
    var trackId: Int64
    var position: Int
    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}

public extension AppDatabase {
    /// All playlists with entry counts and durations: Favorites first, then by name.
    func fetchPlaylists() async throws -> [Playlist] {
        try await writer.read(Self.fetchPlaylists)
    }

    /// Emits the playlist list now and after every change.
    func observePlaylists() -> AsyncThrowingStream<[Playlist], any Error> {
        Self.stream(ValueObservation.tracking(Self.fetchPlaylists), in: writer)
    }

    private static func fetchPlaylists(_ db: Database) throws -> [Playlist] {
        let sql = """
            SELECT p.id, p.name, p.dateCreated, p.dateModified, p.isFavorites,
                   COUNT(t.id) AS trackCount, COALESCE(SUM(t.duration), 0) AS totalDuration
            FROM playlist p
            LEFT JOIN playlistEntry e ON e.playlistId = p.id
            LEFT JOIN track t ON t.id = e.trackId
            GROUP BY p.id
            ORDER BY p.isFavorites DESC, p.name COLLATE NOCASE, p.id
            """
        return try Row.fetchAll(db, sql: sql).map { row in
            Playlist(
                id: row["id"], name: row["name"], dateCreated: row["dateCreated"], dateModified: row["dateModified"],
                trackCount: row["trackCount"], totalDuration: row["totalDuration"], isFavorites: row["isFavorites"]
            )
        }
    }

    /// - Parameter isFavorites: Make it the Favorites playlist (restoring a backup), unless one already exists.
    @discardableResult
    func createPlaylist(named name: String, trackIDs: [Track.ID] = [], isFavorites: Bool = false, now: Date = .now) async throws -> Playlist.ID {
        try await writer.write { db in
            let favorites = try isFavorites && !(Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM playlist WHERE isFavorites)") ?? false)
            var record = PlaylistRecord(id: nil, name: name, dateCreated: now, dateModified: now, isFavorites: favorites)
            try record.insert(db)
            let id = try require(record.id)
            try Self.append(trackIDs, to: id, in: db)
            return id
        }
    }

    func renamePlaylist(_ id: Playlist.ID, to name: String, now: Date = .now) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE playlist SET name = ?, dateModified = ? WHERE id = ?", arguments: [name, now, id])
        }
    }

    func deletePlaylist(_ id: Playlist.ID) async throws {
        _ = try await writer.write { db in try PlaylistRecord.deleteOne(db, key: id) }
    }

    /// Entries of a playlist in order.
    func fetchEntries(of playlistID: Playlist.ID) async throws -> [PlaylistEntry] {
        try await writer.read { db in try Self.fetchEntries(of: playlistID, in: db) }
    }

    /// Emits the playlist's entries now and after every change.
    func observeEntries(of playlistID: Playlist.ID) -> AsyncThrowingStream<[PlaylistEntry], any Error> {
        Self.stream(ValueObservation.tracking { db in try Self.fetchEntries(of: playlistID, in: db) }, in: writer)
    }

    /// Bridges a GRDB observation to a plain async stream so callers don't depend on GRDB.
    internal static func stream<Value: Sendable>(
        _ observation: ValueObservation<ValueReducers.Fetch<Value>>, in writer: any DatabaseWriter
    ) -> AsyncThrowingStream<Value, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await value in observation.values(in: writer) { continuation.yield(value) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func fetchEntries(of playlistID: Playlist.ID, in db: Database) throws -> [PlaylistEntry] {
        try PlaylistEntryRecord
            .filter(Column("playlistId") == playlistID)
            .order(Column("position"))
            .fetchAll(db)
            .map { PlaylistEntry(id: $0.id ?? 0, trackID: $0.trackId) }
    }

    /// Appends tracks to the end of a playlist.
    func addTracks(_ trackIDs: [Track.ID], toPlaylist playlistID: Playlist.ID, now: Date = .now) async throws {
        guard !trackIDs.isEmpty else { return }
        try await writer.write { db in
            try Self.append(trackIDs, to: playlistID, in: db)
            try Self.touch(playlistID, now: now, in: db)
        }
    }

    /// Replaces all entries of a playlist with `trackIDs`, in order (used for undo and permanent sorting).
    func replaceEntries(of playlistID: Playlist.ID, with trackIDs: [Track.ID], now: Date = .now) async throws {
        try await writer.write { db in
            try PlaylistEntryRecord.filter(Column("playlistId") == playlistID).deleteAll(db)
            try Self.append(trackIDs, to: playlistID, in: db)
            try Self.touch(playlistID, now: now, in: db)
        }
    }

    /// Inserts tracks at `index` (clamped) in a playlist.
    func insertTracks(_ trackIDs: [Track.ID], intoPlaylist playlistID: Playlist.ID, at index: Int, now: Date = .now) async throws {
        guard !trackIDs.isEmpty else { return }
        try await writer.write { db in
            var ids = try Int64.fetchAll(db, sql: "SELECT trackId FROM playlistEntry WHERE playlistId = ? ORDER BY position", arguments: [playlistID])
            ids.insert(contentsOf: trackIDs, at: min(max(0, index), ids.count))
            try PlaylistEntryRecord.filter(Column("playlistId") == playlistID).deleteAll(db)
            try Self.append(ids, to: playlistID, in: db)
            try Self.touch(playlistID, now: now, in: db)
        }
    }

    func removeEntries(_ entryIDs: [PlaylistEntry.ID], fromPlaylist playlistID: Playlist.ID, now: Date = .now) async throws {
        guard !entryIDs.isEmpty else { return }
        try await writer.write { db in
            try PlaylistEntryRecord.filter(entryIDs.contains(Column("id"))).deleteAll(db)
            try Self.renumber(playlistID, in: db)
            try Self.touch(playlistID, now: now, in: db)
        }
    }

    /// Moves entries like `Array.move(fromOffsets:toOffset:)`.
    func moveEntries(inPlaylist playlistID: Playlist.ID, fromOffsets source: IndexSet, toOffset destination: Int, now: Date = .now) async throws {
        try await writer.write { db in
            var ids = try Int64.fetchAll(db, sql: "SELECT id FROM playlistEntry WHERE playlistId = ? ORDER BY position", arguments: [playlistID])
            ids.moveElements(fromOffsets: source, toOffset: destination)
            for (position, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE playlistEntry SET position = ? WHERE id = ?", arguments: [position, id])
            }
            try Self.touch(playlistID, now: now, in: db)
        }
    }

    internal static func append(_ trackIDs: [Track.ID], to playlistID: Playlist.ID, in db: Database) throws {
        var position = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM playlistEntry WHERE playlistId = ?", arguments: [playlistID]) ?? 0
        for trackID in trackIDs {
            var entry = PlaylistEntryRecord(id: nil, playlistId: playlistID, trackId: trackID, position: position)
            try entry.insert(db)
            position += 1
        }
    }

    internal static func renumber(_ playlistID: Playlist.ID, in db: Database) throws {
        let ids = try Int64.fetchAll(db, sql: "SELECT id FROM playlistEntry WHERE playlistId = ? ORDER BY position", arguments: [playlistID])
        for (position, id) in ids.enumerated() {
            try db.execute(sql: "UPDATE playlistEntry SET position = ? WHERE id = ?", arguments: [position, id])
        }
    }

    internal static func touch(_ playlistID: Playlist.ID, now: Date, in db: Database) throws {
        try db.execute(sql: "UPDATE playlist SET dateModified = ? WHERE id = ?", arguments: [now, playlistID])
    }
}

private func require<T>(_ value: T?) throws -> T {
    guard let value else { throw DatabaseError(message: "unexpected nil") }
    return value
}
