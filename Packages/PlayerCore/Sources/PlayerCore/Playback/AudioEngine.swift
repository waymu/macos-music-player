import AVFoundation

/// ``AudioOutput`` backed by `AVAudioEngine`: gapless playback, A-B repeat, pitch-preserving speed and volume. See
/// ``AudioEngineGraph`` for the node graph.
///
/// Everything is scheduled on one player node; positions are derived from its timeline.
/// - **Gapless:** ``setNext(_:)`` only stores the URL. ``preloadLeadTime`` before the current item
///   ends, the next file is scheduled right behind it if it has the same sample rate. Otherwise the
///   item ends with `startedNext: false` and the controller loads the next one.
/// - **A-B repeat:** ``LoopSchedule`` plans region repeats and pauses (silent buffers), which are
///   scheduled a few steps ahead from render callbacks, region after region, then the rest of the item. Repeats are
///   sample-accurate, and the player doesn't stop between them.
/// - **Energy:** a few seconds after playback stops (``idleTimeBeforeIOPause``), audio I/O pauses, so nothing keeps
///   the Mac awake; until then, playing again doesn't have to restart it (which takes 6–30 ms of the main thread).
@MainActor
public final class AudioEngine: AudioOutput {
    /// Allowed ``rate`` values.
    public static let rateRange: ClosedRange<Float> = 0.25...2

    public weak var delegate: (any AudioOutputDelegate)?
    public private(set) var isPlaying = false

    public var currentTime: TimeInterval {
        guard let item = pendingItem ?? item else { return 0 }
        if let position = pendingPosition { return min(max(0, position), item.duration) }
        return Double(currentFrame) / item.sampleRate
    }

    public var duration: TimeInterval { (pendingItem ?? item)?.duration ?? 0 }

    /// Whether audio I/O is running (it pauses ``idleTimeBeforeIOPause`` after playback stops; the probe reads this).
    public var isOutputRunning: Bool { graphWork == nil && builtGraph?.isRunning == true }

    public var loopStatus: LoopStatus? {
        guard pendingPosition == nil, !pending.contains(where: \.changesLoops) else { return nil }
        let time = timelinePosition
        return loopSchedule(at: time)?.status(at: time, timing: loopTiming)
    }

    public var volume: Float = 1 {
        didSet {
            volume = Self.sanitize(volume, in: 0...1, default: oldValue)
            builtGraph?.setVolume(volume)
        }
    }

    /// Playback speed. Loop pauses are wall-clock time, so they are scheduled longer at higher rates.
    /// Changing to or from 1 briefly restarts playback, because the time-pitch unit is spliced in or out.
    /// Real-time, a change to or from 1 (the time-pitch unit spliced in or out: a stop, a reconnect and a start) is made in
    /// the next pass after the frame, like ``load(_:at:)``; changes within one frame make one, to the last rate.
    public var rate: Float = 1 {
        didSet {
            rate = Self.sanitize(rate, in: Self.rateRange, default: oldValue)
            guard rate != oldValue, let graph = builtGraph else { return }
            if defersWork, graphWork != nil || !pending.isEmpty || graph.requiresReconnect(forRate: rate) {
                enqueue(.rate(rate))
            } else {
                applyRate(rate)
            }
        }
    }

    /// The graph's rate now (``rate`` is what was asked for; they differ while a change waits for its pass).
    private(set) var appliedRate: Float = 1

    private func applyRate(_ new: Float) {
        guard new != appliedRate, let graph = builtGraph else { return }
        let factor = Double(new / appliedRate)
        appliedRate = new
        if graph.requiresReconnect(forRate: new) {
            if worksOffMain {
                restartOffMain(forRate: new, scalingPausesBy: factor)
            } else {
                restartPlayback(scalingPausesBy: factor) { graph.setRate(new) }
            }
        } else {
            let time = timelinePosition
            loop?.rescalePause(at: time, by: factor)
            queuedLoop?.rescalePause(at: time, by: factor)
            if isPlaying { anchor = Anchor(sampleTime: playerSampleTime() ?? 0, rate: new) }
            graph.setRate(new)
            schedulePreload()
        }
    }

    /// How long before the end of the current item its successor is scheduled.
    var preloadLeadTime: TimeInterval = 5
    /// How long audio I/O keeps running after playback stopped.
    var idleTimeBeforeIOPause: TimeInterval = 5

    /// The node graph, made by ``prepare()`` off the main thread, or else here at first use (tests; a load before
    /// prepare() returned). Volume and rate set before then are applied when it's made.
    var graph: AudioEngineGraph {
        if let builtGraph { return builtGraph }
        let graph = AudioEngineGraph()
        adopt(graph, madeOnMainThread: true)
        return graph
    }

    /// Makes the audio graph off the main thread (about 100 ms on mbp2), so that neither launch nor the first load spends
    /// that time on it; returns once it's ready. Safe to call again, also while one is being made.
    public func prepare() async {
        guard builtGraph == nil else { return }
        startPreparing()
        guard let making = graphMaking else { return }
        let parts = await making.value
        graphMaking = nil
        if builtGraph == nil { adopt(AudioEngineGraph(parts), madeOnMainThread: false) }
    }

    /// Starts making the audio graph off the main thread now, without waiting for it (or takes the one ``prewarm()``
    /// started). ``prepare()`` then waits for the same one.
    public func startPreparing() {
        guard builtGraph == nil, graphMaking == nil else { return }
        if let early = Self.early {
            Self.early = nil
            graphMaking = early
        } else {
            graphMaking = Task.detached(priority: .userInitiated) { AudioEngineGraph.makeParts() }
        }
    }

    /// Starts making an audio graph at process start, before AppKit's launch, for the first engine to take: the audio
    /// units' loading (which holds the dynamic loader's lock, ~15–30 ms) overlaps AppKit's own launch instead of the
    /// window being made or shown (decision 45).
    public static func prewarm() {
        guard early == nil else { return }
        early = Task.detached(priority: .userInitiated) { AudioEngineGraph.makeParts() }
    }

    private static var early: Task<AudioEngineGraph.Parts, Never>?

    private func adopt(_ graph: AudioEngineGraph, madeOnMainThread: Bool) {
        builtGraph = graph
        graph.setVolume(volume)
        if rate != 1 { graph.setRate(rate) }
        appliedRate = rate
        observeConfigurationChanges(of: graph)
        deviceMonitor = OutputDeviceMonitor { [weak self] in self?.outputRouteDidChange() }
        Log.playback.info("Audio graph made\(madeOnMainThread ? " on the main thread" : "", privacy: .public)")
    }
    private var builtGraph: AudioEngineGraph?
    private var graphMaking: Task<AudioEngineGraph.Parts, Never>?
    private var anchor = Anchor(sampleTime: 0, rate: 1)
    /// The player's render time when it last (re)started. Until a newer render, its timeline still
    /// refers to the previous run and the position is estimated instead.
    private var startRenderTime: AVAudioFramePosition?
    private var configurationObserver: (any NSObjectProtocol)?
    /// Default-output and data-source changes (real-time engines only).
    private var deviceMonitor: OutputDeviceMonitor?

    // State shared with the AudioEngine+Loop / +Playback extensions; nothing else should touch it.
    var item: Item?
    /// Normal playback: the current item's scheduled segment (`nil` in loop mode or after it ended).
    var segment: Segment?
    /// Normal playback: the successor, scheduled behind ``segment``.
    var upcoming: Segment?
    var nextURL: URL?
    /// The current item played to its end (normal playback); ``play()`` restarts it.
    var hasFinished = false
    /// The loop region playing now.
    var loop: LoopSchedule?
    /// Its index in ``loopPlans``.
    var loopIndex = 0
    /// Every region of the sequence given to ``setLoops(_:)``, in order. They play as a cycle: after the last comes the
    /// first, so playback never leaves the loops (§2.1, decision 43).
    var loopPlans: [LoopSchedule.Plan] = []
    /// The next region in the cycle, scheduled right behind the playing one's last step.
    var queuedLoop: LoopSchedule?
    /// A same-range region update that replans once the pause after `token`'s step starts.
    var deferredLoopPlan: (plan: LoopSchedule.Plan, token: Int)?
    /// Player timeline position while the player isn't rendering.
    var pausedSampleTime: AVAudioFramePosition = 0
    /// The player was paused mid-schedule (rather than freshly scheduled).
    private var isPlayerPaused = false
    /// Retries resuming after a device change (the new device may not be ready yet).
    private var resumeRetryTask: Task<Void, Never>?
    var lastToken = 0
    /// ``lastToken`` when the player was last stopped: nothing was scheduled since while they're equal.
    private var lastTokenAtHalt = 0
    var preloadTask: Task<Void, Never>?
    private var ioPauseTask: Task<Void, Never>?
    /// Work on the graph off the main actor: audio I/O starting again for a play after it paused while idle
    /// (``startOutputThenPlay()``), the time-pitch unit spliced in or out for a speed across 1× (``restartOffMain(forRate:
    /// scalingPausesBy:)``), or the chain connected for a file at another sample rate (``rewireOffMain(toSampleRate:)``). Until it's done nothing touches the graph: what's asked for meanwhile waits in ``pending``, and
    /// the player's completions are ignored (everything is scheduled again afterwards).
    private(set) var graphWork: Task<Void, Never>?
    /// What came during the graph work and is done once it has: a stop, a change of output device.
    private var stopsAfterGraphWork = false
    private var configurationChangedDuringGraphWork = false
    /// Does the graph work off the main actor in tests too (offline, it's otherwise done at once).
    var forcesGraphWorkOffMain = false
    private var worksOffMain: Bool { forcesGraphWorkOffMain || !graph.isOffline }
    /// What the controller asked for that waits for the next pass after the frame (real-time), in order (§8).
    var pending: [PendingOp] = []
    /// Defers in tests too (offline, work is otherwise done at once), so they can check fast sequences of calls.
    var forcesDeferral = false
    private var isApplyScheduled = false
    var defersWork: Bool { forcesDeferral || !graph.isOffline }
    /// Files opened off the main actor for a ``load(_:at:)`` to come (``openAhead(_:)``), and the task opening them.
    private var openedAhead: [URL: AVAudioFile] = [:]
    /// Files that couldn't be opened ahead: their load fails at once, without trying again on the main actor (a file
    /// that isn't audio can take a long time to be turned down).
    private var failedAhead: [URL: AudioEngineError] = [:]
    private var openingAhead: [URL] = []
    private var openAheadTask: Task<Void, Never>?

    public init() {}

    /// Renders offline instead of to the audio device. Tests drive rendering through `graph.engine`.
    init(offlineFormat: AVAudioFormat) throws {
        let graph = try AudioEngineGraph(offlineFormat: offlineFormat)
        builtGraph = graph
        observeConfigurationChanges(of: graph)
    }

    isolated deinit {
        preloadTask?.cancel()
        resumeRetryTask?.cancel()
        ioPauseTask?.cancel()
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        builtGraph?.stop()
    }

    // MARK: Transport

    /// Loads `url` paused at `time`. Clears the loop region and the item given to ``setNext(_:)``.
    /// On failure nothing changes.
    /// - Throws: ``AudioEngineError`` when the file is missing, unsupported or unreadable.
    ///
    /// Real-time, the file is opened now (so a failure throws here) and replaces the playing one in a later main-actor
    /// turn, after the UI has updated: the player's stop waits for the render thread (§8). Until then the position and
    /// length read as the new item's, ``play()`` is remembered for it, and the old item's completions are ignored.
    public func load(_ url: URL, at time: TimeInterval) throws(AudioEngineError) {
        let file: AVAudioFile
        if let failure = failedAhead.removeValue(forKey: url) { throw failure }
        if let opened = openedAhead.removeValue(forKey: url) { file = opened } else { file = try AudioEngineError.openFile(url) }
        cancelResumeRetry()
        let item = Item(url: url, file: file)
        guard defersWork else { return install(item, at: time) }
        // The old item's place, loops and successor no longer matter; speed and play/pause still do.
        pending.removeAll { $0.isAboutTheItem }
        enqueue(.load(item, at: time))
    }

    /// Makes `item` the current one, paused at `time` (scheduled from there, unless the caller schedules it).
    private func install(_ item: Item, at time: TimeInterval, schedulesItsStart: Bool = true) {
        nextURL = nil
        haltPlayer()
        stopRendering()
        clearLoops()
        graph.connect(sampleRate: item.sampleRate)
        self.item = item
        if schedulesItsStart {
            startSegment(from: Self.frame(for: time, in: item))
        } else {
            segment = nil
            upcoming = nil
            hasFinished = false
            pausedSampleTime = 0
        }
    }

    // MARK: Work for the next pass

    /// A call whose engine work waits for the next pass after the frame.
    enum PendingOp {
        case load(Item, at: TimeInterval)
        case loops(LoopSequence?, from: TimeInterval?)
        case seek(TimeInterval)
        case rate(Float)
        case play
        case pause
        case next(URL?)

        /// The current item's place, loops or successor: a new item makes it moot.
        var isAboutTheItem: Bool {
            switch self {
            case .load, .loops, .seek, .next: true
            case .rate, .play, .pause: false
            }
        }

        var changesLoops: Bool {
            switch self {
            case .load, .loops: true
            default: false
            }
        }
    }

    /// The item the pending work loads, if any.
    var pendingItem: Item? {
        for op in pending.reversed() { if case .load(let item, _) = op { return item } }
        return nil
    }

    /// Where the pending work puts playback (a load's place, a seek, a loops jump), if anywhere: the latest wins.
    var pendingPosition: TimeInterval? {
        for op in pending.reversed() {
            switch op {
            case .load(_, let time), .seek(let time): return time
            case .loops(_, let time?): return time
            default: continue
            }
        }
        return nil
    }

    /// Queues `op` for the next pass. Within one frame, speed changes or seeks in a row become the last one, and a play
    /// and a pause cancel out.
    func enqueue(_ op: PendingOp) {
        switch (op, pending.last) {
        case (.rate, .rate?), (.seek, .seek?):
            pending[pending.count - 1] = op
        case (.pause, .play?), (.play, .pause?):
            pending.removeLast()
        default:
            pending.append(op)
        }
        if !pending.isEmpty, !isApplyScheduled {
            isApplyScheduled = true
            applyPendingSoon()
        }
    }

    /// Does the pending work, in the order it was asked for.
    func applyPending() {
        isApplyScheduled = false
        guard graphWork == nil else { return } // done when the graph work is
        let ops = pending
        pending = []
        var isDone = Set<Int>()
        for (index, op) in ops.enumerated() where !isDone.contains(index) {
            var isDoneAfterTheGraphWork = false
            switch op {
            case .load(let item, _) where worksOffMain && item.sampleRate != graph.sampleRate:
                rewireOffMain(toSampleRate: item.sampleRate)
                isDoneAfterTheGraphWork = true
            case .load(let item, let time):
                if index + 1 < ops.count, case .loops(let sequence?, let jump?) = ops[index + 1] {
                    // A file with its loops on: scheduled once, in its loop (not its start, then stopped for the loop).
                    install(item, at: time, schedulesItsStart: false)
                    applyLoops(sequence, from: jump)
                    if loop == nil { startSegment(from: Self.frame(for: time, in: item)) }
                    isDone.insert(index + 1)
                } else {
                    install(item, at: time)
                }
            case .loops(let sequence, let time): applyLoops(sequence, from: time)
            case .seek(let time): applySeek(to: time)
            case .rate(let rate): applyRate(rate)
            case .play where needsOutputStart: startOutputThenPlay()
            case .play:
                do throws(AudioEngineError) { try playNow() } catch { delegate?.audioOutputDidFail(error) }
            case .pause: pauseNow()
            case .next(let url): applyNext(url)
            }
            if graphWork != nil { // the rest waits for it
                pending = Array(ops[(isDoneAfterTheGraphWork ? index : index + 1)...]) + pending
                return
            }
        }
    }

    /// Applies the pending work in a later main-actor pass, after this one's update has been drawn (``AfterFrame``).
    func applyPendingSoon() {
        AfterFrame.run { [weak self] in self?.applyPending() }
    }

    /// Opens `url` off the main actor for the ``load(_:at:)`` that follows (a file chosen in the list), so the main
    /// actor doesn't wait for it; a file that can't be opened then fails its load at once.
    public func prepareToLoad(_ url: URL) async {
        guard openedAhead[url] == nil, failedAhead[url] == nil, !graph.isOffline else { return }
        let opened = await Task.detached(priority: .userInitiated) {
            OpenedFile(url: url, result: Result { () throws(AudioEngineError) in try AudioEngineError.openFile(url) })
        }.value
        switch opened.result {
        case .success(let file): openedAhead[url] = file
        case .failure(let error): failedAhead[url] = error
        }
    }

    public func openAhead(_ urls: [URL]) {
        openedAhead = openedAhead.filter { urls.contains($0.key) }
        failedAhead = failedAhead.filter { urls.contains($0.key) }
        let wanted = urls.filter { openedAhead[$0] == nil && failedAhead[$0] == nil }
        guard wanted != openingAhead else { return } // already on their way
        openAheadTask?.cancel()
        openingAhead = wanted
        guard !wanted.isEmpty, !graph.isOffline else { return }
        openAheadTask = Task { [weak self] in
            let opened = await Task.detached(priority: .utility) {
                wanted.map { url in OpenedFile(url: url, result: Result { () throws(AudioEngineError) in try AudioEngineError.openFile(url) }) }
            }.value
            guard let self, !Task.isCancelled else { return }
            openingAhead = []
            for item in opened {
                switch item.result {
                case .success(let file): openedAhead[item.url] = file
                case .failure(let error): failedAhead[item.url] = error
                }
            }
        }
    }

    public func setNext(_ url: URL?) {
        // Replacing a successor already queued on the player reschedules: after the frame, like the rest.
        if defersWork, graphWork != nil || !pending.isEmpty || (upcoming != nil && url != nextURL) { return enqueue(.next(url)) }
        applyNext(url)
    }

    private func applyNext(_ url: URL?) {
        guard url != nextURL else { return }
        nextURL = url
        guard loop == nil else { return }
        if upcoming != nil {
            // The old successor is already queued on the player: rebuild the queue from here.
            startSegment(from: currentFrame)
        } else {
            schedulePreload()
        }
    }

    /// Starts or resumes playback. After the item ended, it restarts it.
    /// - Throws: ``AudioEngineError/outputUnavailable`` if audio output can't start.
    ///
    /// Real-time, one that has to start audio I/O again (it paused while idle) or reschedule is done in the next pass
    /// after the frame; then a failure is reported to the delegate.
    public func play() throws(AudioEngineError) {
        if defersWork, graphWork != nil { return enqueue(.play) }
        let restarts = !graph.isRunning || (loop == nil && hasFinished) || (isPlayerPaused && graph.usesTimePitch)
        if defersWork, !pending.isEmpty || (restarts && !isPlaying && item != nil) { return enqueue(.play) }
        try playNow()
    }

    /// A play has to start audio I/O again (it paused while idle): off the main actor, real-time.
    private var needsOutputStart: Bool {
        worksOffMain && !graph.isRunning && !isPlaying && item != nil
    }

    /// Starts audio I/O off the main actor (`AVAudioEngine.start()` waits for the device: 34–40 ms on mbp2, a busy period
    /// over the 16 ms rule by itself, §8), then plays. Until then nothing touches the graph.
    private func startOutputThenPlay() {
        cancelResumeRetry()
        ioPauseTask?.cancel()
        ioPauseTask = nil
        let starter = OutputStarter(engine: graph.engine)
        graphWork = Task { [weak self] in
            let failure = await starter.start()
            guard let self else { return }
            graphWorkDone { self.outputStarted(failure: failure) }
        }
    }

    private func outputStarted(failure: (any Error)?) {
        if let failure {
            Log.playback.error("Can't start audio engine: \(failure, privacy: .public)")
            delegate?.audioOutputDidFail(AudioEngineError.outputUnavailable)
        } else {
            do throws(AudioEngineError) { try playNow() } catch { delegate?.audioOutputDidFail(error) } // the output runs now
        }
    }

    /// Splices the time-pitch unit in or out off the main actor (a stop, a reconnect and a start: ~20 ms on mbp2, more the
    /// first time), then schedules again from the same place and plays on if it was playing, as ``restartPlayback(
    /// scalingPausesBy:_:)`` does on the main actor. Meanwhile the place reads as where it was.
    private func restartOffMain(forRate new: Float, scalingPausesBy factor: Double) {
        guard let rewire = graph.setRateLeavingTheRewire(new) else { return }
        let wasPlaying = isPlaying
        let time = timelinePosition
        settleLoops(at: time)
        let frame = currentFrame
        isPlaying = false
        pausedSampleTime = time
        cancelResumeRetry()
        cancelPreload()
        ioPauseTask?.cancel()
        ioPauseTask = nil
        graphWork = Task { [weak self] in
            let failure = await Task.detached(priority: .userInitiated) { rewire.run(thenStart: wasPlaying) }.value
            guard let self else { return }
            graphWorkDone { self.restarted(at: time, frame: frame, scalingPausesBy: factor, playing: wasPlaying, failure: failure) }
        }
    }

    /// Connects the chain for a file at another sample rate off the main actor (a stop and a reconnect: ~20 ms on mbp2),
    /// before its load, which then goes on as usual; what was playing stops first. Meanwhile the file and its place read
    /// as the load's (it's still pending).
    private func rewireOffMain(toSampleRate sampleRate: Double) {
        guard let rewire = graph.connectLeavingTheRewire(sampleRate: sampleRate) else { return }
        cancelResumeRetry()
        haltPlayer()
        stopRendering()
        ioPauseTask?.cancel()
        ioPauseTask = nil
        graphWork = Task { [weak self] in
            _ = await Task.detached(priority: .userInitiated) { rewire.run(thenStart: false) }.value
            guard let self else { return }
            graphWorkDone { self.graph.setVolume(self.volume) } // as set meanwhile
        }
    }

    /// The rewire is done: schedule from `time` again and play on, as ``restartPlayback(scalingPausesBy:_:)``.
    private func restarted(at time: AVAudioFramePosition, frame: AVAudioFramePosition, scalingPausesBy factor: Double, playing: Bool,
                           failure: (any Error)?) {
        graph.setVolume(volume) // as set meanwhile
        if let loop {
            if case .playing(let cursor) = loop.location(at: time) {
                startLoop(effectivePlan(for: loop), at: cursor.rescaledPause(by: factor))
            }
        } else if item != nil, !hasFinished {
            startSegment(from: frame)
        }
        guard playing else { return }
        if let failure { Log.playback.error("Can't start audio engine: \(failure, privacy: .public)") }
        resumeAfterRestart(attempt: 0) // tried again if the output didn't start
    }

    /// The graph work finished: `finish` it, unless a stop came meanwhile; then what came meanwhile.
    private func graphWorkDone(_ finish: () -> Void) {
        graphWork = nil
        if stopsAfterGraphWork {
            stopsAfterGraphWork = false
            configurationChangedDuringGraphWork = false
            let askedForSince = pending // after the stop
            stop()
            pending = askedForSince
        } else {
            finish()
        }
        if configurationChangedDuringGraphWork {
            configurationChangedDuringGraphWork = false
            handleConfigurationChange()
        }
        if !pending.isEmpty, !isApplyScheduled {
            isApplyScheduled = true
            applyPendingSoon()
        }
    }

    private func playNow() throws(AudioEngineError) {
        cancelResumeRetry()
        guard !isPlaying, item != nil else { return }
        ioPauseTask?.cancel()
        ioPauseTask = nil
        if loop == nil, hasFinished {
            startSegment(from: 0)
        } else if isPlayerPaused, graph.usesTimePitch {
            // Resuming a paused player loses the completions of what's already scheduled while the
            // time-pitch unit is connected (they never fire), which would stall gapless transitions,
            // item ends and loops. Rescheduling from the paused position avoids it. At normal speed the
            // player just resumes (no stop and restart of the player: Play after Pause stays quick).
            rescheduleFromPausedPosition()
        }
        isPlayerPaused = false
        do {
            try graph.start()
        } catch {
            Log.playback.error("Can't start audio engine: \(error, privacy: .public)")
            throw .outputUnavailable
        }
        graph.player.play()
        isPlaying = true
        anchor = Anchor(sampleTime: pausedSampleTime, rate: appliedRate)
        startRenderTime = graph.lastRenderSampleTime
        schedulePreload()
    }

    public func pause() {
        if defersWork, graphWork != nil || !pending.isEmpty { return enqueue(.pause) }
        pauseNow()
    }

    private func pauseNow() {
        cancelResumeRetry()
        guard isPlaying else { return }
        pausedSampleTime = timelinePosition
        settleLoops(at: pausedSampleTime)
        cancelPreload()
        graph.player.pause()
        isPlayerPaused = true
        stopRendering()
    }

    /// Schedules afresh from where playback was paused (normal or loop playback).
    private func rescheduleFromPausedPosition() {
        settleLoops(at: pausedSampleTime)
        if let loop {
            if case .playing(let cursor) = loop.location(at: pausedSampleTime) { startLoop(effectivePlan(for: loop), at: cursor) }
        } else if item != nil {
            startSegment(from: currentFrame)
        }
    }

    public func stop() {
        pending = []
        if graphWork != nil { // the graph is busy on another thread: stopped once it's done
            stopsAfterGraphWork = true
            return
        }
        cancelResumeRetry()
        haltPlayer()
        isPlaying = false
        item = nil
        segment = nil
        clearLoops()
        nextURL = nil
        hasFinished = false
        pausedSampleTime = 0
        ioPauseTask?.cancel()
        ioPauseTask = nil
        graph.stop()
    }

    /// Seeks within the item. With a loop region set: before it is a lead-in, inside keeps the current
    /// repeat, at or after its end moves to its start.
    ///
    /// Real-time, the reschedule is done in the next pass after the frame; until then the position reads as `time`.
    public func seek(to time: TimeInterval) {
        guard defersWork else { return applySeek(to: time) }
        enqueue(.seek(time))
    }

    private func applySeek(to time: TimeInterval) {
        guard let item else { return }
        let frame = Self.frame(for: time, in: item)
        settleLoops(at: timelinePosition)
        if let loop {
            let plan = effectivePlan(for: loop)
            startLoop(plan, at: LoopSchedule.entry(at: frame, in: plan, repeatNumber: currentRepeatNumber(in: loop)))
        } else {
            startSegment(from: frame)
        }
    }


    // MARK: Player control

    /// Stops the player and drops everything scheduled; pending completions become stale. A player that's stopped already
    /// with nothing scheduled since (a load's second halt, the first load) is left alone: stop() waits for an audio I/O
    /// cycle even then (1–5 ms on mbp2).
    func haltPlayer() {
        isPlayerPaused = false
        cancelPreload()
        deferredLoopPlan = nil
        if graph.player.isPlaying || lastToken != lastTokenAtHalt {
            graph.player.stop()
            graph.flushEffects()
            lastTokenAtHalt = lastToken
        }
        upcoming = nil
    }

    /// After rescheduling on a stopped player: its timeline restarts at 0.
    func restartTimeline() {
        pausedSampleTime = 0
        // Starting a player while the engine is stopped raises an exception. The engine can stop
        // itself on a device change before that notification is handled, and the handler resumes.
        guard isPlaying, graph.isRunning else { return }
        graph.player.play()
        anchor = Anchor(sampleTime: 0, rate: appliedRate)
        startRenderTime = graph.lastRenderSampleTime
    }

    /// Nothing should be heard now. Audio I/O pauses after ``idleTimeBeforeIOPause`` unless playback goes on; offline
    /// (tests) at once.
    func stopRendering() {
        guard isPlaying else { return }
        isPlaying = false
        ioPauseTask?.cancel()
        guard !graph.isOffline else { return graph.pause() }
        let delay = idleTimeBeforeIOPause
        ioPauseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !self.isPlaying, self.graphWork == nil else { return }
            self.ioPauseTask = nil
            self.graph.pause()
            Log.playback.debug("Audio I/O paused (idle)")
        }
    }

    func cancelPreload() {
        preloadTask?.cancel()
        preloadTask = nil
    }

    func completionHandler(token: Int) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        // Called on an AVFoundation thread; hop to the main actor with only Sendable values.
        { @Sendable [weak self] _ in
            Task { @MainActor in self?.segmentDidFinish(token: token) }
        }
    }

    // MARK: Position

    var timelinePosition: AVAudioFramePosition {
        playerSampleTime() ?? pausedSampleTime
    }

    var currentFrame: AVAudioFramePosition {
        guard let item else { return 0 }
        if let loop {
            let time = timelinePosition
            return (loopSchedule(at: time) ?? loop).frame(at: time)
        }
        guard let segment else { return hasFinished ? item.length : 0 }
        let frame = segment.startFrame + timelinePosition - segment.timelineStart
        return frame.clamped(to: segment.startFrame...item.length)
    }

    /// Player timeline position while playing. Falls back to a wall-clock estimate when the engine
    /// isn't rendering (before the first render, or after the device changed).
    func playerSampleTime() -> AVAudioFramePosition? {
        guard isPlaying else { return nil }
        if let sampleTime = renderedSampleTime { return sampleTime }
        let elapsed = anchor.instant.duration(to: .now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        return anchor.sampleTime + AVAudioFramePosition(seconds * Double(anchor.rate) * graph.sampleRate)
    }

    /// The player's timeline position at its last render, or `nil` if it hasn't rendered since it
    /// (re)started: until then its render time still refers to the previous run.
    private var renderedSampleTime: AVAudioFramePosition? {
        guard graph.lastRenderSampleTime != startRenderTime else { return nil }
        return graph.playerSampleTime
    }

    /// Completion callbacks are still due for audio the player already rendered (lets tests wait for them).
    var hasOverdueCompletions: Bool {
        guard let time = renderedSampleTime else { return false }
        if let loop {
            return loop.hasUnrenderedStep(endingBy: time) || queuedLoop?.hasUnrenderedStep(endingBy: time) == true
        }
        return segment.map { $0.timelineEnd <= time } ?? false
    }

    /// Internal state for test diagnostics (the fuzz tests print it when an invariant breaks).
    var debugState: String {
        func describe(_ segment: Segment?) -> String {
            segment.map { "\($0.token):\($0.timelineStart)+\($0.frameCount)" } ?? "-"
        }
        var parts = [
            "playing \(isPlaying)", "running \(graph.isRunning)", "rate \(rate)", "pitch \(graph.usesTimePitch)",
            "segment \(describe(segment))", "upcoming \(describe(upcoming))",
            "rendered \(renderedSampleTime.map(String.init) ?? "-")", "lastRender \(graph.lastRenderSampleTime.map(String.init) ?? "-")",
        ]
        if let loop {
            parts.append("plan \(loop.plan)")
            parts.append("steps \(loop.steps.map { "\($0.token):\($0.timelineStart)+\($0.frameCount)" })")
            parts.append("rendered steps \(loop.renderedStepCount), next \(String(describing: loop.nextCursor))")
            parts.append("deferred \(deferredLoopPlan.map { "\($0.token)" } ?? "-")")
        }
        return parts.joined(separator: ", ")
    }

    /// `true` once the successor is scheduled on the player (for tests).
    var hasScheduledNext: Bool { upcoming != nil }

    static func frame(for time: TimeInterval, in item: Item) -> AVAudioFramePosition {
        guard !time.isNaN, time > 0 else { return 0 }
        let frame = (time * item.sampleRate).rounded()
        return frame < Double(item.length) ? AVAudioFramePosition(frame) : item.length - 1
    }

    private static func sanitize(_ value: Float, in range: ClosedRange<Float>, default fallback: Float) -> Float {
        value.isNaN ? fallback : value.clamped(to: range)
    }

    // MARK: Device changes

    private func observeConfigurationChanges(of graph: AudioEngineGraph) {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: graph.engine, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
    }

    /// The engine stopped itself because the output device changed: reconnect, continue from the
    /// same position, then let the controller decide (e.g. pause on unplug).
    private func handleConfigurationChange() {
        guard graphWork == nil else { return configurationChangedDuringGraphWork = true }
        Log.playback.info("Audio output configuration changed")
        restartPlayback { graph.reconnectOutput() }
        delegate?.audioOutputDeviceDidChange()
    }

    /// The default output device or its data source changed (e.g. headphones unplugged from the jack),
    /// possibly without an engine configuration change. The controller decides whether to pause.
    func outputRouteDidChange() {
        Log.playback.info("Audio output route changed")
        delegate?.audioOutputDeviceDidChange()
    }

    /// Runs `reconfigure` (which stops the engine), then reschedules from the current position and
    /// resumes if playback was running.
    /// - Parameter factor: The rate change (new / old) for the elapsed part of a pause playing now.
    private func restartPlayback(scalingPausesBy factor: Double = 1, _ reconfigure: () -> Void) {
        let wasPlaying = isPlaying
        let time = timelinePosition
        settleLoops(at: time)
        let frame = currentFrame
        isPlaying = false
        reconfigure()
        if let loop {
            if case .playing(let cursor) = loop.location(at: time) {
                startLoop(effectivePlan(for: loop), at: cursor.rescaledPause(by: factor))
            }
        } else if item != nil, !hasFinished {
            startSegment(from: frame)
        }
        guard wasPlaying else { return }
        resumeAfterRestart(attempt: 0)
    }

    /// Resumes after the engine was reconfigured. A device that just appeared (often Bluetooth) may not
    /// accept I/O yet, so starting is retried after 0.2 s and 1 s before reporting a failure. Any
    /// transport call cancels the retries.
    private func resumeAfterRestart(attempt: Int) {
        do {
            try playNow()
        } catch {
            let delays: [Duration] = [.milliseconds(200), .seconds(1)]
            guard attempt < delays.count else {
                delegate?.audioOutputDidFail(error)
                return
            }
            Log.playback.notice("Audio output not ready; retrying (\(attempt + 1))")
            resumeRetryTask = Task { [weak self] in
                do { try await Task.sleep(for: delays[attempt]) } catch { return }
                self?.resumeAfterRestart(attempt: attempt + 1)
            }
        }
    }

    private func cancelResumeRetry() {
        resumeRetryTask?.cancel()
        resumeRetryTask = nil
    }
}

/// Player timeline position at a wall-clock instant, for estimating the position while not rendering.
private struct Anchor {
    var instant = ContinuousClock.now
    var sampleTime: AVAudioFramePosition
    var rate: Float
}

/// The engine, handed to another thread for its start while the main actor leaves it alone (``AudioEngine/graphWork``).
private struct OutputStarter: @unchecked Sendable {
    let engine: AVAudioEngine

    func start() async -> (any Error)? {
        await Task.detached(priority: .userInitiated) { () -> (any Error)? in
            do {
                try engine.start()
                return nil
            } catch {
                return error
            }
        }.value
    }
}
