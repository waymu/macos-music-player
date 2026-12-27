import Foundation
import Testing
@testable import PlayerCore

@Suite("Formatting")
struct FormattingTests {
    @Test(arguments: [
        (0.0, "0:00"), (5, "0:05"), (59.9, "0:59"), (65, "1:05"), (600, "10:00"), (3_661, "1:01:01"),
        (360_000, "100:00:00"), (-3, "0:00"), (.infinity, "0:00"), (.nan, "0:00"), (-.infinity, "0:00"),
    ] as [(TimeInterval, String)])
    func durations(seconds: TimeInterval, text: String) {
        #expect(Formatting.duration(seconds) == text)
    }

    @Test func artistPlaceholderAndSubtitles() {
        #expect(Formatting.artistName(nil) == "Unknown Artist")
        #expect(Formatting.artistName("") == "Unknown Artist")
        #expect(Formatting.artistName("Mira") == "Mira")
        #expect(Formatting.subtitle("a", nil, "", "b") == "a · b")
    }

    /// Exact strings depend on the locale; checked for English.
    @Test(.enabled(if: Locale.current.language.languageCode == .english))
    func englishCountsAndTotals() {
        #expect(Formatting.songCount(1) == "1 song")
        #expect(Formatting.songCount(5_234) == "5,234 songs")
        #expect(Formatting.albumCount(2) == "2 albums")
        #expect(Formatting.artistCount(1) == "1 artist")
        #expect(Formatting.genreCount(38) == "38 genres")
        #expect(Formatting.totalDuration(4_320) == "1 hr, 12 min")
        #expect(Formatting.totalDuration(2_700) == "45 min")
        #expect(Formatting.totalDuration(30) == "30 sec")
        #expect(Formatting.songsSummary(count: 38, duration: 8_040) == "38 songs · 2 hr, 14 min")
        #expect(Formatting.songsSummary(count: 0, duration: 0) == "0 songs")
        #expect(Formatting.queueSummary(count: 38, duration: 8_040, isEdited: true) == "38 songs · 2 hr, 14 min · Edited")
        #expect(Formatting.queueSummary(count: 2, duration: 0, isEdited: false) == "2 songs")
        #expect(Formatting.fileSize(4_200_000) == "4.2 MB")
    }

    @Test func absurdDurationsDontTrap() {
        #expect(!Formatting.duration(1e300).isEmpty)
        #expect(!Formatting.duration(.greatestFiniteMagnitude).isEmpty)
        #expect(!Formatting.totalDuration(1e300).isEmpty)
        #expect(!Formatting.songsSummary(count: 1, duration: .greatestFiniteMagnitude).isEmpty)
    }
}
