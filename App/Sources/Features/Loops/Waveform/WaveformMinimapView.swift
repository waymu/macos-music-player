import AppKit
import PlayerCore

/// The overview strip (docs/design/loop-waveform-editor.md §3.6): the whole song's envelope at 50%, the loops as 4 pt
/// bands along the bottom, a 1 pt playhead, and the visible range as a rectangle with the rest dimmed. The envelope is
/// redrawn only when peaks arrive or the width changes; scrolling moves only the rectangle. Drawing only (commit 5).
final class WaveformMinimapView: NSView {
    let controller: LoopWaveformController
    private var palette = WaveformPalette()
    private let envelope = makeStillLayer(CAShapeLayer.self)
    private let bands = makeStillLayer(CAShapeLayer.self)
    private let dim = makeStillLayer(CAShapeLayer.self)
    private let visibleRange = makeStillLayer()
    private let playhead = makeStillLayer()
    /// The width and peaks the envelope was last built for.
    private var envelopeKey: (width: CGFloat, frames: Int)?
    /// A drag on the minimap: what it grabbed and where (in song time) it started.
    private var drag: (part: Part, startTime: TimeInterval, viewStart: TimeInterval)?

    /// What a press on the minimap grabs (§4.2, §4.3: edges within ±6 pt win).
    private enum Part {
        case startEdge, endEdge, body, outside
    }

    init(controller: LoopWaveformController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        envelope.opacity = 0.5
        dim.fillRule = .evenOdd
        visibleRange.cornerRadius = 3
        for sublayer in [envelope, bands, dim, visibleRange, playhead] {
            layer?.addSublayer(sublayer)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "Visible part", comment: "Accessibility label of the waveform's overview"))
        setAccessibilityIdentifier("loops.waveform.minimap")
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    private var timeArea: CGRect {
        CGRect(x: WaveformLaneView.timeInset, y: 0, width: max(0, bounds.width - 2 * WaveformLaneView.timeInset), height: bounds.height)
    }

    /// The fitted mapping of the whole song onto the strip.
    private var overview: WaveformViewport {
        WaveformViewport(duration: controller.viewport.duration, width: Double(timeArea.width))
    }

    override func layout() {
        super.layout()
        for sublayer in [envelope, bands, dim, visibleRange] {
            sublayer.frame = bounds
            sublayer.contentsScale = scale
        }
        playhead.contentsScale = scale
        envelopeKey = nil
        redraw([.peaks, .viewport, .loops])
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true // a move between 1x and 2x displays: redraw at the new scale
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyPalette()
    }

    func applyPalette() {
        palette = WaveformPalette.resolve(for: effectiveAppearance)
        envelope.fillColor = palette.envelope
        dim.fillColor = palette.dim
        visibleRange.borderColor = palette.accent
        visibleRange.borderWidth = palette.increasedContrast ? 2 : 1.5
        visibleRange.backgroundColor = palette.accent(alpha: 0.12)
        playhead.backgroundColor = palette.accent
        envelopeKey = nil
        redraw([.peaks, .viewport, .loops])
    }

    func redraw(_ changes: LoopWaveformController.Changes) {
        guard bounds.width > 0 else { return }
        if changes.contains(.peaks) || changes.contains(.viewport) { drawEnvelope() }
        if !changes.isDisjoint(with: [.viewport, .loops]) { drawBands() }
        if changes.contains(.viewport) { drawVisibleRange() }
    }

    private func drawEnvelope() {
        guard let peaks = controller.waveform.peaks else {
            envelope.path = nil
            envelopeKey = nil
            return
        }
        let key = (width: bounds.width, frames: peaks.frameCount)
        if let envelopeKey, envelopeKey.width == key.width, envelopeKey.frames == key.frames { return }
        envelopeKey = key
        envelope.path = WaveformEnvelopePath.make(
            peaks: peaks, viewport: overview, originX: timeArea.minX, midY: (bounds.height - 4) / 2, height: bounds.height - 6,
            displayScale: scale, normalization: controller.normalization
        ).path
    }

    private func drawBands() {
        let content = controller.content
        let overview = overview
        let isEnabled = content.loops?.isEnabled == true
        let path = CGMutablePath()
        let activePath = CGMutablePath()
        for section in content.loops?.sections ?? [] where !LoopText.isPastEnd(section, duration: overview.duration) {
            let x0 = timeArea.minX + CGFloat(overview.x(for: section.start))
            let x1 = timeArea.minX + CGFloat(overview.x(for: section.end))
            let rect = CGRect(x: x0, y: bounds.height - 4, width: max(1, x1 - x0), height: 4)
            if isEnabled, section.id == content.activeLoopID { activePath.addRect(rect) } else { path.addRect(rect) }
        }
        bands.path = path
        bands.fillColor = palette.fill(isEnabled ? .other : .off)
        // The playing loop is drawn in the stronger fill on top (one extra sublayer keeps this to two paths).
        let active = bands.sublayers?.first as? CAShapeLayer ?? {
            let layer = makeStillLayer(CAShapeLayer.self)
            bands.addSublayer(layer)
            return layer
        }()
        active.frame = bands.bounds
        active.contentsScale = scale
        active.path = activePath
        active.fillColor = palette.fill(.active)
    }

    private func drawVisibleRange() {
        let viewport = controller.viewport
        let overview = overview
        let x0 = timeArea.minX + CGFloat(overview.x(for: viewport.startTime))
        let x1 = timeArea.minX + CGFloat(overview.x(for: viewport.endTime))
        let width = max(8, x1 - x0)
        let rect = CGRect(x: min(x0, bounds.width - width), y: 0.75, width: width, height: bounds.height - 1.5)
        visibleRange.frame = rect
        let outside = CGMutablePath()
        outside.addRect(bounds)
        outside.addRoundedRect(in: rect, cornerWidth: 3, cornerHeight: 3)
        dim.path = outside
    }

    // MARK: Pointer (§4.2)

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    private func time(_ event: NSEvent) -> TimeInterval {
        let x = Double(convert(event.locationInWindow, from: nil).x - timeArea.minX)
        return min(max(0, overview.time(at: x)), controller.viewport.duration)
    }

    private func part(at event: NSEvent) -> Part {
        let x = convert(event.locationInWindow, from: nil).x
        let rect = visibleRange.frame
        if abs(x - rect.minX) <= 6 { return .startEdge }
        if abs(x - rect.maxX) <= 6 { return .endEdge }
        return rect.minX...rect.maxX ~= x ? .body : .outside
    }

    override func mouseDown(with event: NSEvent) {
        guard controller.viewport.duration > 0 else { return }
        let part = part(at: event)
        drag = (part, time(event), controller.viewport.startTime)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag, controller.viewport.duration > 0 else { return }
        let now = time(event)
        switch drag.part {
        case .body:
            controller.scrollMinimap(toStartTime: drag.viewStart + (now - drag.startTime))
        case .startEdge, .endEdge:
            controller.resizeMinimap(movingEdge: drag.part == .startEdge, to: now)
        case .outside:
            // Jump there, then pan like the rectangle.
            controller.scrollMinimap(toStartTime: now - controller.viewport.visibleDuration / 2)
            drag = (.body, now, controller.viewport.startTime)
            self.drag = drag
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil }
        if let drag, drag.part == .outside {
            controller.centreMinimap(on: time(event), at: CACurrentMediaTime())
        }
    }

    /// Pinch and scroll over the minimap work as over the lane, anchored at the rectangle's centre.
    override func magnify(with event: NSEvent) {
        controller.zoom(by: 1 + Double(event.magnification), around: controller.viewport.width / 2)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            var delta = Double(event.scrollingDeltaY)
            if event.isDirectionInvertedFromDevice { delta = -delta }
            guard delta != 0 else { return }
            let factor = event.hasPreciseScrollingDeltas ? exp(delta * 0.01) : pow(1.25, delta > 0 ? 1 : -1)
            controller.zoom(by: factor, around: controller.viewport.width / 2)
        } else if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            controller.pan(by: -Double(event.scrollingDeltaX), elastic: false)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }

    // MARK: Accessibility (§6): a slider over the visible range; ± pans by half of it

    override func isAccessibilityElement() -> Bool { !isHidden }

    override func accessibilityValue() -> Any? {
        let viewport = controller.viewport
        return String(localized: "\(LoopText.time(viewport.startTime)) to \(LoopText.time(viewport.endTime))",
                      comment: "Accessibility value of the waveform's overview: the visible range")
    }

    override func accessibilityPerformIncrement() -> Bool {
        controller.scrollMinimap(toStartTime: controller.viewport.startTime + controller.viewport.visibleDuration / 2)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        controller.scrollMinimap(toStartTime: controller.viewport.startTime - controller.viewport.visibleDuration / 2)
        NSAccessibility.post(element: self, notification: .valueChanged)
        return true
    }

    /// Moves the 1 pt playhead (display-link ticks).
    func showPlayhead(at time: TimeInterval, movingTo target: TimeInterval? = nil, over duration: TimeInterval = 0) {
        let overview = overview
        let x = timeArea.minX + CGFloat(overview.x(for: time))
        let isHidden = controller.viewport.duration <= 0
        if playhead.isHidden != isHidden { playhead.isHidden = isHidden }
        let size = CGRect(x: 0, y: 0, width: 1, height: bounds.height)
        if playhead.bounds != size {
            playhead.bounds = size
            playhead.position.y = bounds.height / 2
        }
        playhead.movePlayhead(x: x.rounded(toScale: scale) + 0.5, to: target.map { timeArea.minX + CGFloat(overview.x(for: $0)) + 0.5 },
                              over: duration)
    }
}
