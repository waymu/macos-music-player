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

    /// Paths of available tracks whose tags couldn't be read when they were added (``ScanRequest/unreadableFiles``).
    func fetchUnreadablePaths() async throws -> Set<String> {
        try await writer.read { db in
            Set(try String.fetchAll(db, sql: "SELECT path FROM track WHERE fileError = ? AND missingSince IS NULL AND excludedAt IS NULL",
                                    arguments: [TrackFileError.unreadable.rawValue]))
        }
    }

    /// Saves why a track can't be played (`nil` clears it). ``TrackFileError/playbackFailed`` is for the session only
    /// and isn't saved.
    func setFileError(_ error: TrackFileError?, for trackID: Track.ID) async throws {
        guard error != .playbackFailed else { return }
        try await writer.write { db in
            try db.execute(sql: "UPDATE track SET fileError = ? WHERE id = ?", arguments: [error?.rawValue, trackID])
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
            try Self.applyScan(added: added, updated: updated, removed: removed, excluded: [], now: now, in: db)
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
    /// Points a track at its file's new location after the app renamed it, keeping its id (and with it its
    /// playlist entries, queue items and loops).
    func moveTrack(_ id: Track.ID, to url: URL, now: Date = .now) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE track SET path = ?, dateModified = ? WHERE id = ?", arguments: [url.libraryPath, now, id])
        }
    }

    func trackCount() async throws -> Int {
        try await writer.read { db in try TrackRecord.fetchCount(db) }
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
    /// Applies a ``ScanResult`` in one transaction: new and changed files are merged, vanished files are
    /// kept as missing, files under excluded folders are hidden and filtered-out files are deleted.
    func apply(_ result: ScanResult, now: Date = .now) async throws {
        let started = ContinuousClock.now
        try await writer.write { db in
            try Self.applyScan(added: result.added, updated: result.updated, removed: result.removed, excluded: result.excluded, now: now, in: db)
        }
        Log.database.info("Saved the scan result in \(ContinuousClock.now - started, privacy: .public)")
    }

    internal static func applyScan(added: [ScannedFile], updated: [ScannedFile], removed: [String], excluded: [String], now: Date, in db: Database) throws {
        let ignored = try String.fetchAll(db, sql: "SELECT path FROM ignoredFolder").map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        func isIgnored(_ path: String) -> Bool { ignored.contains { path.hasPrefix($0) } }

        // Mark removals first, so a file moved within this pass is matched to its old track by file ID.
        if !removed.isEmpty {
            let paths = removed.map(\.precomposedStringWithCanonicalMapping)
            try TrackRecord
                .filter(paths.contains(TrackRecord.Columns.path) && TrackRecord.Columns.missingSince == nil)
                .updateAll(db, TrackRecord.Columns.missingSince.set(to: now))
        }
        // Look up existing tracks for all scanned files with two batched queries (not two per file).
        let files = added + updated
        let scannedPaths = files.map(\.url.libraryPath)
        var byPath: [String: TrackRecord] = [:]
        for record in try TrackRecord.filter(scannedPaths.contains(TrackRecord.Columns.path)).fetchAll(db) {
            byPath[record.path] = record
        }
        let fileIDs = files.compactMap { $0.fileID.map { Int64(bitPattern: $0) } }
        var missingByFileID: [Int64: [TrackRecord]] = [:]
        if !fileIDs.isEmpty {
            for record in try TrackRecord.filter(fileIDs.contains(TrackRecord.Columns.fileID) && TrackRecord.Columns.missingSince != nil).fetchAll(db) {
                if let id = record.fileID { missingByFileID[id, default: []].append(record) }
            }
        }
        for (file, path) in zip(files, scannedPaths) {
            // Same path, or a missing track with the same file identity and size (moved/renamed; file ids
            // are only unique per volume, so the size must match too).
            var existing = byPath[path]
            if existing == nil, let fileID = file.fileID.map({ Int64(bitPattern: $0) }),
               let index = missingByFileID[fileID]?.firstIndex(where: { $0.fileSize == file.stamp.size }) {
                existing = missingByFileID[fileID]?.remove(at: index)
            }
            if var existing {
                existing.merge(file)
                if !isIgnored(existing.path) { existing.excludedAt = nil } // back in a visible folder
                try existing.update(db)
                byPath[existing.path] = existing
            } else {
                var record = TrackRecord(file: file, dateAdded: now)
                try record.insert(db)
                byPath[record.path] = record
            }
        }
        if !excluded.isEmpty {
            // Files under an excluded folder are hidden (kept for "include again"). The rest are explicit structural
            // exclusions (a type the app can't play, a hidden path, a package), which are deleted. Filters never get
            // here: the minimum length hides songs at library load (docs/design/playlist-safety.md, "filters hide").
            let paths = excluded.map(\.precomposedStringWithCanonicalMapping)
            let hidden = paths.filter(isIgnored)
            let deleted = paths.filter { !isIgnored($0) }
            if !hidden.isEmpty {
                try TrackRecord.filter(hidden.contains(TrackRecord.Columns.path) && TrackRecord.Columns.excludedAt == nil)
                    .updateAll(db, TrackRecord.Columns.excludedAt.set(to: now))
            }
            if !deleted.isEmpty {
                try TrackRecord.filter(deleted.contains(TrackRecord.Columns.path)).deleteAll(db)
            }
        }
        try TrackRecord
            .filter(TrackRecord.Columns.missingSince < now.addingTimeInterval(-missingTrackRetention))
            .deleteAll(db)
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
