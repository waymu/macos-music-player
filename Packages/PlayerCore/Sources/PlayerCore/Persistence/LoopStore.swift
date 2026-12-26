import Foundation
import GRDB

/// Persistence of A-B repeat loops, one row per track that has loops.
public extension AppDatabase {
    /// All saved loops, keyed by track.
    func fetchAllLoops() async throws -> [Track.ID: TrackLoops] {
        try await writer.read { db in
            let decoder = JSONDecoder()
            var result: [Track.ID: TrackLoops] = [:]
            let rows = try Row.fetchCursor(db, sql: "SELECT trackId, loops FROM trackLoops")
            while let row = try rows.next() {
                let data: Data = row["loops"]
                let trackID: Track.ID = row["trackId"]
                do {
                    result[trackID] = try decoder.decode(TrackLoops.self, from: data)
                } catch {
                    Log.database.error("Couldn't read the loops of track \(trackID): \(error, privacy: .public)")
                }
            }
            return result
        }
    }

    /// Saves (or, when there are no sections, deletes) the loops of a track.
    func saveLoops(_ loops: TrackLoops, for trackID: Track.ID) async throws {
        let data = try JSONEncoder().encode(loops)
        try await writer.write { db in
            if loops.sections.isEmpty {
                try db.execute(sql: "DELETE FROM trackLoops WHERE trackId = ?", arguments: [trackID])
            } else {
                try db.execute(
                    sql: "INSERT INTO trackLoops (trackId, loops) VALUES (?, ?) ON CONFLICT(trackId) DO UPDATE SET loops = excluded.loops",
                    arguments: [trackID, data]
                )
            }
        }
    }
}
