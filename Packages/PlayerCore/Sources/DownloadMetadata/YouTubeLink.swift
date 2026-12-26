import Foundation

/// A validated YouTube or YouTube Music link: the video and/or playlist it points to, without tracking parameters.
///
/// Accepted: `youtube.com`, `www.`/`m.`/`music.youtube.com`, `youtube-nocookie.com` and `youtu.be`, with
/// `/watch?v=`, `/shorts/`, `/live/`, `/embed/`, `/v/`, `/playlist?list=` and YouTube Music album pages
/// (`/browse/MPREb…`). The scheme may be missing. Mixes (`RD…`), Liked (`LL`) and Watch Later (`WL`) aren't treated
/// as playlists: they're personal or endless, so such a link means its single video.
public struct YouTubeLink: Sendable, Hashable, Codable {
    /// The 11-character video id, if the link names a video.
    public let videoID: String?
    /// The playlist or album id, if the link names one.
    public let playlistID: String?
    /// A YouTube Music album page id (`MPREb…`); downloaded as a playlist.
    public let albumBrowseID: String?
    /// Whether the link was a YouTube Music link.
    public let isMusic: Bool

    /// Parses `text` (surrounding whitespace and angle brackets are ignored). `nil` if it isn't a supported link.
    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<"), text.hasSuffix(">") { text = String(text.dropFirst().dropLast()) }
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }
        if !text.lowercased().hasPrefix("http://"), !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        guard let components = URLComponents(string: text), let rawHost = components.host?.lowercased() else { return nil }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let query = Dictionary(
            (components.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let path = components.path.split(separator: "/").map(String.init)
        var video: String?
        var list = query["list"].flatMap(Self.validPlaylistID)
        var album: String?

        switch host {
        case "youtu.be":
            video = path.first
        case "youtube.com", "m.youtube.com", "music.youtube.com", "youtube-nocookie.com":
            switch path.first {
            case "watch": video = query["v"]
            case "shorts", "live", "embed", "v": video = path.count > 1 ? path[1] : nil
            case "playlist": guard list != nil else { return nil }
            case "browse":
                guard host == "music.youtube.com", path.count > 1, path[1].hasPrefix("MPREb"), Self.isIDText(path[1]) else { return nil }
                album = path[1]
                list = nil
            default: return nil
            }
        default:
            return nil
        }
        if let candidate = video {
            guard Self.isVideoID(candidate) else { return nil }
        }
        guard video != nil || list != nil || album != nil else { return nil }
        videoID = video
        playlistID = list
        albumBrowseID = album
        isMusic = host == "music.youtube.com"
    }

    /// Whether the link names a playlist or album without a specific video (download all by default).
    public var isPlaylistOnly: Bool { videoID == nil }

    /// The link for the single video, in canonical form (also stored in the song's comment).
    public var videoURL: URL? {
        guard let videoID else { return nil }
        return URL(string: "https://\(isMusic ? "music" : "www").youtube.com/watch?v=\(videoID)")
    }

    /// The link for the whole playlist or album, if there is one.
    public var playlistURL: URL? {
        if let albumBrowseID { return URL(string: "https://music.youtube.com/browse/\(albumBrowseID)") }
        guard let playlistID else { return nil }
        return URL(string: "https://\(isMusic ? "music" : "www").youtube.com/playlist?list=\(playlistID)")
    }

    /// The canonical form of the whole link (video if present, else the playlist).
    public var canonicalURL: URL? { videoURL ?? playlistURL }

    /// The canonical link for a video id, as stored in the comment of downloaded songs.
    public static func sourceURL(videoID: String, music: Bool) -> String {
        "https://\(music ? "music" : "www").youtube.com/watch?v=\(videoID)"
    }

    /// The video id in a song comment written by ``sourceURL(videoID:music:)`` (for duplicate detection).
    public static func videoID(inComment comment: String?) -> String? {
        guard let comment else { return nil }
        for line in comment.split(whereSeparator: \.isNewline) {
            if let link = YouTubeLink(String(line)), let id = link.videoID { return id }
        }
        return nil
    }

    static func isVideoID(_ text: String) -> Bool {
        text.count == 11 && isIDText(text)
    }

    static func isIDText(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
    }

    /// Playlist ids that name a real, shareable list.
    static func validPlaylistID(_ id: String) -> String? {
        guard id.count >= 10, isIDText(id) else { return nil }
        if id.hasPrefix("RD") || id == "LL" || id == "WL" || id.hasPrefix("UL") { return nil }
        return id
    }
}
