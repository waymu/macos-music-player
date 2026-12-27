import Foundation

/// Tags inferred from yt-dlp info (docs/design/youtube-download.md, brief §4). Fields are best effort; empty means
/// "leave blank", nothing is invented.
public struct InferredTags: Sendable, Equatable, Codable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var genres: [String] = []
    /// The canonical source link (`https://music.youtube.com/watch?v=…` or `https://www.youtube.com/watch?v=…`).
    public var comment: String?
    /// Artwork candidates, best first.
    public var artworkURLs: [URL] = []

    public init(title: String? = nil, artist: String? = nil, album: String? = nil, albumArtist: String? = nil, year: Int? = nil,
                trackNumber: Int? = nil, discNumber: Int? = nil, genres: [String] = [], comment: String? = nil, artworkURLs: [URL] = []) {
        self.title = title; self.artist = artist; self.album = album; self.albumArtist = albumArtist; self.year = year
        self.trackNumber = trackNumber; self.discNumber = discNumber; self.genres = genres; self.comment = comment
        self.artworkURLs = artworkURLs
    }
}

public enum MetadataInference {
    /// Infers tags for a single video. `music` says whether the user's link was a YouTube Music link (for the comment).
    public static func infer(from info: VideoInfo, music: Bool) -> InferredTags {
        var tags = InferredTags()
        let channel = cleanedChannel(info.channel ?? info.uploader)
        let structuredArtist = joined(info.artists) ?? TextNormalizer.normalize(info.artist)
            ?? joined(info.creators) ?? TextNormalizer.normalize(info.creator)

        var parsed: (artist: String, title: String)?
        let track = TextNormalizer.normalize(info.track)
        if track == nil, let rawTitle = info.title {
            let cleaned = TitleCleaner.clean(rawTitle)
            if let split = splitArtistTitle(cleaned),
               structuredArtist == nil || fuzzyMatches(split.artist, channel: info.channel ?? info.uploader) {
                parsed = split
            }
            tags.title = parsed?.title ?? TextNormalizer.normalize(cleaned)
        } else {
            tags.title = track
        }
        tags.artist = structuredArtist ?? parsed?.artist ?? channel
        tags.album = TextNormalizer.normalize(info.album)
        tags.albumArtist = joined(info.albumArtists) ?? TextNormalizer.normalize(info.albumArtist)
        tags.year = validYear(info.releaseYear) ?? info.releaseDate.flatMap { validYear(Int($0.prefix(4))) }
        tags.trackNumber = info.trackNumber.flatMap { $0 > 0 ? $0 : nil }
        tags.discNumber = info.discNumber.flatMap { $0 > 0 ? $0 : nil }
        tags.genres = (info.genres ?? []).compactMap(TextNormalizer.normalize)
        if let id = info.id, YouTubeLink.isVideoID(id) {
            tags.comment = YouTubeLink.sourceURL(videoID: id, music: music)
        }
        tags.artworkURLs = artworkCandidates(info)
        return tags
    }

    /// Splits "Artist - Title" on the first " - ", " – " or " — ", or `Artist "Title"` (quoted title). Both sides non-empty.
    public static func splitArtistTitle(_ text: String) -> (artist: String, title: String)? {
        let dashes = [" - ", " – ", " — "].compactMap { text.range(of: $0) }
        if let first = dashes.min(by: { $0.lowerBound < $1.lowerBound }) {
            let artist = TextNormalizer.normalize(String(text[..<first.lowerBound]))
            let title = TextNormalizer.normalize(String(text[first.upperBound...]))
            if let artist, let title { return (artist, title) }
            return nil
        }
        let quotes: [(Character, Character)] = [("\"", "\""), ("“", "”"), ("‘", "’"), ("「", "」"), ("『", "』")]
        for (open, close) in quotes {
            guard text.last == close, let start = text.dropLast().firstIndex(of: open), start != text.startIndex else { continue }
            let artist = TextNormalizer.normalize(String(text[..<start]))
            let title = TextNormalizer.normalize(String(text[text.index(after: start)..<text.index(before: text.endIndex)]))
            if let artist, let title, !title.contains(open) { return (artist, title) }
        }
        return nil
    }

    /// The channel name as an artist: " - Topic" and a trailing "VEVO" removed ("RickAstleyVEVO" → "Rick Astley").
    public static func cleanedChannel(_ channel: String?) -> String? {
        guard var name = TextNormalizer.normalize(channel) else { return nil }
        if name.hasSuffix(" - Topic") { name = String(name.dropLast(8)) }
        if name.count > 4, name.uppercased().hasSuffix("VEVO") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces)
            if !name.contains(" ") { name = splitCamelCase(name) }
        }
        return TextNormalizer.normalize(name)
    }

    /// Whether the left side of "Artist - Title" names the channel's artist (ignoring case, accents, spacing, VEVO,
    /// " - Topic" and "Official").
    public static func fuzzyMatches(_ artist: String, channel: String?) -> Bool {
        guard let channel else { return false }
        func key(_ text: String) -> String {
            var key = TextNormalizer.key(text)
            for noise in ["vevo", "topic", "official", "music", "channel"] where key.hasSuffix(noise) && key.count > noise.count {
                key = String(key.dropLast(noise.count))
            }
            return key
        }
        let a = key(artist), c = key(channel)
        guard a.count >= 2, c.count >= 2 else { return false }
        return a == c || (min(a.count, c.count) >= 4 && (a.contains(c) || c.contains(a)))
    }

    /// Artwork candidates: the largest square thumbnail (YouTube Music album art, upscaled to 1200 px where the URL
    /// allows), then `maxresdefault`, then `hqdefault`.
    public static func artworkCandidates(_ info: VideoInfo) -> [URL] {
        var result: [URL] = []
        let thumbnails = info.thumbnails ?? []
        let squares = thumbnails.filter { t in
            guard let w = t.width, let h = t.height, w > 0 else { return false }
            return abs(w - h) <= 1
        }
        if let best = squares.max(by: { ($0.width ?? 0) < ($1.width ?? 0) }), let url = best.url.flatMap(URL.init(string:)) {
            result.append(upscaledGoogleImage(url))
        }
        if let id = info.id, YouTubeLink.isVideoID(id) {
            for name in ["maxresdefault", "hqdefault"] {
                let listed = thumbnails.compactMap(\.url).filter { $0.contains("/\(name).") }
                let preferred = listed.first { $0.hasSuffix(".jpg") } ?? listed.first ?? "https://i.ytimg.com/vi/\(id)/\(name).jpg"
                if let url = URL(string: preferred) { result.append(url) }
            }
        }
        if let fallback = info.thumbnail.flatMap(URL.init(string:)) { result.append(fallback) }
        var seen = Set<URL>()
        return result.filter { seen.insert($0).inserted }
    }

    /// `lh3.googleusercontent.com/…=w120-h120-l90-rj` → `…=w1200-h1200` (best effort).
    static func upscaledGoogleImage(_ url: URL) -> URL {
        guard url.host?.hasSuffix("googleusercontent.com") == true else { return url }
        let text = url.absoluteString
        guard let range = text.range(of: #"=w\d+-h\d+[^/]*$"#, options: .regularExpression) else { return url }
        return URL(string: text.replacingCharacters(in: range, with: "=w1200-h1200")) ?? url
    }

    private static func joined(_ names: [String]?) -> String? {
        let parts = (names ?? []).compactMap(TextNormalizer.normalize)
        var seen = Set<String>()
        let unique = parts.filter { seen.insert($0.lowercased()).inserted }
        return unique.isEmpty ? nil : unique.joined(separator: ", ")
    }

    private static func validYear(_ year: Int?) -> Int? {
        guard let year, (1000...9999).contains(year) else { return nil }
        return year
    }

    private static func splitCamelCase(_ text: String) -> String {
        var result = ""
        var previous: Character?
        for character in text {
            if let previous, character.isUppercase, previous.isLowercase { result.append(" ") }
            result.append(character)
            previous = character
        }
        return result
    }
}

/// Album-level fields and items of a playlist or album link (`yt-dlp -J --flat-playlist`).
public struct PlaylistSummary: Sendable, Equatable {
    public struct Item: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String?
        public var duration: Double?
        /// 1-based position (used as the track number for albums).
        public var position: Int
    }

    public var title: String?
    /// The album name: the title without YouTube Music's "Album - " prefix.
    public var album: String?
    public var albumArtist: String?
    public var artworkURLs: [URL]
    public var items: [Item]
    /// Whether this is a YouTube Music album (`OLAK5uy_…` list or "Album - " title): positions are track numbers.
    public var isAlbum: Bool

    public init(_ info: VideoInfo) {
        let title = TextNormalizer.normalize(info.title)
        self.title = title
        let albumPrefixes = ["Album - ", "Album – ", "EP - ", "Single - "]
        let prefix = albumPrefixes.first { title?.hasPrefix($0) == true }
        let isAlbum = prefix != nil || info.id?.hasPrefix("OLAK5uy_") == true
        self.isAlbum = isAlbum
        if let prefix, let title {
            album = TextNormalizer.normalize(String(title.dropFirst(prefix.count)))
        } else {
            // A playlist's name isn't an album name; each song keeps the album YouTube reports for it.
            album = isAlbum ? title : nil
        }
        let channels = (info.entries ?? []).compactMap { MetadataInference.cleanedChannel($0.channel ?? $0.uploader) }
        let common = channels.first.flatMap { first in channels.allSatisfy { $0 == first } ? first : nil }
        albumArtist = isAlbum ? (common ?? MetadataInference.cleanedChannel(info.channel ?? info.uploader)) : nil
        artworkURLs = MetadataInference.artworkCandidates(VideoInfo.playlistArtwork(info))
        // A video can appear twice in a user playlist: list (and download) it once, at its first position.
        var seen = Set<String>()
        items = (info.entries ?? []).enumerated().compactMap { offset, entry in
            guard let id = entry.id, YouTubeLink.isVideoID(id), seen.insert(id).inserted else { return nil }
            return Item(id: id, title: TextNormalizer.normalize(entry.title), duration: entry.duration, position: offset + 1)
        }
    }
}

extension VideoInfo {
    /// A copy with only the thumbnails, so ``MetadataInference/artworkCandidates(_:)`` picks the playlist's square art
    /// (and doesn't construct video thumbnail links from the playlist id).
    static func playlistArtwork(_ info: VideoInfo) -> VideoInfo {
        var copy = VideoInfo()
        copy.thumbnails = info.thumbnails
        copy.thumbnail = info.thumbnail
        return copy
    }
}
