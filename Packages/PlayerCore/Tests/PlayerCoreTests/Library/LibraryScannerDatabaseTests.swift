import Foundation
import Testing
@testable import PlayerCore

/// End-to-end: scan → `AppDatabase.applyScan` → `fetchFileStamps` → rescan must be a no-op, even though the
/// database stores modification dates with millisecond precision only.
@Suite("LibraryScanner + AppDatabase", .enabled(if: Fixtures.isAvailable))
struct LibraryScannerDatabaseTests {
    @Test func rescanAfterDatabaseRoundTripIsStable() async throws {
        let database = try AppDatabase.inMemory()
        let scanner = LibraryScanner()
        let request = ScanRequest(roots: [Fixtures.url("Classical/Études")])

        let first = try await scanner.scan(request)
        #expect(first.added.count == 2)
        try await database.applyScan(added: first.added, updated: first.updated, removed: first.removed)

        var again = request
        again.knownFiles = try await database.fetchFileStamps()
        #expect(Set(again.knownFiles.keys) == Set(first.added.map(\.url.libraryPath)))
        let second = try await scanner.scan(again)
        #expect(second.added.isEmpty)
        #expect(second.updated.isEmpty)
        #expect(second.removed.isEmpty)
        #expect(second.unchangedCount == 2)
    }

    @Test func fullFixtureLibraryRoundTrip() async throws {
        let database = try AppDatabase.inMemory()
        let scanner = LibraryScanner()
        let first = try await scanner.scan(ScanRequest(roots: [Fixtures.root]))
        try await database.applyScan(added: first.added, updated: first.updated, removed: first.removed)

        let known = try await database.fetchFileStamps()
        #expect(known.count == Fixtures.audioFileCount)
        let second = try await scanner.scan(ScanRequest(roots: [Fixtures.root], knownFiles: known))
        #expect(!second.hasChanges)
        #expect(second.unchangedCount == Fixtures.audioFileCount)
    }

    @Test func movedFileKeepsItsTrackIdentity() async throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        let database = try AppDatabase.inMemory()
        let scanner = LibraryScanner()
        let original = try folder.copyFixture("Unsorted/untitled jam.mp3", to: "jam.mp3")
        let request = ScanRequest(roots: [folder.url])

        let first = try await scanner.scan(request)
        try await database.applyScan(added: first.added, updated: first.updated, removed: first.removed)
        let trackID = try #require(try await database.fetchAllTracks().first?.id)

        let renamed = folder.url.appending(path: "Moved/Jam (renamed).mp3")
        try FileManager.default.createDirectory(at: renamed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: original, to: renamed)

        var again = request
        again.knownFiles = try await database.fetchFileStamps()
        let second = try await scanner.scan(again)
        try await database.applyScan(added: second.added, updated: second.updated, removed: second.removed)

        let tracks = try await database.fetchAllTracks()
        #expect(tracks.count == 1)
        #expect(tracks.first?.id == trackID)
        #expect(tracks.first?.url.libraryPath == renamed.libraryPath)
        #expect(tracks.first?.missingSince == nil)
    }
}
