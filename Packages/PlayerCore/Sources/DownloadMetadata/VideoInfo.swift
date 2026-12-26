import Foundation

/// The subset of yt-dlp's `-J` JSON the app uses. Every field is optional and tolerant of unexpected types,
/// so a changed or partial info dictionary never fails to decode as a whole.
public struct VideoInfo: Sendable, Equatable, Decodable {
    /// `video`, `playlist`, `url` (flat playlist entry) …
    public var type: String?
    public var id: String?
    public var title: String?
    public var track: String?
    public var artists: [String]?
    public var artist: String?
    public var creators: [String]?
    public var creator: String?
    public var album: String?
    public var albumArtists: [String]?
    public var albumArtist: String?
    public var releaseYear: Int?
    /// `YYYYMMDD`.
    public var releaseDate: String?
    public var uploadDate: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var genres: [String]?
    public var channel: String?
    public var uploader: String?
    public var duration: Double?
    public var thumbnail: String?
    public var thumbnails: [Thumbnail]?
    public var webpageURL: String?
    public var url: String?
    public var extractorKey: String?
    /// `not_live`, `is_live`, `is_upcoming`, `was_live`, `post_live`.
    public var liveStatus: String?
    public var formats: [Format]?
    /// Playlist entries (flat: id, title, duration, url).
    public var entries: [VideoInfo]?
    public var playlistCount: Int?

    public struct Thumbnail: Sendable, Equatable, Decodable {
        public var url: String?
        public var width: Int?
        public var height: Int?
        public var preference: Int?
        public var id: String?

        public init(url: String?, width: Int? = nil, height: Int? = nil, preference: Int? = nil, id: String? = nil) {
            self.url = url; self.width = width; self.height = height; self.preference = preference; self.id = id
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            url = c.string("url"); width = c.int("width"); height = c.int("height")
            preference = c.int("preference"); id = c.string("id")
        }
    }

    public struct Format: Sendable, Equatable, Decodable {
        public var formatID: String?
        public var ext: String?
        public var acodec: String?
        public var vcodec: String?
        public var abr: Double?
        public var filesize: Int64?
        public var filesizeApprox: Int64?
        public var formatNote: String?

        public init(formatID: String?, ext: String?, acodec: String?, vcodec: String?, abr: Double? = nil,
                    filesize: Int64? = nil, filesizeApprox: Int64? = nil, formatNote: String? = nil) {
            self.formatID = formatID; self.ext = ext; self.acodec = acodec; self.vcodec = vcodec; self.abr = abr
            self.filesize = filesize; self.filesizeApprox = filesizeApprox; self.formatNote = formatNote
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: AnyKey.self)
            formatID = c.string("format_id"); ext = c.string("ext"); acodec = c.string("acodec"); vcodec = c.string("vcodec")
            abr = c.double("abr"); filesize = c.int64("filesize"); filesizeApprox = c.int64("filesize_approx")
            formatNote = c.string("format_note")
        }

        /// An audio-only AAC stream in an MP4 container (what the app downloads; no transcoding).
        public var isAACAudioOnly: Bool {
            let audio = acodec.map { $0 != "none" } ?? false
            let videoless = vcodec == nil || vcodec == "none"
            return audio && videoless && (ext == "m4a" || acodec?.hasPrefix("mp4a") == true)
        }
    }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        type = c.string("_type"); id = c.string("id"); title = c.string("title"); track = c.string("track")
        artists = c.strings("artists"); artist = c.string("artist"); creators = c.strings("creators"); creator = c.string("creator")
        album = c.string("album"); albumArtists = c.strings("album_artists"); albumArtist = c.string("album_artist")
        releaseYear = c.int("release_year"); releaseDate = c.string("release_date"); uploadDate = c.string("upload_date")
        trackNumber = c.int("track_number"); discNumber = c.int("disc_number"); genres = c.strings("genres")
        channel = c.string("channel"); uploader = c.string("uploader"); duration = c.double("duration")
        thumbnail = c.string("thumbnail"); thumbnails = c.array("thumbnails", of: Thumbnail.self)
        webpageURL = c.string("webpage_url"); url = c.string("url"); extractorKey = c.string("extractor_key")
        liveStatus = c.string("live_status"); formats = c.array("formats", of: Format.self)
        entries = c.array("entries", of: VideoInfo.self); playlistCount = c.int("playlist_count")
    }

    /// Decodes yt-dlp's JSON output.
    public static func decode(_ data: Data) throws -> VideoInfo {
        try JSONDecoder().decode(VideoInfo.self, from: data)
    }

    public var isPlaylist: Bool { type == "playlist" || entries != nil }

    /// The audio format the download will pick: the best AAC audio-only stream (the original over a `-drc` variant).
    public var bestAACFormat: Format? {
        (formats ?? []).filter(\.isAACAudioOnly).max { a, b in
            let aDRC = a.formatID?.hasSuffix("-drc") == true, bDRC = b.formatID?.hasSuffix("-drc") == true
            if aDRC != bDRC { return aDRC }
            return (a.abr ?? 0) < (b.abr ?? 0)
        }
    }

    /// `true` if the info lists formats but none is AAC audio (nothing the app can save without transcoding).
    public var lacksCompatibleFormat: Bool {
        guard let formats, !formats.isEmpty else { return false }
        return bestAACFormat == nil
    }

    public var isLiveOrUpcoming: Bool {
        liveStatus == "is_live" || liveStatus == "is_upcoming" || liveStatus == "post_live"
    }
}

/// Lenient accessors: wrong types and nulls read as `nil` instead of failing the whole decode.
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension KeyedDecodingContainer where Key == AnyKey {
    func string(_ key: String) -> String? {
        let k = AnyKey(stringValue: key)
        if let value = try? decodeIfPresent(String.self, forKey: k) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: k) { return value.rounded() == value ? String(Int64(value)) : String(value) }
        return nil
    }

    func double(_ key: String) -> Double? {
        let k = AnyKey(stringValue: key)
        if let value = try? decodeIfPresent(Double.self, forKey: k) { return value.isFinite ? value : nil }
        if let text = try? decodeIfPresent(String.self, forKey: k) { return Double(text) }
        return nil
    }

    func int(_ key: String) -> Int? {
        guard let value = double(key), value.isFinite, abs(value) < 1e15 else { return nil }
        return Int(value)
    }

    func int64(_ key: String) -> Int64? {
        int(key).map(Int64.init)
    }

    func strings(_ key: String) -> [String]? {
        let k = AnyKey(stringValue: key)
        if let values = try? decodeIfPresent([String?].self, forKey: k) { return values.compactMap(\.self) }
        if let single = string(key) { return [single] }
        return nil
    }

    func array<T: Decodable>(_ key: String, of type: T.Type) -> [T]? {
        guard let values = try? decodeIfPresent([Lenient<T>].self, forKey: AnyKey(stringValue: key)) else { return nil }
        return values.compactMap(\.value)
    }
}

/// Decodes an element or `nil` (so one malformed array element doesn't drop the array).
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: any Decoder) throws {
        value = try? T(from: decoder)
    }
}
