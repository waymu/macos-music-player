import Foundation
import GRDB

/// Mirrors every playlist to an `.m3u8` file, so playlists survive losing the database (a damaged library is
/// moved aside and a fresh one created). Android does the same (`PlaylistFilesStorage.kt`); see
/// docs/design/playlist-safety.md.
///
/// The database stays the source of truth: ``sync()`` writes what it holds, and ``orphans()`` reports only
/// files whose playlist the database has lost, for the app to import once the library is scanned.
public struct PlaylistBackup: Sendable {
    public let folder: URL
    let database: AppDatabase

    public init(folder: URL, database: AppDatabase) {
        self.folder = folder
        self.database = database
    }

    /// A playlist found only in its backup file.
    public struct Orphan: Sendable, Equatable {
        public var name: String
        /// The file's path entries, in order.
        public var entries: [String]
        /// It was the Favorites playlist (`#SMP-FAVORITES`): restore it as Favorites if there's none yet.
        public var isFavorites = false
    }

    /// Writes one file per playlist (named after it; unchanged files aren't rewritten) and deletes files of
    /// playlists that no longer exist. Songs hidden from the library (excluded folders) are included.
    public func sync() async throws {
        let playlists = try await database.playlistsWithPaths()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var keep = Set<String>()
        for playlist in playlists {
            let url = fileURL(for: playlist.name)
            keep.insert(url.lastPathComponent)
            let text = Self.text(name: playlist.name, paths: playlist.paths, isFavorites: playlist.isFavorites)
            if (try? String(contentsOf: url, encoding: .utf8)) != text {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
        for file in try backupFiles() where !keep.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Backup files whose playlist name no playlist in the database has (case-insensitive).
    public func orphans() async throws -> [Orphan] {
        let names = Set(try await database.fetchPlaylists().map { $0.name.lowercased() })
        return try backupFiles().compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let name = Self.name(in: text) ?? url.deletingPathExtension().lastPathComponent
            guard !names.contains(name.lowercased()) else { return nil }
            return Orphan(name: name, entries: M3U.entries(from: text), isFavorites: Self.isFavorites(in: text))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Format

    /// The Favorites playlist's marker line (players skip `#` lines they don't know, so the file stays plain M3U).
    static let favoritesMarker = "#SMP-FAVORITES"

    static func text(name: String, paths: [String], isFavorites: Bool = false) -> String {
        (["#EXTM3U", "#PLAYLIST:\(name)"] + (isFavorites ? [favoritesMarker] : []) + paths).joined(separator: "\n") + "\n"
    }

    static func isFavorites(in text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { $0.trimmingCharacters(in: .whitespaces) == favoritesMarker }
    }

    static func name(in text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy
            .first { $0.hasPrefix("#PLAYLIST:") }
            .map { String($0.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespaces) }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `<name>.m3u8`, with characters that can't be in a file name replaced.
    func fileURL(for name: String) -> URL {
        let safe = name.map { "/:\\".contains($0) ? "_" : $0 }
        let base = String(safe).trimmingCharacters(in: .whitespaces)
        return folder.appending(path: (base.isEmpty || base.hasPrefix(".") ? "_" + base : base) + ".m3u8")
    }

    private func backupFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "m3u8" }
    }
}

extension AppDatabase {
    /// Every playlist's name, Favorites flag and its songs' file paths in order, hidden songs included.
    func playlistsWithPaths() async throws -> [(name: String, paths: [String], isFavorites: Bool)] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT p.id, p.name, p.isFavorites, t.path
                FROM playlist p
                LEFT JOIN playlistEntry e ON e.playlistId = p.id
                LEFT JOIN track t ON t.id = e.trackId
                ORDER BY p.id, e.position
                """)
            var result: [(id: Int64, name: String, paths: [String], isFavorites: Bool)] = []
            for row in rows {
                let id: Int64 = row["id"]
                if result.last?.id != id { result.append((id, row["name"], [], row["isFavorites"])) }
                if let path: String = row["path"] { result[result.count - 1].paths.append(path) }
            }
            return result.map { ($0.name, $0.paths, $0.isFavorites) }
        }
    }
}
