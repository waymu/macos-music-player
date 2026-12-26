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
        let etude = try #require(index.tracks.first { $0.displayTitle == "Étude No. 1 in C" })
        #expect(index.folderChain(for: etude).map(\.lastPathComponent) == [root.name, "Classical", "Études"])
        #expect(index.searchTracks(SearchQuery("etude")).count == 2)
    }
}
