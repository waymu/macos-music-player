import Foundation
import Testing
@testable import PlayerCore

/// The update notifier's pure parts: versions, the GitHub feed, and when to check and speak up.
struct UpdateCheckTests {
    // MARK: Versions

    @Test(arguments: [
        ("1.1.0", "1.1.0"), ("v1.1.0", "1.1.0"), ("V2.0.10", "2.0.10"), ("1.1.0-rc.2", "1.1.0-rc.2"), (" v1.0.0 ", "1.0.0"),
    ])
    func versionsParse(text: String, expected: String) {
        #expect(AppVersion(text)?.description == expected)
    }

    @Test(arguments: ["", "1.1", "1.1.0.1", "v1.x.0", "1.1.0-beta.1", "1.1.0-rc", "1.1.0-rc.x", "-1.0.0", "latest", "1.1.0-"])
    func otherTagsDontParse(text: String) {
        #expect(AppVersion(text) == nil)
    }

    @Test func releaseCandidatesSortBeforeTheirRelease() throws {
        let order = ["1.0.0", "1.0.1", "1.1.0-rc.1", "1.1.0-rc.2", "1.1.0-rc.10", "1.1.0", "1.2.0", "2.0.0-rc.1", "2.0.0", "10.0.0"]
        let versions = try order.map { try #require(AppVersion($0)) }
        #expect(versions == versions.shuffled().sorted())
        #expect(try #require(AppVersion("1.1.0-rc.2")) < #require(AppVersion("1.1.0")))
        #expect(try #require(AppVersion("v1.1.0")) == #require(AppVersion("1.1.0")))
    }

    // MARK: The feed

    private static func release(_ tag: String, draft: Bool = false, prerelease: Bool = false, dmg: Bool = true) -> String {
        let asset = dmg ? #"{"name": "Simple-Music-Player-\#(tag.dropFirst()).dmg", "browser_download_url": "https://github.com/waymu/macos-music-player/releases/download/\#(tag)/Simple-Music-Player-\#(tag.dropFirst()).dmg"}, "# : ""
        return """
            {"tag_name": "\(tag)", "html_url": "https://github.com/waymu/macos-music-player/releases/tag/\(tag)",
             "body": "## What's new in \(tag)", "draft": \(draft), "prerelease": \(prerelease),
             "assets": [\(asset){"name": "x.sha256", "browser_download_url": "https://example.com/x.sha256"}]}
            """
    }

    @Test func theLatestReleaseObjectGivesItsDMG() throws {
        let releases = try UpdateFeed.releases(from: Data(Self.release("v1.1.0").utf8))
        let release = try #require(releases.first)
        #expect(release.version.description == "1.1.0")
        #expect(release.downloadURL.absoluteString == "https://github.com/waymu/macos-music-player/releases/download/v1.1.0/Simple-Music-Player-1.1.0.dmg")
        #expect(release.pageURL.absoluteString == "https://github.com/waymu/macos-music-player/releases/tag/v1.1.0")
        #expect(release.notes == "## What's new in v1.1.0")
    }

    @Test func withoutADMGDownloadOpensTheReleasePage() throws {
        let release = try #require(try UpdateFeed.releases(from: Data(Self.release("v1.1.0", dmg: false).utf8)).first)
        #expect(release.downloadURL == release.pageURL)
    }

    @Test func aListSkipsDraftsAndOddTagsAndPicksTheHighest() throws {
        let list = "[" + [Self.release("v1.0.0"), Self.release("v1.2.0", draft: true), Self.release("nightly"),
                          Self.release("v1.1.0-rc.2", prerelease: true), Self.release("v1.0.1")].joined(separator: ",") + "]"
        let releases = try UpdateFeed.releases(from: Data(list.utf8))
        #expect(releases.map(\.version.description) == ["1.0.0", "1.1.0-rc.2", "1.0.1"])
        #expect(UpdateFeed.latest(in: releases, includingPrereleases: false)?.version.description == "1.0.1")
        #expect(UpdateFeed.latest(in: releases, includingPrereleases: true)?.version.description == "1.1.0-rc.2")
        #expect(UpdateFeed.latest(in: [], includingPrereleases: true) == nil)
    }

    @Test func releasesWithLinksThatArentHTTPSAreLeftOut() throws {
        let plainPage = Self.release("v1.2.0").replacingOccurrences(of: "\"https://github.com/waymu/macos-music-player/releases/tag", with: "\"http://github.com/waymu/macos-music-player/releases/tag")
        let fileDMG = Self.release("v1.3.0").replacingOccurrences(of: "https://github.com/waymu/macos-music-player/releases/download", with: "file:///tmp")
        let list = "[" + [plainPage, fileDMG, Self.release("v1.1.0")].joined(separator: ",") + "]"
        #expect(try UpdateFeed.releases(from: Data(list.utf8)).map(\.version.description) == ["1.1.0"])
    }

    @Test(arguments: ["", "not json", #"{"message": "Not Found"}"#, "[1, 2]"])
    func otherResponsesAreUnexpected(body: String) {
        #expect(throws: UpdateCheckError.unexpectedResponse) { try UpdateFeed.releases(from: Data(body.utf8)) }
    }

    @Test func statusCodes() {
        #expect(UpdateFeed.error(forStatus: 200) == nil)
        #expect(UpdateFeed.error(forStatus: 403) == .rateLimited)
        #expect(UpdateFeed.error(forStatus: 429) == .rateLimited)
        #expect(UpdateFeed.error(forStatus: 404) == .unexpectedResponse)
        #expect(UpdateFeed.error(forStatus: 500) == .unexpectedResponse)
    }

    @Test func theRequestIdentifiesTheAppAndAsksForJSON() {
        let request = UpdateFeed.request(UpdateFeed.latestURL, appVersion: "1.1.0")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "SimpleMusicPlayer/1.1.0")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.timeoutInterval == 15)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    /// Opt-in (`SMP_LIVE_UPDATES=1`, network): the real GitHub feed parses and its latest release is at least 1.0.0.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SMP_LIVE_UPDATES"] == "1"))
    func theRealFeedParses() async throws {
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: UpdateFeed.request(UpdateFeed.latestURL, appVersion: "1.0.0"))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        #expect(UpdateFeed.error(forStatus: status) == nil, "HTTP \(status)")
        let latest = try #require(UpdateFeed.latest(in: try UpdateFeed.releases(from: data), includingPrereleases: false))
        print("Latest release on GitHub: \(latest.version), download \(latest.downloadURL)")
        #expect(latest.version >= AppVersion("1.0.0")!)
        #expect(latest.downloadURL.pathExtension == "dmg")
    }

    // MARK: Policy

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func automaticChecksRunOnceADayWhenOn() {
        #expect(UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: nil, backoffUntil: nil, now: now))
        #expect(!UpdatePolicy.shouldCheckAutomatically(isEnabled: false, lastSuccess: nil, backoffUntil: nil, now: now))
        #expect(!UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: now - 3600, backoffUntil: nil, now: now))
        #expect(UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: now - UpdatePolicy.interval, backoffUntil: nil, now: now))
        #expect(UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: now + 3600, backoffUntil: nil, now: now), "clock set back")
    }

    @Test func aRateLimitBacksOff() {
        #expect(!UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: nil, backoffUntil: now + 60, now: now))
        #expect(UpdatePolicy.shouldCheckAutomatically(isEnabled: true, lastSuccess: nil, backoffUntil: now - 1, now: now))
    }

    @Test func outcomes() throws {
        let release = try #require(try UpdateFeed.releases(from: Data(Self.release("v1.1.1").utf8)).first)
        #expect(UpdatePolicy.outcome(current: try #require(AppVersion("1.1.0")), latest: release) == .updateAvailable(release))
        #expect(UpdatePolicy.outcome(current: try #require(AppVersion("1.1.1")), latest: release) == .upToDate)
        #expect(UpdatePolicy.outcome(current: try #require(AppVersion("1.2.0")), latest: release) == .upToDate)
        #expect(UpdatePolicy.outcome(current: try #require(AppVersion("1.1.1-rc.1")), latest: release) == .updateAvailable(release))
        #expect(UpdatePolicy.outcome(current: try #require(AppVersion("1.1.0")), latest: nil) == .upToDate)
    }

    @Test func automaticChecksStayQuietUnlessThereIsANewUnskippedVersion() throws {
        let release = try #require(try UpdateFeed.releases(from: Data(Self.release("v1.1.1").utf8)).first)
        let available = UpdatePolicy.Outcome.updateAvailable(release)
        #expect(UpdatePolicy.showsWindow(for: available, isManual: false, skippedVersion: nil))
        #expect(!UpdatePolicy.showsWindow(for: available, isManual: false, skippedVersion: "1.1.1"))
        #expect(UpdatePolicy.showsWindow(for: available, isManual: false, skippedVersion: "1.1.0"), "a newer version than the skipped one")
        #expect(!UpdatePolicy.showsWindow(for: .upToDate, isManual: false, skippedVersion: nil))
        #expect(!UpdatePolicy.showsWindow(for: .failed(.offline), isManual: false, skippedVersion: nil))
        // Manual checks always answer, even for a skipped version.
        #expect(UpdatePolicy.showsWindow(for: available, isManual: true, skippedVersion: "1.1.1"))
        #expect(UpdatePolicy.showsWindow(for: .upToDate, isManual: true, skippedVersion: nil))
        #expect(UpdatePolicy.showsWindow(for: .failed(.rateLimited), isManual: true, skippedVersion: nil))
    }
}
