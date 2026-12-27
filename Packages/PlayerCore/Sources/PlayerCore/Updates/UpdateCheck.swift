import Foundation

/// A release version, `X.Y.Z` with an optional `-rc.N`, as in the tags `vX.Y.Z[-rc.N]` and `CFBundleShortVersionString`
/// (the update notifier: ~/Developer/smp-team/update-notifier-brief.md). A release candidate is lower than its release.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// `N` of `-rc.N`; `nil` for a release.
    public let releaseCandidate: Int?

    /// Parses "1.2.3", "v1.2.3" or "1.2.3-rc.4"; `nil` for anything else.
    public init?(_ string: String) {
        var text = Substring(string.trimmingCharacters(in: .whitespaces))
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.count == 3, let major = numbers[0], let minor = numbers[1], let patch = numbers[2],
              major >= 0, minor >= 0, patch >= 0 else { return nil }
        var candidate: Int?
        if parts.count == 2 {
            guard parts[1].hasPrefix("rc."), let number = Int(parts[1].dropFirst(3)), number >= 0 else { return nil }
            candidate = number
        }
        (self.major, self.minor, self.patch, releaseCandidate) = (major, minor, patch, candidate)
    }

    public var isPrerelease: Bool { releaseCandidate != nil }

    public var description: String {
        "\(major).\(minor).\(patch)" + (releaseCandidate.map { "-rc.\($0)" } ?? "")
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        switch (lhs.releaseCandidate, rhs.releaseCandidate) {
        case let (left?, right?): return left < right
        case (.some, nil): return true // 1.1.0-rc.2 < 1.1.0
        default: return false
        }
    }
}

/// One GitHub release, as much as the update window needs.
public struct ReleaseInfo: Equatable, Sendable {
    public let version: AppVersion
    public let notes: String
    /// The release's `.dmg`, or its page when it has none.
    public let downloadURL: URL
    public let pageURL: URL
}

/// Why a check failed, worded for the "Couldn't check for updates." message.
public enum UpdateCheckError: Error, Equatable, Sendable {
    case offline
    case rateLimited
    case unexpectedResponse

    public var reason: String {
        switch self {
        case .offline: String(localized: "The Mac seems to be offline, or GitHub couldn’t be reached.")
        case .rateLimited: String(localized: "GitHub is limiting requests right now. Try again later.")
        case .unexpectedResponse: String(localized: "GitHub sent an unexpected response.")
        }
    }
}

/// The GitHub Releases feed: the request and reading its JSON.
public enum UpdateFeed {
    public static let latestURL = URL(string: "https://api.github.com/repos/waymu/macos-music-player/releases/latest")!
    public static let listURL = URL(string: "https://api.github.com/repos/waymu/macos-music-player/releases?per_page=10")!

    /// No auth, no cookies; GitHub requires a User-Agent.
    public static func request(_ url: URL, appVersion: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("SimpleMusicPlayer/\(appVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    /// The error for an HTTP status, or `nil` for success. 403 and 429 are GitHub's rate limits.
    public static func error(forStatus status: Int) -> UpdateCheckError? {
        switch status {
        case 200..<300: nil
        case 403, 429: .rateLimited
        default: .unexpectedResponse
        }
    }

    /// The releases in a `releases/latest` object or a `releases` list; drafts, tags that don't parse and releases with a
    /// page or `.dmg` link that isn't https are left out.
    public static func releases(from data: Data) throws(UpdateCheckError) -> [ReleaseInfo] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let items: [GitHubRelease]
        if let list = try? decoder.decode([GitHubRelease].self, from: data) {
            items = list
        } else if let one = try? decoder.decode(GitHubRelease.self, from: data) {
            items = [one]
        } else {
            throw .unexpectedResponse
        }
        return items.compactMap { item in
            guard item.draft != true, let version = AppVersion(item.tagName), let page = httpsURL(item.htmlUrl) else { return nil }
            var download = page
            if let asset = item.assets?.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
                guard let dmg = httpsURL(asset.browserDownloadUrl) else { return nil }
                download = dmg
            }
            return ReleaseInfo(version: version, notes: item.body ?? "", downloadURL: download, pageURL: page)
        }
    }

    private static func httpsURL(_ string: String) -> URL? {
        guard let url = URL(string: string), url.scheme?.lowercased() == "https", url.host() != nil else { return nil }
        return url
    }

    /// The highest release, release candidates only when asked for.
    public static func latest(in releases: [ReleaseInfo], includingPrereleases: Bool) -> ReleaseInfo? {
        releases.filter { includingPrereleases || !$0.version.isPrerelease }.max { $0.version < $1.version }
    }

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlUrl: String
        let body: String?
        let draft: Bool?
        let assets: [Asset]?

        struct Asset: Decodable {
            let name: String
            let browserDownloadUrl: String
        }
    }
}

/// When to check and when to speak up: pure rules, unit-tested.
public enum UpdatePolicy {
    /// Automatic checks: at most once a day, and a rate limit backs off as long.
    public static let interval: TimeInterval = 24 * 60 * 60
    /// The automatic check waits this long after launch.
    public static let launchDelay: TimeInterval = 10

    public enum Outcome: Equatable, Sendable {
        case updateAvailable(ReleaseInfo)
        case upToDate
        case failed(UpdateCheckError)
    }

    public static func shouldCheckAutomatically(isEnabled: Bool, lastSuccess: Date?, backoffUntil: Date?, now: Date) -> Bool {
        guard isEnabled else { return false }
        if let backoffUntil, now < backoffUntil { return false }
        guard let lastSuccess else { return true }
        return now.timeIntervalSince(lastSuccess) >= interval || now < lastSuccess // a clock set back checks again
    }

    public static func outcome(current: AppVersion, latest: ReleaseInfo?) -> Outcome {
        guard let latest, current < latest.version else { return .upToDate }
        return .updateAvailable(latest)
    }

    /// A manual check always answers; an automatic one only announces an update that wasn't skipped.
    public static func showsWindow(for outcome: Outcome, isManual: Bool, skippedVersion: String?) -> Bool {
        if isManual { return true }
        guard case .updateAvailable(let release) = outcome else { return false }
        return release.version.description != skippedVersion
    }
}
