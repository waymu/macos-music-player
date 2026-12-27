import Foundation
import GRDB
import Testing
@testable import PlayerCore

/// Multiple queues: the v3 migration from older databases and the queue store (docs/design/queues.md).
@MainActor
@Suite("Queue persistence")
struct QueueStoreTests {

    // MARK: Migration

    /// A database migrated only up to `lastMigration`, with 3 tracks and a 3-item queue (shuffled 2, 0, 1)
    /// written the way that schema version did.
    nonisolated static func legacyDatabase(upTo lastMigration: String) throws -> DatabaseQueue {
        let dbQueue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(dbQueue, upTo: lastMigration)
        try dbQueue.write { db in
            for n in 1...3 {
                try db.execute(sql: """
                    INSERT INTO track (id, path, fileSize, fileModifiedAt, dateAdded, dateModified)
                    VALUES (?, ?, 100, ?, ?, ?)
                    """, arguments: [n, "/m/\(n).mp3", Date(), Date(), Date()])
            }
            try Self.legacySaveQueue([(7, 1, 2), (8, 2, 0), (9, 3, 1)], db)
            try db.execute(sql: "INSERT INTO playlist (id, name, dateCreated, dateModified) VALUES (1, 'P', ?, ?)", arguments: [Date(), Date()])
            try db.execute(sql: "INSERT INTO playlistEntry (playlistId, trackId, position) VALUES (1, 2, 0)")
        }
        return dbQueue
    }

    /// What `saveQueue` did before multiple queues (and still does in v1.0): replace every `queueItem` row.
    nonisolated static func legacySaveQueue(_ items: [(id: Int64, trackId: Int64, shuffled: Int)], _ db: Database) throws {
        try db.execute(sql: "DELETE FROM queueItem")
        for (position, item) in items.enumerated() {
            try db.execute(
                sql: "INSERT INTO queueItem (id, trackId, position, shuffledPosition) VALUES (?, ?, ?, ?)",
                arguments: [item.id, item.trackId, position, item.shuffled]
            )
        }
    }

    @Test(arguments: ["v1", "v2: soft folder exclusion", "v4: favorites"])
    func migrationKeepsTheExistingQueueAsTheActiveQueue(from lastMigration: String) async throws {
        let dbQueue = try Self.legacyDatabase(upTo: lastMigration)
        let db = try AppDatabase(dbQueue) // runs the remaining migrations

        let queues = try await db.fetchQueues()
        #expect(queues.map(\.id) == [1])
        #expect(queues.first?.name == QueueSummary.firstQueueName)
        #expect(queues.first?.songCount == 3)
        #expect(queues.first?.isEdited == false, "v5 adds the Edited mark as NULL")
        #expect(try await db.activeQueueID() == 1)

        let stored = try await db.loadQueue()
        #expect(stored.items == [QueueItem(id: 7, trackID: 1), QueueItem(id: 8, trackID: 2), QueueItem(id: 9, trackID: 3)])
        #expect(stored.shuffledItems.map(\.id) == [8, 9, 7], "shuffled order survives")
        #expect(try await db.fetchAllTracks().count == 3, "tracks untouched")
        #expect(try await db.fetchPlaylists().first?.trackCount == 1, "playlists untouched")
        try await dbQueue.read { db in try db.checkForeignKeys() }
    }

    @Test func deletingATrackStillCascadesOutOfEveryQueue() async throws {
        let db = try AppDatabase(try Self.legacyDatabase(upTo: "v2: soft folder exclusion"))
        let other = try await db.createQueue(named: "Other")
        try await db.saveQueue(StoredQueue(queueID: other, items: [QueueItem(id: 1, trackID: 2)], shuffledItems: [QueueItem(id: 1, trackID: 2)]))
        try await db.deleteTracks([2])
        #expect(try await db.loadQueue().items.map(\.trackID) == [1, 3])
        #expect(try await db.loadQueue(id: other).items.isEmpty)
    }

    /// A build from before multiple queues opening this database (a downgrade, or another build sharing the
    /// container) rewrites `queueItem` and must never touch the inactive queues.
    @Test func anOlderBuildsSaveLeavesInactiveQueuesAlone() async throws {
        let dbQueue = try Self.legacyDatabase(upTo: "v2: soft folder exclusion")
        let db = try AppDatabase(dbQueue)
        let saved = try await db.createQueue(named: "Saved")
        let items = [QueueItem(id: 1, trackID: 3), QueueItem(id: 2, trackID: 1)]
        try await db.saveQueue(StoredQueue(queueID: saved, items: items, shuffledItems: items))

        try await dbQueue.write { db in try Self.legacySaveQueue([(20, 2, 0)], db) }

        #expect(try await db.loadQueue(id: saved).items == items)
        #expect(try await db.loadQueue().items == [QueueItem(id: 20, trackID: 2)], "the old build's queue is the active one")
    }

    // MARK: Store

    @Test func switchingMovesItemsBetweenTheTablesInOneStep() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        let ids = h.ids
        let second = try await h.db.createQueue(named: "Second", source: "album:x")
        let active = [QueueItem(id: 1, trackID: ids[0]), QueueItem(id: 2, trackID: ids[1])]
        try await h.db.saveQueue(StoredQueue(queueID: 1, items: active, shuffledItems: active.reversed()))
        let saved = [QueueItem(id: 1, trackID: ids[2])]
        try await h.db.saveQueue(StoredQueue(queueID: second, items: saved, shuffledItems: saved))
        var positions = ResumePositions()
        positions.save(42, for: 2)

        let incoming = try #require(try await h.db.switchQueue(
            parking: StoredQueue(queueID: 1, items: active, shuffledItems: active.reversed()),
            state: SavedQueueState(currentItemID: 2, isShuffled: true, resumePositions: positions), to: second
        ))
        #expect(incoming.queue.items == saved)
        #expect(try await h.db.activeQueueID() == second)
        #expect(try await h.db.loadQueue().items == saved, "queueItem now holds the incoming queue")
        let parked = try #require(try await h.db.loadQueueSnapshot(1))
        #expect(parked.queue.items == active)
        #expect(parked.queue.shuffledItems == active.reversed())
        #expect(parked.state == SavedQueueState(currentItemID: 2, isShuffled: true, resumePositions: positions))
        let unknown = try await h.db.switchQueue(parking: incoming.queue, state: incoming.state, to: 99)
        #expect(unknown?.queue == nil, "unknown queue: no change")
        #expect(try await h.db.activeQueueID() == second)
    }

    /// A save carries items whose track was deleted after it was scheduled: they're skipped (a failing foreign key
    /// would roll back the whole save), in both tables, and the rest keep both orders.
    @Test func aSaveSkipsSongsWhoseTrackIsGone() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        let second = try await h.db.createQueue(named: "Second")
        let items = [QueueItem(id: 1, trackID: h.ids[0]), QueueItem(id: 2, trackID: 999), QueueItem(id: 3, trackID: h.ids[2])]
        let kept = [items[0], items[2]]
        for queueID in [1, second] {
            try await h.db.saveQueue(StoredQueue(queueID: queueID, items: items, shuffledItems: items.reversed()))
            let loaded = try await h.db.loadQueue(id: queueID)
            #expect(loaded.items == kept)
            #expect(loaded.shuffledItems == kept.reversed())
        }
    }

    @Test func aSaveForAQueueThatIsNoLongerActiveGoesToItsOwnRows() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        let second = try await h.db.createQueue(named: "Second")
        let first = StoredQueue(queueID: 1, items: [QueueItem(id: 1, trackID: h.ids[0])], shuffledItems: [QueueItem(id: 1, trackID: h.ids[0])])
        _ = try await h.db.switchQueue(parking: first, state: SavedQueueState(currentItemID: 1, isShuffled: false, resumePositions: ResumePositions()), to: second)
        let both = [QueueItem(id: 1, trackID: h.ids[0]), QueueItem(id: 2, trackID: h.ids[1])]
        try await h.db.saveQueue(StoredQueue(queueID: 1, items: both, shuffledItems: both)) // a save scheduled just before the switch
        #expect(try await h.db.loadQueue(id: 1).items == both)
        #expect(try await h.db.loadQueue().items.isEmpty, "the active (second) queue is untouched")
    }

    @Test func queueListHasCountsDurationsSourcesAndRecentFirst() async throws {
        let h = try await PlayerHarness.make(trackCount: 3)
        let album = try await h.db.createQueue(named: "Album", source: "album:x", now: Date(timeIntervalSince1970: 50))
        let items = h.ids.enumerated().map { QueueItem(id: Int64($0.offset + 10), trackID: $0.element) }
        try await h.db.saveQueue(StoredQueue(queueID: album, items: items, shuffledItems: items))
        let queues = try await h.db.fetchQueues()
        #expect(queues.map(\.id) == [1, album], "the migrated queue was used now; the album in 1970")
        let summary = try #require(queues.last)
        #expect(summary.source == "album:x")
        #expect(summary.songCount == 3)
        #expect(summary.totalDuration == 3 * 180)
    }

    @Test func snapshotsRoundTripAndDeleteOnlyRemovesInactiveQueues() async throws {
        let h = try await PlayerHarness.make(trackCount: 2)
        let queue = try await h.db.createQueue(named: "Later", source: "folder:/m", now: Date(timeIntervalSince1970: 10))
        let items = [QueueItem(id: 5, trackID: h.ids[1])]
        try await h.db.saveQueue(StoredQueue(queueID: queue, items: items, shuffledItems: items))
        let snapshot = try #require(try await h.db.loadQueueSnapshot(queue))
        #expect(snapshot.queue.items == items)
        #expect(snapshot.source == "folder:/m")

        try await h.db.renameQueue(queue, to: "Renamed")
        #expect(try await h.db.fetchQueues().first { $0.id == queue }?.name == "Renamed")
        try await h.db.deleteQueues([queue, 1])
        #expect(try await h.db.loadQueueSnapshot(queue) == nil)
        #expect(try await h.db.fetchQueues().map(\.id) == [1], "the active queue is never deleted")

        try await h.db.restoreQueues([snapshot])
        #expect(try await h.db.loadQueueSnapshot(queue) == snapshot, "restored exactly, same ids")
    }
}
