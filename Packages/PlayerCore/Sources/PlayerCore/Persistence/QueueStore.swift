import Foundation
import GRDB

struct QueueItemRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "queueItem"
    var id: Int64
    var trackId: Int64
    var position: Int
    var shuffledPosition: Int
}

/// The persisted shape of the play queue (both orders).
public struct StoredQueue: Sendable, Equatable {
    public var items: [QueueItem]
    public var shuffledItems: [QueueItem]
}

public extension AppDatabase {
    /// Loads the queue items in original and shuffled order. Items whose tracks were deleted are gone
    /// (foreign-key cascade).
    func loadQueue() async throws -> StoredQueue {
        try await writer.read { db in
            let records = try QueueItemRecord.order(Column("position")).fetchAll(db)
            let items = records.map { QueueItem(id: $0.id, trackID: $0.trackId) }
            let shuffled = records.sorted { $0.shuffledPosition < $1.shuffledPosition }.map { QueueItem(id: $0.id, trackID: $0.trackId) }
            return StoredQueue(items: items, shuffledItems: shuffled)
        }
    }

    /// Replaces the persisted queue with `queue` in one transaction.
    func saveQueue(_ queue: StoredQueue) async throws {
        try await writer.write { db in
            try QueueItemRecord.deleteAll(db)
            var shuffledPosition: [QueueItem.ID: Int] = [:]
            shuffledPosition.reserveCapacity(queue.shuffledItems.count)
            for (index, item) in queue.shuffledItems.enumerated() { shuffledPosition[item.id] = index }
            // Skip items whose track was deleted meanwhile (a failing foreign key would roll back the save).
            let trackIDs = Array(Set(queue.items.map(\.trackID)))
            let existing = Set(try Int64.fetchAll(db, TrackRecord.select(TrackRecord.Columns.id).filter(trackIDs.contains(TrackRecord.Columns.id))))
            for (index, item) in queue.items.enumerated() where existing.contains(item.trackID) {
                try QueueItemRecord(id: item.id, trackId: item.trackID, position: index, shuffledPosition: shuffledPosition[item.id] ?? index)
                    .insert(db)
            }
        }
    }
}
