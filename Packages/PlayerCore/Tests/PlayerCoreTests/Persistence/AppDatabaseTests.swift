import Foundation
import Testing
@testable import PlayerCore

/// Opening the on-disk database, and moving a damaged one aside (the app's launch-time recovery).
@Suite("Database files")
struct AppDatabaseTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "AppDatabaseTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var url: URL { folder.appending(path: "Library.sqlite") }

    @Test func openCreatesAndReopensTheDatabase() async throws {
        let database = try AppDatabase.open(at: url)
        _ = try await database.createPlaylist(named: "Kept")
        let reopened = try AppDatabase.open(at: url)
        #expect(try await reopened.fetchPlaylists().map(\.name) == ["Kept"])
    }

    /// Playlist backups are restored only into a new database: in an existing one, a backup file without its
    /// playlist is a playlist the user just deleted or renamed.
    @Test func onlyACreatedDatabaseIsNew() throws {
        #expect(try AppDatabase.open(at: url).isNew)
        #expect(try !AppDatabase.open(at: url).isNew)
        #expect(try AppDatabase.inMemory().isNew)
    }

    /// Every build shares the user's library database, so a database written by a build with other migrations
    /// (newer, older, or experimental) must be opened as is, never erased.
    @Test func aDatabaseFromABuildWithOtherMigrationsIsKept() async throws {
        let database = try AppDatabase.open(at: url)
        _ = try await database.createPlaylist(named: "Kept")
        try await database.writer.write { db in
            try db.execute(sql: "CREATE TABLE experiment (id INTEGER PRIMARY KEY)")
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v99: from another build')")
        }
        let reopened = try AppDatabase.open(at: url)
        #expect(try await reopened.fetchPlaylists().map(\.name) == ["Kept"])
    }

    @Test func aFileThatIsNotADatabaseIsDamaged() throws {
        try Data(repeating: 0x2A, count: 4096).write(to: url)
        let error = #expect(throws: (any Error).self) { try AppDatabase.open(at: url) }
        #expect(error.map(AppDatabase.isDamaged) == true)
    }

    /// A database that can't be created or opened for another reason must not be moved aside.
    @Test func otherFailuresAreNotDamage() throws {
        let readOnly = folder.appending(path: "ReadOnly", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnly.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnly.path) }
        let error = #expect(throws: (any Error).self) { try AppDatabase.open(at: readOnly.appending(path: "Library.sqlite")) }
        #expect(error.map(AppDatabase.isDamaged) == false)
        #expect(!AppDatabase.isDamaged(CancellationError()))
    }

    @Test func movingADamagedFileKeepsItsWALAndShm() async throws {
        let fm = FileManager.default
        try Data("main".utf8).write(to: url)
        try Data("wal".utf8).write(to: URL(fileURLWithPath: url.path + "-wal"))
        try Data("shm".utf8).write(to: URL(fileURLWithPath: url.path + "-shm"))

        let damaged = try AppDatabase.moveDamagedFile(at: url, now: Date(timeIntervalSince1970: 0))

        #expect(damaged.lastPathComponent == "Library (damaged 1970-01-01T00-00-00).sqlite")
        #expect(try Data(contentsOf: damaged) == Data("main".utf8))
        #expect(try Data(contentsOf: URL(fileURLWithPath: damaged.path + "-wal")) == Data("wal".utf8))
        #expect(try Data(contentsOf: URL(fileURLWithPath: damaged.path + "-shm")) == Data("shm".utf8))
        for path in [url.path, url.path + "-wal", url.path + "-shm"] {
            #expect(!fm.fileExists(atPath: path), "\(path) should have moved")
        }
        // A fresh database can now be created in its place.
        #expect(try await AppDatabase.open(at: url).fetchPlaylists().isEmpty)
    }
}
