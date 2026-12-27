import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// Parity review regressions in app models (docs/review/android-parity.md).
@MainActor
@Suite("Parity regressions")
struct ParityRegressionTests {
    /// Undo of "Exclude from Library" (and Settings › Excluded Folders "−") calls `include`. Unhiding changes no
    /// file, so the follow-up scan found nothing and never reloaded: the songs stayed invisible until relaunch.
    @Test func includingAnExcludedFolderShowsItsSongsRightAway() async throws {
        let database = try AppDatabase.inMemory()
        let defaults = try #require(UserDefaults(suiteName: "parity-\(UUID().uuidString)"))
        let folder = URL(fileURLWithPath: "/tmp/parity-library/Excluded", isDirectory: true)
        let song = ScannedFile(
            url: folder.appending(path: "song.mp3"),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast),
            metadata: TrackMetadata(title: "Song", duration: 180)
        )
        try await database.applyScan(added: [song], updated: [], removed: [])
        let library = LibraryModel(database: database, settings: AppSettings(defaults: defaults), environment: LaunchEnvironment(), defaults: defaults)
        await library.reloadTracks()
        #expect(library.tracksByID.count == 1)

        await library.exclude(folder)
        #expect(library.tracksByID.isEmpty)
        await library.include(folder)
        #expect(library.tracksByID.count == 1, "visible again without waiting for a scan with changes")
    }

    @Test func fileRenameKeepsTheFolderAndExtension() throws {
        let url = URL(fileURLWithPath: "/m/Old Song.mp3")
        #expect(try TrackFileRename.destination(for: url, baseName: " New Song ")?.path == "/m/New Song.mp3")
        #expect(try TrackFileRename.destination(for: url, baseName: "Old Song") == nil, "unchanged")
        #expect(throws: TrackFileRename.RenameError.empty) { try TrackFileRename.destination(for: url, baseName: "  ") }
        #expect(throws: TrackFileRename.RenameError.invalidCharacter) { try TrackFileRename.destination(for: url, baseName: "a/b") }
    }

    /// Entries 2 and 4 belong to hidden songs, so the table shows rows [1, 3, 5]. Row offsets must be mapped to
    /// entry offsets, or dragging moved the wrong entries (parity PL-10).
    @Test func playlistRowOffsetsMapToEntryOffsets() {
        let entries: [PlaylistEntry.ID] = [1, 2, 3, 4, 5]
        let rows: [PlaylistEntry.ID] = [1, 3, 5]
        #expect(PlaylistRowMapping.entryOffsets(forRows: [1], rows: rows, entries: entries) == [2])
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 0, rows: rows, entries: entries) == 0)
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 2, rows: rows, entries: entries) == 4, "before row 5")
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 3, rows: rows, entries: entries) == 5, "after the last row")
        var moved = entries
        moved.moveElements(
            fromOffsets: PlaylistRowMapping.entryOffsets(forRows: [2], rows: rows, entries: entries),
            toOffset: PlaylistRowMapping.entryOffset(forRowOffset: 0, rows: rows, entries: entries)
        )
        #expect(moved == [5, 1, 2, 3, 4], "dragging the third row to the top moves entry 5, hidden ones stay")
    }

    /// Hidden entries at the start and the end of the playlist (rows [2, 3] of entries [1, 2, 3, 4]).
    @Test func playlistRowMappingWithHiddenEntriesAtBothEnds() {
        let entries: [PlaylistEntry.ID] = [1, 2, 3, 4]
        let rows: [PlaylistEntry.ID] = [2, 3]
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 0, rows: rows, entries: entries) == 1, "before row 2, after hidden 1")
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 2, rows: rows, entries: entries) == 3, "after row 3, before hidden 4")
        var moved = entries
        moved.moveElements(
            fromOffsets: PlaylistRowMapping.entryOffsets(forRows: [0], rows: rows, entries: entries),
            toOffset: PlaylistRowMapping.entryOffset(forRowOffset: 2, rows: rows, entries: entries)
        )
        #expect(moved == [1, 3, 2, 4])
        #expect(PlaylistRowMapping.entryOffset(forRowOffset: 0, rows: [], entries: entries) == 4, "no rows: append")
    }

    /// Queue sources: replaying a list finds its queue by key, and the key leads back to the list
    /// (docs/design/queues.md).
    @Test func queueSourceKeysRoundTripToTheirLists() throws {
        let album = QueueSource.album(Album.ID(artist: "Mira Solano", name: "Desert Bloom"))
        #expect(album.name == "Desert Bloom")
        #expect(QueueSource.album(Album.ID(artist: "Mira Solano", name: "Desert Bloom")) == album, "stable keys")
        let destination = try #require(QueueSource.destination(forKey: album.key))
        #expect(destination.item == .albums)
        #expect(destination.path == [.album(artist: "Mira Solano", name: "Desert Bloom")])
        #expect(QueueSource.destination(forKey: QueueSource.album(Album.ID(artist: nil, name: "X")).key)?.path == [.album(artist: nil, name: "X")])
        #expect(QueueSource.destination(forKey: QueueSource.folder(path: "/m/Jazz").key)?.path == [.folder(path: "/m/Jazz")])
        #expect(QueueSource.folder(path: "/m/Jazz").name == "Jazz")
        #expect(QueueSource.destination(forKey: QueueSource.playlist(7, name: "Mix").key)?.item == .playlist(7))
        #expect(QueueSource.destination(forKey: QueueSource.songs.key)?.item == .songs)
        #expect(QueueSource.destination(forKey: QueueSource.artist("Glass Harbor").key)?.selecting == "Glass Harbor")
        #expect(QueueSource.destination(forKey: QueueSource.genre("Jazz").key)?.selecting == "Jazz")
        #expect(QueueSource.destination(forKey: album.key)?.selecting == nil)
        #expect(QueueSource.search(" Rain ").key == QueueSource.search("rain").key, "case and spaces don't make a new queue")
        #expect(QueueSource.selection(of: album, count: 3).key == nil, "selections always get a new queue")
        #expect(QueueSource.destination(forKey: nil)?.item == nil)
    }
}
