import Foundation
import GRDB

/// A row of `queueItem`: the ACTIVE queue (the same table and shape as before multiple queues).
struct QueueItemRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "queueItem"
    var id: Int64
    var trackId: Int64
    var position: Int
    var shuffledPosition: Int
}

/// A row of `savedQueueItem`: an item of an inactive queue.
struct SavedQueueItemRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "savedQueueItem"
    var queueId: Int64
    var id: Int64
    var trackId: Int64
    var position: Int
    var shuffledPosition: Int
}

struct QueueRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "queue"
    var id: Int64
    var name: String
    var dateCreated: Date
    var dateUsed: Date
    var isActive: Bool
    var currentItemId: Int64?
    var isShuffled: Bool
    var resumePositions: Data?
    var source: String?
    var dateModified: Date?
}

/// A named play queue (docs/design/queues.md). Exactly one is active at a time.
public struct QueueSummary: Identifiable, Hashable, Sendable {
    public typealias ID = Int64
    /// Name of the queue created by the migration (the single queue from before multiple queues).
    public static let firstQueueName = "Play Queue"

    public let id: ID
    public var name: String
    public var dateCreated: Date
    /// When the queue was last active.
    public var dateUsed: Date
    /// What it was started from (see ``QueueSource``); `nil` when not tied to a source.
    public var source: String?
    /// Songs and their total length, as last saved (the active queue's live values are in `PlayQueue`).
    public var songCount: Int
    public var totalDuration: TimeInterval
    /// When the user last edited the queue (Play Next, Add to Queue, reorder, remove, …); `nil` if they never
    /// did. Playing its list again keeps an edited queue and makes a new one (docs/design/queues.md).
    public var dateModified: Date? = nil

    /// The user changed the queue since it was filled from its list.
    public var isEdited: Bool { dateModified != nil }
}

/// Where a queue comes from: playing from a list plays in that list's queue (docs/design/queues.md).
public struct QueueSource: Hashable, Sendable {
    /// Identifies the list (an album, a folder, …); replaying the same key reuses its queue. `nil` for
    /// one-off queues, e.g. a selection of songs.
    public var key: String?
    /// The new queue's name.
    public var name: String

    public init(key: String?, name: String) {
        self.key = key
        self.name = name
    }
}

/// The persisted shape of a play queue (both orders), and which queue it is.
public struct StoredQueue: Sendable, Equatable {
    public var queueID: QueueSummary.ID
    public var items: [QueueItem]
    public var shuffledItems: [QueueItem]

    public init(queueID: QueueSummary.ID = 1, items: [QueueItem], shuffledItems: [QueueItem]) {
        self.queueID = queueID
        self.items = items
        self.shuffledItems = shuffledItems
    }
}

/// Where a queue was left: its current item, shuffle and resume points.
public struct SavedQueueState: Sendable, Equatable {
    public var currentItemID: QueueItem.ID?
    public var isShuffled: Bool
    public var resumePositions: ResumePositions

    public init(currentItemID: QueueItem.ID?, isShuffled: Bool, resumePositions: ResumePositions) {
        self.currentItemID = currentItemID
        self.isShuffled = isShuffled
        self.resumePositions = resumePositions
    }
}

/// Everything about one queue, for undoing a delete or merge.
public struct QueueSnapshot: Sendable, Equatable {
    public var id: QueueSummary.ID
    public var name: String
    public var dateCreated: Date
    public var dateUsed: Date
    public var source: String?
    public var queue: StoredQueue
    public var state: SavedQueueState
    public var dateModified: Date? = nil
}

public extension AppDatabase {
    // MARK: Items

    /// Loads a queue's items in original and shuffled order (by default the active queue's). Items whose
    /// tracks were deleted are gone (foreign-key cascade).
    func loadQueue(id: QueueSummary.ID? = nil) async throws -> StoredQueue {
        try await writer.read { db in try Self.loadQueue(id: id ?? Self.activeQueueID(db), db) }
    }

    /// Replaces the persisted items of `queue.queueID`, wherever they live: `queueItem` while that queue is
    /// active, `savedQueueItem` otherwise (a save that lands after a switch still goes to the right queue).
    func saveQueue(_ queue: StoredQueue) async throws {
        try await writer.write { db in try Self.saveQueue(queue, db) }
    }

    /// ``saveQueue(_:)`` plus the queue's Edited mark, in the same write, so the two can't get out of order.
    func saveQueue(_ queue: StoredQueue, dateModified: Date?) async throws {
        try await writer.write { db in
            try Self.saveQueue(queue, db)
            try db.execute(sql: "UPDATE queue SET dateModified = ? WHERE id = ?", arguments: [dateModified, queue.queueID])
        }
    }

    // MARK: Queues

    /// The active queue's id (1 if somehow none is marked active).
    func activeQueueID() async throws -> QueueSummary.ID {
        try await writer.read(Self.activeQueueID)
    }

    /// All queues with their song counts and durations, most recently used first.
    func fetchQueues() async throws -> [QueueSummary] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT q.id, q.name, q.dateCreated, q.dateUsed, q.source, q.dateModified,
                       CASE WHEN q.isActive
                            THEN (SELECT COUNT(t.id) FROM queueItem i JOIN track t ON t.id = i.trackId)
                            ELSE (SELECT COUNT(t.id) FROM savedQueueItem i JOIN track t ON t.id = i.trackId WHERE i.queueId = q.id)
                       END AS songCount,
                       CASE WHEN q.isActive
                            THEN (SELECT COALESCE(SUM(t.duration), 0) FROM queueItem i JOIN track t ON t.id = i.trackId)
                            ELSE (SELECT COALESCE(SUM(t.duration), 0) FROM savedQueueItem i JOIN track t ON t.id = i.trackId WHERE i.queueId = q.id)
                       END AS totalDuration
                FROM queue q
                ORDER BY q.dateUsed DESC, q.id DESC
                """)
            return rows.map { row in
                QueueSummary(
                    id: row["id"], name: row["name"], dateCreated: row["dateCreated"], dateUsed: row["dateUsed"],
                    source: row["source"], songCount: row["songCount"], totalDuration: row["totalDuration"],
                    dateModified: row["dateModified"]
                )
            }
        }
    }

    /// Creates an empty, inactive queue, shuffled or not.
    func createQueue(named name: String, source: String? = nil, isShuffled: Bool = false, now: Date = .now) async throws -> QueueSummary.ID {
        try await writer.write { db in
            try db.execute(
                sql: "INSERT INTO queue (name, dateCreated, dateUsed, source, isShuffled) VALUES (?, ?, ?, ?, ?)",
                arguments: [name, now, now, source, isShuffled]
            )
            return db.lastInsertedRowID
        }
    }

    func renameQueue(_ id: QueueSummary.ID, to name: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE queue SET name = ? WHERE id = ?", arguments: [name, id])
        }
    }

    /// Gives a queue a new name and source (an empty queue taken over by a new list); it's no longer Edited.
    func retargetQueue(_ id: QueueSummary.ID, name: String, source: String?) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE queue SET name = ?, source = ?, dateModified = NULL WHERE id = ?", arguments: [name, source, id])
        }
    }

    /// Deletes inactive queues and their items (the active queue is never deleted).
    func deleteQueues(_ ids: [QueueSummary.ID]) async throws {
        try await writer.write { db in
            _ = try QueueRecord.filter(ids.contains(Column("id")) && Column("isActive") == false).deleteAll(db)
        }
    }

    /// Makes `id` the active queue in one transaction: parks the outgoing queue (its items from memory into
    /// `savedQueueItem`, where it was left into its row), moves the incoming queue's items into `queueItem`,
    /// and returns them with where it was left. `nil` (and no change) if `id` doesn't exist.
    func switchQueue(parking outgoing: StoredQueue, state: SavedQueueState, to id: QueueSummary.ID, now: Date = .now) async throws
        -> (queue: StoredQueue, state: SavedQueueState)? {
        let positions = try JSONEncoder().encode(state.resumePositions)
        return try await writer.write { db in
            guard let incoming = try QueueRecord.fetchOne(db, key: id), !incoming.isActive else { return nil }
            let loaded = try Self.loadQueue(id: id, db)
            try Self.saveSavedItems(outgoing, db)
            try db.execute(
                sql: "UPDATE queue SET isActive = 0, currentItemId = ?, isShuffled = ?, resumePositions = ?, dateUsed = ? WHERE id = ?",
                arguments: [state.currentItemID, state.isShuffled, positions, now, outgoing.queueID]
            )
            try db.execute(sql: "UPDATE queue SET isActive = 1, dateUsed = ? WHERE id = ?", arguments: [now, id])
            try Self.saveActiveItems(loaded, db)
            try SavedQueueItemRecord.filter(Column("queueId") == id).deleteAll(db)
            return (loaded, Self.state(of: incoming))
        }
    }

    /// Everything about an inactive queue as saved, or `nil` if it doesn't exist.
    func loadQueueSnapshot(_ id: QueueSummary.ID) async throws -> QueueSnapshot? {
        try await writer.read { db in
            guard let record = try QueueRecord.fetchOne(db, key: id) else { return nil }
            return QueueSnapshot(
                id: id, name: record.name, dateCreated: record.dateCreated, dateUsed: record.dateUsed, source: record.source,
                queue: try Self.loadQueue(id: id, db), state: Self.state(of: record), dateModified: record.dateModified
            )
        }
    }

    /// Writes queues back exactly as snapshotted (same ids; replaces whatever is there), in one transaction.
    /// The active queue stays active; its items go to `queueItem`.
    func restoreQueues(_ snapshots: [QueueSnapshot]) async throws {
        let encoded = try snapshots.map { try JSONEncoder().encode($0.state.resumePositions) }
        try await writer.write { db in
            let active = try Self.activeQueueID(db)
            for (snapshot, positions) in zip(snapshots, encoded) {
                try QueueRecord(
                    id: snapshot.id, name: snapshot.name, dateCreated: snapshot.dateCreated, dateUsed: snapshot.dateUsed,
                    isActive: snapshot.id == active, currentItemId: snapshot.state.currentItemID,
                    isShuffled: snapshot.state.isShuffled, resumePositions: positions, source: snapshot.source,
                    dateModified: snapshot.dateModified
                ).save(db)
                try Self.saveQueue(snapshot.queue, db)
            }
        }
    }

    // MARK: Private

    private static func activeQueueID(_ db: Database) throws -> QueueSummary.ID {
        try Int64.fetchOne(db, sql: "SELECT id FROM queue WHERE isActive") ?? 1
    }

    private static func state(of record: QueueRecord) -> SavedQueueState {
        let positions = record.resumePositions.flatMap { data in
            do {
                return try JSONDecoder().decode(ResumePositions.self, from: data)
            } catch {
                Log.database.error("Unreadable resume points of queue \(record.id, privacy: .public): \(error, privacy: .public)")
                return nil
            }
        }
        return SavedQueueState(currentItemID: record.currentItemId, isShuffled: record.isShuffled, resumePositions: positions ?? ResumePositions())
    }

    private static func loadQueue(id: QueueSummary.ID, _ db: Database) throws -> StoredQueue {
        let pairs: [(id: Int64, trackId: Int64, position: Int, shuffled: Int)]
        if id == (try activeQueueID(db)) {
            pairs = try QueueItemRecord.order(Column("position")).fetchAll(db).map { ($0.id, $0.trackId, $0.position, $0.shuffledPosition) }
        } else {
            pairs = try SavedQueueItemRecord.filter(Column("queueId") == id).order(Column("position")).fetchAll(db)
                .map { ($0.id, $0.trackId, $0.position, $0.shuffledPosition) }
        }
        let items = pairs.map { QueueItem(id: $0.id, trackID: $0.trackId) }
        let shuffled = pairs.sorted { $0.shuffled < $1.shuffled }.map { QueueItem(id: $0.id, trackID: $0.trackId) }
        return StoredQueue(queueID: id, items: items, shuffledItems: shuffled)
    }

    private static func saveQueue(_ queue: StoredQueue, _ db: Database) throws {
        if queue.queueID == (try activeQueueID(db)) {
            try saveActiveItems(queue, db)
        } else if try QueueRecord.exists(db, key: queue.queueID) {
            try saveSavedItems(queue, db)
        }
    }

    private static func saveActiveItems(_ queue: StoredQueue, _ db: Database) throws {
        try QueueItemRecord.deleteAll(db)
        let insert = try db.cachedStatement(sql: """
            INSERT INTO queueItem (id, trackId, position, shuffledPosition) SELECT ?, id, ?, ? FROM track WHERE id = ?
            """)
        try insertRows(of: queue) { item, position, shuffled in
            insert.setUncheckedArguments([item.id, position, shuffled, item.trackID])
            try insert.execute()
        }
    }

    private static func saveSavedItems(_ queue: StoredQueue, _ db: Database) throws {
        try SavedQueueItemRecord.filter(Column("queueId") == queue.queueID).deleteAll(db)
        let insert = try db.cachedStatement(sql: """
            INSERT INTO savedQueueItem (queueId, id, trackId, position, shuffledPosition) SELECT ?, ?, id, ?, ? FROM track WHERE id = ?
            """)
        try insertRows(of: queue) { item, position, shuffled in
            insert.setUncheckedArguments([queue.queueID, item.id, position, shuffled, item.trackID])
            try insert.execute()
        }
    }

    /// Calls `insert` with each item and its positions in both orders. The statements insert nothing for an item
    /// whose track was deleted meanwhile (`… FROM track WHERE id = ?`): a failing foreign key would roll back the
    /// whole save.
    private static func insertRows(of queue: StoredQueue, _ insert: (QueueItem, Int, Int) throws -> Void) rethrows {
        var shuffledPosition: [QueueItem.ID: Int] = [:]
        shuffledPosition.reserveCapacity(queue.shuffledItems.count)
        for (index, item) in queue.shuffledItems.enumerated() { shuffledPosition[item.id] = index }
        for (position, item) in queue.items.enumerated() {
            try insert(item, position, shuffledPosition[item.id] ?? position)
        }
    }
}
