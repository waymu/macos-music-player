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
        showPlayhead()
    }

    // MARK: Changes

    private func controllerChanged(_ changes: LoopWaveformController.Changes) {
        lane.redraw(changes)
        ruler.redraw(changes)
        minimap.redraw(changes)
        if changes.contains(.viewport) { updateMinimapVisibility() }
        if !changes.isDisjoint(with: [.playback, .viewport, .motion, .pointer]) { updateDisplayLink() }
        showPlayhead()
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

    /// The surface is going away for good.
    func tearDown() {
        stopDisplayLink()
        controller.tearDown()
    }

    // MARK: Display link

    /// Runs the display link only while something moves in a visible window: the playhead, an animation, a rubber
    /// band or an autoscroll (§7.4). No CPU when nothing moves.
    private func updateDisplayLink() {
        let isVisible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
        guard controller.wantsDisplayLink, isVisible else {
            stopDisplayLink()
            return
        }
        if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
            Log.ui.debug("Waveform display link started")
        }
        // About one frame per device pixel of playhead motion, 8–120 Hz (a fitted 5-minute song moves ~2 px/s);
        // animations ask for 120.
        let isAnimating = controller.animation != nil || controller.springBack != nil || controller.autoscrollDepth != 0
        let pixelsPerSecond = controller.viewport.pointsPerSecond * Double(controller.player.rate) * Double(window?.backingScaleFactor ?? 2)
        let preferred = isAnimating ? 120 : Float(min(max(pixelsPerSecond, 8), 120))
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 120, preferred: preferred)
    }

    private func stopDisplayLink() {
        guard let displayLink else { return }
        displayLink.invalidate() // also releases the link's strong reference to this view
        self.displayLink = nil
        Log.ui.debug("Waveform display link stopped")
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        _ = controller.advance(at: now, playhead: controller.playheadTime(at: now)) // redraws through onChange
        showPlayhead()
        if !controller.wantsDisplayLink { updateDisplayLink() }
    }

    private func showPlayhead() {
        let time = controller.playheadTime(at: CACurrentMediaTime())
        lane.showPlayhead(at: time)
        ruler.showPlayhead(at: time)
        minimap.showPlayhead(at: time)
        lane.showFollowButton(controller.showsFollowButton(playhead: time))
    }
}
