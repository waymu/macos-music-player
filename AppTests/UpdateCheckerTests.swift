import Foundation
import Testing
@testable import SimpleMusicPlayer

/// The update notifier's app side: release notes for the window, and automatic checks never running in test runs.
@Suite("Update notifier")
@MainActor
struct UpdateCheckerTests {
    @Test func releaseNotesHeadingsAndListsBecomeText() {
        let notes = UpdateNotes.attributed("## What's new\n- **Faster** scans\n* [Notes](https://example.com)\n\nPlain line")
        let text = String(notes.characters)
        #expect(text == "What's new\n• Faster scans\n• Notes\n\nPlain line")
        #expect(notes.runs.contains { $0.link == URL(string: "https://example.com") }, "links stay clickable")
    }

    @Test func onlyWebLinksInTheNotesOpen() throws {
        #expect(UpdateNotes.opensLink(try #require(URL(string: "https://github.com/waymu/macos-music-player"))))
        #expect(UpdateNotes.opensLink(try #require(URL(string: "HTTP://example.com"))))
        #expect(!UpdateNotes.opensLink(try #require(URL(string: "file:///Applications"))))
        #expect(!UpdateNotes.opensLink(try #require(URL(string: "x-apple.systempreferences:com.apple.preference.security"))))
    }

    @Test func theFeedLaunchArgumentTakesOnlyLocalURLs() {
        #expect(LaunchEnvironment.updateFeedURL("file:///tmp/feed.json") != nil)
        #expect(LaunchEnvironment.updateFeedURL("data:application/json;base64,e30=") != nil)
        #expect(LaunchEnvironment.updateFeedURL("https://example.com/releases") == nil)
        #expect(LaunchEnvironment.updateFeedURL("http://localhost:8080/feed") == nil)
        #expect(LaunchEnvironment.updateFeedURL(nil) == nil)
    }

    @Test func automaticChecksAreOffInTestAndDemoRuns() {
        var environment = LaunchEnvironment()
        #expect(environment.allowsAutomaticUpdateChecks, "a normal launch checks")
        environment.usesEphemeralDefaults = true
        #expect(!environment.allowsAutomaticUpdateChecks)
        environment.forcesAutomaticUpdateCheck = true
        #expect(environment.allowsAutomaticUpdateChecks, "UI tests can force it")
        var scratch = LaunchEnvironment()
        scratch.scratchStateName = "Test"
        #expect(!scratch.allowsAutomaticUpdateChecks)
        var hosted = LaunchEnvironment()
        hosted.isHostingUnitTests = true
        #expect(!hosted.allowsAutomaticUpdateChecks)
    }

    @Test func settingsAreRememberedAndDefaultToDailyChecksWithoutPrereleases() throws {
        let name = "UpdateCheckerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { UserDefaults.standard.removePersistentDomain(forName: name) }
        let checker = UpdateChecker(environment: LaunchEnvironment(), defaults: defaults)
        #expect(checker.automaticallyChecks)
        #expect(!checker.includesPrereleases)
        #expect(checker.lastCheck == nil)
        checker.automaticallyChecks = false
        checker.includesPrereleases = true
        let reloaded = UpdateChecker(environment: LaunchEnvironment(), defaults: defaults)
        #expect(!reloaded.automaticallyChecks)
        #expect(reloaded.includesPrereleases)
    }
}
