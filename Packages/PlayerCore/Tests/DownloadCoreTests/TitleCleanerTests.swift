import Foundation
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

@Suite("TitleCleaner")
struct TitleCleanerTests {
    @Test(arguments: [
        // Noise removed
        ("Never Gonna Give You Up (Official Music Video)", "Never Gonna Give You Up"),
        ("Never Gonna Give You Up (Official Video)", "Never Gonna Give You Up"),
        ("Hello [Official Video]", "Hello"),
        ("Hello (Official Audio)", "Hello"),
        ("Hello (Audio)", "Hello"),
        ("Hello (Lyrics)", "Hello"),
        ("Hello (Lyric Video)", "Hello"),
        ("Hello (Official Lyric Video)", "Hello"),
        ("Hello [Lyrics Video]", "Hello"),
        ("Hello (Official Visualizer)", "Hello"),
        ("Hello (Visualizer)", "Hello"),
        ("Hello (Music Video)", "Hello"),
        ("Hello [MV]", "Hello"),
        ("Hello (M/V)", "Hello"),
        ("Hello [HD]", "Hello"),
        ("Hello (HQ)", "Hello"),
        ("Hello (4K)", "Hello"),
        ("Hello (Official HD Video)", "Hello"),
        ("Hello 【Official Music Video】", "Hello"),
        ("Hello (Official Video) (4K Remaster)", "Hello"),
        ("Bohemian Rhapsody (Official Video Remastered)", "Bohemian Rhapsody"),
        ("Hello | Official Music Video", "Hello"),
        ("Hello | Adele Official", "Hello"),
        ("Hello - Official Video", "Hello"),
        ("GANGNAM STYLE(강남스타일) M/V", "GANGNAM STYLE(강남스타일)"),
        ("FANCY MV", "FANCY"),
        ("Hello (Video Oficial)", "Hello"),
        ("  Hello   (Official   Video)  ", "Hello"),
        ("Uptown Funk (Official Video) ft. Bruno Mars", "Uptown Funk ft. Bruno Mars"),
        // Meaningful parts kept
        ("Hello (feat. Someone)", "Hello (feat. Someone)"),
        ("Hello ft. Someone", "Hello ft. Someone"),
        ("Hello (Remix)", "Hello (Remix)"),
        ("Hello (Live)", "Hello (Live)"),
        ("Hello (Live at Wembley)", "Hello (Live at Wembley)"),
        ("Hello (Acoustic)", "Hello (Acoustic)"),
        ("Hello (Remastered 2011)", "Hello (Remastered 2011)"),
        ("Hello - Remastered 2011", "Hello - Remastered 2011"),
        ("Hello (Remastered)", "Hello (Remastered)"),
        ("Hello (Radio Edit)", "Hello (Radio Edit)"),
        ("Hello (Extended Mix)", "Hello (Extended Mix)"),
        ("Hello (Instrumental)", "Hello (Instrumental)"),
        ("Hello (Official)", "Hello (Official)"),
        ("Audio", "Audio"),
        ("Sia - Audio", "Sia - Audio"),
        ("Video Killed the Radio Star", "Video Killed the Radio Star"),
        ("Lyrics", "Lyrics"),
        ("Me at the zoo", "Me at the zoo"),
        ("Café del Mar", "Café del Mar"),
    ])
    func cleans(input: String, expected: String) {
        #expect(TitleCleaner.clean(input) == expected)
    }

    @Test func normalizesToNFC() {
        let decomposed = "Cafe\u{301}"
        #expect(TitleCleaner.clean(decomposed) == "Café")
        #expect(TitleCleaner.clean(decomposed).unicodeScalars.count == 4)
    }

    @Test func onlyNoiseKeepsTheInput() {
        #expect(TitleCleaner.clean("(Official Video)") == "(Official Video)")
    }
}
