import Foundation
import PlayerCore

/// How the app was launched. UI tests and demos pass launch arguments, e.g.
/// `-SMPInMemoryDatabase YES -SMPEphemeralDefaults YES -SMPLibraryFolder /private/tmp/SimpleMusicPlayerFixtures`.
struct LaunchEnvironment {
    /// Use a throwaway in-memory database instead of the user's library.
    var usesInMemoryDatabase = false
    /// Use a fresh, empty `UserDefaults` suite instead of the user's settings.
    var usesEphemeralDefaults = false
    /// Use these folders as the library folders (no bookmarks needed; must be readable by the sandbox).
    /// `-SMPLibraryFolder` takes one path or several separated by `:`; a path starting with `SMP_TEMP/` is created
    /// inside the app's temporary folder (writable in the sandbox; used by the download UI tests).
    var libraryFolderOverrides: [URL] = []
    var libraryFolderOverride: URL? {
        get { libraryFolderOverrides.first }
        set { libraryFolderOverrides = newValue.map { [$0] } ?? [] }
    }
    /// `-SMPFakeDownloader <scenario>`: a deterministic, offline download engine (UI tests).
    var fakeDownloader: String?
    /// `-SMPUpdateFeedURL <url>`: a local releases JSON (`file:` or `data:` only) the update check reads instead of GitHub
    /// (tests and demos).
    var updateFeedURL: URL?
    /// Debug only, for UI tests: `-SMPUpdateAutoCheck YES` runs the automatic update check a second after launch even
    /// in a test run and whenever it was last done; `-SMPUpdateCurrentVersion 1.1.0` stands in for the app's version;
    /// `-SMPUpdateDryRun YES` copies Download's link to the pasteboard instead of opening it.
    var forcesAutomaticUpdateCheck = false
    var updateCurrentVersion: String?
    var isUpdateDryRun = false
    /// Files opened at launch as if from Finder's Open With, in this order (`-SMPOpenFiles path:path`; Debug only, for
    /// UI tests: XCUITest can't open several files with the app at once).
    var openFiles: [URL] = []
    /// Named scratch state for persistence tests: a database and a settings suite of their own that survive
    /// relaunches (unlike the in-memory/ephemeral ones) without touching the user's (`-SMPScratchState <name>`).
    var scratchStateName: String?
    /// Start the scratch state over: the first launch of a persistence test (`-SMPResetScratchState YES`).
    var resetsScratchState = false

    /// `true` when hosting unit tests: never touch the user's library or settings then.
    var isHostingUnitTests = false

    /// Automatic update checks are off in test and demo runs (no network, no surprise window), unless forced.
    var allowsAutomaticUpdateChecks: Bool {
        forcesAutomaticUpdateCheck || !(usesEphemeralDefaults || isHostingUnitTests || scratchStateName != nil)
    }
    /// Log main-thread stalls longer than this many milliseconds (``HangWatchdog``); soak and performance runs.
    var hangWatchdogMilliseconds = 0

    static var current: LaunchEnvironment {
        let arguments = UserDefaults.standard
        var environment = LaunchEnvironment()
        environment.isHostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        environment.usesInMemoryDatabase = arguments.bool(forKey: "SMPInMemoryDatabase") || environment.isHostingUnitTests
        environment.usesEphemeralDefaults = arguments.bool(forKey: "SMPEphemeralDefaults") || environment.isHostingUnitTests
        environment.hangWatchdogMilliseconds = arguments.integer(forKey: "SMPHangWatchdog")
        if let paths = arguments.string(forKey: "SMPLibraryFolder"), !paths.isEmpty {
            environment.libraryFolderOverrides = paths.split(separator: ":").map { path in
                guard path.hasPrefix("SMP_TEMP/") else { return URL(fileURLWithPath: String(path), isDirectory: true) }
                let url = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: String(path.dropFirst(9)), directoryHint: .isDirectory)
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                return url
            }
        }
        environment.fakeDownloader = arguments.string(forKey: "SMPFakeDownloader")
        environment.updateFeedURL = Self.updateFeedURL(arguments.string(forKey: "SMPUpdateFeedURL"))
        #if DEBUG
        environment.forcesAutomaticUpdateCheck = arguments.bool(forKey: "SMPUpdateAutoCheck")
        environment.updateCurrentVersion = arguments.string(forKey: "SMPUpdateCurrentVersion")
        environment.isUpdateDryRun = arguments.bool(forKey: "SMPUpdateDryRun")
        // UI tests check tag edits written back to files. Their runner is sandboxed read-only, so the app copies the
        // files into its writable test folder: `-SMPWritableLibrary "<fixture folder>|<relative path>;<relative path>"`.
        if let spec = arguments.string(forKey: "SMPWritableLibrary"), let folder = Self.prepareWritableLibrary(spec) {
            environment.libraryFolderOverride = folder
        }
        if let paths = arguments.string(forKey: "SMPOpenFiles"), !paths.isEmpty {
            environment.openFiles = paths.split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        }
        #endif
        if let name = arguments.string(forKey: "SMPScratchState"), !name.isEmpty, !environment.isHostingUnitTests {
            environment.scratchStateName = name
            environment.resetsScratchState = arguments.bool(forKey: "SMPResetScratchState")
        }
        return environment
    }

    /// `-SMPUpdateFeedURL`: only a local feed (`file:` or `data:`), so a launch argument can't point the check elsewhere.
    static func updateFeedURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), ["file", "data"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    #if DEBUG
    /// The writable test folder (a Debug-only read-write sandbox exception).
    static let writableLibraryFolder = URL(fileURLWithPath: "/private/tmp/SimpleMusicPlayerWritable", isDirectory: true)

    /// Replaces the writable test folder's contents with copies of the listed fixtures; `nil` if that fails.
    private static func prepareWritableLibrary(_ spec: String) -> URL? {
        let parts = spec.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let source = URL(fileURLWithPath: parts[0], isDirectory: true)
        let files = FileManager.default
        do {
            try? files.removeItem(at: writableLibraryFolder)
            try files.createDirectory(at: writableLibraryFolder, withIntermediateDirectories: true)
            for path in parts[1].split(separator: ";") {
                let from = source.appending(path: String(path))
                try files.copyItem(at: from, to: writableLibraryFolder.appending(path: from.lastPathComponent))
            }
            return writableLibraryFolder
        } catch {
            Log.library.error("Couldn't prepare the writable test library: \(error)")
            return nil
        }
    }
    #endif

    /// The scratch database (in the app's Application Support folder), when running with scratch state.
    func scratchDatabaseURL() throws -> URL? {
        guard let scratchStateName else { return nil }
        return try AppDatabase.defaultURL().deletingLastPathComponent()
            .appending(path: "Scratch", directoryHint: .isDirectory)
            .appending(path: "\(scratchStateName).sqlite")
    }

    /// The defaults store for settings and player state.
    func makeDefaults() -> UserDefaults {
        if let scratchStateName {
            let name = "SimpleMusicPlayer.Scratch.\(scratchStateName)"
            if resetsScratchState {
                Self.clearAutosavedLayout()
                UserDefaults.standard.removePersistentDomain(forName: name)
            }
            return UserDefaults(suiteName: name) ?? .standard
        }
        guard usesEphemeralDefaults else { return .standard }
        // Test and demo runs start from the default layout so they are independent of each other.
        Self.clearAutosavedLayout()
        let name = "SimpleMusicPlayer.Ephemeral"
        UserDefaults.standard.removePersistentDomain(forName: name)
        return UserDefaults(suiteName: name) ?? .standard
    }

    /// AppKit autosaves window/split/toolbar geometry in the app's standard domain, shared with real runs.
    private static func clearAutosavedLayout() {
        let standard = UserDefaults.standard
        for key in standard.dictionaryRepresentation().keys
        where key.hasPrefix("NSWindow Frame") || key.hasPrefix("NSSplitView Subview Frames") || key.hasPrefix("NSToolbar Configuration") {
            standard.removeObject(forKey: key)
        }
    }
}
