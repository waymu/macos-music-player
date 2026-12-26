import Foundation
import Testing
@testable import PlayerCore

/// Opening the on-disk database.
@Suite("Database files")
struct AppDatabaseTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "AppDatabaseTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    var url: URL { folder.appending(path: "Library.sqlite") }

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
}
