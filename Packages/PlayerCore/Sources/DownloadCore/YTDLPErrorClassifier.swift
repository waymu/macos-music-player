import Foundation

/// Maps a failed yt-dlp run (exit status + stderr) to a ``DownloadError/Kind``. Driven by real stderr samples
/// (`Tests/DownloadCoreTests/Fixtures/stderr`). yt-dlp runs with `LANG=en_US.UTF-8`, so messages are English.
public enum YTDLPErrorClassifier {
    /// Ordered rules: the first whose pattern appears in the error text wins.
    static let rules: [(DownloadError.Kind, [String])] = [
        (.botCheck, ["confirm you’re not a bot", "confirm you're not a bot", "confirm that you're not a bot", "captcha"]),
        (.privateVideo, ["private video", "this video is private"]),
        (.regionBlocked, [
            "not available in your country", "not made this video available in your country", "blocked it in your country",
            "geo restriction", "geo-restricted", "not available from your location",
        ]),
        (.drmProtected, ["drm protected", "is drm-protected", "this video is drm"]),
        (.signInRequired, [
            "sign in to confirm your age", "age-restricted", "inappropriate for some users", "members-only", "join this channel",
            "available to this channel's members", "available to this channel’s members", "requires payment",
            "this video requires payment", "use --cookies", "sign in to view", "login required",
        ]),
        (.liveOrUpcoming, [
            "live event will begin", "premieres in", "premiere will begin", "is not currently live", "this live event",
            "live stream recording is not available", "is a live stream", "is_upcoming", "upcoming live",
        ]),
        (.rateLimited, [
            "http error 429", "too many requests", "http error 403", "403: forbidden", "has been rate-limited",
            "content isn't available, try again later", "content isn’t available, try again later",
        ]),
        (.diskFull, ["no space left on device", "[errno 28]", "disk quota exceeded"]),
        (.jsRuntimeProblem, [
            "no supported javascript runtime", "javascript runtime could not", "challenge solver script",
        ]),
        (.downloaderOutdated, [
            "unable to extract", "nsig extraction failed", "signature extraction failed", "challenge solving failed",
            "signature solving failed", "failed to decrypt", "unable to decode n",
            // An old yt-dlp that doesn't know an option the app passes (e.g. --js-runtimes before 2025.11).
            "no such option",
        ]),
        (.unavailable, [
            "video unavailable", "this video has been removed", "account associated with this video has been terminated",
            "no longer available", "isn't available anymore", "isn’t available anymore", "removed by the uploader",
            "does not exist", "this video is unavailable", "incomplete youtube id", "has been removed for violating",
        ]),
        (.noCompatibleFormat, ["requested format is not available", "no video formats found"]),
        (.unsupportedLink, ["unsupported url", "is not a valid url"]),
        (.network, [
            "unable to download webpage", "unable to download api page", "failed to resolve", "nodename nor servname",
            "name or service not known", "temporary failure in name resolution", "connection refused", "connection reset",
            "network is unreachable", "timed out", "[errno 8]", "[errno 60]", "[errno 61]", "urlopen error", "remote end closed",
            "ssl:", "certificate verify failed", "internet connection appears to be offline", "transporterror",
            "unable to connect", "connection aborted",
        ]),
        // yt-dlp appends this to any unexpected error (also network ones above), so it only decides last.
        (.downloaderOutdated, ["please report this issue", "confirm you are on the latest version"]),
    ]

    /// Classifies a failed run. `stderr` may be the whole output or its tail.
    public static func classify(stderr: String, exitStatus: Int32?) -> DownloadError.Kind {
        let errorText = errorLines(stderr).joined(separator: "\n").lowercased()
        let all = stderr.lowercased()
        // Errors decide; warnings only matter for the runtime (a missing runtime surfaces as "format not available").
        if let kind = match(errorText) {
            if kind == .noCompatibleFormat, runtimeWarning(all) { return .jsRuntimeProblem }
            return kind
        }
        if runtimeWarning(all) { return .jsRuntimeProblem }
        if let kind = match(all), kind != .downloaderOutdated, kind != .jsRuntimeProblem { return kind }
        return .unknown
    }

    /// A ``DownloadError`` with the standard text, or yt-dlp's own cleaned sentence as the title for ``Kind/unknown``.
    public static func error(stderr: String, exitStatus: Int32?, details: DownloadError.Details) -> DownloadError {
        let kind = classify(stderr: stderr, exitStatus: exitStatus)
        var error = DownloadError(kind, details: details)
        if kind == .unknown, let sentence = headline(stderr) { error.customTitle = sentence }
        return error
    }

    /// yt-dlp's last `ERROR:` message without the prefix, extractor tag, video id and bug-report boilerplate.
    public static func headline(_ stderr: String) -> String? {
        guard var line = errorLines(stderr).last else { return nil }
        line = line.replacingOccurrences(of: "ERROR:", with: "").trimmingCharacters(in: .whitespaces)
        if let usage = line.range(of: ": error: ") { line = String(line[usage.upperBound...]) }
        if line.hasPrefix("["), let close = line.firstIndex(of: "]") { line = String(line[line.index(after: close)...]).trimmingCharacters(in: .whitespaces) }
        if let colon = line.firstIndex(of: ":"), line.distance(from: line.startIndex, to: colon) <= 20,
           !line[..<colon].contains(" ") {
            line = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        for marker in ["; please report this issue", ". please report this issue", "; see  https://", "; see https://", "Confirm you are on the latest version"] {
            if let range = line.range(of: marker, options: .caseInsensitive) { line = String(line[..<range.lowerBound]) }
        }
        line = line.trimmingCharacters(in: CharacterSet(charactersIn: " .;"))
        guard !line.isEmpty else { return nil }
        if line.count > 120 { line = String(line.prefix(117)) + "…" }
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// `ERROR: …` lines, and command-line usage errors (`yt-dlp_macos: error: no such option: …`).
    static func errorLines(_ stderr: String) -> [String] {
        stderr.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("ERROR:") || $0.contains(": error: ") }
    }

    private static func match(_ text: String) -> DownloadError.Kind? {
        guard !text.isEmpty else { return nil }
        for (kind, patterns) in rules where patterns.contains(where: { text.contains($0) }) {
            return kind
        }
        return nil
    }

    private static func runtimeWarning(_ text: String) -> Bool {
        text.contains("no supported javascript runtime") || text.contains("[jsc") && (text.contains("error") || text.contains("failed"))
    }
}
