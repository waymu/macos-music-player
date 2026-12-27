import Foundation
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

@Suite("YouTubeLink")
struct YouTubeLinkTests {
    @Test(arguments: [
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
        ("https://youtube.com/watch?v=dQw4w9WgXcQ&t=42s", "dQw4w9WgXcQ", false),
        ("https://m.youtube.com/watch?v=dQw4w9WgXcQ&feature=share", "dQw4w9WgXcQ", false),
        ("https://music.youtube.com/watch?v=raBobo3GZYA&si=abc123", "raBobo3GZYA", true),
        ("https://youtu.be/dQw4w9WgXcQ?si=EXAMPLE_tracking", "dQw4w9WgXcQ", false),
        ("youtu.be/dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
        ("www.youtube.com/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
        ("https://www.youtube.com/shorts/abcdefghijk", "abcdefghijk", false),
        ("https://www.youtube.com/live/abcdefghijk?feature=shared", "abcdefghijk", false),
        ("https://www.youtube.com/embed/dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
        ("https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
        ("  <https://www.youtube.com/watch?v=dQw4w9WgXcQ>\n", "dQw4w9WgXcQ", false),
        ("HTTPS://WWW.YOUTUBE.COM/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ", false),
    ])
    func videoLinks(text: String, id: String, music: Bool) throws {
        let link = try #require(YouTubeLink(text))
        #expect(link.videoID == id)
        #expect(link.isMusic == music)
        #expect(link.playlistID == nil)
        #expect(link.videoURL?.absoluteString == "https://\(music ? "music" : "www").youtube.com/watch?v=\(id)")
    }

    @Test func stripsTrackingParameters() throws {
        let link = try #require(YouTubeLink("https://youtu.be/dQw4w9WgXcQ?si=XYZ&feature=shared&pp=abc"))
        #expect(link.canonicalURL?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    @Test func videoInPlaylist() throws {
        let link = try #require(YouTubeLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI&index=3"))
        #expect(link.videoID == "dQw4w9WgXcQ")
        #expect(link.playlistID == "PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI")
        #expect(!link.isPlaylistOnly)
        #expect(link.playlistURL?.absoluteString == "https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI")
    }

    @Test func playlistAndAlbumLinks() throws {
        let playlist = try #require(YouTubeLink("https://www.youtube.com/playlist?list=PLFgquLnL59alCl_2TQvOiD5Vgm1hCaGSI"))
        #expect(playlist.isPlaylistOnly)
        let album = try #require(YouTubeLink("https://music.youtube.com/playlist?list=OLAK5uy_nmDUsWOMoEcz0SsVqUwir0oxu-k1oUyXE&si=x"))
        #expect(album.isMusic && album.isPlaylistOnly)
        #expect(album.playlistURL?.absoluteString == "https://music.youtube.com/playlist?list=OLAK5uy_nmDUsWOMoEcz0SsVqUwir0oxu-k1oUyXE")
        let browse = try #require(YouTubeLink("https://music.youtube.com/browse/MPREb_dcYZhAh5urI"))
        #expect(browse.albumBrowseID == "MPREb_dcYZhAh5urI")
        #expect(browse.playlistURL?.absoluteString == "https://music.youtube.com/browse/MPREb_dcYZhAh5urI")
    }

    @Test func mixesAndPersonalListsMeanTheVideo() throws {
        let mix = try #require(YouTubeLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=RDdQw4w9WgXcQ&start_radio=1"))
        #expect(mix.playlistID == nil)
        #expect(YouTubeLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=WL")?.playlistID == nil)
        #expect(YouTubeLink("https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=LL")?.playlistID == nil)
        #expect(YouTubeLink("https://www.youtube.com/playlist?list=WL") == nil)
    }

    @Test(arguments: [
        "", "hello", "https://vimeo.com/123", "https://www.youtube.com/", "https://www.youtube.com/@channel",
        "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch?v=dQw4w9WgXcQ!",
        "https://evil.com/watch?v=dQw4w9WgXcQ", "https://youtube.com.evil.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/feed/subscriptions", "ftp://youtube.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ extra", "https://music.youtube.com/browse/UCabc",
    ])
    func rejects(text: String) {
        #expect(YouTubeLink(text) == nil)
    }

    @Test func videoIDInComment() {
        #expect(YouTubeLink.videoID(inComment: "https://music.youtube.com/watch?v=raBobo3GZYA") == "raBobo3GZYA")
        #expect(YouTubeLink.videoID(inComment: "My notes\nhttps://www.youtube.com/watch?v=dQw4w9WgXcQ") == "dQw4w9WgXcQ")
        #expect(YouTubeLink.videoID(inComment: "no link here") == nil)
        #expect(YouTubeLink.videoID(inComment: nil) == nil)
    }
}
