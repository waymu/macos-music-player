import Foundation
import Testing
@testable import PlayerCore

/// Why a song can't be played (Android, deep pass SO-5, SO-15): files the library couldn't read, and the "Unsupported
/// format" mark, which is kept across launches and rescans until the song loads or its file changes.
@MainActor
@Suite("File errors")
struct FileErrorTests {
    /// A harness whose first song fails to decode.
    private func harnessWithABrokenFirstSong(defaults: UserDefaults? = nil) async throws -> PlayerHarness {
        let h = try await PlayerHarness.make(defaults: defaults)
        h.fake.failingURLs = [h.url(0)]
        h.fake.loadFailure = { AudioEngineError.unsupportedFormat($0) }
        return h
    }

    private func savedError(_ h: PlayerHarness, _ index: Int) async throws -> TrackFileError? {
        await h.player.flushFileErrorSaves()
        return try await h.db.fetchAllTracks().first { $0.id == h.ids[index] }?.fileError
    }

    /// The library as a reload after a scan reads it.
    private func reload(_ h: PlayerHarness) async throws {
        await h.player.flushFileErrorSaves()
        h.player.setLibrary(Dictionary(uniqueKeysWithValues: try await h.db.fetchAllTracks().map { ($0.id, $0) }))
    }

    @Test func aFormatFailureIsSavedAndSurvivesARelaunch() async throws {
        let defaults = UserDefaults(suiteName: "file-errors-\(UUID().uuidString)")!
        let h = try await harnessWithABrokenFirstSong(defaults: defaults)
        h.player.play(h.ids, startingAt: 0)
        #expect(h.player.currentTrack?.id == h.ids[1], "skipped")
        #expect(h.player.fileErrors == [h.ids[0]: .unsupportedFormat])
        #expect(try await savedError(h, 0) == .unsupportedFormat)
        await h.player.saveState()
        let relaunched = try await PlayerHarness.make(defaults: defaults, db: h.db)
        #expect(relaunched.player.fileErrors == [h.ids[0]: .unsupportedFormat])
    }

    @Test func aRescanOfTheUnchangedFileKeepsTheMark() async throws {
        let h = try await harnessWithABrokenFirstSong()
        h.player.play(h.ids, startingAt: 0)
        try await reload(h)
        #expect(h.player.fileErrors[h.ids[0]] == .unsupportedFormat)
    }

    @Test func aSuccessfulLoadClearsTheMark() async throws {
        let h = try await harnessWithABrokenFirstSong()
        h.player.play(h.ids, startingAt: 0)
        h.fake.failingURLs = []
        h.player.play(h.ids, startingAt: 0)
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.player.fileErrors.isEmpty)
        #expect(try await savedError(h, 0) == nil)
        try await reload(h)
        #expect(h.player.fileErrors.isEmpty)
    }

    @Test func aChangedFileClearsTheMark() async throws {
        let h = try await harnessWithABrokenFirstSong()
        h.player.play(h.ids, startingAt: 0)
        await h.player.flushFileErrorSaves()
        try await h.db.applyScan(added: [], updated: [LibraryStoreTests.file("/m/1.mp3", size: 999, modified: 5_000)], removed: [])
        try await reload(h)
        #expect(h.player.fileErrors.isEmpty)
    }

    @Test func otherFailuresAreForThisSessionOnly() async throws {
        let h = try await PlayerHarness.make()
        h.fake.failingURLs = [h.url(0)]
        h.fake.loadFailure = { AudioEngineError.fileNotFound($0) }
        h.player.play(h.ids, startingAt: 0)
        #expect(h.player.fileErrors == [h.ids[0]: .playbackFailed])
        #expect(try await savedError(h, 0) == nil)
        try await reload(h)
        #expect(h.player.fileErrors == [h.ids[0]: .playbackFailed], "a reload keeps what the session found")
        h.player.audioOutputDidFail(AudioEngineError.outputUnavailable) // the playing song: no output device
        #expect(try await savedError(h, 1) == nil, "never saved for an output failure")
    }

    // MARK: Unreadable files (SO-5)

    private func harnessWithAnUnreadableFile() async throws -> PlayerHarness {
        let db = try AppDatabase.inMemory()
        let files = (1...4).map { LibraryStoreTests.file("/m/\($0).mp3") } + [LibraryStoreTests.unreadable("/m/broken.mp3")]
        try await db.applyScan(added: files, updated: [], removed: [])
        return try await PlayerHarness.make(db: db)
    }

    @Test func anUnreadableFileIsUnplayableAndSkipped() async throws {
        let h = try await harnessWithAnUnreadableFile()
        let broken = try #require(h.tracks.firstIndex { $0.fileError == .unreadable })
        #expect(h.player.fileErrors == [h.ids[broken]: .unreadable])
        h.fake.failingURLs = [h.url(broken)]
        h.fake.loadFailure = { AudioEngineError.unreadableFile($0) }
        h.player.play([h.ids[broken], h.ids[0]], startingAt: 0)
        #expect(h.player.currentTrack?.id == h.ids[0])
        #expect(h.player.fileErrors == [h.ids[broken]: .unsupportedFormat], "after a playback attempt, as on Android")
        #expect(try await savedError(h, broken) == .unsupportedFormat)
    }

    @Test func anUnreadableFileThatPlaysKeepsItsSavedFlagForTheNextScan() async throws {
        let h = try await harnessWithAnUnreadableFile()
        let broken = try #require(h.tracks.firstIndex { $0.fileError == .unreadable })
        h.player.play([h.ids[broken]], startingAt: 0)
        #expect(h.player.currentTrack?.id == h.ids[broken])
        #expect(h.player.fileErrors.isEmpty)
        #expect(try await savedError(h, broken) == .unreadable, "scans still read its tags again")
        try await reload(h)
        #expect(h.player.fileErrors.isEmpty, "an unchanged library doesn't bring the mark back")
    }

    @Test func aScanThatReadsTheFileClearsItsFlag() async throws {
        let h = try await harnessWithAnUnreadableFile()
        try await h.db.applyScan(added: [], updated: [LibraryStoreTests.file("/m/broken.mp3", title: "Fixed")], removed: [])
        try await reload(h)
        #expect(h.player.fileErrors.isEmpty)
    }
}
