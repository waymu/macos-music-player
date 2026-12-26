import Foundation
import GRDB

/// The app's SQLite database: library tracks, playlists, play queues and library folders.
///
/// Thread-safe; all access goes through GRDB's `DatabaseWriter` (a `DatabasePool` on disk,
/// a `DatabaseQueue` in memory for tests and UI-test runs).
public final class AppDatabase: Sendable {
    let writer: any DatabaseWriter

    /// Opens (creating if needed) the database at `url` and runs pending migrations.
    public static func open(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let pool = try DatabasePool(path: url.path, configuration: makeConfiguration())
        return try AppDatabase(pool)
    }

    /// A fresh, empty in-memory database.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue(configuration: makeConfiguration()))
    }

    /// The default on-disk location: `~/Library/Application Support/<bundle>/Library.sqlite`
    /// (inside the sandbox container when sandboxed).
    public static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = support.appending(path: Bundle.main.bundleIdentifier ?? "SimpleMusicPlayer", directoryHint: .isDirectory)
        return folder.appending(path: "Library.sqlite")
    }

    init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    private static func makeConfiguration() -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.label = "AppDatabase"
        return config
    }
}

// MARK: - Schema

extension AppDatabase {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        #if DEBUG
        migrator.eraseDatabaseOnSchemaChange = true
        #endif

        migrator.registerMigration("v1") { db in
            try db.create(table: "track") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("path", .text).notNull().unique()
                t.column("title", .text)
                t.column("artist", .text)
                t.column("album", .text)
                t.column("albumArtist", .text)
                t.column("genres", .text).notNull().defaults(to: "")
                t.column("trackNumber", .integer)
                t.column("trackCount", .integer)
                t.column("discNumber", .integer)
                t.column("discCount", .integer)
                t.column("year", .integer)
                t.column("comment", .text)
                t.column("lyrics", .text)
                t.column("duration", .double).notNull().defaults(to: 0)
                t.column("hasArtwork", .boolean).notNull().defaults(to: false)
                t.column("bitRate", .integer)
                t.column("sampleRate", .double)
                t.column("channelCount", .integer)
                t.column("fileSize", .integer).notNull()
                t.column("fileModifiedAt", .datetime).notNull()
                t.column("dateAdded", .datetime).notNull()
                t.column("dateModified", .datetime).notNull()
                /// Set while the file can't be found (e.g. its drive is unmounted); purged after 90 days.
                t.column("missingSince", .datetime)
                /// File-system identity (inode-based) used to recognize moved/renamed files.
                t.column("fileID", .integer).indexed()
            }

            try db.create(table: "trackLoops") { t in
                t.primaryKey("trackId", .integer).references("track", onDelete: .cascade)
                t.column("loops", .blob).notNull()
            }

            try db.create(table: "playlist") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("dateCreated", .datetime).notNull()
                t.column("dateModified", .datetime).notNull()
            }

            try db.create(table: "playlistEntry") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("playlist", onDelete: .cascade).notNull()
                t.belongsTo("track", onDelete: .cascade).notNull()
                t.column("position", .integer).notNull()
            }
            try db.create(index: "playlistEntry_on_playlistId_position", on: "playlistEntry", columns: ["playlistId", "position"])

            try db.create(table: "queueItem") { t in
                t.autoIncrementedPrimaryKey("id")
                t.belongsTo("track", onDelete: .cascade).notNull()
                t.column("position", .integer).notNull()
                t.column("shuffledPosition", .integer).notNull()
            }

            try db.create(table: "libraryFolder") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("path", .text).notNull().unique()
                t.column("bookmark", .blob)
                t.column("dateAdded", .datetime).notNull()
            }

            try db.create(table: "ignoredFolder") { t in
                t.primaryKey("path", .text)
                t.column("dateAdded", .datetime).notNull()
            }
        }

        migrator.registerMigration("v2: soft folder exclusion") { db in
            try db.alter(table: "track") { t in
                /// Set while the track's folder is excluded from the library; the row (and its playlist
                /// entries and loops) is kept so including the folder again restores everything.
                t.add(column: "excludedAt", .datetime)
            }
        }

        migrator.registerMigration("v3: multiple queues") { db in
            // docs/design/queues.md. `queueItem` stays exactly as it was: it holds the ACTIVE queue, so builds
            // from before multiple queues keep working on the same database and never see the others. Inactive
            // queues live only in these new tables.
            try db.create(table: "queue") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("name", .text).notNull()
                t.column("dateCreated", .datetime).notNull()
                /// When the queue was last active (list order; the fallback after deleting the active one).
                t.column("dateUsed", .datetime).notNull()
                /// The one queue whose items are in `queueItem`.
                t.column("isActive", .boolean).notNull().defaults(to: false)
                /// Where an inactive queue was left. The active queue's live state is in `PlayerStateStore`.
                t.column("currentItemId", .integer)
                t.column("isShuffled", .boolean).notNull().defaults(to: false)
                t.column("resumePositions", .blob)
                /// What the queue was started from (an opaque key the app defines, e.g. an album or folder);
                /// replaying that source reuses the queue. `NULL` for queues not tied to a source.
                t.column("source", .text)
            }
            try db.execute(sql: "CREATE UNIQUE INDEX queue_active ON queue(isActive) WHERE isActive")
            let now = Date()
            try db.execute(
                sql: "INSERT INTO queue (id, name, dateCreated, dateUsed, isActive) VALUES (1, ?, ?, ?, 1)",
                arguments: [QueueSummary.firstQueueName, now, now]
            )
            try db.create(table: "savedQueueItem") { t in
                t.belongsTo("queue", onDelete: .cascade).notNull()
                t.column("id", .integer).notNull()
                t.belongsTo("track", onDelete: .cascade).notNull()
                t.column("position", .integer).notNull()
                t.column("shuffledPosition", .integer).notNull()
                t.primaryKey(["queueId", "id"])
            }
        }

        migrator.registerMigration("v4: favorites") { db in
            // The Favorites playlist (parity FA-3) is an ordinary playlist with this flag; at most one has it.
            try db.alter(table: "playlist") { t in
                t.add(column: "isFavorites", .boolean).notNull().defaults(to: false)
            }
            try db.execute(sql: "CREATE UNIQUE INDEX playlist_favorites ON playlist(isFavorites) WHERE isFavorites")
        }

        return migrator
    }
}
