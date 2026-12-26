import Foundation

/// How the app was launched. UI tests and demos pass launch arguments, e.g.
/// `-SMPInMemoryDatabase YES -SMPEphemeralDefaults YES -SMPLibraryFolder /private/tmp/SimpleMusicPlayerFixtures`.
struct LaunchEnvironment {
    /// Use a throwaway in-memory database instead of the user's library.
    var usesInMemoryDatabase = false
    /// Use a fresh, empty `UserDefaults` suite instead of the user's settings.
    var usesEphemeralDefaults = false
    /// Use this folder as the only library folder (no bookmark needed; must be readable by the sandbox).
    var libraryFolderOverride: URL?

    /// `true` when hosting unit tests: never touch the user's library or settings then.
    var isHostingUnitTests = false

    static var current: LaunchEnvironment {
        let arguments = UserDefaults.standard
        var environment = LaunchEnvironment()
        environment.isHostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        environment.usesInMemoryDatabase = arguments.bool(forKey: "SMPInMemoryDatabase") || environment.isHostingUnitTests
        environment.usesEphemeralDefaults = arguments.bool(forKey: "SMPEphemeralDefaults") || environment.isHostingUnitTests
        if let path = arguments.string(forKey: "SMPLibraryFolder"), !path.isEmpty {
            environment.libraryFolderOverride = URL(fileURLWithPath: path, isDirectory: true)
        }
        return environment
    }

    /// The defaults store for settings and player state.
    func makeDefaults() -> UserDefaults {
        guard usesEphemeralDefaults else { return .standard }
        // AppKit autosaves window/split/toolbar geometry in the app's standard domain, shared with real runs.
        // Test and demo runs start from the default layout so they are independent of each other.
        let standard = UserDefaults.standard
        for key in standard.dictionaryRepresentation().keys
        where key.hasPrefix("NSWindow Frame") || key.hasPrefix("NSSplitView Subview Frames") || key.hasPrefix("NSToolbar Configuration") {
            standard.removeObject(forKey: key)
        }
        let name = "SimpleMusicPlayer.Ephemeral"
        UserDefaults.standard.removePersistentDomain(forName: name)
        return UserDefaults(suiteName: name) ?? .standard
    }
}
