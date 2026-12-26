import Foundation
import GRDB

/// Library track persistence.
public extension AppDatabase {
    /// How long a missing file stays in the library (keeping its playlist entries) before it is purged.
    static let missingTrackRetention: TimeInterval = 90 * 24 * 60 * 60

    /// All tracks (without lyrics), in no particular order. Includes missing tracks.
    func fetchAllTracks() async throws -> [Track] {
        try await writer.read { db in
            try TrackRecord
                .select(TrackRecord.listSelection)
                .fetchAll(db)
                .map { $0.makeTrack() }
        }
    }

    /// File stamps of every available (not missing) track, keyed by ``URL/libraryPath``.
    ///
    /// Missing tracks are left out on purpose: when their file reappears the scanner reports it as
    /// added, and ``applyScan(added:updated:removed:now:)`` restores the existing track.
    func fetchFileStamps() async throws -> [String: FileStamp] {
        try await writer.read { db in
            var result: [String: FileStamp] = [:]
            let rows = try Row.fetchCursor(db, sql: "SELECT path, fileSize, fileModifiedAt FROM track WHERE missingSince IS NULL AND excludedAt IS NULL")
            while let row = try rows.next() {
                result[row["path"]] = FileStamp(size: row["fileSize"], modifiedAt: row["fileModifiedAt"])
            }
            return result
        }
    }

    /// Applies the result of a library scan in a single transaction.
    ///
    /// - Parameters:
    ///   - added: Files not known (or known only as missing). A file whose path or file identity matches a
    ///     missing track restores that track, keeping its id, playlist entries and queue items.
    ///   - updated: Known files whose content changed. Merged with the library's non-empty-overwrite rules.
    ///   - removed: Paths (``URL/libraryPath``) of files that are gone. They are kept as *missing* for
    ///     ``missingTrackRetention`` (so unplugging a drive doesn't wipe playlists) and purged afterwards.
    func applyScan(added: [ScannedFile], updated: [ScannedFile], removed: [String], now: Date = .now) async throws {
        try await writer.write { db in
            // Mark removals first, so a file moved within this pass is matched to its old track by file ID.
            if !removed.isEmpty {
                let paths = removed.map(\.precomposedStringWithCanonicalMapping)
                try TrackRecord
                    .filter(paths.contains(TrackRecord.Columns.path) && TrackRecord.Columns.missingSince == nil)
                    .updateAll(db, TrackRecord.Columns.missingSince.set(to: now))
            }
            for file in added + updated {
                if var existing = try Self.existingRecord(for: file, in: db) {
                    existing.merge(file)
                    try existing.update(db)
                } else {
                    var record = TrackRecord(file: file, dateAdded: now)
                    try record.insert(db)
                }
            }
            try TrackRecord
                .filter(TrackRecord.Columns.missingSince < now.addingTimeInterval(-Self.missingTrackRetention))
                .deleteAll(db)
        }
    }

    /// Lyrics stored for a track, if any.
    func lyrics(for trackID: Track.ID) async throws -> String? {
        try await writer.read { db in
            try String.fetchOne(db, TrackRecord.select(TrackRecord.Columns.lyrics).filter(key: trackID))
        }
    }

    /// Deletes tracks from the library (not from disk).
    func deleteTracks(_ ids: [Track.ID]) async throws {
        guard !ids.isEmpty else { return }
        _ = try await writer.write { db in
            try TrackRecord.deleteAll(db, keys: ids)
        }
    }

    /// Number of tracks in the library.
    func trackCount() async throws -> Int {
        try await writer.read { db in try TrackRecord.fetchCount(db) }
    }

    /// The track a scanned file corresponds to: same path, or a missing track with the same file identity
    /// (the file was moved or renamed).
    private static func existingRecord(for file: ScannedFile, in db: Database) throws -> TrackRecord? {
        if let byPath = try TrackRecord.filter(TrackRecord.Columns.path == file.url.libraryPath).fetchOne(db) {
            return byPath
        }
        guard let fileID = file.fileID else { return nil }
        // File ids are only unique per volume (and reused on some file systems), so also require the
        // same size — a moved file keeps it.
        return try TrackRecord
            .filter(TrackRecord.Columns.fileID == Int64(bitPattern: fileID)
                && TrackRecord.Columns.missingSince != nil
                && Column("fileSize") == file.stamp.size)
            .fetchOne(db)
    }
}

extension TrackRecord {
    enum Columns {
        static let id = CodingKeys.id
        static let path = CodingKeys.path
        static let lyrics = CodingKeys.lyrics
        static let missingSince = CodingKeys.missingSince
        static let fileID = CodingKeys.fileID
        static let excludedAt = CodingKeys.excludedAt
    }
}

public extension AppDatabase {
    /// Applies a ``ScanResult``: new and changed files are merged, vanished files are kept as missing,
    /// and files that are now excluded (ignored folder, filtered out) are deleted.
    func apply(_ result: ScanResult, now: Date = .now) async throws {
        try await applyScan(added: result.added, updated: result.updated, removed: result.removed, now: now)
        if !result.excluded.isEmpty {
            let paths = result.excluded.map(\.precomposedStringWithCanonicalMapping)
            try await writer.write { db in
                // Files under an excluded folder are hidden (kept for "include again"); other excluded files
                // (filtered out by duration/extension) are deleted, as in the Android app.
                let ignored = try String.fetchAll(db, sql: "SELECT path FROM ignoredFolder")
                let (hidden, deleted) = paths.reduce(into: ([String](), [String]())) { result, path in
                    if ignored.contains(where: { path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) {
                        result.0.append(path)
                    } else {
                        result.1.append(path)
                    }
                }
                if !hidden.isEmpty {
                    try TrackRecord.filter(hidden.contains(TrackRecord.Columns.path) && TrackRecord.Columns.excludedAt == nil)
                        .updateAll(db, TrackRecord.Columns.excludedAt.set(to: now))
                }
                if !deleted.isEmpty {
                    try TrackRecord.filter(deleted.contains(TrackRecord.Columns.path)).deleteAll(db)
                }
            }
        }
    }
}

public extension AppDatabase {
    /// Replaces a track's metadata exactly (including cleared fields), e.g. after the user edited its tags.
    /// Unlike scan merges, empty values do clear the stored ones. Identity and membership are kept.
    func replaceMetadata(of trackID: Track.ID, with file: ScannedFile, now: Date = .now) async throws {
        try await writer.write { db in
            guard let existing = try TrackRecord.fetchOne(db, key: trackID) else { return }
            var record = TrackRecord(id: existing.id, path: existing.path, file: file, dateAdded: existing.dateAdded)
            record.dateModified = now
            record.fileID = file.fileID.map { Int64(bitPattern: $0) } ?? existing.fileID
            try record.update(db)
        }
    }
}
