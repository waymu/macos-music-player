import Foundation

/// The hosts the downloader service accepts (defense in depth: the app validates links with `YouTubeLink`, and the
/// service re-checks every link and every stream URL in the info it's handed before running yt-dlp on it).
public enum YouTubeHosts {
    static let pageHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "youtu.be", "www.youtube-nocookie.com", "youtube-nocookie.com"]

    /// An https YouTube or YouTube Music page.
    public static func isPage(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return pageHosts.contains(host)
    }

    /// A stream or manifest URL YouTube serves media from.
    public static func isMedia(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme == "https", let host = url.host?.lowercased() else { return false }
        // googlevideo: audio/video streams and HLS manifests; ytimg: storyboard "formats" (thumbnail sheets).
        return host.hasSuffix(".googlevideo.com") || host.hasSuffix(".ytimg.com") || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    /// Whether yt-dlp info (`-J` JSON) describes a YouTube video whose streams all come from YouTube.
    public static func isYouTubeInfo(_ json: Data) -> Bool {
        guard let info = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let page = info["webpage_url"] as? String, isPage(page) else { return false }
        let formats = info["formats"] as? [[String: Any]] ?? []
        return formats.allSatisfy { format in
            ["url", "manifest_url", "fragment_base_url"].allSatisfy { key in (format[key] as? String).map(isMedia) ?? true }
        }
    }
}
