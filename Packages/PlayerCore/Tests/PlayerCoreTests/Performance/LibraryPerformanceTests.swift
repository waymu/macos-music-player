import Foundation
import GRDB
import Testing
@testable import PlayerCore

/// Opt-in performance measurements on a synthetic 50k-track library (no files on disk; in-memory DB).
/// Run in release: `SMP_PERF=1 swift test -c release -Xswiftc -enable-testing --filter Performance`.
/// Prints `PERF <operation>: <time>` lines; only sanity-checks results, no timing assertions.
@Suite("Performance", .enabled(if: ProcessInfo.processInfo.environment["SMP_PERF"] == "1"), .serialized)
struct LibraryPerformanceTests {
    static let trackCount = 50_000

    /// 500 artists × 10 albums × 10 tracks, some non-ASCII, with genres and a folder tree.
    static func scannedFiles(count: Int = trackCount, revision: Int = 0) -> [ScannedFile] {
        (0..<count).map { n in
            let artist = n / 100, album = n / 10, number = n % 10 + 1
            let artistName = artist.isMultiple(of: 7) ? "Zoë Ensemble \(artist)" : "Artist \(artist)"
            let url = URL(fileURLWithPath: "/Music/\(artistName)/Album \(album)/\(number) Song \(n).mp3")
            let metadata = TrackMetadata(
                title: n.isMultiple(of: 5) ? "Été \(n)" : "Song \(n)\(revision == 0 ? "" : " (r\(revision))")",
                artist: artistName, album: "Album \(album)", genres: [["Rock", "Jazz", "Pop"][n % 3]],
                trackNumber: number, duration: Double(120 + n % 300), hasArtwork: true,
                bitRate: 256_000, sampleRate: 44_100, channelCount: 2
            )
            let stamp = FileStamp(size: Int64(4_000_000 + n), modifiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(n + revision)))
            return ScannedFile(url: url, stamp: stamp, metadata: metadata, fileID: UInt64(n + 1))
        }
    }

    static func measure<T>(
        _ label: String, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
    ) async rethrows -> T {
        let start = ContinuousClock.now
        let value = try await work()
        print("PERF \(label): \(ContinuousClock.now - start)")
        return value
    }

    @Test func databaseAndIndex() async throws {
        let db = try AppDatabase.inMemory()
        let files = Self.scannedFiles()
        try await Self.measure("applyScan 50k added") {
            try await db.applyScan(added: files, updated: [], removed: [])
        }
        let stamps = try await Self.measure("fetchFileStamps 50k") { try await db.fetchFileStamps() }
        #expect(stamps.count == Self.trackCount)

        let updated = Array(Self.scannedFiles(count: 5_000, revision: 1))
        let removed = files.suffix(1_000).map(\.url.libraryPath)
        try await Self.measure("applyScan 5k updated + 1k removed") {
            try await db.applyScan(added: [], updated: updated, removed: removed)
        }

        let tracks = try await Self.measure("fetchAllTracks 50k") { try await db.fetchAllTracks() }
        #expect(tracks.count == Self.trackCount)

        let index = await Self.measure("LibraryIndex build 50k") {
            LibraryIndex(tracks: tracks, roots: [URL(fileURLWithPath: "/Music")])
        }
        #expect(index.albums.count == 5_000)
        for text in ["ete 12", "a", "zoe ensemble 7 album 7", "nothing matches this"] {
            let hits = await Self.measure("search \"\(text)\" over 50k") { index.searchTracks(SearchQuery(text)) }
            print("PERF   → \(hits.count) hits")
        }
        let ids = index.tracks.map(\.id)
        for key in [SongSortKey.title, .artist, .duration] {
            let sorted = await Self.measure("sort 50k by \(key)") { index.sortedTrackIDs(ids, by: key) }
            #expect(sorted.count == ids.count)
        }
        _ = await Self.measure("folder play-all order, root (50k)") { index.allTrackIDs(inFolder: "/Music") }
    }

    /// Baseline for the 50k first scan: the same rows written with one up-front lookup per table instead of
    /// two indexed lookups per file (what `applyScan` could do), to size the possible gain.
    @Test func applyScanBaseline() async throws {
        let db = try AppDatabase.inMemory()
        let files = Self.scannedFiles()
        let now = Date.now
        try await Self.measure("baseline: insert 50k with prefetched path/fileID maps") {
            try await db.writer.write { db in
                let existing = try Dictionary(
                    Row.fetchAll(db, sql: "SELECT path, id FROM track").map { (row: Row) -> (String, Int64) in (row["path"], row["id"]) },
                    uniquingKeysWith: { first, _ in first }
                )
                for file in files where existing[file.url.libraryPath] == nil {
                    var record = TrackRecord(file: file, dateAdded: now)
                    try record.insert(db)
                }
            }
        }
        let count = try await db.trackCount()
        #expect(count == Self.trackCount)
    }

    @MainActor
    @Test func playerQueueAndPlaylists() async throws {
        let db = try AppDatabase.inMemory()
        try await db.applyScan(added: Self.scannedFiles(), updated: [], removed: [])
        let tracks = try await db.fetchAllTracks().sorted { $0.id < $1.id }
        let library = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let suite = "PerfPlayer-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Queue persistence, measured directly: the whole library (Songs), both orders. The queue limit itself is
        // measured in queueAtTheLimit().
        let queueTracks = tracks.map(\.id)
        let items = queueTracks.enumerated().map { QueueItem(id: Int64($0.offset + 1), trackID: $0.element) }
        let stored = StoredQueue(items: items, shuffledItems: items.shuffled())
        try await Self.measure("saveQueue 50k") { try await db.saveQueue(stored) }
        let loaded = try await Self.measure("loadQueue 50k") { try await db.loadQueue() }
        #expect(loaded.items.count == Self.trackCount)

        let player = PlayerController(output: FakeAudioOutput(), database: db, state: PlayerStateStore(defaults: defaults), outputRoute: { .unknown })
        await Self.measure("PlayerController.restore (50k queue)") { await player.restore(library: library) }
        await Self.measure("PlayerController.play 50k") { player.play(queueTracks, startingAt: 100) }
        await Self.measure("setLibrary 50k, nothing gone (50k queue)") { player.setLibrary(library) }
        var shrunk = library
        for id in queueTracks.suffix(2_000) { shrunk[id] = nil }
        await Self.measure("setLibrary 48k, 2k queue items gone") { player.setLibrary(shrunk) }
        #expect(player.queue.items.count == Self.trackCount - 2_000)
        await player.saveState()

        // Playlists: 100 × 500 entries, then the summary query the sidebar observes.
        try await Self.measure("create 100 playlists × 500 entries") {
            for p in 0..<100 {
                let start = (p * 500) % (tracks.count - 500)
                _ = try await db.createPlaylist(named: "Playlist \(p)", trackIDs: tracks[start..<(start + 500)].map(\.id))
            }
        }
        let playlists = try await Self.measure("fetchPlaylists (100 × 500)") { try await db.fetchPlaylists() }
        #expect(playlists.count == 100)
        #expect(playlists.allSatisfy { $0.trackCount == 500 })
        let firstID = try #require(playlists.first?.id)
        _ = try await Self.measure("fetchEntries of a 500-entry playlist") { try await db.fetchEntries(of: firstID) }
        try await Self.measure("addTracks 500 to a playlist") {
            try await db.addTracks(Array(tracks.prefix(500).map(\.id)), toPlaylist: firstID)
        }
    }
}
