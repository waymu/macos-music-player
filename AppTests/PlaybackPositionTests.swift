import Testing
@testable import SimpleMusicPlayer

/// The practice bar's playback slider (docs/design/v2-simple.md §1.4; tests map row 31): what VoiceOver reads, the 5 s
/// steps of the arrow keys and VoiceOver (within the file), and its value moving only by whole points.
@Suite("Playback slider")
struct PlaybackPositionTests {
    @Test func voiceOverReadsThePositionOfTheLength() {
        #expect(PlaybackPosition.spokenPosition(42, of: 130) == "0:42 of 2:10")
        #expect(PlaybackPosition.spokenPosition(0, of: 0) == "0:00 of 0:00")
    }

    @Test func stepsStayWithinTheFile() {
        #expect(PlaybackPosition.stepped(from: 10, by: 5, duration: 100) == 15)
        #expect(PlaybackPosition.stepped(from: 2, by: -5, duration: 100) == 0)
        #expect(PlaybackPosition.stepped(from: 98, by: 5, duration: 100) == 100)
    }

    @Test func itMovesOnlyByWholePoints() {
        // 50 s over 100 pt: half a second a point.
        #expect(PlaybackPosition.sliderValue(10.2, of: 50, width: 100) == 10)
        #expect(PlaybackPosition.sliderValue(10.3, of: 50, width: 100) == 10.5)
        #expect(PlaybackPosition.sliderValue(49.9, of: 50, width: 100) == 50)
        #expect(PlaybackPosition.sliderValue(7.3, of: 50, width: 0) == 7.3, "before it's laid out")
    }
}
