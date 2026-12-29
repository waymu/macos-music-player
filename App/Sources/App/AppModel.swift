import AppKit
import Observation
import os
import PlayerCore

/// The app's models, created once at launch.
@MainActor
@Observable
final class AppModel {
    let environment: LaunchEnvironment
    /// The settings: the update notifier's and the bar's height (a throwaway suite in test runs).
    let defaults: UserDefaults
    @ObservationIgnored let store: StateStore
    @ObservationIgnored private let engine = AudioEngine()
    let player: PlayerController
    let browser: FolderBrowser
    let updates: UpdateChecker
    @ObservationIgnored let waveforms: WaveformStore
    /// The current file's loops, the selected one and loop undo.
    let loops: LoopsModel
    /// The practice bar's waveform (one window, one bar): its zoom and selected loop, for the menus too.
    @ObservationIgnored let waveform: LoopWaveformController
    /// Whether a text field is being edited, so Space and the arrow shortcuts reach it.
    @ObservationIgnored let textInput = TextInputMonitor()
    @ObservationIgnored private var nowPlaying: NowPlayingService?
    /// The start has begun (its first, synchronous part reopens the sidebar): a folder opened now is added at once.
    @ObservationIgnored private(set) var started = false
    /// Launch's two parts done so far: the window shown, and the start (the last file restored).
    @ObservationIgnored private var launchSteps = 0
    @ObservationIgnored private let launchSignpost: OSSignpostIntervalState
    @ObservationIgnored private let launched = ContinuousClock.now
    /// The last file a relaunch is restoring, until it's restored (or found gone): from the saved state alone (its path
    /// inside a sidebar folder; no disk access), so the bar and the menus have their shape for it from the first frame
    /// and the restore only fills them in (decision 45).
    private(set) var expectedFile: Track?
    /// The expected file's saved loops: the bar's loop rows from the first frame.
    let expectedLoopCount: Int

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
        defaults = environment.makeDefaults()
        store = StateStore(fileURL: environment.stateFileURL(), earlierFileURL: environment.earlierStateFileURL())
        player = PlayerController(output: engine, store: store)
        browser = FolderBrowser(store: store, listings: environment.listingsDirectory())
        updates = UpdateChecker(environment: environment, defaults: defaults)
        waveforms = WaveformStore(cacheDirectory: WaveformStore.cacheDirectory(for: environment))
        loops = LoopsModel(player: player)
        waveform = LoopWaveformController(player: player, loops: loops, store: waveforms)
        let state = store.state
        if let id = state.lastFile, state.folders.contains(where: { id.isPath(within: $0.path) }) {
            expectedFile = Track(url: URL(fileURLWithPath: id))
            expectedLoopCount = state.loops[id]?.loops.sections.count ?? 0
            player.expectRestore()
        } else {
            expectedLoopCount = 0
        }
    }

    /// Reopens the folder and the last file (paused), or opens `folder` (dropped on the Dock icon at launch), and starts
    /// the background work. `showWindow` is called once the sidebar folders' saved reads are shown, so the window's first
    /// frame has the tree and the list (its first layout is launch's, §8): within 100 ms, at once without saved reads; the
    /// last file is restored as soon as it's ready either way. Safe to call more than once.
    func start(opening folder: URL? = nil, showWindow: @escaping @MainActor () -> Void = {}) async {
        guard !started else { return }
        started = true
        textInput.start()
        browser.folderMoved = { [player] old, new in player.followMove(from: old, to: new) }
        browser.holdReads()
        browser.restore()
        if let folder = folder ?? environment.testFolder { browser.add(folder) }
        Task { [browser] in
            await browser.savedReadsShown(within: .milliseconds(100))
            showWindow()
            launchStepDone()
        }
        // The audio graph (about 100 ms), off the main thread, started with the app (``prepareAudio()``); before anything
        // can be loaded.
        await engine.prepare()
        await restoreLastFile()
        // The sidebar folders are read once the last file shows: a big one's read (seconds of disk and CPU) doesn't
        // slow the restore (decision 45).
        AfterFrame.run { [browser] in browser.releaseReads() }
        if let name = environment.playOnLaunch { await play(named: name) }
        nowPlaying = NowPlayingService(player: player)
        Log.signposter.endInterval("Launch", launchSignpost)
        Log.app.notice("Ready: \(self.browser.roots.count) sidebar folders, last file \(self.player.currentTrack == nil ? "none" : "loaded", privacy: .public)")
        launchStepDone()
        updates.scheduleAutomaticCheck()
    }

    /// Starts making the audio graph off the main thread: call first thing at launch, before the window is made, so the
    /// audio units are loaded (the dynamic loader's lock held meanwhile) before the window shows (decision 45).
    func prepareAudio() {
        engine.startPreparing()
    }

    /// Stalls count from the first idle after launch: once the window is shown and the start is done. The first layout
    /// is launch's, which has a budget of its own (§8).
    private func launchStepDone() {
        launchSteps += 1
        guard launchSteps == 2 else { return }
        HangWatchdog.start(thresholdMilliseconds: environment.hangWatchdogMilliseconds)
    }

    /// Plays `track` from the list shown, then the tracks after it: that list is the queue (§1.3). Its file is opened
    /// off the main actor first, so the main actor doesn't wait for it (§8).
    func play(_ track: Track) async {
        let files = browser.tracks
        guard let index = files.firstIndex(of: track) else { return }
        await engine.prepareToLoad(track.url)
        player.play(files, startingAt: index)
        browser.startedPlayingSelection()
        // Played while the folder is still being read: the queue is what's listed so far. Once the read is done, it
        // becomes the whole list (the playing track, its place and loops stay), unless another queue started since.
        guard browser.isReading, let queue = browser.queueFolder else { return }
        Task {
            let all = await browser.tracks(inFolder: queue)
            guard browser.queueFolder == queue, all.count > player.files.count, all.starts(with: player.files) else { return }
            player.updateFiles(all)
        }
    }

    /// Clicking the title in the practice bar: the playing track, selected and scrolled to in its list (§1.3).
    func revealPlayingTrack() {
        if let track = player.currentTrack { browser.reveal(track) }
    }

    /// Adds a folder the user chose (Add Folder…, a drop, the Dock icon) to the sidebar.
    func open(_ folder: URL) {
        browser.add(folder)
    }

    /// The app became active: the selected folder is read again, and the queue takes in its changes.
    func refresh() {
        browser.refresh()
        guard let queue = browser.queueFolder, player.currentTrack != nil else { return }
        Task {
            let files = await browser.tracks(inFolder: queue)
            if !files.isEmpty { player.updateFiles(files) }
        }
    }

    /// Writes the current file and position, and every pending change. Call when quitting.
    func saveState() {
        player.saveState()
        store.flush()
    }

    /// `-SMPPlayOnLaunch` (Debug, the soak): plays the file named `name` once the folder shown lists it.
    private func play(named name: String) async {
        for _ in 0..<100 {
            if let file = browser.tracks.first(where: { $0.fileName == name }) { return await play(file) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        Log.app.error("-SMPPlayOnLaunch: no file named \(name, privacy: .public) in the folder")
    }

    /// The last file, paused at its place (§6): inside a sidebar folder only, and still there. It's loaded straight from
    /// the saved state, before any folder is read (decision 45); the queue's list joins it when it comes: the cached
    /// one, then the one read (or, without a cache, the queue's folder read on its own first: a course, not all of a
    /// big sidebar folder). The file and its place stay as they are.
    private func restoreLastFile() async {
        defer {
            // Restored, or gone: the bar and the menus follow the player from now on (empty if nothing came back).
            if player.currentTrack == nil { player.cancelRestore() }
            expectedFile = nil
        }
        guard let id = store.state.lastFile, let root = browser.root(containing: id), root.url != nil else { return }
        let queue = store.state.queueFolder ?? URL(fileURLWithPath: id).deletingLastPathComponent().libraryPath
        let url = URL(fileURLWithPath: id)
        // Its size as a read finds it (the waveform's key), and the file opened, off the main actor (§8).
        guard let track = await Task.detached(priority: .userInitiated, operation: { FolderListing.track(at: url) }).value else {
            return Log.app.notice("The last file isn't there any more; nothing restored")
        }
        await engine.prepareToLoad(url)
        guard player.currentTrack == nil else { return } // a file chosen meanwhile wins
        let restoring = ContinuousClock.now
        player.restore(track, at: store.state.lastPosition)
        let ms = { (duration: Duration) in Int((duration / .milliseconds(1)).rounded()) }
        Log.app.notice("Restored the last file \(ms(.now - self.launched)) ms after launch (loading it: \(ms(.now - restoring)) ms)")
        let isQueue = { [browser] in (browser.queueFolder ?? queue) == queue }
        Task {
            if let cached = await browser.cachedTracks(inFolder: queue) {
                if isQueue() { player.updateFiles(cached, isFinal: false) }
            } else if queue != root.id {
                await browser.readsStarted()
                let read = browser.read
                let own = await Task.detached(priority: .userInitiated) { read(URL(fileURLWithPath: queue, isDirectory: true), nil, nil, nil).tracks }.value
                if isQueue() { player.updateFiles(own, isFinal: false) }
            }
            let files = await browser.tracks(inFolder: queue)
            // Not the queue's list any more (another one started, or its folder moved): nothing changes, and no press
            // waits any more.
            player.updateFiles(isQueue() ? files : [])
        }
    }
}

