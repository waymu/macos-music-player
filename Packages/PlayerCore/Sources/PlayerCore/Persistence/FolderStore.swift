import Foundation
import GRDB

/// A root folder the user added to the library.
public struct LibraryFolder: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var url: URL
    /// Security-scoped bookmark granting sandboxed access across launches (nil for folders the
    /// app can always read, e.g. ~/Music via entitlement).
    public var bookmark: Data?
    public var dateAdded: Date

    public init(id: Int64, url: URL, bookmark: Data?, dateAdded: Date) {
        self.id = id
        self.url = url
        self.bookmark = bookmark
        self.dateAdded = dateAdded
    }
}

struct LibraryFolderRecord: Codable, FetchableRecord, MutablePersistableRecord, Sendable {
    static let databaseTableName = "libraryFolder"
    var id: Int64?
    var path: String
    var bookmark: Data?
    var dateAdded: Date

    mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }

    func makeFolder() -> LibraryFolder {
        LibraryFolder(id: id ?? 0, url: URL(fileURLWithPath: path, isDirectory: true), bookmark: bookmark, dateAdded: dateAdded)
    }
}

struct IgnoredFolderRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "ignoredFolder"
    var path: String
    var dateAdded: Date
}

public extension AppDatabase {
    func fetchLibraryFolders() async throws -> [LibraryFolder] {
        try await writer.read { db in
            try LibraryFolderRecord.order(Column("path")).fetchAll(db).map { $0.makeFolder() }
        }
    }

    /// Adds a root folder (no-op if it is already present, except refreshing its bookmark).
    @discardableResult
    func addLibraryFolder(_ url: URL, bookmark: Data?, now: Date = .now) async throws -> LibraryFolder {
        let path = url.libraryPath
        return try await writer.write { db in
            if var existing = try LibraryFolderRecord.filter(Column("path") == path).fetchOne(db) {
                existing.bookmark = bookmark ?? existing.bookmark
                try existing.update(db)
                return existing.makeFolder()
            }
            var record = LibraryFolderRecord(id: nil, path: path, bookmark: bookmark, dateAdded: now)
            try record.insert(db)
            return record.makeFolder()
        }
    }

    func updateBookmark(_ bookmark: Data, forFolder id: Int64) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE libraryFolder SET bookmark = ? WHERE id = ?", arguments: [bookmark, id])
        }
    }

    /// Removes a root folder and every track located under it that no other root still covers
    /// (roots can be nested, e.g. ~/Music and ~/Music/Jazz): those tracks keep their playlist entries
    /// and loops.
    func removeLibraryFolder(_ id: Int64) async throws {
        try await writer.write { db in
            guard let folder = try LibraryFolderRecord.fetchOne(db, key: id) else { return }
            _ = try LibraryFolderRecord.deleteOne(db, key: id)
            let others = try String.fetchAll(db, sql: "SELECT path FROM libraryFolder")
            guard !others.contains(where: { folder.path.isWithin(libraryPath: $0) }) else { return }
            try Self.deleteTracks(under: folder.path, except: others.filter { $0.isWithin(libraryPath: folder.path) }, in: db)
        }
    }

    func fetchIgnoredFolders() async throws -> [URL] {
        try await writer.read { db in
            try IgnoredFolderRecord.order(Column("path")).fetchAll(db).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        }
    }

    /// Excludes a folder from the library. Its tracks are hidden, not deleted, so their playlist
    /// entries and loops come back when the folder is included again.
    func ignoreFolder(_ url: URL, now: Date = .now) async throws {
        let path = url.libraryPath
        try await writer.write { db in
            try IgnoredFolderRecord(path: path, dateAdded: now).save(db)
            try Self.setExcluded(true, under: path, now: now, in: db)
        }
    }

    /// Includes a previously excluded folder again (its hidden tracks reappear with their old identity).
    func unignoreFolder(_ url: URL) async throws {
        let path = url.libraryPath
        try await writer.write { db in
            _ = try IgnoredFolderRecord.deleteOne(db, key: path)
            try Self.setExcluded(false, under: path, now: .now, in: db)
        }
    }

    internal static func setExcluded(_ excluded: Bool, under folderPath: String, now: Date, in db: Database) throws {
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        try db.execute(
            sql: "UPDATE track SET excludedAt = ? WHERE substr(path, 1, ?) = ?",
            arguments: [excluded ? now : nil, prefix.unicodeScalars.count, prefix]
        )
    }

    /// Deletes every track whose file lies inside `folderPath` but not inside one of `keptFolders`
    /// (case-sensitive prefix match).
    internal static func deleteTracks(under folderPath: String, except keptFolders: [String] = [], in db: Database) throws {
        func prefix(_ path: String) -> String { path.hasSuffix("/") ? path : path + "/" }
        var sql = "DELETE FROM track WHERE substr(path, 1, ?) = ?"
        var arguments: StatementArguments = [prefix(folderPath).unicodeScalars.count, prefix(folderPath)]  // SQLite substr counts code points
        for kept in keptFolders.map(prefix) {
            sql += " AND substr(path, 1, ?) <> ?"
            arguments += [kept.unicodeScalars.count, kept]
        }
        try db.execute(sql: sql, arguments: arguments)
    }
}
