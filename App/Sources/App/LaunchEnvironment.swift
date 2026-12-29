import Foundation
import PlayerCore

/// How the app was launched. UI tests pass launch arguments (Debug only, except the update feed), e.g.
/// `-SMPEphemeralDefaults YES -SMPTestFolder /private/tmp/ABLoopPlayerFixtures`.
struct LaunchEnvironment {
    /// A throwaway state store and settings (`-SMPEphemeralDefaults YES`): nothing is read from or written to the
    /// user's state.
    var usesEphemeralState = false
    /// State of its own that survives relaunches, apart from the user's (`-SMPScratchState <name>`), started over by
    /// `-SMPResetScratchState YES`.
    var scratchStateName: String?
    var resetsScratchState = false
    /// `-SMPTestFolder <path>`: the folder is copied into the app's container and opened as if the user had chosen
    /// it (the UI-test runner can't write fixtures).
    var testFolder: URL?
    /// `-SMPPlayOnLaunch <file name>`: plays that file of the opened folder once it's listed (scripts/soak.sh).
    var playOnLaunch: String?
    /// `-SMPUpdateFeedURL <url>`: a local releases JSON (`file:` or `data:` only) instead of GitHub.
    var updateFeedURL: URL?
    /// Runs the automatic update check a second after launch even in a test run (the update notifier's app tests).
    var forcesAutomaticUpdateCheck = false
    /// Log main-thread stalls longer than this many milliseconds (``HangWatchdog``); soak, performance and gate runs.
    var hangWatchdogMilliseconds = 0
    /// `true` when hosting unit tests: never touch the user's state then.
    var isHostingUnitTests = false

    /// Automatic update checks are off in test runs (no network, no surprise window), unless forced.
    var allowsAutomaticUpdateChecks: Bool {
        forcesAutomaticUpdateCheck || !(usesEphemeralState || isHostingUnitTests || scratchStateName != nil)
    }

    static var current: LaunchEnvironment {
        let arguments = UserDefaults.standard
        var environment = LaunchEnvironment()
        environment.isHostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        environment.updateFeedURL = Self.updateFeedURL(arguments.string(forKey: "SMPUpdateFeedURL"))
        // A diagnostic, not a test hook: Release has it too, so the gate measures stalls on what ships. Only from the
        // launch arguments, never a stored default, so it can't stay on (its pings would keep an idle app awake).
        let launchArguments = arguments.volatileDomain(forName: UserDefaults.argumentDomain)
        environment.hangWatchdogMilliseconds = (launchArguments["SMPHangWatchdog"] as? String).flatMap { Int($0) } ?? 0
        #if DEBUG
        environment.usesEphemeralState = arguments.bool(forKey: "SMPEphemeralDefaults") || environment.isHostingUnitTests
        if let name = arguments.string(forKey: "SMPScratchState"), !name.isEmpty, !environment.isHostingUnitTests {
            environment.scratchStateName = name
            environment.resetsScratchState = arguments.bool(forKey: "SMPResetScratchState")
        }
        if let path = arguments.string(forKey: "SMPTestFolder"), !path.isEmpty {
            environment.testFolder = Self.copyTestFolder(URL(fileURLWithPath: path, isDirectory: true))
        }
        environment.playOnLaunch = arguments.string(forKey: "SMPPlayOnLaunch")
        #else
        environment.usesEphemeralState = environment.isHostingUnitTests
        #endif
        return environment
    }

    /// `-SMPUpdateFeedURL`: only a local feed (`file:` or `data:`), so a launch argument can't point the check elsewhere.
    static func updateFeedURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), ["file", "data"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    /// The state store's file: the user's, a scratch one, or none (in memory).
    func stateFileURL() -> URL? {
        if usesEphemeralState { return nil }
        guard let defaultURL = try? StateStore.defaultFileURL() else { return nil }
        guard let scratchStateName else { return defaultURL }
        let url = defaultURL.deletingLastPathComponent().appending(path: "Scratch", directoryHint: .isDirectory)
            .appending(path: "\(scratchStateName).json")
        if resetsScratchState { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Where the sidebar folders' reads are saved (§6): `Caches/<bundle id>/Listings` for the user's state; for a scratch
    /// state a folder of its own, so its relaunches find them and resetting it clears them; none for throwaway state.
    func listingsDirectory() -> URL? {
        if usesEphemeralState { return nil }
        let caches = URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? Log.subsystem, directoryHint: .isDirectory)
        guard let scratchStateName else { return caches.appending(path: "Listings", directoryHint: .isDirectory) }
        let url = caches.appending(path: "Scratch Listings", directoryHint: .isDirectory).appending(path: scratchStateName, directoryHint: .isDirectory)
        if resetsScratchState { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// 2.0's state file, carried over when 2.1 has none yet (§6): only for the user's own state.
    func earlierStateFileURL() -> URL? {
        usesEphemeralState || scratchStateName != nil ? nil : try? StateStore.defaultFileURL(named: "State.json")
    }

    /// The settings store (the update notifier's): throwaway in test runs.
    func makeDefaults() -> UserDefaults {
        let name: String
        if let scratchStateName {
            name = "ABLoopPlayer.Scratch.\(scratchStateName)"
            if resetsScratchState { UserDefaults.standard.removePersistentDomain(forName: name) }
        } else if usesEphemeralState {
            name = "ABLoopPlayer.Ephemeral"
            UserDefaults.standard.removePersistentDomain(forName: name)
        } else {
            return .standard
        }
        if resetsScratchState || usesEphemeralState { Self.clearAutosavedLayout() }
        return UserDefaults(suiteName: name) ?? .standard
    }

    /// AppKit autosaves window geometry in the app's standard domain, shared with real runs.
    private static func clearAutosavedLayout() {
        let standard = UserDefaults.standard
        for key in standard.dictionaryRepresentation().keys where key.hasPrefix("NSWindow Frame") {
            standard.removeObject(forKey: key)
        }
    }

    #if DEBUG
    /// A fresh copy of `folder` in the app's temporary folder (writable in the sandbox), or `nil` if that fails. Its
    /// parent ends in `.noindex`, so Spotlight leaves the copies alone (a copy of the Documents-like fixture is ~1M files).
    private static func copyTestFolder(_ folder: URL) -> URL? {
        let copy = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appending(path: "TestFolder-\(UUID().uuidString).noindex", directoryHint: .isDirectory)
            .appending(path: folder.lastPathComponent, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: folder, to: copy)
            return copy
        } catch {
            Log.folders.error("Couldn't copy the test folder: \(error, privacy: .public)")
            return nil
        }
    }
    #endif
}
