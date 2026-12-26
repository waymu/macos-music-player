import Foundation
import Testing
@testable import PlayerCore

@Suite("M3U import")
struct M3UTests {
    func track(_ id: Track.ID, _ path: String) -> Track {
        Track(id: id, url: URL(fileURLWithPath: path), metadata: TrackMetadata(duration: 1),
              stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast)
    }

    var library: [Track] {
        [
            track(1, "/Users/me/Music/Rock/Band/Song.mp3"),
            track(2, "/Users/me/Music/Jazz/Band/Song.mp3"),
            track(3, "/Users/me/Music/Études/Étude No. 1.flac"),
            track(4, "/Users/me/MyMusic/Other.mp3"),
        ]
    }

    @Test func entriesSkipCommentsHeadersAndBlankLines() {
        let text = "\u{FEFF}#EXTM3U\n#EXT-VERSION:1\n\n#EXTINF:120,Artist - Title\nRock/Band/Song.mp3\r\n  Jazz/Band/Song.mp3  \n"
        #expect(M3U.entries(from: text) == ["Rock/Band/Song.mp3", "Jazz/Band/Song.mp3"])
        #expect(M3U.entries(from: "a.mp3\nb.mp3") == ["a.mp3", "b.mp3"], "header is optional")
    }

    @Test func matchesAbsoluteRelativeAndFileURLs() {
        let base = URL(fileURLWithPath: "/Users/me/Music", isDirectory: true)
        let match = M3U.match([
            "/Users/me/Music/Rock/Band/Song.mp3",
            "Jazz/Band/Song.mp3",
            "file:///Users/me/Music/%C3%89tudes/%C3%89tude%20No.%201.flac",
        ], relativeTo: base, in: library)
        #expect(match.trackIDs == [1, 2, 3])
        #expect(match.unmatchedCount == 0)
    }

    @Test func suffixMatchingUsesFolderBoundariesAndLongestSuffix() {
        let base = URL(fileURLWithPath: "/Volumes/Old", isDirectory: true)
        let match = M3U.match([
            "D:\\Music\\Jazz\\Band\\Song.mp3",  // Windows path from another computer → Jazz copy
            "/elsewhere/Music/Other.mp3",       // "Music" must not match "MyMusic" … but the file name still matches
            "Missing.mp3",
        ], relativeTo: base, in: library)
        #expect(match.trackIDs == [2, 4])
        #expect(match.unmatchedCount == 1)
    }

    @Test func keepsOrderAndDuplicates() {
        let base = URL(fileURLWithPath: "/Users/me/Music", isDirectory: true)
        let match = M3U.match(["Jazz/Band/Song.mp3", "Rock/Band/Song.mp3", "Jazz/Band/Song.mp3"], relativeTo: base, in: library)
        #expect(match.trackIDs == [2, 1, 2])
    }
}
