import AppKit
import PlayerCore

/// The waveform strip of the Loops panel, or the waveform block of the Edit Loops window
/// (docs/design/loop-waveform-editor.md §2): the ruler, the lane and the overview minimap as three subviews (each
/// with its own accessibility frame and exact XCUITest coordinates), and the display link that moves the playhead.
///
/// Layout stability (TEAM rule 2): no intrinsic width and, in the panel, a fixed height; nothing measured here is fed
/// back into SwiftUI.
final class WaveformStripView: NSView {
    enum Style {
        /// In the Loops panel: 14 pt ruler, 56 pt lane, 12 pt overview row (88 pt with the gaps).
        case panel
        /// In the Edit Loops window: 20 pt ruler, a flexible lane, 28 pt minimap.
        case window

        var rulerHeight: CGFloat { self == .panel ? 14 : 20 }
        var overviewHeight: CGFloat { self == .panel ? 12 : 28 }
        var laneCornerRadius: CGFloat { self == .panel ? 6 : 0 }
        /// Minimum distance between major ruler labels (§3.3).
        var minimumLabelSpacing: Double { self == .panel ? 48 : 56 }
        static let gap: CGFloat = 3
        static let panelHeight: CGFloat = 88
    }

    let style: Style
    let controller: LoopWaveformController
    let ruler: WaveformRulerView
    let lane: WaveformLaneView
    let minimap: WaveformMinimapView
    private var displayLink: CADisplayLink?
    private var syncTimer: Timer?
    /// A one-off re-sync just before a Follow page is due, when that's sooner than the next timer fire.
    private var followTimer: Timer?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(controller: LoopWaveformController, style: Style) {
        self.controller = controller
        self.style = style
        ruler = WaveformRulerView(controller: controller, minimumLabelSpacing: style.minimumLabelSpacing)
        lane = WaveformLaneView(controller: controller, cornerRadius: style.laneCornerRadius)
        minimap = WaveformMinimapView(controller: controller)
        super.init(frame: .zero)
        wantsLayer = true
        userInterfaceLayoutDirection = .leftToRight // time runs left to right in every locale (§3.8)
        for subview in [ruler, lane, minimap] {
            addSubview(subview)
        }
        controller.onChange = { [weak self] changes in self?.controllerChanged(changes) }
        lane.hoverChanged = { [weak self] time in self?.ruler.showHoverTime(time) }
        lane.focusChanged = { [weak controller] focused in controller?.hasKeyboardFocus = focused }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: style == .panel ? Style.panelHeight : NSView.noIntrinsicMetric)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let gap = Style.gap
        let laneHeight = max(0, bounds.height - style.rulerHeight - style.overviewHeight - 2 * gap)
        ruler.frame = CGRect(x: 0, y: 0, width: width, height: style.rulerHeight)
        lane.frame = CGRect(x: 0, y: style.rulerHeight + gap, width: width, height: laneHeight)
        minimap.frame = CGRect(x: 0, y: lane.frame.maxY + gap, width: width, height: style.overviewHeight)
        updateMinimapVisibility()
        if syncTimer != nil { sync() } else { showPlayhead() } // playing: keep the playhead moving
    }

    // MARK: Changes

    private func controllerChanged(_ changes: LoopWaveformController.Changes) {
        lane.redraw(changes)
        ruler.redraw(changes)
        minimap.redraw(changes)
        if changes.contains(.viewport) { updateMinimapVisibility() }
        if !changes.isDisjoint(with: [.playback, .viewport, .motion, .pointer]) { updateDisplayLink() }
        if syncTimer != nil { sync() } else { showPlayhead() } // playing: keep the playhead moving
    }

    /// The panel's overview row stays reserved but empty while the whole song fits (§2.1); the window always shows it.
    private func updateMinimapVisibility() {
        minimap.isHidden = style == .panel && controller.isFitted
    }

    private func applyPalette() {
        lane.applyPalette()
        ruler.applyPalette()
        minimap.applyPalette()
    }

    // MARK: Window

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopDisplayLink()
        syncTimer?.invalidate()
        syncTimer = nil
        followTimer?.invalidate()
        followTimer = nil
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        // Queue `.main`: the handlers run on the main thread (TEAM rule 3).
        let center = NotificationCenter.default
        observers.append((center, center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateDisplayLink() }
        }))
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append((workspace, workspace.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyPalette() }
        }))
        applyPalette()
        updateDisplayLink()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateDisplayLink() // also when an ancestor is hidden
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateDisplayLink()
    }

    /// The surface is going away for good.
    func tearDown() {
        stopDisplayLink()
        syncTimer?.invalidate()
        syncTimer = nil
        followTimer?.invalidate()
        followTimer = nil
        controller.tearDown()
    }

    // MARK: Motion: a re-sync timer while playing, the display link only for animations

    /// While a song plays, the playhead is re-synced to the engine this often; between re-syncs the render server moves
    /// it (a linear move to where it will be ``syncLead`` later). Four wake-ups a second instead of one per frame.
    static let syncInterval: TimeInterval = 0.25
    static let syncLead: TimeInterval = 0.5

    /// Runs the display link only for animations (zoom steps, Follow pages, the rubber band's spring-back, autoscroll,
    /// a marked start's growing band) and the re-sync timer while plain playback moves the playhead, both only in a
    /// visible window. Nothing runs when nothing moves (§7.4, §8).
    private func updateDisplayLink() {
        let isVisible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
        // (A marked start's growing band moves like the playhead, on the re-sync: no display link for it.)
        let isAnimating = controller.animation != nil || controller.springBack != nil || controller.autoscrollDepth != 0
        let needsLink = isVisible && isAnimating
        let needsSync = isVisible && controller.isPlaying && !needsLink
        if needsLink, displayLink == nil {
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            displayLink = link
            Log.ui.debug("Waveform display link started")
        } else if !needsLink {
            stopDisplayLink()
        }
        if needsSync, syncTimer == nil {
            let timer = Timer(timeInterval: Self.syncInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() } // the main run loop's timer
            }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            syncTimer = timer
            sync()
        } else if !needsSync, let syncTimer {
            syncTimer.invalidate()
            self.syncTimer = nil
            followTimer?.invalidate()
            followTimer = nil
        }
    }

    private func stopDisplayLink() {
        guard let displayLink else { return }
        displayLink.invalidate() // also releases the link's strong reference to this view
        self.displayLink = nil
        Log.ui.debug("Waveform display link stopped")
    }

    /// Display-link tick (animations): the playhead follows the moving viewport frame by frame.
    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let time = controller.playheadTime(at: now)
        // When advance changed the viewport, controllerChanged already placed the playhead (and, once the animation
        // ended, handed it to the re-sync's render-server move, which a static placement here would cancel).
        if !controller.advance(at: now, playhead: time) { showPlayhead(at: time) }
        if !controller.wantsDisplayLink || controller.animation == nil && controller.springBack == nil && controller.autoscrollDepth == 0 {
            updateDisplayLink()
        }
    }

    /// Re-sync (plain playback): the playhead from the engine, then a render-server move to where it will be next;
    /// Follow and the live labels are checked here too.
    private func sync() {
        let now = CACurrentMediaTime()
        let time = controller.playheadTime(at: now)
        _ = controller.advance(at: now, playhead: time) // Follow may start a page animation (then the link takes over)
        showPlayhead(at: time, movingTo: controller.playheadTarget(from: time, after: Self.syncLead), over: Self.syncLead)
        scheduleFollowCheck(after: time)
    }

    /// Zoomed in, the playhead can cross Follow's 90% mark between two re-syncs; re-sync again right then (§4.6).
    private func scheduleFollowCheck(after time: TimeInterval) {
        followTimer?.invalidate()
        followTimer = nil
        guard let delay = controller.timeUntilFollowPage(from: time), delay < Self.syncInterval else { return }
        let timer = Timer(timeInterval: max(0.01, delay), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { if self?.syncTimer != nil { self?.sync() } }
        }
        RunLoop.main.add(timer, forMode: .common)
        followTimer = timer
    }

    private func showPlayhead() {
        showPlayhead(at: controller.playheadTime(at: CACurrentMediaTime()))
    }

    private func showPlayhead(at time: TimeInterval, movingTo target: TimeInterval? = nil, over duration: TimeInterval = 0) {
        lane.showPlayhead(at: time, movingTo: target, over: duration)
        ruler.showPlayhead(at: time, movingTo: target, over: duration)
        minimap.showPlayhead(at: time, movingTo: target, over: duration)
        lane.showFollowButton(controller.showsFollowButton(playhead: time))
    }
}
