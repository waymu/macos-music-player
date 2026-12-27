import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

private func track(
    _ id: Track.ID, _ path: String, title: String? = nil, artist: String? = nil, album: String? = nil,
    trackNumber: Int? = nil, disc: Int? = nil, duration: TimeInterval = 100
) -> Track {
    Track(
        id: id, url: URL(fileURLWithPath: path),
        metadata: TrackMetadata(title: title, artist: artist, album: album, trackNumber: trackNumber, discNumber: disc, duration: duration),
        stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: Date(timeIntervalSince1970: Double(id)), dateModified: .distantPast
    )
}

@Suite("Song list logic")
struct SongListLogicTests {
    let index = LibraryIndex(tracks: [
        track(1, "/M/A/02 b.mp3", title: "Track 10", artist: "Zoë Laurent", album: "Été"),
        track(2, "/M/A/01 a.mp3", title: "track 2", artist: "Aurora", album: "North"),
        track(3, "/M/B/c.mp3", title: "Apple", artist: "Aurora", album: "North"),
    ], roots: [URL(fileURLWithPath: "/M")])

    @Test func querySortsThenFilters() {
        #expect(SongListQuery(sort: SongSort(.title)).trackIDs(in: index) == [3, 2, 1]) // natural order
        #expect(SongListQuery(sort: SongSort(.title, .reverse)).trackIDs(in: index) == [1, 2, 3])
        #expect(SongListQuery(sort: SongSort(.title), search: "zoe").trackIDs(in: index) == [1])
        #expect(SongListQuery(sort: SongSort(.title), search: "aurora").trackIDs(in: index) == [3, 2])
        // Intrinsic order (albums, playlists) is kept when there's no sort.
        #expect(SongListQuery(trackIDs: [2, 1, 3]).trackIDs(in: index) == [2, 1, 3])
        #expect(SongListQuery(search: "mp3", matchesFileNames: true).trackIDs(in: index).count == 3)
        let rows = SongListQuery(trackIDs: [1]).rows(in: index)
        #expect(rows.map(\.id) == [1])
        #expect(rows.first?.time == "1:40")
    }

    @Test func sortRoundTripsThroughStorage() {
        let sort = SongSort(.dateAdded, .reverse)
        #expect(sort.rawValue == "dateAdded.reverse")
        #expect(SongSort(rawValue: sort.rawValue) == sort)
        #expect(AlbumSort(rawValue: "trackCount.forward") == AlbumSort(.trackCount))
        #expect(SongSort(rawValue: "nonsense") == nil)
        #expect(SongSort.songs == SongSort(.title))
    }

    @Test func doubleClickPlaysTheListFromTheRowAndReturnPlaysTheSelection() throws {
        let rows = index.tracks.map { SongTableRow(track: $0) }
        let single = try #require(SongListLogic.playRequest(rows: rows, selected: [2]))
        #expect(single.rows.map(\.id) == [1, 2, 3])
        #expect(single.start == 1)
        #expect(single.togglesIfCurrent) // only a single-row activation toggles (H3)
        #expect(single.trackIDs == [1, 2, 3])
        #expect(!single.isSelection, "plays in the list's queue")
        let several = try #require(SongListLogic.playRequest(rows: rows, selected: [3, 1]))
        #expect(several.rows.map(\.id) == [1, 3]) // table order, not selection order
        #expect(several.start == 0)
        #expect(!several.togglesIfCurrent)
        #expect(several.isSelection, "a selection gets a queue of its own")
        #expect(SongListLogic.playRequest(rows: rows, selected: []) == nil)
        #expect(SongListLogic.playRequest(rows: rows, selected: [99]) == nil)
    }

    /// Deep pass QM-15, SO-3, SO-14: the song menu's Play on one song plays just it in the list's own queue; on
    /// several, they get a queue of their own.
    @Test func theSongMenusPlayUsesTheListsQueueForOneSong() throws {
        let rows = index.tracks.map { SongTableRow(track: $0) }
        let one = try #require(SongListLogic.menuPlayRequest(rows: rows, selected: [2]))
        #expect(one.trackIDs == [2], "just that song")
        #expect(one.start == 0)
        #expect(!one.isSelection, "so AppModel plays it in the list's own queue")
        #expect(!one.togglesIfCurrent, "a menu item always plays")
        let several = try #require(SongListLogic.menuPlayRequest(rows: rows, selected: [3, 1]))
        #expect(several.trackIDs == [1, 3], "table order")
        #expect(several.isSelection)
        #expect(SongListLogic.menuPlayRequest(rows: rows, selected: []) == nil)
        #expect(SongListLogic.menuPlayRequest(rows: rows, selected: [99]) == nil, "a row that's no longer shown")
    }

    @Test func dropsOfTheTablesOwnDragAreMoves() {
        // Drops may carry every dragged row's song, or just one of them.
        #expect(SongListLogic.isMove(dropped: [1, 3], dragged: [1, 3]))
        #expect(SongListLogic.isMove(dropped: [3], dragged: [1, 3]))
        #expect(SongListLogic.isMove(dropped: [2, 2], dragged: [2, 5, 2])) // repeats count (playlists)
        #expect(!SongListLogic.isMove(dropped: [2, 2], dragged: [2, 5]))
        #expect(!SongListLogic.isMove(dropped: [4], dragged: [1, 3])) // from elsewhere: an insert
        #expect(!SongListLogic.isMove(dropped: [], dragged: [1]))
        #expect(!SongListLogic.isMove(dropped: [1], dragged: []))
    }

    @Test func dragPayloadRoundTripsAndKeepsTheFile() throws {
        let payload = TrackDragPayload(trackIDs: [7], fileURL: URL(fileURLWithPath: "/Music/a.mp3"))
        let decoded = try JSONDecoder().decode(TrackDragPayload.self, from: JSONEncoder().encode(payload))
        #expect(decoded.trackIDs == [7])
        #expect(decoded.fileURL?.path == "/Music/a.mp3")
        // Payloads written before `fileURL` existed still decode.
        let legacy = try JSONDecoder().decode(TrackDragPayload.self, from: Data(#"{"trackIDs":[1,2]}"#.utf8))
        #expect(legacy.trackIDs == [1, 2])
        #expect(legacy.fileURL == nil)
    }

    @Test func discSectionsGroupConsecutiveDiscs() {
        let rows = [
            track(1, "/a", disc: 1), track(2, "/b", disc: 1), track(3, "/c", disc: 2),
        ].map { SongTableRow(track: $0) }
        let sections = SongListLogic.discSections(rows)
        #expect(sections.map(\.disc) == [1, 2])
        #expect(sections.map { $0.rows.count } == [2, 1])
        #expect(sections.first?.title == "Disc 1")
        #expect(SongListLogic.discSections([SongTableRow(track: track(4, "/d"))]).count == 1)
        // A first row without a disc number starts a section instead of appending to a missing one.
        let mixed = [track(5, "/e"), track(6, "/f"), track(7, "/g", disc: 1), track(8, "/h")]
            .map { SongTableRow(track: $0) }
        #expect(SongListLogic.discSections(mixed).map(\.disc) == [nil, 1, nil])
        #expect(SongListLogic.discSections(mixed).map { $0.rows.count } == [2, 1, 1])
    }

    @Test func albumGridLayout() {
        let narrow = SongListLogic.gridLayout(width: 300)
        #expect(narrow.columns == 1)
        #expect(narrow.tileWidth == 220) // capped
        let medium = SongListLogic.gridLayout(width: 650)
        #expect(medium.columns == 3)
        #expect(medium.tileWidth == 203)
        #expect(SongListLogic.gridLayout(width: 700) == (4, 160)) // exact fit
        let wide = SongListLogic.gridLayout(width: 1000)
        #expect(wide.columns == 5)
        #expect((160...220).contains(wide.tileWidth))
        #expect(wide.tileWidth * 5 + 20 * 4 <= 1000)
        // Odd geometry never traps in Int conversions.
        #expect(SongListLogic.gridLayout(width: .nan).columns == 1)
        #expect(SongListLogic.gridLayout(width: .infinity).columns == 1)
    }

    @Test func trashTitles() {
        #expect(SongListLogic.trashTitle(for: [index.tracks[2]]) == "Move “Apple” to the Trash?")
        #expect(SongListLogic.trashTitle(for: index.tracks) == "Move 3 songs to the Trash?")
    }
}

@Suite("Folder content")
struct FolderContentTests {
    let index = LibraryIndex(tracks: [
        track(1, "/M/Rock/02 Song.mp3", title: "Second", artist: "Mira"),
        track(2, "/M/Rock/01 Song.mp3", title: "First", artist: "Mira"),
        track(3, "/M/Rock/Live/x.mp3", title: "Rock Live Jam"),
        track(4, "/M/Jazz/y.mp3", title: "Blue"),
        track(5, "/M/top.mp3", title: "Top"),
    ], roots: [URL(fileURLWithPath: "/M")])

    @Test func foldersComeFirstThenSongsByFileName() {
        let items = FolderContent.items(in: index, path: "/M/Rock", sort: .folders, search: "")
        #expect(items.map(\.id) == [.folder("/M/Rock/Live"), .song(2), .song(1)])
        let root = FolderContent.items(in: index, path: "/M", sort: SongSort(.fileName, .reverse), search: "")
        #expect(root.map(\.id) == [.folder("/M/Rock"), .folder("/M/Jazz"), .song(5)])
    }

    /// Deep pass FD-11/12 (Q-D2): a song double-clicked in a folder plays everything below it, subfolders first,
    /// from that song. The song menu's Play (one song) and a selection don't.
    @Test func doubleClickingASongInAFolderPlaysTheWholeFolderFromIt() throws {
        let rows = [index.tracks[1], index.tracks[0]].map { SongTableRow(track: $0) } // /M/Rock's own songs: 01, 02
        let doubleClick = try #require(SongListLogic.playRequest(rows: rows, selected: [1]))
        let whole = try #require(FolderContent.wholeFolder(for: doubleClick, in: index, path: "/M/Rock"))
        #expect(whole.trackIDs == [3, 2, 1], "Live/x.mp3 first, then 01 and 02 by file name")
        #expect(whole.start == 2, "from the clicked song")
        let menu = try #require(SongListLogic.menuPlayRequest(rows: rows, selected: [1]))
        #expect(FolderContent.wholeFolder(for: menu, in: index, path: "/M/Rock") == nil, "the song menu plays it alone")
        let selection = try #require(SongListLogic.playRequest(rows: rows, selected: [1, 2]))
        #expect(FolderContent.wholeFolder(for: selection, in: index, path: "/M/Rock") == nil)
    }

    /// Deep pass FD-3/FD-12 (T-L2): a folder plays in the visible sort, subfolders first, each depth-first.
    @Test func aFolderPlaysInTheVisibleSort() {
        let timed = LibraryIndex(tracks: [
            track(1, "/M/Rock/a.mp3", duration: 100), track(2, "/M/Rock/b.mp3", duration: 300),
            track(3, "/M/Rock/Live/c.mp3", duration: 50), track(4, "/M/Rock/Live/d.mp3", duration: 200),
        ], roots: [URL(fileURLWithPath: "/M")])
        #expect(timed.folderTrackIDs("/M/Rock", sort: .folders) == [3, 4, 1, 2], "file names, subfolder first")
        #expect(timed.folderTrackIDs("/M/Rock", sort: SongSort(.duration, .reverse)) == [4, 3, 2, 1], "longest first")
        let rows = [timed.tracks[1], timed.tracks[0]].map { SongTableRow(track: $0) }
        let doubleClick = SongListLogic.playRequest(rows: rows, selected: [1])!
        let whole = FolderContent.wholeFolder(for: doubleClick, in: timed, path: "/M/Rock", sort: SongSort(.duration, .reverse))
        #expect(whole?.trackIDs == [4, 3, 2, 1])
        #expect(whole?.start == 3)
    }

    /// Deep pass FD-5 (T-L2): an open folder that vanished goes up to the nearest folder still there.
    @Test func aVanishedFolderGoesUpToTheNearestFolderStillThere() {
        #expect(FolderPath.routesToNearestFolder(above: "/M/Rock/Live/2024", in: index) == [.folder(path: "/M"), .folder(path: "/M/Rock"), .folder(path: "/M/Rock/Live")])
        #expect(FolderPath.routesToNearestFolder(above: "/M/Gone/Deeper", in: index) == [.folder(path: "/M")])
        #expect(FolderPath.routesToNearestFolder(above: "/Elsewhere/x", in: index) == [], "the Folders root")
    }

    @Test func aFolderWhoseOnlyChildIsASubfolderListsIt() {
        // Regression for the Folders drill-down (level 2 looked empty): e.g. "Mira Solano" → "Desert Bloom".
        let nested = LibraryIndex(tracks: [
            track(10, "/M/Mira Solano/Desert Bloom/Disc 1/a.flac"), track(11, "/M/Mira Solano/Desert Bloom/Disc 2/b.flac"),
        ], roots: [URL(fileURLWithPath: "/M")])
        #expect(FolderContent.items(in: nested, path: "/M", sort: .folders, search: "").map(\.id) == [.folder("/M/Mira Solano")])
        #expect(FolderContent.items(in: nested, path: "/M/Mira Solano", sort: .folders, search: "").map(\.id) == [.folder("/M/Mira Solano/Desert Bloom")])
        #expect(FolderContent.items(in: nested, path: "/M/Mira Solano/Desert Bloom", sort: .folders, search: "").map(\.id) == [
            .folder("/M/Mira Solano/Desert Bloom/Disc 1"), .folder("/M/Mira Solano/Desert Bloom/Disc 2"),
        ])
        #expect(FolderPath.routes(to: "/M/Mira Solano", in: nested) == [.folder(path: "/M"), .folder(path: "/M/Mira Solano")])
    }

    @Test func searchIsScopedAndFlattened() {
        let items = FolderContent.items(in: index, path: "/M/Rock", sort: .folders, search: "live")
        #expect(items.map(\.id) == [.folder("/M/Rock/Live"), .song(3)])
        #expect(FolderContent.items(in: index, path: "/M/Rock", sort: .folders, search: "blue").isEmpty)
        let everywhere = FolderContent.searchItems(in: index, roots: ["/M"], sort: .folders, search: "blue")
        #expect(everywhere.map(\.id) == [.song(4)])
    }

    @Test func navigationRoutesAndAncestors() {
        #expect(FolderPath.routes(to: "/M/Rock/Live", in: index) == [.folder(path: "/M"), .folder(path: "/M/Rock"), .folder(path: "/M/Rock/Live")])
        #expect(FolderPath.ancestors(of: "/M/Rock/Live", in: index).map(\.name) == ["M", "Rock"])
        #expect(FolderPath.ancestors(of: "/M", in: index).isEmpty)
    }

    @Test func displayPathAbbreviatesHome() throws {
        let home = try #require(getpwuid(getuid())?.pointee.pw_dir.map { String(cString: $0) })
        #expect(FolderPath.displayPath(URL(fileURLWithPath: home + "/Music")) == "~/Music")
        #expect(FolderPath.displayPath(URL(fileURLWithPath: "/Volumes/Drive/Music")) == "/Volumes/Drive/Music")
    }
}

@Suite("Batch tag edits")
struct BatchTagEditTests {
    private func song(
        _ id: Track.ID, artist: String? = nil, album: String? = nil, albumArtist: String? = nil, genres: [String] = []
    ) -> Track {
        Track(
            id: id, url: URL(fileURLWithPath: "/M/\(id).mp3"),
            metadata: TrackMetadata(title: "Song \(id)", artist: artist, album: album, albumArtist: albumArtist, genres: genres, duration: 60),
            stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast
        )
    }

    @Test func albumEditWritesOnlyChangedFields() {
        let tracks = [song(1, artist: "A", album: "Old", albumArtist: "VA"), song(2, artist: "B", album: "Old", albumArtist: "VA")]
        let renamed = BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: " New ", albumArtist: "VA")
        #expect(renamed.map(\.track.id) == [1, 2])
        #expect(renamed.allSatisfy { $0.edit == TagEdit(album: "New") })

        let newArtist = BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "Various")
        #expect(newArtist.allSatisfy { $0.edit == TagEdit(albumArtist: "Various") })

        // Clearing the album artist removes the tag; the album falls back to each track's artist.
        let cleared = BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "")
        #expect(cleared.allSatisfy { $0.edit == TagEdit(albumArtist: .some(nil)) })

        #expect(BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "VA").isEmpty)
        // An album artist that only came from the track artist isn't written unless it was changed.
        let untagged = [song(3, artist: "C", album: "Solo")]
        #expect(BatchTagEdit.albumChanges(tracks: untagged, originalArtist: "C", name: "Solo 2", albumArtist: "C").first?.edit == TagEdit(album: "Solo 2"))
    }

    @Test func albumEditSetsOrClearsTheYear() {
        var first = song(1, artist: "A", album: "Old", albumArtist: "VA")
        first.metadata.year = 1999
        let tracks = [first, song(2, artist: "B", album: "Old", albumArtist: "VA")]
        #expect(BatchTagEdit.commonYear(tracks) == "")
        #expect(BatchTagEdit.commonYear([first]) == "1999")
        let set = BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "VA", year: "2001")
        #expect(set.allSatisfy { $0.edit == TagEdit(year: 2001) } && set.count == 2)
        // Only songs whose year differs are written; empty text removes the year.
        #expect(BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "VA", year: "1999").map(\.track.id) == [2])
        #expect(BatchTagEdit.albumChanges(tracks: tracks, originalArtist: "VA", name: "Old", albumArtist: "VA", year: "").map(\.track.id) == [1])
    }

    @Test func artistRenameReplacesExactMatchesOnly() {
        let tracks = [
            song(1, artist: "Aurora", album: "X"),
            song(2, artist: "Guest", album: "X", albumArtist: "Aurora"),
            song(3, artist: "Aurora Fields"),
            song(4, artist: nil, album: "Y", albumArtist: "Aurora"), // listed as Aurora's song (SO-16)
        ]
        let changes = BatchTagEdit.artistChanges(tracks: tracks, from: "Aurora", to: "Aurora Borealis")
        #expect(changes.map(\.track.id) == [1, 2, 4])
        #expect(changes[0].edit == TagEdit(artist: "Aurora Borealis"))
        #expect(changes[1].edit == TagEdit(albumArtist: "Aurora Borealis"))
        #expect(changes[2].edit == TagEdit(albumArtist: "Aurora Borealis"), "no artist tag is added")
        #expect(BatchTagEdit.artistChanges(tracks: tracks, from: "Aurora", to: "Aurora").isEmpty)
        #expect(BatchTagEdit.artistChanges(tracks: tracks, from: "Aurora", to: "  ").isEmpty)
    }

    @Test func artistRenameCoversTheirAlbums() throws {
        let index = LibraryIndex(tracks: [
            song(1, artist: "Sunset Club", album: "Summer Mix", albumArtist: "Various Artists"),
            song(2, artist: "Neon Coast", album: "Summer Mix", albumArtist: "Various Artists"),
            song(3, artist: "Neon Coast", album: "Night Drive"),
        ], roots: [])
        let various = try #require(index.artist(named: "Various Artists"))
        #expect(BatchTagEdit.artistTracks(various, in: index).map(\.id) == [1, 2]) // album-only artist
        let neon = try #require(index.artist(named: "Neon Coast"))
        #expect(Set(BatchTagEdit.artistTracks(neon, in: index).map(\.id)) == [2, 3])
    }

    @Test func genreRenameReplacesWholeTokens() {
        let tracks = [song(1, genres: ["Punk Rock", "Rock"]), song(2, genres: ["Jazz"])]
        let changes = BatchTagEdit.genreChanges(tracks: tracks, from: "Rock", to: "Rock & Roll")
        #expect(changes.map(\.track.id) == [1])
        #expect(changes.first?.edit.genres == ["Punk Rock", "Rock & Roll"]) // not the "Rock" inside "Punk Rock"
    }

    @Test func albumArtistSuggestionsArePlainValues() {
        let index = LibraryIndex(tracks: [song(1, artist: "Zoë Laurent"), song(2, artist: "Zoe Band"), song(3, artist: "Mira")], roots: [])
        #expect(EditAlbumInfoSheet.artistSuggestions(for: "zoe", in: index) == ["Zoe Band", "Zoë Laurent"])
        #expect(EditAlbumInfoSheet.artistSuggestions(for: "Mira", in: index).isEmpty) // exact match isn't suggested
        #expect(EditAlbumInfoSheet.artistSuggestions(for: " ", in: index).isEmpty)
    }

    @Test func albumSuggestionsListEachNameOnce() {
        let index = LibraryIndex(tracks: [
            song(1, artist: "A", album: "Desert Bloom"), song(2, artist: "B", album: "Desert Bloom"), song(3, album: "Deserted"),
        ], roots: [])
        #expect(EditAlbumInfoSheet.albumSuggestions(for: "desert", in: index).sorted() == ["Desert Bloom", "Deserted"])
        #expect(EditAlbumInfoSheet.albumSuggestions(for: "Deserted", in: index).isEmpty) // exact match isn't suggested
    }

    @Test func nameValidation() {
        let names = ["Aurora", "Mira", "Zoë"]
        #expect(BatchTagEdit.nameError(.artist, original: "Aurora", proposed: "mira", existing: names) == nil, "an existing name merges")
        #expect(BatchTagEdit.mergeTarget(original: "Aurora", proposed: " mira ", existing: names) == "Mira", "spelled as it exists")
        #expect(BatchTagEdit.mergeTarget(original: "Aurora", proposed: "AURORA", existing: names) == nil, "case-only rename")
        #expect(BatchTagEdit.mergeTarget(original: "Aurora", proposed: "Nova", existing: names) == nil)
        #expect(BatchTagEdit.nameError(.artist, original: "Aurora", proposed: "AURORA", existing: names) == nil) // case-only rename
        #expect(BatchTagEdit.nameError(.artist, original: "Aurora", proposed: "Nova", existing: names) == nil)
        #expect(BatchTagEdit.nameError(.genre, original: "Jazz", proposed: "Jazz, Latin", existing: []) != nil)
        #expect(BatchTagEdit.nameError(.genre, original: "Jazz", proposed: "Pop", existing: ["Pop"]) == nil)
        #expect(BatchTagEdit.mergeTarget(original: "Jazz", proposed: "pop", existing: ["Pop"]) == "Pop")
        #expect(!BatchTagEdit.canRename(original: "Aurora", proposed: " Aurora "))
        #expect(!BatchTagEdit.canRename(original: "Aurora", proposed: ""))
        #expect(BatchTagEdit.canRename(original: "Aurora", proposed: "aurora"))
    }

    @Test(.enabled(if: Locale.current.language.languageCode == .english))
    func summaryListsSkippedAndFailedSongs() throws {
        #expect(BatchTagEdit.summary(of: .init(updated: 3)) == nil)
        var outcome = BatchTagEdit.Outcome(updated: 2, skipped: ["memo"])
        let skippedOnly = try #require(BatchTagEdit.summary(of: outcome))
        #expect(skippedOnly.title == "Some Songs Weren’t Changed")
        #expect(skippedOnly.message.contains("2 songs updated."))
        #expect(skippedOnly.message.contains("1 song skipped"))
        outcome.failures = (1...7).map { .init(title: "Song \($0)", reason: "Denied.") }
        let failed = try #require(BatchTagEdit.summary(of: outcome))
        #expect(failed.title == "Some Songs Couldn’t Be Updated")
        #expect(failed.message.contains("“Song 1”: Denied."))
        #expect(!failed.message.contains("Song 6"))
        #expect(failed.message.hasSuffix("and 2 more"))
    }
}

@Suite("Reveal requests", .serialized)
struct RevealTrackerTests {
    @Test func aRequestIsHandledOnceAndExpires() {
        let navigator = Navigator()
        navigator.reveal(7)
        let request = navigator.revealRequest
        #expect(RevealTracker.claim(request, if: { _ in false }) == nil) // can't show it here: still pending
        #expect(RevealTracker.claim(request, if: { _ in true }) == 7)
        #expect(RevealTracker.claim(request, if: { _ in true }) == nil) // handled once

        let saved = RevealTracker.lifetime
        defer { RevealTracker.lifetime = saved }
        RevealTracker.lifetime = .zero
        navigator.reveal(8)
        #expect(RevealTracker.claim(navigator.revealRequest, if: { _ in true }) == nil) // expired
    }
}

@Suite("Navigator")
@MainActor
struct NavigatorTests {
    private let album = Route.album(artist: "Mira Solano", name: "Desert Bloom")

    @Test func aPathInAnotherSectionWaitsForTheSelectionChange() {
        let navigator = Navigator()
        navigator.show(.albums, path: [album])
        #expect(navigator.selection == .albums)
        #expect(navigator.path.isEmpty) // pushed after the split view's own pop, by applyPendingPath()
        navigator.applyPendingPath()
        #expect(navigator.path == [album])
        navigator.path = [] // Back
        navigator.applyPendingPath()
        #expect(navigator.path.isEmpty) // applied once
    }

    @Test func aPathInTheSameSectionIsPushedRightAway() {
        let navigator = Navigator()
        navigator.selection = .albums
        navigator.show(.albums, path: [album])
        #expect(navigator.path == [album])
    }

    @Test func anArtistOrGenreToSelectIsTakenOnceByItsList() {
        let navigator = Navigator()
        navigator.show(.artists, selecting: "Glass Harbor")
        #expect(navigator.selection == .artists)
        #expect(navigator.takeListSelection(for: .genres) == nil)
        #expect(navigator.takeListSelection(for: .artists) == "Glass Harbor")
        #expect(navigator.takeListSelection(for: .artists) == nil)

        navigator.show(.genres, selecting: "Jazz")
        navigator.selection = .songs // the user went elsewhere first
        #expect(navigator.takeListSelection(for: .genres) == nil)
    }

    @Test func choosingAnotherSectionFirstDropsThePendingPath() {
        let navigator = Navigator()
        navigator.show(.albums, path: [album])
        navigator.selection = .artists
        navigator.applyPendingPath()
        #expect(navigator.selection == .artists)
        #expect(navigator.path.isEmpty)
    }
}

@Suite("Library messages")
@MainActor
struct LibraryTextTests {
    @Test func removingAFolderSaysWhereTheSongsGo() {
        let message = LibraryText.removeFolderMessage
        for word in ["library", "playlists", "queues", "loops", "can’t be undone"] {
            #expect(message.contains(word), "mentions \(word)")
        }
        #expect(LibraryText.removeFolderTitle("Music") == "Remove “Music” from your library?")
    }

    @Test func scanStatusCountsOnceTheSongsToReadAreKnown() {
        #expect(LibraryText.scanStatus(nil) == "Scanning Library…")
        #expect(LibraryText.scanStatus(read: 0, of: 0) == "Scanning Library…") // still discovering
        #expect(LibraryText.scanStatus(read: 1204, of: 5000) == "Scanning Library… 1,204 of 5,000 songs")
        #expect(LibraryText.scanStatus(read: 5001, of: 5000) == "Scanning Library… 5,000 of 5,000 songs")
    }

    @Test func sectionCountsSayHowManyASearchShows() {
        #expect(LibraryText.count(shown: 1, total: 25, searching: true, format: Formatting.songCount) == "1 of 25 songs")
        #expect(LibraryText.count(shown: 25, total: 25, searching: true, format: Formatting.songCount) == "25 songs")
        #expect(LibraryText.count(shown: 3, total: 25, searching: false, format: Formatting.songCount) == "25 songs")
        #expect(LibraryText.count(shown: nil, total: 25, searching: true, format: Formatting.songCount) == "25 songs")
    }

    @Test func scanSummaryNamesWhatChanged() {
        #expect(LibraryText.scanSummary(.init(added: 0, changed: false)) == "Library up to date")
        #expect(LibraryText.scanSummary(.init(added: 0, changed: true)) == "Library updated")
        #expect(LibraryText.scanSummary(.init(added: 1, changed: true)) == "Added 1 song")
        #expect(LibraryText.scanSummary(.init(added: 12, changed: true)) == "Added 12 songs")
    }
}

@Suite("Inspector tabs")
@MainActor
struct InspectorTabTests {
    /// The tab is remembered by its raw value (`layout.inspectorTab`), so the names must not change.
    @Test func everyTabRoundTripsThroughItsStoredValue() {
        for tab in InspectorTab.allCases { #expect(InspectorTab(rawValue: tab.rawValue) == tab) }
        #expect(InspectorTab.allCases.map(\.rawValue) == ["nowPlaying", "queue", "lyrics", "loops"])
        #expect(Set(InspectorTab.allCases.map(\.symbol)).count == InspectorTab.allCases.count, "each tab has its own symbol")
    }

    @Test func showNowPlayingShowsTheTabAndTogglesItAway() {
        let navigator = Navigator()
        navigator.isInspectorPresented = false
        navigator.toggleInspector(.nowPlaying)
        #expect(navigator.isInspectorPresented && navigator.inspectorTab == .nowPlaying)
        navigator.toggleInspector(.nowPlaying)
        #expect(!navigator.isInspectorPresented)
        navigator.toggleInspector(.queue)
        navigator.toggleInspector(.nowPlaying) // from another tab: switches, stays shown
        #expect(navigator.isInspectorPresented && navigator.inspectorTab == .nowPlaying)
    }
}

@Suite("Reopening where the user was")
@MainActor
struct ReopenPathTests {
    private let songs = [
        Track(id: 1, url: URL(fileURLWithPath: "/m/Mira Solano/Desert Bloom/01.mp3"),
              metadata: TrackMetadata(title: "Mirage", artist: "Mira Solano", album: "Desert Bloom", duration: 100),
              stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast),
    ]

    @Test func theStoredPathRoundTrips() {
        let routes: [Route] = [.folder(path: "/m/Mira Solano"), .album(artist: "Mira Solano", name: "Desert Bloom"), .album(artist: nil, name: "Loose")]
        #expect(RouteStorage(rawValue: RouteStorage(routes: routes).rawValue)?.routes == routes)
        #expect(RouteStorage(rawValue: "not json")?.routes == [], "a damaged value restores nothing")
    }

    @Test func pagesThatNoLongerResolveAreDroppedWithEverythingAfterThem() {
        let index = LibraryIndex(tracks: songs, roots: [URL(fileURLWithPath: "/m")])
        let album = Route.album(artist: "Mira Solano", name: "Desert Bloom")
        #expect(Navigator.resolved([album], in: index) == [album])
        #expect(Navigator.resolved([.album(artist: "Gone", name: "Gone"), album], in: index).isEmpty)
        #expect(Navigator.resolved([.folder(path: "/m/Mira Solano"), .folder(path: "/m/Gone"), album], in: index) == [.folder(path: "/m/Mira Solano")])
    }
}
