import Foundation
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

@Suite("YouTubeHosts (the service's own checks)")
struct YouTubeHostsTests {
    @Test func pages() {
        #expect(YouTubeHosts.isPage("https://www.youtube.com/watch?v=dQw4w9WgXcQ"))
        #expect(YouTubeHosts.isPage("https://music.youtube.com/browse/MPREb_dcYZhAh5urI"))
        #expect(YouTubeHosts.isPage("https://youtu.be/dQw4w9WgXcQ"))
        #expect(!YouTubeHosts.isPage("http://www.youtube.com/watch?v=dQw4w9WgXcQ")) // https only
        #expect(!YouTubeHosts.isPage("https://youtube.com.evil.com/watch?v=dQw4w9WgXcQ"))
        #expect(!YouTubeHosts.isPage("file:///etc/passwd"))
        #expect(!YouTubeHosts.isPage("--exec=rm"))
    }

    @Test func infoMustBeYouTubeWithYouTubeStreams() throws {
        func json(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }
        let good = try json(["webpage_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "formats": [
            ["url": "https://rr3---sn-abc.googlevideo.com/videoplayback?x=1"],
            ["manifest_url": "https://manifest.googlevideo.com/api/manifest/hls_variant/x"],
            ["url": "https://i.ytimg.com/sb/dQw4w9WgXcQ/storyboard3_L0/default.jpg"],
        ]])
        #expect(YouTubeHosts.isYouTubeInfo(good))
        let otherPage = try json(["webpage_url": "https://example.com/video", "formats": [[String: Any]]()])
        #expect(!YouTubeHosts.isYouTubeInfo(otherPage))
        let otherStream = try json(["webpage_url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "formats": [["url": "https://example.com/a.m4a"]]])
        #expect(!YouTubeHosts.isYouTubeInfo(otherStream))
        #expect(!YouTubeHosts.isYouTubeInfo(Data("not json".utf8)))
        // The saved real fixture passes too.
        let real = try Data(contentsOf: DownloadFixtures.root.appending(path: "info/ytmusic-topic-track.json"))
        #expect(YouTubeHosts.isYouTubeInfo(real))
    }
}
