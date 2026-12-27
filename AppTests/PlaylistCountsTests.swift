import Foundation
import PlayerCore
import Testing
@testable import SimpleMusicPlayer

/// A playlist's header counts only the songs it shows, and says how many it hides (OUR-FIL-13).
@Suite("Playlist counts")
struct PlaylistCountsTests {
    private func track(_ id: Track.ID, duration: TimeInterval) -> Track {
        Track(id: id, url: URL(fileURLWithPath: "/m/\(id).mp3"), metadata: TrackMetadata(title: "\(id)", duration: duration),
              stamp: FileStamp(size: 1, modifiedAt: .distantPast), dateAdded: .distantPast, dateModified: .distantPast)
    }

    @Test func hiddenSongsAreCountedApart() {
        let library: [Track.ID: Track] = [1: track(1, duration: 60), 2: track(2, duration: 120)] // song 3 is hidden (not in the library index)
        let entries = [PlaylistEntry(id: 10, trackID: 1), PlaylistEntry(id: 11, trackID: 3), PlaylistEntry(id: 12, trackID: 2)]
        let counts = PlaylistCounts(entries: entries, tracksByID: library)
        #expect(counts.visible == 2)
        #expect(counts.hidden == 1)
        #expect(counts.duration == 180)
        #expect(counts.summary == "\(Formatting.songsSummary(count: 2, duration: 180)) · 1 hidden")
    }

    @Test func nothingHiddenSaysNothing() {
        let counts = PlaylistCounts(entries: [PlaylistEntry(id: 1, trackID: 1)], tracksByID: [1: track(1, duration: 30)])
        #expect(counts.summary == Formatting.songsSummary(count: 1, duration: 30))
    }
}
