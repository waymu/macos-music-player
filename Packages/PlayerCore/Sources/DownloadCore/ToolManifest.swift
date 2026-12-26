import Foundation

/// The command-line tools the downloader installs on first use (brief §0b): yt-dlp and a JavaScript runtime.
public enum DownloaderTool: String, Sendable, Codable, CaseIterable {
    case ytdlp = "yt-dlp"
    case runtime = "js-runtime"

    /// The executable's file name inside its version folder.
    public var binaryName: String {
        switch self {
        case .ytdlp: "yt-dlp_macos"
        case .runtime: PinnedRuntime.current.binaryName
        }
    }
}

/// Where yt-dlp updates come from. Nightly is yt-dlp's own recommendation for regular users (YouTube changes often).
public enum UpdateChannel: String, Sendable, Codable, CaseIterable {
    case nightly, stable

    public var repository: String {
        switch self {
        case .nightly: "yt-dlp/yt-dlp-nightly-builds"
        case .stable: "yt-dlp/yt-dlp"
        }
    }

    /// Redirects to `…/releases/tag/<version>`.
    public var latestReleaseURL: URL {
        URL(string: "https://github.com/\(repository)/releases/latest")! // swiftlint:disable:this force_unwrapping
    }

    public func assetURL(version: String, asset: String) -> URL? {
        URL(string: "https://github.com/\(repository)/releases/download/\(version)/\(asset)")
    }

    /// The release tag in a resolved `…/releases/tag/<tag>` URL.
    public static func version(fromReleaseURL url: URL) -> String? {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "tag"), index + 1 < parts.count else { return nil }
        let tag = parts[index + 1]
        return ToolVersion(tag) != nil ? tag : nil
    }
}

/// The JavaScript runtime yt-dlp uses for YouTube's challenges, pinned by version and SHA-256 (compiled in; it only
/// changes with app releases).
public struct PinnedRuntime: Sendable, Equatable {
    /// yt-dlp's name for it in `--js-runtimes NAME:PATH`.
    public let ytdlpName: String
    public let displayName: String
    public let version: String
    public let binaryName: String
    public let assets: [String: Asset]

    public struct Asset: Sendable, Equatable {
        public let url: URL
        public let sha256: String
        public let size: Int64
        /// The asset is a zip containing ``PinnedRuntime/binaryName`` (else it's the bare executable).
        public let isZip: Bool
    }

    /// The asset for this Mac's architecture.
    public var assetForThisMac: Asset? {
        #if arch(arm64)
        assets["arm64"]
        #else
        assets["x86_64"]
        #endif
    }

    /// QuickJS-NG 0.19.0 (docs/design/youtube-download.md §2: 12/12 videos, ~1.4 MB instead of Deno's ~84 MB).
    public static let quickJS = PinnedRuntime(
        ytdlpName: "quickjs", displayName: "QuickJS-NG", version: "0.19.0", binaryName: "qjs",
        assets: [
            "arm64": Asset(
                url: URL(string: "https://github.com/quickjs-ng/quickjs/releases/download/v0.19.0/qjs-darwin-arm64")!, // swiftlint:disable:this force_unwrapping
                sha256: "7d5cb645b74e3c3f69b5b3b1c0467851d8d6e597c6edff12f60492a5af09e662", size: 1_414_128, isZip: false
            ),
            "x86_64": Asset(
                url: URL(string: "https://github.com/quickjs-ng/quickjs/releases/download/v0.19.0/qjs-darwin-x86_64")!, // swiftlint:disable:this force_unwrapping
                sha256: "e1238931b00aa6957cd47d87708d01004c316be42e35bc973e54b519f75ea0a1", size: 1_236_048, isZip: false
            ),
        ]
    )

    public static let current = quickJS
}

/// A yt-dlp style version (`2026.12.22` or `2026.12.22.232701`), compared numerically part by part.
public struct ToolVersion: Sendable, Comparable, CustomStringConvertible {
    public let parts: [Int]
    public let description: String

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        let pieces = stripped.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }
        guard !pieces.isEmpty, numbers.count == pieces.count else { return nil }
        parts = numbers
        description = stripped
    }

    public static func < (lhs: ToolVersion, rhs: ToolVersion) -> Bool {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let a = index < lhs.parts.count ? lhs.parts[index] : 0
            let b = index < rhs.parts.count ? rhs.parts[index] : 0
            if a != b { return a < b }
        }
        return false
    }

    public static func == (lhs: ToolVersion, rhs: ToolVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }
}

/// A release's `SHA2-256SUMS` file: `<hex>  <file name>` per line (a `*` before the name marks binary mode).
public enum SHA256Sums {
    public static func parse(_ text: String) -> [String: String] {
        var sums: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard fields.count == 2 else { continue }
            let hash = fields[0].lowercased()
            guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { continue }
            var name = fields[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            guard !name.isEmpty, sums[name] == nil else { continue }
            sums[name] = hash
        }
        return sums
    }
}

/// When to look for a yt-dlp update: at most once a day, and only when the feature is used.
public enum UpdatePolicy {
    public static let interval: TimeInterval = 24 * 60 * 60

    public static func isCheckDue(lastCheck: Date?, now: Date = .now) -> Bool {
        guard let lastCheck else { return true }
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now.addingTimeInterval(60)
    }
}
