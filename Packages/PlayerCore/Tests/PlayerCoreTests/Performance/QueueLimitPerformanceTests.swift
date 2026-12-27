import Foundation
import GRDB
import Testing
@testable import PlayerCore

extension LibraryPerformanceTests {
    /// A queue at the limit (`PlayQueue.maxItems` distinct songs) on a library that size, for sizing the limit
    /// (OUR-QM-11; docs/design/queues.md, "Song limit"): building it on the main actor, saving and loading it,
    /// parking it in a queue switch and switching back, the queue list, relaunch, and what it costs in memory and
    /// on disk.
    @MainActor
    @Test func queueAtTheLimit() async throws {
        let count = PlayQueue.maxItems
        let k = "\(count / 1_000)k"
        let db = try AppDatabase.inMemory()
        try await db.applyScan(added: Self.scannedFiles(count: count), updated: [], removed: [])
        let tracks = try await db.fetchAllTracks().sorted { $0.id < $1.id }
        let library = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let ids = tracks.map(\.id)
        let suite = "PerfQueueLimit-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = PlayerStateStore(defaults: defaults)
        let player = PlayerController(output: FakeAudioOutput(), database: db, state: state, outputRoute: { .unknown })
        await player.restore(library: library)
        let emptySize = try await Self.databaseBytes(db)

        // Main actor: build the queue (both orders) and prepare the chosen song.
        await Self.measure("PlayerController.play \(k) (main actor)") { player.play(ids, startingAt: count / 2, chosen: true) }
        #expect(player.queue.count == count)
        #expect(player.queueNotice == nil)
        await player.flushQueueSave()

        // The debounced save, run directly (GRDB's writer queue, off the main actor), and the load.
        let stored = StoredQueue(queueID: player.activeQueueID, items: player.queue.items, shuffledItems: player.queue.shuffledItems)
        try await Self.measure("saveQueue \(k)") { try await db.saveQueue(stored) }
        let loaded = try await Self.measure("loadQueue \(k)") { try await db.loadQueue() }
        #expect(loaded == stored)
        let savedSize = try await Self.databaseBytes(db)

        // A switch parks the queue (its rows move to savedQueueItem); switching back moves them back.
        let big = player.activeQueueID
        await Self.measure("play a 10-song album: new queue, parks the \(k) queue") {
            await player.play(Array(ids.prefix(10)), startingAt: 0, in: QueueSource(key: "album:x", name: "X"))
        }
        #expect(player.queue.count == 10)
        await player.flushQueueSave()
        await Self.measure("switch back to the \(k) queue") { await player.switchQueue(to: big) }
        #expect(player.queue.count == count)
        #expect(player.currentItem?.trackID == ids[count / 2])
        let queues = try await Self.measure("fetchQueues (\(k) + 10)") { try await db.fetchQueues() }
        #expect(queues.map(\.songCount).sorted() == [10, count])
        await Self.measure("setLibrary \(k), nothing gone (\(k) queue)") { player.setLibrary(library) }
        await player.saveState()
        let parkedSize = try await Self.databaseBytes(db)

        let relaunched = PlayerController(output: FakeAudioOutput(), database: db, state: state, outputRoute: { .unknown })
        await Self.measure("PlayerController.restore (\(k) queue)") { await relaunched.restore(library: library) }
        #expect(relaunched.queue == player.queue)

        relaunched.addToQueue([ids[0]])
        #expect(relaunched.queue.count == count)
        #expect(relaunched.queueNotice == .failed(message: QueueError.tooManyItems.localizedDescription))

        // The same save and load on disk (a WAL database pool, as in the app).
        let url = FileManager.default.temporaryDirectory.appending(path: "smp-perf-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        let disk = try AppDatabase.open(at: url)
        try db.writer.backup(to: disk.writer)
        let onDisk = StoredQueue(queueID: try await disk.activeQueueID(), items: stored.items, shuffledItems: stored.shuffledItems)
        try await Self.measure("saveQueue \(k) on disk") { try await disk.saveQueue(onDisk) }
        let reloaded = try await Self.measure("loadQueue \(k) on disk") { try await disk.loadQueue() }
        #expect(reloaded.items == onDisk.items)

        let mb = { (bytes: Int) in (Double(bytes) / 1_048_576).formatted(.number.precision(.fractionLength(1))) + " MB" }
        print("PERF   → in memory: \(mb(2 * count * MemoryLayout<QueueItem>.stride)) of queue items (both orders)")
        print("PERF   → database: +\(mb(savedSize - emptySize)) with the queue saved, +\(mb(parkedSize - emptySize)) after parking it and back")
    }

    /// Bytes in use by the database's pages (in memory here; the same pages on disk).
    static func databaseBytes(_ db: AppDatabase) async throws -> Int {
        try await db.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT page_count * page_size FROM pragma_page_count(), pragma_page_size()") ?? 0
        }
    }
}
