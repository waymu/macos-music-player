import Foundation
import Testing
@testable import PlayerCore

@Suite("LibraryIndex on the fixture library", .enabled(if: Fixtures.isAvailable))
struct LibraryIndexIntegrationTests {
    private func makeIndex() async throws -> LibraryIndex {
        let result = try await LibraryScanner().scan(ScanRequest(roots: [Fixtures.root]))
        let tracks = result.added.enumerated().map { offset, file in
            Track(id: Int64(offset + 1), url: file.url, metadata: file.metadata, stamp: file.stamp,
                  dateAdded: .distantPast, dateModified: .distantPast)
        }
        return LibraryIndex(tracks: tracks, roots: [Fixtures.root])
    }

    @Test func derivesAlbumsArtistsGenresAndFolders() async throws {
        let index = try await makeIndex()
        #expect(index.tracks.count == Fixtures.audioFileCount)

        let summer = try #require(index.album(Album.ID(artist: "Various Artists", name: "Summer Mix")))
        #expect(summer.trackCount == 4)
        #expect(summer.hasMultipleArtists)
        #expect(index.tracks(summer.trackIDs).map(\.displayTitle) == ["Heatwave", "Boardwalk", "Été Indien", "Lemonade"])

        let bloom = try #require(index.album(Album.ID(artist: "Mira Solano", name: "Desert Bloom")))
        #expect(bloom.discNumbers == [1, 2])
        #expect(index.tracks(bloom.trackIDs).map(\.displayTitle) == ["Mirage", "Sandglass", "Oasis", "Dune Sea", "Cactus Flower"])
        #expect(bloom.artworkTrackID == bloom.trackIDs.first)

        // No album-artist tag: the track artist is the album artist.
        #expect(index.album(Album.ID(artist: "Night Owls", name: "Midnight Sessions"))?.trackCount == 3)
        // Untagged files have no album; "Various Artists" is an album-only artist.
        #expect(index.albums.count == 6)
        #expect(index.artist(named: "Various Artists")?.trackCount == 0)
        #expect(index.artist(named: "Aurora Fields")?.trackCount == 6) // 5 + "Lemonade" on the compilation
        #expect(index.genre(named: "Latin")?.trackCount == 1)
        #expect(index.genre(named: "Jazz")?.trackCount == 5)

        let root = try #require(index.rootFolders.first)
        #expect(root.recursiveTrackCount == Fixtures.audioFileCount)
        #expect(index.subfolders(of: root).map(\.name) == [
            "Aurora Fields", "Classical", "Compilations", "Glass Harbor", "Mira Solano", "Night Owls", "Unsorted",
        ])
        // Drill-down as in Folders: root → Mira Solano → Desert Bloom → Disc 1 / Disc 2.
        let mira = try #require(index.subfolders(of: root).first { $0.name == "Mira Solano" })
        let bloomFolder = try #require(index.subfolders(of: mira).first)
        #expect(bloomFolder.name == "Desert Bloom")
        #expect(index.subfolders(of: bloomFolder).map(\.name) == ["Disc 1", "Disc 2"])
        #expect(index.allTrackIDs(inFolder: mira.path).count == 5)
        let etude = try #require(index.tracks.first { $0.displayTitle == "Étude No. 1 in C" })
        #expect(index.folderChain(for: etude).map(\.lastPathComponent) == [root.name, "Classical", "Études"])
        #expect(index.searchTracks(SearchQuery("etude")).count == 2)
    }

    /// Exactly as the app builds it: the root as given (`/private/tmp/…`), tracks from the database (paths
    /// normalized by `libraryPath`), then the Folders drill-down by node path.
    @Test func folderDrillDownThroughTheDatabaseLikeTheApp() async throws {
        let root = URL(fileURLWithPath: Fixtures.root.path, isDirectory: true)
        let database = try AppDatabase.inMemory()
        try await database.apply(try await LibraryScanner().scan(ScanRequest(roots: [root])))
        let index = LibraryIndex(tracks: try await database.fetchAllTracks(), roots: [root])
        let top = try #require(index.folder(at: root.libraryPath))
        let mira = try #require(index.subfolders(of: top).first { $0.name == "Mira Solano" })
        let bloom = try #require(index.subfolders(of: mira).first)
        #expect(index.subfolders(of: bloom).map(\.name) == ["Disc 1", "Disc 2"])
        // Every folder holding songs is reachable from the root, and their counts add up.
        var reachableTracks = 0
        func walk(_ node: FolderNode) {
            reachableTracks += node.trackIDs.count
            index.subfolders(of: node).forEach(walk)
        }
        walk(top)
        #expect(reachableTracks == Fixtures.audioFileCount)
    }
}
