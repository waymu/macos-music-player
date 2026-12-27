import Foundation
import Testing
@testable import PlayerCore

@Suite("Library persistence")
struct LibraryStoreTests {
    let db = try! AppDatabase.inMemory()

    static func file(_ path: String, title: String? = nil, artist: String? = "Artist", size: Int64 = 100, modified: TimeInterval = 1_000, lyrics: String? = nil, trackNumber: Int? = nil, fileID: UInt64? = nil) -> ScannedFile {
        ScannedFile(
            url: URL(fileURLWithPath: path),
            stamp: FileStamp(size: size, modifiedAt: Date(timeIntervalSince1970: modified)),
            metadata: TrackMetadata(title: title, artist: artist, genres: ["Jazz", "Latin"], trackNumber: trackNumber, lyrics: lyrics, duration: 180),
            fileID: fileID
        )
    }

    @Test func insertAndFetchRoundTrip() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "A", lyrics: "la la")], updated: [], removed: [])
        let tracks = try await db.fetchAllTracks()
        #expect(tracks.count == 1)
        let track = try #require(tracks.first)
        #expect(track.displayTitle == "A")
        #expect(track.metadata.genres == ["Jazz", "Latin"])
        #expect(track.metadata.lyrics == nil, "lyrics are not loaded with the track list")
        #expect(try await db.lyrics(for: track.id) == "la la")
        #expect(track.stamp.size == 100)
    }

    // MARK: File errors (v6; deep pass SO-5, SO-15)

    static func unreadable(_ path: String, size: Int64 = 100, modified: TimeInterval = 1_000) -> ScannedFile {
        ScannedFile(url: URL(fileURLWithPath: path), stamp: FileStamp(size: size, modifiedAt: Date(timeIntervalSince1970: modified)),
                    metadata: TrackMetadata(), isUnreadable: true)
    }

    @Test func anUnreadableFileIsSavedFlaggedAndAGoodReadClearsIt() async throws {
        try await db.applyScan(added: [Self.unreadable("/m/broken.mp3")], updated: [], removed: [])
        let track = try #require(try await db.fetchAllTracks().first)
        #expect(track.fileError == .unreadable)
        #expect(track.displayTitle == "broken", "listed under its file name")
        #expect(track.duration == 0)
        #expect(try await db.fetchUnreadablePaths() == ["/m/broken.mp3"])
        try await db.applyScan(added: [], updated: [Self.file("/m/broken.mp3", title: "Fixed")], removed: [])
        let read = try #require(try await db.fetchAllTracks().first)
        #expect(read.id == track.id)
        #expect(read.fileError == nil)
        #expect(read.displayTitle == "Fixed")
        #expect(try await db.fetchUnreadablePaths().isEmpty)
    }

    @Test func aMissingSongWhoseFileComesBackUnreadableKeepsItsTags() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "A", trackNumber: 3)], updated: [], removed: [])
        try await db.applyScan(added: [], updated: [], removed: ["/m/a.mp3"])
        try await db.applyScan(added: [Self.unreadable("/m/a.mp3", size: 50)], updated: [], removed: [])
        let track = try #require(try await db.fetchAllTracks().first)
        #expect(!track.isMissing)
        #expect(track.fileError == .unreadable)
        #expect(track.displayTitle == "A")
        #expect(track.metadata.trackNumber == 3)
        #expect(track.duration == 180)
    }

    @Test func theUnsupportedFormatMarkIsSavedUntilTheFileChanges() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3")], updated: [], removed: [])
        let id = try #require(try await db.fetchAllTracks().first?.id)
        try await db.setFileError(.unsupportedFormat, for: id)
        #expect(try await db.fetchAllTracks().first?.fileError == .unsupportedFormat)
        #expect(try await db.fetchUnreadablePaths().isEmpty, "not read again by scans")
        try await db.setFileError(.playbackFailed, for: id)
        #expect(try await db.fetchAllTracks().first?.fileError == .unsupportedFormat, "session-only errors aren't saved")
        try await db.applyScan(added: [], updated: [Self.file("/m/a.mp3", size: 200, modified: 2_000)], removed: [])
        #expect(try await db.fetchAllTracks().first?.fileError == nil, "a changed file clears it")
        try await db.setFileError(.unsupportedFormat, for: id)
        try await db.setFileError(nil, for: id)
        #expect(try await db.fetchAllTracks().first?.fileError == nil)
    }

    @Test func moveTrackKeepsTheIdAndItsPlaylistEntries() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "A")], updated: [], removed: [])
        let track = try #require(try await db.fetchAllTracks().first)
        let playlist = try await db.createPlaylist(named: "P", trackIDs: [track.id])
        try await db.moveTrack(track.id, to: URL(fileURLWithPath: "/m/Renamed.mp3"))
        let moved = try #require(try await db.fetchAllTracks().first)
        #expect(moved.id == track.id)
        #expect(moved.url.path == "/m/Renamed.mp3")
        #expect(try await db.fetchPlaylists().first { $0.id == playlist }?.trackCount == 1)
        #expect(try await db.fetchFileStamps().keys.contains("/m/Renamed.mp3"), "the next scan sees the file as known")
    }

    @Test func updatePreservesIdentityAndDateAdded() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "Old")], updated: [], removed: [], now: Date(timeIntervalSince1970: 5))
        let before = try #require(try await db.fetchAllTracks().first)
        try await db.applyScan(added: [], updated: [Self.file("/m/a.mp3", title: "New", size: 200, modified: 2_000)], removed: [], now: Date(timeIntervalSince1970: 99))
        let after = try #require(try await db.fetchAllTracks().first)
        #expect(after.id == before.id)
        #expect(after.displayTitle == "New")
        #expect(after.dateAdded == Date(timeIntervalSince1970: 5))
        #expect(after.stamp == FileStamp(size: 200, modifiedAt: Date(timeIntervalSince1970: 2_000)))
    }

    @Test func removedFilesAreKeptAsMissingThenPurgedAfter90Days() async throws {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        try await db.applyScan(added: [Self.file("/m/a.mp3"), Self.file("/m/b.mp3")], updated: [], removed: [], now: t0)
        try await db.applyScan(added: [], updated: [], removed: ["/m/a.mp3"], now: t0)
        let missing = try #require(try await db.fetchAllTracks().first { $0.url.path == "/m/a.mp3" })
        #expect(missing.missingSince == t0)
        #expect(try await db.fetchFileStamps().keys.sorted() == ["/m/b.mp3"], "missing files are not 'known' to the scanner")

        // A later scan within 90 days keeps it; after 90 days it is purged.
        try await db.applyScan(added: [], updated: [], removed: [], now: t0.addingTimeInterval(89 * 86_400))
        #expect(try await db.trackCount() == 2)
        try await db.applyScan(added: [], updated: [], removed: [], now: t0.addingTimeInterval(91 * 86_400))
        #expect(try await db.fetchAllTracks().map(\.url.path) == ["/m/b.mp3"])
    }

    @Test func reappearingFileRestoresSameTrack() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3")], updated: [], removed: [])
        let original = try #require(try await db.fetchAllTracks().first)
        let playlist = try await db.createPlaylist(named: "P", trackIDs: [original.id])
        try await db.applyScan(added: [], updated: [], removed: ["/m/a.mp3"])
        try await db.applyScan(added: [Self.file("/m/a.mp3")], updated: [], removed: [])
        let restored = try #require(try await db.fetchAllTracks().first)
        #expect(restored.id == original.id)
        #expect(!restored.isMissing)
        #expect(try await db.fetchEntries(of: playlist).map(\.trackID) == [original.id])
    }

    @Test func movedFileIsRecognizedByFileID() async throws {
        try await db.applyScan(added: [Self.file("/m/old/a.mp3", fileID: 77)], updated: [], removed: [])
        let original = try #require(try await db.fetchAllTracks().first)
        // The scanner sees the old path vanish and a new path appear in the same pass.
        try await db.applyScan(added: [Self.file("/m/new/a.mp3", fileID: 77)], updated: [], removed: ["/m/old/a.mp3"])
        let moved = try #require(try await db.fetchAllTracks().first)
        #expect(try await db.trackCount() == 1)
        #expect(moved.id == original.id)
        #expect(moved.url.path == "/m/new/a.mp3")
        #expect(!moved.isMissing)
    }

    @Test func fileIDMatchRequiresSameSize() async throws {
        try await db.applyScan(added: [Self.file("/Volumes/A/x.mp3", size: 100, fileID: 5)], updated: [], removed: [])
        let original = try #require(try await db.fetchAllTracks().first)
        // A different file on another volume happens to reuse the same file id.
        try await db.applyScan(added: [Self.file("/Volumes/B/y.mp3", size: 999, fileID: 5)], updated: [], removed: ["/Volumes/A/x.mp3"])
        let tracks = try await db.fetchAllTracks()
        #expect(tracks.count == 2)
        #expect(tracks.first { $0.id == original.id }?.isMissing == true, "unrelated file doesn't inherit the old identity")
    }

    @Test func rescanOnlyOverwritesTextTagsWithNonEmptyValues() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "Kept", artist: "Old", lyrics: "words", trackNumber: 3)], updated: [], removed: [])
        try await db.applyScan(added: [], updated: [Self.file("/m/a.mp3", title: nil, artist: "New", modified: 2_000, trackNumber: nil)], removed: [])
        let track = try #require(try await db.fetchAllTracks().first)
        #expect(track.displayTitle == "Kept", "cleared title keeps the library value")
        #expect(track.artist == "New")
        #expect(track.metadata.trackNumber == nil, "track numbers always follow the file")
        #expect(try await db.lyrics(for: track.id) == "words")
    }

    @Test func fileStampsAreKeyedByPath() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", size: 7, modified: 42)], updated: [], removed: [])
        let stamps = try await db.fetchFileStamps()
        #expect(stamps["/m/a.mp3"] == FileStamp(size: 7, modifiedAt: Date(timeIntervalSince1970: 42)))
    }

    @Test func pathsAreNormalizedToPrecomposedUnicode() async throws {
        let decomposed = "/m/E\u{301}te\u{301}.mp3"   // "Été" in NFD
        try await db.applyScan(added: [Self.file(decomposed)], updated: [], removed: [])
        let stamps = try await db.fetchFileStamps()
        #expect(stamps.keys.first?.unicodeScalars.count == "/m/Été.mp3".unicodeScalars.count)
        try await db.applyScan(added: [], updated: [], removed: ["/m/Été.mp3"])
        #expect(try await db.fetchAllTracks().first?.isMissing == true, "NFC removal path matches the stored NFD-input path")
    }

    @Test func replaceMetadataClearsFieldsAndKeepsIdentity() async throws {
        try await db.applyScan(added: [Self.file("/m/a.mp3", title: "Old", lyrics: "words")], updated: [], removed: [], now: Date(timeIntervalSince1970: 5))
        let original = try #require(try await db.fetchAllTracks().first)
        var edited = Self.file("/m/a.mp3", title: nil, artist: nil, size: 120, modified: 3_000)
        edited.metadata.genres = []
        try await db.replaceMetadata(of: original.id, with: edited, now: Date(timeIntervalSince1970: 9))
        let track = try #require(try await db.fetchAllTracks().first)
        #expect(track.id == original.id)
        #expect(track.metadata.title == nil)
        #expect(track.artist == nil)
        #expect(track.metadata.genres.isEmpty)
        #expect(try await db.lyrics(for: track.id) == nil)
        #expect(track.dateAdded == Date(timeIntervalSince1970: 5))
        #expect(track.dateModified == Date(timeIntervalSince1970: 9))
        #expect(track.stamp.size == 120)
    }

    @Test func titleFallsBackToFileName() async throws {
        try await db.applyScan(added: [Self.file("/m/untitled jam.mp3")], updated: [], removed: [])
        let track = try #require(try await db.fetchAllTracks().first)
        #expect(track.displayTitle == "untitled jam")
        #expect(track.formatName == "MP3")
    }
}

@Suite("Library folders")
struct FolderStoreTests {
    let db = try! AppDatabase.inMemory()

    @Test func excludingAndIncludingAFolderKeepsTrackIdentity() async throws {
        try await db.applyScan(added: [LibraryStoreTests.file("/Music/Live/a.mp3"), LibraryStoreTests.file("/Music/Other/b.mp3")], updated: [], removed: [])
        let a = try #require(try await db.fetchAllTracks().first { $0.url.path == "/Music/Live/a.mp3" })
        let playlist = try await db.createPlaylist(named: "P", trackIDs: [a.id])
        try await db.saveLoops(TrackLoops(sections: [LoopSection(start: 0, end: 5)]), for: a.id)

        try await db.ignoreFolder(URL(fileURLWithPath: "/Music/Live"))
        #expect(try await db.fetchAllTracks().first { $0.id == a.id }?.isExcluded == true)
        #expect(try await db.fetchFileStamps().keys.contains("/Music/Live/a.mp3") == false, "hidden from scans")

        try await db.unignoreFolder(URL(fileURLWithPath: "/Music/Live"))
        let restored = try #require(try await db.fetchAllTracks().first { $0.id == a.id })
        #expect(!restored.isExcluded)
        #expect(try await db.fetchEntries(of: playlist).map(\.trackID) == [a.id], "playlist membership survives")
        #expect(try await db.fetchAllLoops()[a.id] != nil, "loops survive")
    }

    @Test func scanExclusionsUnderIgnoredFoldersAreHiddenOthersDeleted() async throws {
        try await db.applyScan(added: [LibraryStoreTests.file("/Music/Live/a.mp3"), LibraryStoreTests.file("/Music/Short/b.mp3")], updated: [], removed: [])
        try await db.ignoreFolder(URL(fileURLWithPath: "/Music/Live"))
        try await db.unignoreFolder(URL(fileURLWithPath: "/Music/Live")) // flag cleared…
        try await db.ignoreFolder(URL(fileURLWithPath: "/Music/Live"))   // …and set again
        var result = ScanResult()
        result.excluded = ["/Music/Live/a.mp3", "/Music/Short/b.mp3"] // b: a type the app can't play (never a filter)
        try await db.apply(result)
        let paths = try await db.fetchAllTracks().map(\.url.path)
        #expect(paths == ["/Music/Live/a.mp3"])
    }

    @Test func addIsIdempotent() async throws {
        try await db.addLibraryFolder(URL(fileURLWithPath: "/Music"), bookmark: nil)
        try await db.addLibraryFolder(URL(fileURLWithPath: "/Music/"), bookmark: Data([1]))
        let folders = try await db.fetchLibraryFolders()
        #expect(folders.count == 1)
        #expect(folders.first?.bookmark == Data([1]))
    }

    @Test func removingFolderRemovesOnlyItsTracks() async throws {
        let folder = try await db.addLibraryFolder(URL(fileURLWithPath: "/Music/Rock"), bookmark: nil)
        try await db.applyScan(added: [
            LibraryStoreTests.file("/Music/Rock/a.mp3"),
            LibraryStoreTests.file("/Music/Rock/Sub/b.mp3"),
            LibraryStoreTests.file("/Music/Rockabilly/c.mp3"), // shares a name prefix, must survive
            LibraryStoreTests.file("/Music/rock/d.mp3"),       // different case, must survive
        ], updated: [], removed: [])
        try await db.removeLibraryFolder(folder.id)
        let paths = Set(try await db.fetchAllTracks().map(\.url.path))
        #expect(paths == ["/Music/Rockabilly/c.mp3", "/Music/rock/d.mp3"])
        #expect(try await db.fetchLibraryFolders().isEmpty)
    }

    /// Roots can be nested (~/Music is added on first launch; "Add Folder…" opens inside it). Removing either
    /// one must keep the tracks the other still covers, with their playlist entries and loops.
    @Test func removingANestedFolderKeepsTracksAnotherFolderCovers() async throws {
        let music = try await db.addLibraryFolder(URL(fileURLWithPath: "/Music"), bookmark: nil)
        let jazz = try await db.addLibraryFolder(URL(fileURLWithPath: "/Music/Jazz"), bookmark: nil)
        try await db.applyScan(added: [
            LibraryStoreTests.file("/Music/Jazz/a.mp3"),
            LibraryStoreTests.file("/Music/Rock/b.mp3"),
        ], updated: [], removed: [])
        let jazzTrack = try #require(try await db.fetchAllTracks().first { $0.url.path == "/Music/Jazz/a.mp3" })
        let playlist = try await db.createPlaylist(named: "Mix", trackIDs: [jazzTrack.id])

        try await db.removeLibraryFolder(jazz.id)
        #expect(Set(try await db.fetchAllTracks().map(\.url.path)) == ["/Music/Jazz/a.mp3", "/Music/Rock/b.mp3"])
        #expect(try await db.fetchEntries(of: playlist).map(\.trackID) == [jazzTrack.id])

        let jazzAgain = try await db.addLibraryFolder(URL(fileURLWithPath: "/Music/Jazz"), bookmark: nil)
        try await db.removeLibraryFolder(music.id)
        #expect(try await db.fetchAllTracks().map(\.url.path) == ["/Music/Jazz/a.mp3"], "only tracks outside /Music/Jazz go")
        #expect(try await db.fetchEntries(of: playlist).map(\.trackID) == [jazzTrack.id])
        #expect(try await db.fetchLibraryFolders().map(\.id) == [jazzAgain.id])
    }

    @Test func ignoringFolderRemovesItsTracksIncludingUnicodePaths() async throws {
        try await db.applyScan(added: [
            LibraryStoreTests.file("/Music/Études/1.flac"),
            LibraryStoreTests.file("/Music/Jazz_100%/2.flac"),
            LibraryStoreTests.file("/Music/Other/3.flac"),
        ], updated: [], removed: [])
        try await db.ignoreFolder(URL(fileURLWithPath: "/Music/Études"))
        try await db.ignoreFolder(URL(fileURLWithPath: "/Music/Jazz_100%"))
        let visible = try await db.fetchAllTracks().filter { !$0.isExcluded }
        #expect(visible.map(\.url.path) == ["/Music/Other/3.flac"], "excluded tracks are hidden, not deleted")
        #expect(try await db.trackCount() == 3)
        let ignored = try await db.fetchIgnoredFolders().map(\.libraryPath)
        #expect(ignored == ["/Music/Jazz_100%", "/Music/Études"])
        try await db.unignoreFolder(URL(fileURLWithPath: "/Music/Études"))
        #expect(try await db.fetchIgnoredFolders().count == 1)
    }
}
