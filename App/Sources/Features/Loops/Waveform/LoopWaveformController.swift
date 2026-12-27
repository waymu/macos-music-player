import AppKit
import Observation
import PlayerCore

/// The state behind one waveform surface, the Loops panel's strip or the Edit Loops window
/// (docs/design/loop-waveform-editor.md §7.4, §7.5): the viewport, the song's peaks from the shared ``WaveformStore``,
/// what the loops look like, and the smoothed playhead.
///
/// The SwiftUI wrapper hands it plain values on each update (no environment reads in the view). It observes the few
/// player properties that change rarely (playing, seeks, loop state, rate) and tells its view what to redraw through
/// ``onChange``; the playhead position itself is never observed, only read on display-link ticks.
@MainActor
@Observable
final class LoopWaveformController {
    /// What changed, so the view redraws only that.
    struct Changes: OptionSet {
        let rawValue: Int
        /// New peaks (loading progress, completion, failure).
        static let peaks = Changes(rawValue: 1 << 0)
        /// Zoom, scroll or size.
        static let viewport = Changes(rawValue: 1 << 1)
        /// Loops, selection, the active loop, Loops on/off, interactivity.
        static let loops = Changes(rawValue: 1 << 2)
        /// Playing/paused, a seek, the loop state or the rate (start/stop the display link, resync the playhead).
        static let playback = Changes(rawValue: 1 << 3)
        /// The draft, a drag's preview, the selected edge or a ruler scrub.
        static let pointer = Changes(rawValue: 1 << 4)
        /// An animation, a rubber band or an autoscroll started: the display link must run (nothing to redraw yet).
        static let motion = Changes(rawValue: 1 << 5)
        /// Follow turned on or off (the Follow button).
        static let follow = Changes(rawValue: 1 << 6)
    }

    /// What the loops part of the surface shows (plain values from SwiftUI).
    struct Content: Equatable {
        var trackID: Track.ID?
        var loops: TrackLoops?
        var activeLoopID: LoopSection.ID?
        var selection: LoopSection.ID?
        var isInteractive = true
    }

    /// Whether the whole song is visible (menu state, §5.1).
    private(set) var isFitted = true
    /// Whether there's a draft to add (menu state).
    private(set) var hasDraft = false
    /// Whether the zoom is at its limit (menu state).
    private(set) var isAtMaximumZoom = false
    /// Which surface this is (focus requests go back to it).
    @ObservationIgnored var surface: LoopsSurface = .panel
    /// Whether the lane has keyboard focus: the waveform's menu items and keys apply then (§5.1, §7.4).
    var hasKeyboardFocus = false
    /// Follow playhead (§4.6): on by default and for each new song; panning or zooming by hand turns it off.
    var isFollowing = true

    @ObservationIgnored let player: PlayerController
    @ObservationIgnored private let store: WaveformStore
    @ObservationIgnored var viewport = WaveformViewport(duration: 0, width: 0)
    @ObservationIgnored private(set) var waveform: WaveformStore.State = .loading(nil, fractionCompleted: 0)
    /// The value drawn at full lane height (§3.2).
    @ObservationIgnored private(set) var normalization: Float = 1
    @ObservationIgnored private(set) var content = Content()
    /// The view's redraw hook.
    @ObservationIgnored var onChange: ((Changes) -> Void)?
    /// The undo manager of the SwiftUI environment around the surface: the one the panel's own edits and the Edit menu
    /// use (an AppKit view's `window.undoManager` can be another one).
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var key: WaveformStore.Key?
    @ObservationIgnored private var subscription: WaveformStore.Subscription?
    @ObservationIgnored private var clock = PlayheadClock()
    @ObservationIgnored private var seekRevision: Int?
    @ObservationIgnored private var isObservingPlayer = false
    // The loop state as display-link ticks see it, refreshed at most every `loopStateInterval`.
    @ObservationIgnored private var loopStateCheckedAt: TimeInterval = -.infinity
    @ObservationIgnored private var isInLoopPause = false
    @ObservationIgnored private var cachedPhase: LoopPhase?
    /// When the current song's waveform was asked for, until its first envelope is drawn (§8 first-paint budget).
    @ObservationIgnored private var requestedAt: ContinuousClock.Instant?

    // Pointer state (view state only, never saved; see LoopWaveformController+Pointer.swift).
    /// A dragged range that isn't a loop yet (§4.2).
    @ObservationIgnored var draft: ClosedRange<TimeInterval>? {
        didSet { if hasDraft != (draft != nil) { hasDraft = draft != nil } }
    }
    /// The press or drag in progress on the lane.
    @ObservationIgnored var gesture: WaveformGesture?
    /// The song the gesture started on: a song change cancels it (§4.2).
    @ObservationIgnored var gestureTrackID: Track.ID?
    /// The selected loop's selected edge (set by clicking or dragging a handle), for the arrow keys (§5.2).
    @ObservationIgnored var selectedEdge: LoopHit.Part?
    /// Where a scrub in the ruler is (the ghost playhead), seeking on release.
    @ObservationIgnored var scrubTime: TimeInterval?

    // Navigation state (see LoopWaveformController+Navigation.swift).
    /// A running zoom or pan animation (§4.5, §4.6).
    @ObservationIgnored var animation: ViewportAnimation?
    /// How far a pan went past either end, in points (negative: before the start); drawn as a rubber band (§4.1).
    @ObservationIgnored var overscroll: Double = 0
    /// A rubber band springing back: the overscroll it started from and when.
    @ObservationIgnored var springBack: (from: Double, start: TimeInterval)?
    /// The zoom smart zoom returns to from fit (§4.1).
    @ObservationIgnored var previousZoom: (pointsPerSecond: Double, startTime: TimeInterval)?
    /// The pointer's lane x during a drag, for autoscroll near the sides (§4.2).
    @ObservationIgnored var dragX: Double?
    /// The host time of the last tick, for time-based motion.
    @ObservationIgnored var lastTick: TimeInterval?
    // Key seeks (LoopWaveformController+Keys.swift): throttled to one every 50 ms.
    @ObservationIgnored var pendingSeek: TimeInterval?
    @ObservationIgnored var lastKeySeek: TimeInterval = 0
    @ObservationIgnored var isSeekScheduled = false

    init(player: PlayerController, store: WaveformStore) {
        self.player = player
        self.store = store
    }

    // MARK: Inputs

    /// The current song and its loops; called by the SwiftUI wrapper on each update.
    func update(track: Track?, duration: TimeInterval, content newContent: Content) {
        let newKey = track.map(WaveformStore.Key.init)
        if newKey != key { show(newKey) }
        if duration != viewport.duration {
            viewport = WaveformViewport(duration: duration, width: viewport.width, maximumPointsPerSecond: maximumZoom)
            viewportChanged()
        }
        if newContent != content {
            let previousSelection = content.selection
            content = newContent
            if previousSelection != newContent.selection { selectedEdge = nil }
            onChange?(.loops)
        }
        if !isObservingPlayer {
            isObservingPlayer = true
            observePlayer()
        }
    }

    /// The width of the lane's time area changed.
    /// - Returns: whether the width changed (the change already redrew the surface).
    @discardableResult
    func resize(width: Double) -> Bool {
        guard width != viewport.width else { return false }
        viewport.resize(width: width)
        viewportChanged()
        return true
    }

    /// The surface went away: stop loading and observing.
    func tearDown() {
        subscription?.cancel()
        subscription = nil
        key = nil
        onChange = nil
        isObservingPlayer = false
    }

    // MARK: Peaks

    private func show(_ newKey: WaveformStore.Key?) {
        subscription?.cancel()
        subscription = nil
        key = newKey
        clock.reset()
        resetPointer()
        resetNavigation()
        waveform = .loading(nil, fractionCompleted: 0)
        normalization = 1
        guard let newKey else {
            onChange?(.peaks)
            return
        }
        requestedAt = .now
        subscription = store.subscribe(newKey) { [weak self] state in self?.waveformChanged(state) }
    }

    /// The lane drew an envelope with data: logs the first paint's delay once per song (signpost and `.info`, §8).
    func didPaintEnvelope() {
        guard let requestedAt else { return }
        self.requestedAt = nil
        let elapsed = ContinuousClock.now - requestedAt
        Log.signposter.emitEvent("Waveform first paint")
        Log.ui.notice("Waveform first paint after \(elapsed.formatted(.units(allowed: [.milliseconds])), privacy: .public)")
    }

    private func waveformChanged(_ state: WaveformStore.State) {
        waveform = state
        if let peaks = state.peaks {
            normalization = WaveformEnvelopePath.normalization(of: peaks)
            let limit = Self.maximumZoom(for: peaks)
            if limit != viewport.maximumPointsPerSecond {
                // The song's real limit (689 pt/s at 44.1 kHz, not the default 690): keep the zoom and start.
                let old = viewport
                viewport = WaveformViewport(duration: old.duration, width: old.width, maximumPointsPerSecond: limit)
                if !old.isZoomedToFit {
                    viewport.zoom(toPointsPerSecond: old.pointsPerSecond, around: 0)
                    viewport.scroll(toStartTime: old.startTime)
                }
                viewportChanged()
            }
        }
        onChange?(.peaks)
    }

    /// The zoom limit: about 4 pt per level-0 bucket of this song's peaks (§4.5, reviewer B2), or the default
    /// (44.1 kHz, 256-frame buckets) until they arrive.
    private var maximumZoom: Double {
        waveform.peaks.map(Self.maximumZoom(for:)) ?? WaveformViewport.defaultMaximumPointsPerSecond
    }

    static func maximumZoom(for peaks: WaveformPeaks) -> Double {
        WaveformViewport.maximumPointsPerSecond(sampleRate: peaks.sampleRate, bucketSize: peaks.bucketSize)
    }

    func viewportChanged() {
        if isFitted != viewport.isZoomedToFit { isFitted = viewport.isZoomedToFit }
        let atLimit = viewport.duration > 0 && viewport.pointsPerSecond >= viewport.maximumPointsPerSecond * (1 - 1e-9)
        if isAtMaximumZoom != atLimit { isAtMaximumZoom = atLimit }
        onChange?(.viewport)
    }

    // MARK: Zoom limits (menu state; zooming itself is in LoopWaveformController+Navigation.swift)

    var canZoomIn: Bool { viewport.duration > 0 && !isAtMaximumZoom }
    var canZoomOut: Bool { !viewport.isZoomedToFit }

    // MARK: Playback

    /// Whether the playhead moves, so the display link must run (§7.4).
    var isPlaying: Bool { player.isPlaying }

    /// The start of a loop being marked (Set Start pressed, Set End not yet), for the pending band.
    var markedStart: TimeInterval? {
        if case .marking(let start) = player.loopState { start } else { nil }
    }

    /// What Loops are doing now, for the live label texts (§3.5); read on ticks and changes only.
    var phase: LoopPhase? {
        LoopPhase(state: player.loopState, status: player.loopStatus, loops: content.loops, repeatMode: player.repeatMode)
    }

    /// How often display-link ticks look at the loop state (live label texts, a loop's pause): their texts change at
    /// most once a second, so reading the engine's loop status on every frame would only cost CPU.
    static let loopStateInterval: TimeInterval = 0.25

    /// The playhead time to draw at host time `hostTime` (seconds, `CACurrentMediaTime`).
    func playheadTime(at hostTime: TimeInterval) -> TimeInterval {
        refreshLoopState(at: hostTime)
        let isAdvancing = player.isPlaying && !isInLoopPause
        return clock.time(reading: player.currentTime, at: hostTime, isAdvancing: isAdvancing, rate: Double(player.rate))
    }

    /// The loop phase as of the last check (at most ``loopStateInterval`` old while playing).
    var tickPhase: LoopPhase? { cachedPhase }

    /// Where the playhead will be `interval` seconds after `time` while it plays on (at the playback rate), stopping
    /// at the end of the loop it's in (the engine jumps back there) and of the song; `nil` when it doesn't move
    /// (paused, a loop's pause).
    func playheadTarget(from time: TimeInterval, after interval: TimeInterval) -> TimeInterval? {
        guard player.isPlaying, !isInLoopPause, viewport.duration > 0 else { return nil }
        var target = time + interval * Double(player.rate)
        if let id = content.activeLoopID, let loop = content.loops?.sections.first(where: { $0.id == id }), time <= loop.end {
            target = min(target, loop.end)
        }
        return min(target, viewport.duration)
    }

    private func refreshLoopState(at hostTime: TimeInterval) {
        guard hostTime - loopStateCheckedAt >= Self.loopStateInterval || hostTime < loopStateCheckedAt else { return }
        loopStateCheckedAt = hostTime
        let status = player.loopStatus
        isInLoopPause = status?.pauseRemaining != nil
        cachedPhase = LoopPhase(state: player.loopState, status: status, loops: content.loops, repeatMode: player.repeatMode)
    }

    private func observePlayer() {
        withObservationTracking {
            _ = player.isPlaying
            _ = player.seekRevision
            _ = player.loopState
            _ = player.rate
        } onChange: { [weak self] in
            Task { @MainActor in self?.playerChanged() }
        }
    }

    private func playerChanged() {
        guard onChange != nil else { return } // torn down: stop observing
        if player.seekRevision != seekRevision {
            seekRevision = player.seekRevision
            clock.reset()
        }
        loopStateCheckedAt = -.infinity // the loop state may have changed: look again on the next tick
        onChange?(.playback)
        observePlayer()
    }
}

extension WaveformStore.State {
    /// The peaks to draw (partial while loading), if any.
    var peaks: WaveformPeaks? {
        switch self {
        case .loading(let peaks, _): peaks
        case .complete(let peaks): peaks
        case .failed: nil
        }
    }
}
