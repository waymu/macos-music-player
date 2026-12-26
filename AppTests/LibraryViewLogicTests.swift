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
        let several = try #require(SongListLogic.playRequest(rows: rows, selected: [3, 1]))
        #expect(several.rows.map(\.id) == [1, 3]) // table order, not selection order
        #expect(several.start == 0)
        #expect(SongListLogic.playRequest(rows: rows, selected: []) == nil)
        #expect(SongListLogic.playRequest(rows: rows, selected: [99]) == nil)
    }

    @Test func draggingASelectedRowDragsTheSelection() {
        let rows = index.tracks.map { SongTableRow(track: $0) }
        #expect(SongListLogic.draggedTrackIDs(row: rows[2], rows: rows, selection: [3, 1]) == [1, 3])
        #expect(SongListLogic.draggedTrackIDs(row: rows[1], rows: rows, selection: [3, 1]) == [2])
        // Playlist rows: the row id is the entry id, the payload carries track ids.
        let entry = SongTableRow(id: 500, track: index.tracks[0], number: 1)
        #expect(SongListLogic.draggedTrackIDs(row: entry, rows: [entry], selection: []) == [1])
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
