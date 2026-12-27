import Foundation
import Testing
@testable import PlayerCore

/// Builds a synthetic track for index tests.
func makeTrack(
    _ id: Track.ID, _ path: String, title: String? = nil, artist: String? = nil, album: String? = nil,
    albumArtist: String? = nil, genres: [String] = [], track: Int? = nil, disc: Int? = nil, year: Int? = nil,
    duration: TimeInterval = 180, hasArtwork: Bool = false, missing: Bool = false, added: TimeInterval = 0, size: Int64 = 1_000
) -> Track {
    let metadata = TrackMetadata(
        title: title, artist: artist, album: album, albumArtist: albumArtist, genres: genres, trackNumber: track,
        discNumber: disc, year: year, duration: duration, hasArtwork: hasArtwork
    )
    return Track(
        id: id, url: URL(filePath: path), metadata: metadata, stamp: FileStamp(size: size, modifiedAt: .distantPast),
        dateAdded: Date(timeIntervalSince1970: added), dateModified: .distantPast,
        missingSince: missing ? .distantPast : nil
    )
}

@Suite("LibraryIndex")
struct LibraryIndexTests {
    // MARK: Albums and artists

    @Test func compilationWithAlbumArtistIsOneAlbum() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/Mix/01.mp3", title: "Heatwave", artist: "Sunset Club", album: "Summer Mix", albumArtist: "Various Artists", track: 1),
            makeTrack(2, "/M/Mix/02.mp3", title: "Boardwalk", artist: "Neon Coast", album: "Summer Mix", albumArtist: "Various Artists", track: 2),
        ], roots: [])
        #expect(index.albums.count == 1)
        let album = try #require(index.album(Album.ID(artist: "Various Artists", name: "Summer Mix")))
        #expect(album.trackIDs == [1, 2])
        #expect(album.hasMultipleArtists)
        #expect(album.duration == 360)
    }

    @Test func compilationWithoutAlbumArtistSplitsByTrackArtist() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/Mix/01.mp3", artist: "Sunset Club", album: "Mixtape"),
            makeTrack(2, "/M/Mix/02.mp3", artist: "Neon Coast", album: "Mixtape"),
            makeTrack(3, "/M/Mix/03.mp3", artist: "Neon Coast", album: "Mixtape"),
        ], roots: [])
        #expect(index.albums.map(\.id) == [
            Album.ID(artist: "Neon Coast", name: "Mixtape"), Album.ID(artist: "Sunset Club", name: "Mixtape"),
        ])
        #expect(index.album(Album.ID(artist: "Neon Coast", name: "Mixtape"))?.hasMultipleArtists == false)
    }

    @Test func albumTrackOrderArtworkYearAndDiscs() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/b.mp3", artist: "A", album: "X", track: 2, disc: 2, year: 2018, hasArtwork: true),
            makeTrack(2, "/M/a.mp3", artist: "A", album: "X", track: 1, disc: 2, hasArtwork: true),
            makeTrack(3, "/M/c.mp3", artist: "A", album: "X", track: 3, disc: 1),
            makeTrack(4, "/M/z.mp3", artist: "A", album: "X"), // untagged numbers sort first, like Android
            makeTrack(5, "/M/single.mp3", artist: "A"), // no album tag: no album
        ], roots: [])
        let album = try #require(index.albums.first)
        #expect(index.albums.count == 1)
        #expect(album.trackIDs == [4, 3, 2, 1])
        #expect(album.artworkTrackID == 2)
        #expect(album.year == 2018)
        #expect(album.discNumbers == [1, 2])
        #expect(index.artist(named: "A")?.trackCount == 5)
    }

    @Test func albumOnlyArtistAppearsAndPlaysTheirAlbums() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/1.mp3", artist: "Sunset Club", album: "Summer Mix", albumArtist: "Various Artists", track: 1),
            makeTrack(2, "/M/2.mp3", artist: "Neon Coast", album: "Summer Mix", albumArtist: "Various Artists", track: 2),
            makeTrack(3, "/M/3.mp3", artist: "Neon Coast", album: "Night Drive", track: 1),
        ], roots: [])
        #expect(index.artists.map(\.name) == ["Neon Coast", "Sunset Club", "Various Artists"])

        let various = try #require(index.artist(named: "Various Artists"))
        #expect(various.trackCount == 0)
        #expect(various.albumCount == 1)
        #expect(index.playableTrackIDs(for: various) == [1, 2])

        let neon = try #require(index.artist(named: "Neon Coast"))
        #expect(neon.trackIDs == [3, 2]) // by album: "Night Drive" < "Summer Mix"
        #expect(neon.albumIDs == [Album.ID(artist: "Neon Coast", name: "Night Drive")])
        #expect(index.playableTrackIDs(for: neon) == [3, 2])
    }

    /// A song with only an album-artist tag is that artist's song everywhere (deep pass SO-10, SO-16).
    @Test func aSongTaggedOnlyWithAnAlbumArtistIsThatArtistsSong() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/1.mp3", title: "Alone", album: "Solo", albumArtist: "Only Album Artist"),
            makeTrack(2, "/M/2.mp3", title: "Bright", artist: "Beta"),
            makeTrack(3, "/M/3.mp3", title: "Calm"),
        ], roots: [])
        #expect(index.track(1)?.artist == "Only Album Artist")
        let artist = try #require(index.artist(named: "Only Album Artist"))
        #expect(artist.trackIDs == [1], "counted in its Tracks section, not only through the album")
        #expect(artist.albumCount == 1)
        #expect(index.sortedTrackIDs([1, 2, 3], by: .artist) == [3, 2, 1], "sorted by it; no artist first")
        #expect(index.searchTracks(SearchQuery("only album")) == [1])
    }

    @Test func genresAndMissingTracks() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/1.flac", artist: "B", genres: ["Jazz", "Latin"], duration: 100),
            makeTrack(2, "/M/2.flac", artist: "A", genres: ["Jazz"], duration: 50, missing: true),
            makeTrack(3, "/M/3.flac"),
        ], roots: [])
        #expect(index.genres.map(\.name) == ["Jazz", "Latin"])
        let jazz = try #require(index.genre(named: "Jazz"))
        #expect(jazz.trackIDs == [2, 1]) // by artist
        #expect(jazz.duration == 150)
        #expect(index.missingTrackCount == 1)
        #expect(index.track(2)?.isMissing == true)
        #expect(index.track(99) == nil)
    }

    // MARK: Folders

    @Test func folderTreeCountsChainAndPlayAllOrder() throws {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/Music/A/x.mp3", duration: 10, added: 5),
            makeTrack(2, "/Music/A/B/y.mp3", duration: 20, added: 9),
            makeTrack(3, "/Music/z.mp3", duration: 30, added: 1),
            makeTrack(4, "/Music/A/B/w.mp3", duration: 40),
            makeTrack(5, "/Elsewhere/out.mp3"),
        ], roots: [URL(filePath: "/Music")])
        let root = try #require(index.rootFolders.first)
        #expect(index.rootFolders.count == 1)
        #expect(root.path == "/Music")
        #expect(root.isRoot)
        #expect(root.recursiveTrackCount == 4)
        #expect(root.recursiveDuration == 100)
        #expect(root.trackIDs == [3])
        #expect(root.childFolderPaths == ["/Music/A"])
        let a = try #require(index.folder(at: "/Music/A"))
        #expect(a.recursiveTrackCount == 3)
        #expect(a.latestDateAdded == Date(timeIntervalSince1970: 9))
        #expect(index.folder(at: "/Music/A/B")?.trackIDs == [4, 2]) // w before y

        // Sub-folders first, each fully expanded, then the folder's own files.
        #expect(index.allTrackIDs(inFolder: "/Music") == [4, 2, 1, 3])
        #expect(index.allTrackIDs(inFolder: "/Music", order: .reverse) == [2, 4, 1, 3]) // still folders first

        let y = try #require(index.track(2))
        #expect(index.folderChain(for: y).map(\.libraryPath) == ["/Music", "/Music/A", "/Music/A/B"])
        #expect(index.folderChain(for: try #require(index.track(5))).isEmpty)

        #expect(index.trackCount(inFolder: URL(filePath: "/Music/A")) == 3)
        #expect(index.trackCount(inFolder: URL(filePath: "/")) == 4)
        #expect(index.trackCount(inFolder: URL(filePath: "/Nope")) == 0)
    }

    @Test func deepFirstTrackLinksTheWholeFolderChain() throws {
        // Regression: the first track three levels down created B and C without linking them (children []).
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/Music/A/B/C/x.mp3"), makeTrack(2, "/Music/A/B/D/y.mp3"), makeTrack(3, "/Music/E/F/G/H/z.mp3"),
        ], roots: [URL(filePath: "/Music")])
        let root = try #require(index.rootFolders.first)
        #expect(root.childFolderPaths == ["/Music/A", "/Music/E"])
        #expect(index.folder(at: "/Music/A")?.childFolderPaths == ["/Music/A/B"])
        #expect(index.folder(at: "/Music/A/B")?.childFolderPaths == ["/Music/A/B/C", "/Music/A/B/D"])
        #expect(index.folder(at: "/Music/E/F/G")?.childFolderPaths == ["/Music/E/F/G/H"])
        #expect(index.folder(at: "/Music/E/F/G/H")?.trackIDs == [3])
        // Every node is reachable from the root, and the counts agree.
        var reachable = 0
        func walk(_ node: FolderNode) {
            reachable += 1
            index.subfolders(of: node).forEach(walk)
        }
        walk(root)
        #expect(reachable == 9) // Music, A, B, C, D, E, F, G, H
        #expect(root.recursiveTrackCount == 3)
    }

    @Test func nestedRootsCountEachTrackOnce() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/Music/a.mp3"), makeTrack(2, "/Music/Live/b.mp3"),
        ], roots: [URL(filePath: "/Music"), URL(filePath: "/Music/Live")])
        #expect(index.rootFolders.map(\.recursiveTrackCount) == [1, 1])
        #expect(index.trackCount(inFolder: URL(filePath: "/Music")) == 2)
    }

    @Test func folderSearchIsScopedAndFoldersComeFirst() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/Music/Jazz Club/a.mp3", title: "Blue", artist: "Mira"),
            makeTrack(2, "/Music/Rock/b.mp3", title: "Jazzy Night"),
            makeTrack(3, "/Other/c.mp3", title: "Jazz Outside"),
        ], roots: [URL(filePath: "/Music"), URL(filePath: "/Other")])
        let result = index.searchFolder(SearchQuery("jazz"), under: "/Music")
        #expect(result.folders.map(\.path) == ["/Music/Jazz Club"])
        #expect(result.trackIDs == [2])
    }

    // MARK: Search and sort

    @Test func searchFoldsCaseAndDiacritics() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/03 Été Indien.mp3", title: "Été Indien", artist: "Zoë Laurent", album: "Summer Mix"),
            makeTrack(2, "/M/01 Morning Light.mp3", title: "Morning Light", artist: "Aurora Fields", album: "Northern Lights"),
            makeTrack(3, "/M/untitled jam.mp3"),
        ], roots: [])
        #expect(index.searchTracks(SearchQuery("ete")) == [1])
        #expect(index.searchTracks(SearchQuery("ZOE")) == [1])
        #expect(index.searchTracks(SearchQuery("aurora morning")) == [2]) // every word, any field
        #expect(index.searchTracks(SearchQuery("northern")) == [2]) // album
        #expect(index.searchTracks(SearchQuery("jam")) == [3]) // title falls back to the file name
        #expect(index.searchTracks(SearchQuery("mp3")).isEmpty)
        #expect(index.searchTracks(SearchQuery("mp3"), matchingFileNames: true) == [1, 2, 3])
        #expect(index.searchTracks(SearchQuery("  ")) == [1, 2, 3])
        #expect(index.searchTracks(SearchQuery("light"), in: [3, 2]) == [2])
        #expect(index.searchAlbums(SearchQuery("zoe")).map(\.name) == ["Summer Mix"])
        #expect(index.searchArtists(SearchQuery("laurent")).map(\.name) == ["Zoë Laurent"])
        #expect(SearchQuery("été").matches("Summer Été Mix"))
        #expect(!SearchQuery("winter").matches("Summer Mix", nil))
    }

    @Test func naturalCaseInsensitiveSortKeys() {
        let titles = ["Track 10", "Zebra", "track 1", "Écho", "apple", "Track 2", "Track 02b", "100 Years", "9 Lives"]
        let sorted = titles.sorted { SortKey($0) < SortKey($1) }
        #expect(sorted == ["9 Lives", "100 Years", "apple", "Écho", "track 1", "Track 2", "Track 02b", "Track 10", "Zebra"])
        #expect(SortKey("Disc 007") == SortKey("disc 7"))
        #expect(SortKey(nil) < SortKey("a"))
        #expect(SortKey("") == SortKey(nil))
    }

    @Test func songSorting() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/c.mp3", title: "Song 10", artist: "beta", album: "Z", duration: 300, added: 3, size: 5),
            makeTrack(2, "/M/a.mp3", title: "song 9", artist: "Alpha", album: "Y", duration: 100, added: 1, size: 9),
            makeTrack(3, "/M/b.mp3", title: "Ångström", artist: nil, album: nil, duration: 200, added: 2, size: 7),
        ], roots: [])
        let all = index.tracks.map(\.id)
        #expect(index.sortedTrackIDs(all, by: .title) == [3, 2, 1])
        #expect(index.sortedTrackIDs(all, by: .title, order: .reverse) == [1, 2, 3])
        #expect(index.sortedTrackIDs(all, by: .artist) == [3, 2, 1]) // missing artist first
        #expect(index.sortedTrackIDs(all, by: .album) == [3, 2, 1])
        #expect(index.sortedTrackIDs(all, by: .duration) == [2, 3, 1])
        #expect(index.sortedTrackIDs(all, by: .dateAdded, order: .reverse) == [1, 3, 2])
        #expect(index.sortedTrackIDs(all, by: .size) == [1, 3, 2])
        #expect(index.sortedTrackIDs(all, by: .fileName) == [2, 3, 1])
        #expect(index.sortedTrackIDs([1, 99], by: .title) == [1])
        // Permanent reorders keep unknown (hidden) ids, after the sorted ones (Sort Playlist By, parity PL-11).
        #expect(index.sortedTrackIDsKeepingUnknown([98, 1, 99, 3, 98], by: .title) == [3, 1, 98, 99, 98])
        #expect(LibraryIndex(tracks: [], roots: []).sortedTrackIDsKeepingUnknown([5, 4], by: .title) == [5, 4], "an empty index changes nothing")
    }

    @Test func groupSortingBreaksTiesByName() {
        let index = LibraryIndex(tracks: [
            makeTrack(1, "/M/1.mp3", artist: "b", album: "One", genres: ["Pop"]),
            makeTrack(2, "/M/2.mp3", artist: "a", album: "Two", genres: ["Rock"]),
            makeTrack(3, "/M/3.mp3", artist: "c", album: "Two", albumArtist: "a", genres: ["Rock"]),
        ], roots: [])
        #expect(index.sortedAlbums(index.albums, by: .trackCount, order: .reverse).map(\.name) == ["Two", "One"])
        #expect(index.sortedAlbums(index.albums, by: .artist).map(\.artist) == ["a", "b"])
        #expect(index.sortedArtists(index.artists, by: .trackCount, order: .reverse).map(\.name) == ["a", "b", "c"])
        #expect(index.sortedArtists(index.artists, by: .name, order: .reverse).map(\.name) == ["c", "b", "a"])
        #expect(index.sortedGenres(index.genres, by: .trackCount, order: .reverse).map(\.name) == ["Rock", "Pop"])
    }

    @Test func everyBuildHasItsOwnID() {
        #expect(LibraryIndex(tracks: [], roots: []).buildID != LibraryIndex(tracks: [], roots: []).buildID)
        #expect(LibraryIndex.empty.buildID == LibraryIndex.empty.buildID)
    }

    @Test func emptyIndex() {
        #expect(LibraryIndex.empty.tracks.isEmpty)
        #expect(LibraryIndex.empty.missingTrackCount == 0)
        #expect(LibraryIndex.empty.searchTracks(SearchQuery("x")).isEmpty)
    }
}
