import Foundation
import Testing
@testable import PlayerCore

@Suite("LibraryIndex performance")
struct LibraryIndexPerformanceTests {
    /// 50k tracks: 500 artists × 10 albums × 10 tracks, some non-ASCII, in a folder tree.
    static func syntheticTracks(count: Int = 50_000) -> [Track] {
        (0..<count).map { n in
            let artist = n / 100, album = n / 10, number = n % 10 + 1
            let artistName = artist.isMultiple(of: 7) ? "Zoë Ensemble \(artist)" : "Artist \(artist)"
            return makeTrack(
                Int64(n + 1), "/Music/\(artistName)/Album \(album)/\(number) Song \(n).mp3",
                title: n.isMultiple(of: 5) ? "Été \(n)" : "Song \(n)", artist: artistName, album: "Album \(album)",
                genres: [["Rock", "Jazz", "Pop"][n % 3]], track: number, duration: Double(120 + n % 300),
                hasArtwork: true, added: Double(n)
            )
        }
    }

    @Test func buildSearchAndSort50kTracks() {
        let tracks = Self.syntheticTracks()
        let clock = ContinuousClock()
        var index = LibraryIndex.empty
        let build = clock.measure { index = LibraryIndex(tracks: tracks, roots: [URL(filePath: "/Music")]) }
        #expect(index.albums.count == 5_000)
        #expect(index.artists.count == 500)
        #expect(index.rootFolders.first?.recursiveTrackCount == 50_000)

        var hits: [Track.ID] = []
        let search = clock.measure { hits = index.searchTracks(SearchQuery("ete 12")) }
        #expect(!hits.isEmpty)

        let ids = index.tracks.map(\.id)
        var sorted: [Track.ID] = []
        let sort = clock.measure { sorted = index.sortedTrackIDs(ids, by: .title) }
        #expect(sorted.count == 50_000)

        // Generous bounds for unoptimized debug builds on a shared machine; not on CI runners (3-core shared VMs: a
        // 3.4 s build was seen there), where only the results above are checked.
        if !TestEnvironment.isCI {
            #expect(build < .seconds(3), "build took \(build)")
            #expect(search < .milliseconds(250), "search took \(search)")
            #expect(sort < .seconds(1), "sort took \(sort)")
        }
        print("LibraryIndex 50k: build \(build), search \(search), title sort \(sort)")
    }
}
