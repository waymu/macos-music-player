import Foundation
import Testing
@testable import DownloadCore
@testable import DownloadService
@testable import DownloadMetadata

/// Saved, trimmed `yt-dlp -J` outputs and real stderr samples (Fixtures/).
enum DownloadFixtures {
    static let root: URL = {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures folder missing from the test bundle")
        }
        return url
    }()

    static func info(_ name: String) throws -> VideoInfo {
        try VideoInfo.decode(Data(contentsOf: root.appending(path: "info/\(name).json")))
    }

    static func stderrSamples() throws -> [(name: String, text: String)] {
        let folder = root.appending(path: "stderr")
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted().filter { $0.hasSuffix(".txt") }.map { name in
            (name, try String(contentsOf: folder.appending(path: name), encoding: .utf8))
        }
    }
}

@Suite("MetadataInference")
struct MetadataInferenceTests {
    @Test func youTubeMusicTopicTrack() throws {
        let info = try DownloadFixtures.info("ytmusic-topic-track")
        let tags = MetadataInference.infer(from: info, music: true)
        #expect(tags.title == "Whenever You Need Somebody")
        #expect(tags.artist == "Rick Astley")
        #expect(tags.album == "Whenever You Need Somebody")
        #expect(tags.albumArtist == nil)
        #expect(tags.year == 1988) // release_year, not the 2021 upload date
        #expect(tags.genres.isEmpty) // "Music" category ignored
        #expect(tags.comment == "https://music.youtube.com/watch?v=raBobo3GZYA")
        // YouTube Music's square album art (upscaled), then the video thumbnails.
        #expect(tags.artworkURLs.first?.absoluteString.hasSuffix("=w1200-h1200") == true)
        #expect(tags.artworkURLs.first?.host == "yt3.googleusercontent.com")
        #expect(tags.artworkURLs.dropFirst().first?.absoluteString.contains("maxresdefault") == true)
        #expect(info.bestAACFormat?.formatID == "140")
        #expect(info.duration == 234)
    }

    @Test func officialVideoWithRemasterNoise() throws {
        let tags = MetadataInference.infer(from: try DownloadFixtures.info("official-video-4k-remaster"), music: false)
        #expect(tags.title == "Never Gonna Give You Up")
        #expect(tags.artist == "Rick Astley")
        #expect(tags.album == nil)
        #expect(tags.year == nil) // upload date is never used
        #expect(tags.comment == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    @Test func featuringIsKept() throws {
        let tags = MetadataInference.infer(from: try DownloadFixtures.info("official-video-featuring"), music: false)
        #expect(tags.title == "Uptown Funk ft. Bruno Mars")
        #expect(tags.artist == "Mark Ronson")
    }

    @Test func vevoUpload() throws {
        // Real info with the channel renamed to its old VEVO form (YouTube has since renamed most VEVO channels).
        let info = try DownloadFixtures.info("vevo-upload")
        let tags = MetadataInference.infer(from: info, music: false)
        #expect(tags.title == "Smells Like Teen Spirit")
        #expect(tags.artist == "Nirvana")
        #expect(MetadataInference.cleanedChannel("RickAstleyVEVO") == "Rick Astley")
        #expect(MetadataInference.cleanedChannel("Nirvana - Topic") == "Nirvana")
    }

    @Test func enDashAndVideoRemaster() throws {
        let tags = MetadataInference.infer(from: try DownloadFixtures.info("en-dash-remastered-video"), music: false)
        #expect(tags.title == "Bohemian Rhapsody")
        #expect(tags.artist == "Queen")
    }

    @Test func mvSuffix() throws {
        let tags = MetadataInference.infer(from: try DownloadFixtures.info("mv-suffix"), music: false)
        #expect(tags.title == "GANGNAM STYLE(강남스타일)")
        #expect(tags.artist == "PSY")
    }

    @Test func nonMusicVideo() throws {
        let tags = MetadataInference.infer(from: try DownloadFixtures.info("non-music"), music: false)
        #expect(tags.title == "Me at the zoo")
        #expect(tags.artist == "jawed") // the channel, as a best effort
        #expect(tags.album == nil && tags.year == nil && tags.trackNumber == nil)
    }

    @Test func missingFields() throws {
        let info = try DownloadFixtures.info("missing-fields")
        let tags = MetadataInference.infer(from: info, music: false)
        #expect(tags.title == "Some Upload")
        #expect(tags.artist == nil)
        #expect(tags.artworkURLs.map(\.absoluteString) == [
            "https://i.ytimg.com/vi/abcdefghijk/maxresdefault.jpg", "https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg",
        ])
        #expect(info.bestAACFormat == nil)
        #expect(!info.lacksCompatibleFormat) // no format list at all isn't "incompatible"
    }

    @Test func numbersWhereTextIsExpected() throws {
        let json = #"{"id": 1e20, "title": 42, "channel": 1.5, "duration": 12}"#
        let info = try VideoInfo.decode(Data(json.utf8)) // 1e20 doesn't fit Int64: must not trap
        #expect(info.id == "1e+20")
        #expect(info.title == "42")
        #expect(info.channel == "1.5")
    }

    @Test func albumPlaylist() throws {
        let info = try DownloadFixtures.info("album-playlist-flat")
        #expect(info.isPlaylist)
        let summary = PlaylistSummary(info)
        #expect(summary.isAlbum)
        #expect(summary.album == "Whenever You Need Somebody")
        #expect(summary.albumArtist == "Rick Astley")
        #expect(summary.items.count == 10)
        #expect(summary.items.first?.title == "Never Gonna Give You Up")
        #expect(summary.items.last?.position == 10)
        #expect(summary.artworkURLs.count >= 1) // the largest square playlist thumbnail
    }

    @Test func plainPlaylistsDontPrefillAnAlbumAndListDuplicatesOnce() {
        var info = VideoInfo()
        info.type = "playlist"
        info.id = "PLabcdefghijklmnop"
        info.title = "My Road Trip Mix"
        var first = VideoInfo(); first.id = "aaaaaaaaaa1"; first.title = "One"
        var second = VideoInfo(); second.id = "aaaaaaaaaa2"; second.title = "Two"
        info.entries = [first, second, first]
        let summary = PlaylistSummary(info)
        #expect(!summary.isAlbum)
        #expect(summary.album == nil) // a playlist's name isn't an album name
        #expect(summary.albumArtist == nil)
        #expect(summary.items.map(\.id) == ["aaaaaaaaaa1", "aaaaaaaaaa2"])
        #expect(summary.items.map(\.position) == [1, 2])
    }

    @Test func staleRuntimeNeedsSetUp() {
        let current = ToolStatus(downloaderVersion: "2026.12.22", runtimeName: "QuickJS-NG", runtimeVersion: "0.19.0", sizeBytes: 1)
        #expect(current.isInstalled)
        let stale = ToolStatus(downloaderVersion: "2026.12.22", runtimeName: "QuickJS-NG", runtimeVersion: "0.18.0", sizeBytes: 1, runtimeIsOutdated: true)
        #expect(!stale.isInstalled)
    }

    @Test func structuredArtistWinsOverTitle() {
        var info = VideoInfo()
        info.id = "abcdefghijk"
        info.title = "Somebody Else - Song (Official Video)"
        info.artists = ["Real Artist", "Guest"]
        info.channel = "Unrelated Channel"
        let tags = MetadataInference.infer(from: info, music: false)
        #expect(tags.artist == "Real Artist, Guest")
        // Left side doesn't match the channel and a structured artist exists: no split.
        #expect(tags.title == "Somebody Else - Song")
    }

    @Test func splitWhenLeftSideMatchesChannel() {
        var info = VideoInfo()
        info.title = "Adele - Hello (Official Music Video)"
        info.artist = "Adele"
        info.channel = "AdeleVEVO"
        let tags = MetadataInference.infer(from: info, music: false)
        #expect(tags.title == "Hello")
        #expect(tags.artist == "Adele")
    }

    @Test func releaseDateYearAndInvalidYears() {
        var info = VideoInfo()
        info.title = "x"
        info.releaseDate = "20190517"
        #expect(MetadataInference.infer(from: info, music: false).year == 2019)
        info.releaseYear = 12
        info.releaseDate = nil
        #expect(MetadataInference.infer(from: info, music: false).year == nil)
    }

    @Test func googleArtworkIsUpscaled() throws {
        let url = try #require(URL(string: "https://lh3.googleusercontent.com/abc=w120-h120-l90-rj"))
        #expect(MetadataInference.upscaledGoogleImage(url).absoluteString == "https://lh3.googleusercontent.com/abc=w1200-h1200")
        var info = VideoInfo()
        info.thumbnails = [.init(url: "https://lh3.googleusercontent.com/abc=w60-h60-l90-rj", width: 60, height: 60),
                           .init(url: "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj", width: 544, height: 544),
                           .init(url: "https://i.ytimg.com/vi/x/hq720.jpg", width: 1280, height: 720)]
        #expect(MetadataInference.artworkCandidates(info).first?.absoluteString == "https://lh3.googleusercontent.com/abc=w1200-h1200")
    }

    @Test func quotedTitleSplit() {
        let split = MetadataInference.splitArtistTitle("TWICE \"FANCY\"")
        #expect(split?.artist == "TWICE" && split?.title == "FANCY")
        #expect(MetadataInference.splitArtistTitle("\"Quoted\"") == nil)
    }

    @Test func fuzzyChannelMatch() {
        #expect(MetadataInference.fuzzyMatches("Rick Astley", channel: "RickAstleyVEVO"))
        #expect(MetadataInference.fuzzyMatches("Queen", channel: "Queen Official"))
        #expect(MetadataInference.fuzzyMatches("Beyoncé", channel: "beyonce"))
        #expect(!MetadataInference.fuzzyMatches("Someone", channel: "Another Channel"))
        #expect(!MetadataInference.fuzzyMatches("A", channel: "A"))
    }

    @Test func toleratesUnexpectedTypes() throws {
        let json = #"{"id": 123, "title": ["not", "a", "string"], "duration": "212.5", "release_year": "1999", "artists": "Solo", "thumbnails": [null, {"url": 5}, {"url": "https://x/y.jpg", "width": "640"}], "formats": "nope"}"#
        let info = try VideoInfo.decode(Data(json.utf8))
        #expect(info.id == "123")
        #expect(info.title == nil)
        #expect(info.duration == 212.5)
        #expect(info.releaseYear == 1999)
        #expect(info.artists == ["Solo"])
        #expect(info.thumbnails?.last?.width == 640)
        #expect(info.formats == nil)
    }
}
