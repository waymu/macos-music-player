import AppKit
import PlayerCore

/// The waveform lane (docs/design/loop-waveform-editor.md §3): the envelope, the loops drawn over it, the loading
/// placeholder or error message, the pending band of a marked start, and the playhead. Drawing only (commit 5); pointer
/// and keyboard handling come later.
///
/// Everything is a CALayer with implicit animations off. Changes redraw only what they touch: the envelope on zoom or
/// new peaks, the loop layers' frames on loop or zoom changes, and only the playhead (and the pending band) on ticks.
final class WaveformLaneView: NSView {
    /// The time area's inset on each side, so edges at 0:00 and at the end stay grabbable (§2.1).
    static let timeInset: CGFloat = 6

    let controller: LoopWaveformController
    private let cornerRadius: CGFloat
    var palette = WaveformPalette()

    private let background = makeStillLayer()
    /// Loop tints, under the envelope; their edges, handles and chips go in `regionContainer`, over it (§3.1).
    let tintContainer = makeStillLayer()
    let regionContainer = makeStillLayer()
    let envelope = makeStillLayer(CAShapeLayer.self)
    let placeholderLine = makeStillLayer()
    let shimmerClip = makeStillLayer()
    let shimmer = makeStillLayer(CAGradientLayer.self)
    let message = makeStillLayer(CATextLayer.self)
    let pending = makeStillLayer(CAShapeLayer.self)
    let playhead = makeStillLayer()
    /// The draft: pending fill, dashed outline and handles (§3.5).
    let draftLayer = makeStillLayer(CAShapeLayer.self)
    let draftHandles = makeStillLayer(CAShapeLayer.self)
    /// The ruler scrub's ghost playhead (accent, 50%).
    let ghostPlayhead = makeStillLayer()
    /// The inline Add Loop button over the draft.
    let addButton = NSButton(title: String(localized: "Add Loop", comment: "Inline button over a waveform selection"),
                             image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil) ?? NSImage(), target: nil, action: nil)
    var trackingArea: NSTrackingArea?
    /// The time under the pointer while it hovers (`nil` when it leaves), for the ruler's time chip.
    var hoverChanged: ((TimeInterval?) -> Void)?
    /// Keyboard focus gained or lost.
    var focusChanged: ((Bool) -> Void)?
    /// The Follow button, shown when Follow is off while playing or with the playhead off-screen (§4.6).
    let followButton = NSButton(title: String(localized: "Follow", comment: "Waveform button: follow the playhead again"), target: nil, action: nil)
    /// The scroll gesture's axis, decided at its `.began` and kept through its momentum (§4.1).
    var scrollAxis: ScrollAxis?
    /// The loops, the playhead and the draft as accessibility elements (§6).
    lazy var accessibilityTree = WaveformAccessibility(lane: self)

    enum ScrollAxis {
        case horizontal, vertical
    }
    var regions: [LoopSection.ID: WaveformRegionLayer] = [:]
    /// The loop phase the loops were last laid out for (display-link ticks compare it).
    var livePhase: LoopPhase?

    init(controller: LoopWaveformController, cornerRadius: CGFloat) {
        self.controller = controller
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setUpLayers()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Waveform", comment: "Accessibility label of the loop editor's waveform"))
        setAccessibilityIdentifier("loops.waveform")
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    /// Width of the time area (the viewport's width).
    var timeWidth: Double { max(0, Double(bounds.width - 2 * Self.timeInset)) }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func setUpLayers() {
        guard let root = layer else { return }
        background.cornerRadius = cornerRadius
        root.masksToBounds = true // a playhead moving past an edge stays inside the lane
        regionContainer.masksToBounds = true
        tintContainer.masksToBounds = true
        envelope.lineWidth = 0
        shimmerClip.masksToBounds = true
        shimmerClip.addSublayer(shimmer)
        shimmer.startPoint = CGPoint(x: 0, y: 0.5)
        shimmer.endPoint = CGPoint(x: 1, y: 0.5)
        message.alignmentMode = .center
        message.font = NSFont.preferredFont(forTextStyle: .caption1)
        message.fontSize = NSFont.preferredFont(forTextStyle: .caption1).pointSize
        message.isWrapped = true
        pending.lineWidth = 1
        pending.lineDashPattern = [3, 2]
        draftLayer.lineWidth = 1
        draftLayer.lineDashPattern = [3, 2]
        for sublayer in [background, tintContainer, placeholderLine, shimmerClip, envelope, regionContainer, draftLayer, draftHandles, pending,
                         message, ghostPlayhead, playhead] {
            root.addSublayer(sublayer)
        }
        addButton.controlSize = .small
        addButton.bezelStyle = .push
        addButton.imagePosition = .imageLeading
        addButton.isHidden = true
        addButton.target = self
        addButton.action = #selector(addDraftClicked(_:))
        addButton.setAccessibilityIdentifier("loops.waveform.addSelection")
        addSubview(addButton)
        followButton.controlSize = .mini
        followButton.bezelStyle = .push
        followButton.isHidden = true
        followButton.target = self
        followButton.action = #selector(followClicked(_:))
        followButton.toolTip = String(localized: "Follow the playhead (F)", comment: "Help tag of the waveform's Follow button")
        followButton.setAccessibilityLabel(String(localized: "Follow Playhead", comment: "Accessibility label of the waveform's Follow button"))
        followButton.setAccessibilityIdentifier("loops.waveform.follow")
        addSubview(followButton)
    }

    // MARK: Updates

    /// Redraws what `changes` touch (all of it after a layout or an appearance change).
    func redraw(_ changes: LoopWaveformController.Changes) {
        if changes.contains(.peaks) || changes.contains(.viewport) { drawEnvelope() }
        if !changes.isDisjoint(with: [.peaks, .viewport, .loops, .playback, .pointer]) { layoutRegions() }
        if !changes.isDisjoint(with: [.viewport, .loops, .pointer]) { drawDraft() }
        if changes.contains(.pointer) || changes.contains(.viewport) { showGhostPlayhead(at: controller.scrubTime) }
        if changes.contains(.viewport) { applyRubberBand() }
        // VoiceOver hears about loading, edits and zooms, but not every frame of an animation.
        if !changes.isDisjoint(with: [.peaks, .viewport, .loops]), controller.animation == nil, controller.gesture?.isDragging != true {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
        alphaValue = controller.content.isInteractive ? 1 : 0.5
    }

    override func layout() {
        super.layout()
        let scale = scale
        for sublayer in [background, tintContainer, regionContainer, envelope, placeholderLine, shimmerClip, shimmer, message, pending, playhead,
                         draftLayer, draftHandles, ghostPlayhead] {
            sublayer.contentsScale = scale
        }
        for sublayer in [background, tintContainer, regionContainer, envelope, pending, draftLayer, draftHandles] {
            sublayer.frame = bounds
        }
        playhead.bounds = CGRect(x: 0, y: 0, width: 2, height: bounds.height)
        playhead.position.y = bounds.height / 2
        // A new width redraws everything through the controller's change; otherwise draw here (once either way).
        if !controller.resize(width: timeWidth) { redraw([.peaks, .viewport, .loops]) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyPalette()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    /// Re-resolves the colours (appearance, Increase Contrast, Reduce Motion) and redraws.
    func applyPalette() {
        palette = WaveformPalette.resolve(for: effectiveAppearance)
        background.backgroundColor = palette.laneBackground
        envelope.fillColor = palette.envelope
        placeholderLine.backgroundColor = palette.placeholderLine
        message.foregroundColor = palette.secondaryLabel
        pending.fillColor = palette.fill(.pending)
        pending.strokeColor = palette.accent
        playhead.backgroundColor = palette.accent
        playhead.borderColor = palette.background
        playhead.borderWidth = palette.increasedContrast ? 1 : 0
        ghostPlayhead.backgroundColor = palette.accent(alpha: 0.5)
        draftHandles.fillColor = palette.accent
        draftHandles.strokeColor = palette.background
        shimmer.colors = [NSColor.clear.cgColor, palette.shimmer, NSColor.clear.cgColor]
        for region in regions.values { region.invalidate() }
        redraw([.peaks, .viewport, .loops])
    }

    // MARK: Envelope and placeholder

    private func drawEnvelope() {
        // Instruments › Points of Interest: the gesture budget's "Waveform draw" interval (§8).
        let signposter = Log.signposter
        let interval = signposter.beginInterval("Waveform draw")
        defer { signposter.endInterval("Waveform draw", interval) }
        let height = bounds.height
        let timeArea = CGRect(x: Self.timeInset, y: 0, width: CGFloat(timeWidth), height: height)
        var decodedEndX = timeArea.minX
        if let peaks = controller.waveform.peaks {
            let (path, endX) = WaveformEnvelopePath.make(
                peaks: peaks, viewport: controller.viewport, originX: timeArea.minX, midY: height / 2, height: height - 4,
                displayScale: scale, normalization: controller.normalization
            )
            envelope.path = path
            decodedEndX = endX
            if !path.isEmpty { controller.didPaintEnvelope() }
        } else {
            envelope.path = nil
        }

        var isComplete = false
        var isLoading = false
        switch controller.waveform {
        case .complete: isComplete = true
        case .loading: isLoading = true
        case .failed: break
        }
        if case .failed(let error) = controller.waveform { showMessage(error.localizedDescription) } else { showMessage(nil) }

        // The undecoded part: a centre line, plus the shimmer while loading (§3.7).
        let undecoded = CGRect(x: decodedEndX, y: 0, width: max(0, timeArea.maxX - decodedEndX), height: height)
        placeholderLine.isHidden = isComplete || undecoded.width <= 0
        placeholderLine.frame = CGRect(x: undecoded.minX, y: (height - 1 / scale) / 2, width: undecoded.width, height: 1 / scale)
        updateShimmer(in: undecoded, isLoading: isLoading && undecoded.width > 0)
    }

    private func updateShimmer(in rect: CGRect, isLoading: Bool) {
        shimmerClip.isHidden = !isLoading
        guard isLoading else {
            shimmer.removeAllAnimations()
            return
        }
        shimmerClip.frame = rect
        let bandWidth = max(40, bounds.width * 0.4)
        shimmer.frame = CGRect(x: -bandWidth, y: 0, width: bandWidth, height: rect.height)
        if palette.reduceMotion {
            shimmer.removeAllAnimations()
            shimmer.frame = CGRect(x: 0, y: 0, width: rect.width, height: rect.height)
            shimmer.opacity = 0.35
        } else if shimmer.animation(forKey: "sweep") == nil {
            shimmer.opacity = 1
            // Run by the render server: no main-thread work per frame.
            let sweep = CABasicAnimation(keyPath: "position.x")
            sweep.fromValue = -bandWidth / 2
            sweep.toValue = bounds.width + bandWidth / 2
            sweep.duration = 1.2
            sweep.repeatCount = .infinity
            shimmer.add(sweep, forKey: "sweep")
        }
    }

    private func showMessage(_ text: String?) {
        message.isHidden = text == nil
        guard let text else { return }
        message.string = text
        let height = message.fontSize + 4
        message.frame = CGRect(x: 8, y: (bounds.height - height) / 2 - height / 2 - 2, width: max(0, bounds.width - 16), height: height)
    }

    // MARK: Ticks

    /// Moves the playhead (and the pending band of a marked start) to `time`; called on display-link ticks and changes.
    /// - Parameters:
    ///   - target: where the playhead will be after `duration` while playing; it moves there on its own (render server).
    func showPlayhead(at time: TimeInterval, movingTo target: TimeInterval? = nil, over duration: TimeInterval = 0) {
        let viewport = controller.viewport
        let x = Self.timeInset + CGFloat(viewport.x(for: time))
        let isHidden = x < Self.timeInset - 1 || x > bounds.width - Self.timeInset + 1 || viewport.duration <= 0
        if playhead.isHidden != isHidden { playhead.isHidden = isHidden }
        playhead.movePlayhead(x: x.rounded(toScale: scale), to: target.map { Self.timeInset + CGFloat(viewport.x(for: $0)) },
                              over: duration)

        // A marked start's band grows with the playhead, moved the same way (render server between re-syncs).
        if let start = controller.markedStart {
            func band(to end: TimeInterval) -> CGPath {
                let a = Self.timeInset + CGFloat(viewport.x(for: min(start, end)))
                let b = Self.timeInset + CGFloat(viewport.x(for: max(start, end)))
                return CGPath(roundedRect: CGRect(x: a, y: 1, width: max(3, b - a), height: bounds.height - 2),
                              cornerWidth: 4, cornerHeight: 4, transform: nil)
            }
            pending.removeAnimation(forKey: "grow")
            pending.isHidden = false
            if let target, duration > 0, target != time {
                pending.path = band(to: target)
                let grow = CABasicAnimation(keyPath: "path")
                grow.fromValue = band(to: time)
                grow.toValue = pending.path
                grow.duration = duration
                grow.timingFunction = CAMediaTimingFunction(name: .linear)
                pending.add(grow, forKey: "grow")
            } else {
                pending.path = band(to: time)
            }
        } else {
            pending.isHidden = true
        }

        // The playing loop's live text ("2 of 3", "again in 2 sec") changes a few times a second at most: compare the
        // phase (cheap) and lay the loops out again only when it changed.
        let phase = controller.tickPhase
        if phase != livePhase {
            livePhase = phase
            layoutRegions()
        }
    }

}

extension CGFloat {
    /// Rounded to the nearest device pixel.
    func rounded(toScale scale: CGFloat) -> CGFloat {
        scale > 0 ? (self * scale).rounded() / scale : self
    }
}
