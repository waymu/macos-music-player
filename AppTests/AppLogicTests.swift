import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

@Suite("Playlist export")
struct PlaylistExportTests {
    @Test func writesExtendedM3U() {
        let track = Track(
            id: 1, url: URL(fileURLWithPath: "/Music/A/Song.mp3"),
            metadata: TrackMetadata(title: "Song", artist: "Artist", duration: 184.6),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
        )
        let untitled = Track(
            id: 2, url: URL(fileURLWithPath: "/Music/B/untitled jam.mp3"),
            metadata: TrackMetadata(duration: 60),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
        )
        let text = PlaylistExporter.m3u(name: "Mix", tracks: [track, untitled], created: Date(timeIntervalSince1970: 0), modified: Date(timeIntervalSince1970: 60))
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "#EXTM3U")
        #expect(lines.contains("#PLAYLIST:Mix"))
        #expect(lines.contains("#EXTINF:185,Artist - Song"))
        #expect(lines.contains("/Music/A/Song.mp3"))
        #expect(lines.contains("#EXTINF:60,untitled jam"))
    }
}

@Suite("Playlist import")
struct PlaylistImportTests {
    @Test func unmatchedSongsMessageIsPlainText() {
        #expect(PlaylistImporter.unmatchedMessage(1) == "1 song in the playlist wasn’t found in your library.")
        #expect(PlaylistImporter.unmatchedMessage(3) == "3 songs in the playlist weren’t found in your library.")
    }
}

@Suite("Settings")
struct SettingsTests {
    /// The minimum-duration text field accepts any number; a huge one must not hide the whole library.
    @Test func minimumSongDurationIsClamped() throws {
        let suite = "SimpleMusicPlayer.SettingsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.minimumSongDuration = 9999
        #expect(settings.minimumSongDuration == 120)
        #expect(defaults.integer(forKey: "settings.minimumSongDuration") == 120)
        settings.minimumSongDuration = -5
        #expect(settings.minimumSongDuration == 0)
        settings.minimumSongDuration = 121
        #expect(settings.minimumSongDuration == 120)
        settings.minimumSongDuration = Int.max
        #expect(settings.minimumSongDuration == 120)
        settings.minimumSongDuration = Int.min
        #expect(settings.minimumSongDuration == 0)
        settings.minimumSongDuration = 30
        #expect(AppSettings(defaults: defaults).minimumSongDuration == 30)
        // An out-of-range value already stored (e.g. by an older build) is clamped when read.
        defaults.set(9999, forKey: "settings.minimumSongDuration")
        #expect(AppSettings(defaults: defaults).minimumSongDuration == 120)
    }
}

@Suite("Get Info edits")
struct TagDraftTests {
    let track = Track(
        id: 1, url: URL(fileURLWithPath: "/m/a.mp3"),
        metadata: TrackMetadata(title: "Old", artist: "Artist", genres: ["Jazz", "Latin"], trackNumber: 3, duration: 100),
        stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
    )

    @Test func unchangedDraftProducesEmptyEdit() {
        let draft = TagDraft(track: track, lyrics: "la", artwork: nil)
        #expect(draft.edit(comparedTo: draft).isEmpty)
    }

    @Test func changedAndClearedFields() {
        let original = TagDraft(track: track, lyrics: nil, artwork: Data([1]))
        var draft = original
        draft.title = "  New  "
        draft.artist = ""
        draft.genres = "Rock, , Indie "
        draft.trackNumber = ""
        draft.artwork = nil
        let edit = draft.edit(comparedTo: original)
        #expect(edit.title == .some("New"))
        #expect(edit.artist == .some(nil), "empty text removes the field")
        #expect(edit.genres == ["Rock", "Indie"])
        #expect(edit.trackNumber == .some(nil))
        #expect(edit.album == nil, "untouched fields stay unchanged")
        #expect(edit.artwork == .remove)
    }

    @Test func fileNameIsLoadedButIsNoTagEdit() {
        let original = TagDraft(track: track, lyrics: nil, artwork: nil)
        #expect(original.fileName == "a")
        var draft = original
        draft.fileName = "b" // renamed by Get Info's File tab, not written as a tag
        #expect(draft.edit(comparedTo: original).isEmpty)
    }
}

@MainActor
@Suite("Playlists model")
struct PlaylistsModelTests {
    @Test func uniqueNamesAndRenameValidation() async throws {
        let db = try AppDatabase.inMemory()
        let model = PlaylistsModel(database: db)
        model.start()
        let first = try #require(await model.create())
        try await waitUntil { model.playlists.count == 1 }
        #expect(model.playlists.first?.name == "Untitled Playlist")
        #expect(model.uniqueName() == "Untitled Playlist 2")

        let second = try #require(await model.create(named: "Chill"))
        try await waitUntil { model.playlists.count == 2 }
        await #expect(throws: PlaylistsModel.RenameError.duplicate("chill")) { try await model.rename(first, to: "chill") }
        await #expect(throws: PlaylistsModel.RenameError.tooLong) { try await model.rename(first, to: String(repeating: "é", count: 200)) }
        try await model.rename(second, to: "   ") // empty keeps the old name
        try await model.rename(first, to: "Road Trip")
        try await waitUntil { model.playlist(first)?.name == "Road Trip" }
        #expect(model.playlist(second)?.name == "Chill")
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

@Suite("Scene storage")
struct SidebarSelectionStorageTests {
    @Test(arguments: [SidebarItem.songs, .folders, .playlist(42)])
    func roundTrips(_ item: SidebarItem) {
        let stored = SidebarSelectionStorage(item)
        #expect(SidebarSelectionStorage(rawValue: stored.rawValue)?.item == item)
    }
}
