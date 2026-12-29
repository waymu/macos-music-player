import AppKit
import PlayerCore

/// The practice bar's waveform (docs/design/v2-simple.md §1.4): the 96 pt lane and, below it, the overview strip
/// (shown only when zoomed in; its row is always kept), as two subviews with their own accessibility frames; and the
/// re-sync timer and display link that move the playhead.
///
/// Layout stability: no intrinsic width and a fixed height; nothing measured here is fed back into SwiftUI.
final class WaveformStripView: NSView {
    static let laneHeight: CGFloat = 96
    static let overviewHeight: CGFloat = 12
    static let gap: CGFloat = 3
    static let height = laneHeight + gap + overviewHeight
    static let laneCornerRadius: CGFloat = 6

    let controller: LoopWaveformController
    let lane: WaveformLaneView
    let minimap: WaveformMinimapView
    /// The lane's keyboard-focus ring, outside its edge.
    private let focusRing = FocusRingView()
    private var displayLink: CADisplayLink?
    private var syncTimer: Timer?
    /// A one-off re-sync just before a Follow page is due, when that's sooner than the next timer fire.
    private var followTimer: Timer?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    init(controller: LoopWaveformController) {
        self.controller = controller
        lane = WaveformLaneView(controller: controller, cornerRadius: Self.laneCornerRadius)
        minimap = WaveformMinimapView(controller: controller)
        super.init(frame: .zero)
        wantsLayer = true
        userInterfaceLayoutDirection = .leftToRight // time runs left to right in every locale
        for subview in [lane, minimap, focusRing] {
            addSubview(subview)
        }
        controller.onChange = { [weak self] changes in self?.controllerChanged(changes) }
        lane.onFocusChange = { [weak self] in self?.updateFocusRing() }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: Self.height)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        lane.frame = CGRect(x: 0, y: 0, width: width, height: max(0, bounds.height - Self.overviewHeight - Self.gap))
        minimap.frame = CGRect(x: 0, y: lane.frame.maxY + Self.gap, width: width, height: Self.overviewHeight)
        updateMinimapVisibility()
        updateFocusRing()
        if syncTimer != nil { sync() } else { showPlayhead() } // playing: keep the playhead moving
    }

    // MARK: Changes

    private func controllerChanged(_ changes: LoopWaveformController.Changes) {
        lane.redraw(changes)
        minimap.redraw(changes)
        if changes.contains(.viewport) { updateMinimapVisibility() }
        if !changes.isDisjoint(with: [.playback, .viewport, .motion, .pointer]) { updateDisplayLink() }
        if syncTimer != nil { sync() } else { showPlayhead() } // playing: keep the playhead moving
    }

    /// Around the lane while it has the keyboard focus in the key window.
    private func updateFocusRing() {
        let focused = window?.isKeyWindow == true && lane.hasKeyboardFocus
        focusRing.show(around: focused ? lane.frame : nil, cornerRadius: Self.laneCornerRadius)
    }

    /// The overview row stays reserved but empty while the whole file fits.
    private func updateMinimapVisibility() {
        minimap.isHidden = controller.isFitted
    }

    private func applyPalette() {
        lane.applyPalette()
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
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            observers.append((center, center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateFocusRing() }
            }))
        }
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
    /// visible window. Nothing runs when nothing moves (§8).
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
            Log.waveform.debug("Waveform display link started")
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
        Log.waveform.debug("Waveform display link stopped")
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

    /// Zoomed in, the playhead can cross Follow's 90% mark between two re-syncs; re-sync again right then.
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
        minimap.showPlayhead(at: time, movingTo: target, over: duration)
        lane.showFollowButton(controller.showsFollowButton(playhead: time))
    }
}
