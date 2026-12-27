import AppKit
import Observation
import os
import PlayerCore

/// The app's models, created once at launch.
@MainActor
@Observable
final class AppModel {
    let environment: LaunchEnvironment
    /// The update notifier's settings (a throwaway suite in test runs).
    let defaults: UserDefaults
    @ObservationIgnored let store: StateStore
    let player: PlayerController
    let browser: FolderBrowser
    let updates: UpdateChecker
    @ObservationIgnored let waveforms: WaveformStore
    /// The practice bar's waveform (one window, one bar): its zoom and selected loop, for the menus too.
    @ObservationIgnored let waveform: LoopWaveformController
    /// Set when the app starts quitting: nothing is saved over the state written then.
    var isQuitting = false

    @ObservationIgnored private var nowPlaying: NowPlayingService?
    @ObservationIgnored private var started = false
    @ObservationIgnored private let launchSignpost: OSSignpostIntervalState

    init(environment: LaunchEnvironment = .current) {
        launchSignpost = Log.signposter.beginInterval("Launch", id: Log.signposter.makeSignpostID())
        let info = Bundle.main.infoDictionary
        Log.app.notice("""
            Launching \(info?["CFBundleShortVersionString"] as? String ?? "?", privacy: .public) \
            (\(info?["CFBundleVersion"] as? String ?? "?", privacy: .public)) on macOS \
            \(ProcessInfo.processInfo.operatingSystemVersionString, privacy: .public); throwaway state: \
            \(environment.usesEphemeralState), scratch state: \(environment.scratchStateName != nil), test folder: \(environment.testFolder != nil)
            """)
        self.environment = environment
        HangWatchdog.start(thresholdMilliseconds: environment.hangWatchdogMilliseconds)
        defaults = environment.makeDefaults()
        store = StateStore(fileURL: environment.stateFileURL())
        player = PlayerController(output: AudioEngine(), store: store)
        browser = FolderBrowser(store: store)
        updates = UpdateChecker(environment: environment, defaults: defaults)
        waveforms = WaveformStore(cacheDirectory: WaveformStore.cacheDirectory(for: environment))
        waveform = LoopWaveformController(player: player, store: waveforms)
    }

    /// Reopens the folder and the last file (paused), or opens `folder` (dropped on the Dock icon at launch), and starts
    /// the background work. Safe to call more than once.
    func start(opening folder: URL? = nil) async {
        guard !started else { return }
        started = true
        if let folder = folder ?? environment.testFolder {
            browser.open(folder)
        } else {
            browser.restore()
        }
        await restoreLastFile()
        nowPlaying = NowPlayingService(player: player)
        Log.signposter.endInterval("Launch", launchSignpost)
        Log.app.notice("Ready: \(self.browser.contents.files.count) files shown, last file \(self.player.currentTrack == nil ? "none" : "loaded", privacy: .public)")
        updates.scheduleAutomaticCheck()
    }

    /// Plays `track` from the folder shown, then the files after it.
    func play(_ track: Track) {
        let files = browser.contents.files
        guard let index = files.firstIndex(of: track) else { return }
        player.play(files, startingAt: index)
    }

    /// Opens a folder the user chose (Open Folder…, a drop).
    func open(_ folder: URL) {
        browser.open(folder)
    }

    /// The app became active: the folder shown is read again, and the queue takes in its changes.
    func refresh() {
        browser.refresh()
        guard let current = player.currentTrack, current.folderURL.libraryPath == browser.folder?.libraryPath else { return }
        Task {
            let files = await FolderBrowser.files(in: current.folderURL)
            player.updateFiles(files)
        }
    }

    /// Writes the current file and position, and every pending change. Call when quitting.
    func saveState() {
        player.saveState()
        store.flush()
    }

    /// The last file, paused at its place, with its folder as the queue: inside the opened folder only.
    private func restoreLastFile() async {
        guard let root = browser.root, let id = store.state.lastFile, id.hasPrefix(root.libraryPath) else { return }
        let folder = URL(fileURLWithPath: id).deletingLastPathComponent()
        let files = await FolderBrowser.files(in: folder)
        player.load(files, current: id, at: store.state.lastPosition)
    }
}
