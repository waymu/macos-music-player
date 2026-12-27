import AppKit
import PlayerCore

/// The time ruler above the lane (docs/design/loop-waveform-editor.md §3.3, §3.4): major and minor ticks with adaptive
/// spacing (``WaveformRuler``), `.caption2` labels 3 pt right of the major ticks, and the playhead's 7 pt triangle.
/// Hidden from accessibility: the playhead slider says the same (§6). Drawing only (commit 5).
final class WaveformRulerView: NSView {
    let controller: LoopWaveformController
    private let minimumLabelSpacing: Double
    private var palette = WaveformPalette()
    private let majorTicks = makeStillLayer(CAShapeLayer.self)
    private let minorTicks = makeStillLayer(CAShapeLayer.self)
    private let playhead = makeStillLayer(CAShapeLayer.self)
    private var labels: [CATextLayer] = []
    /// The time chip: the time under the pointer, a scrub's time, or a drag's "Start 0:42.31" (§3.3, §4.2).
    private let chip = makeStillLayer(CATextLayer.self)
    private var hoverTime: TimeInterval?

    static let majorTickLength: CGFloat = 6
    static let minorTickLength: CGFloat = 3
    static let triangleSize: CGFloat = 7

    init(controller: LoopWaveformController, minimumLabelSpacing: Double) {
        self.controller = controller
        self.minimumLabelSpacing = minimumLabelSpacing
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for sublayer in [minorTicks, majorTicks, playhead] {
            sublayer.lineWidth = 1
            layer?.addSublayer(sublayer)
        }
        chip.font = WaveformPalette.rulerFont
        chip.fontSize = WaveformPalette.rulerFont.pointSize
        chip.alignmentMode = .center
        chip.cornerRadius = 3
        chip.isHidden = true
        chip.zPosition = 10
        layer?.addSublayer(chip)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    override func layout() {
        super.layout()
        for sublayer in [majorTicks, minorTicks] {
            sublayer.frame = bounds
            sublayer.contentsScale = scale
        }
        // The playhead: a fixed shape moved by its position on ticks (never redrawn while playing).
        let size = Self.triangleSize
        playhead.contentsScale = scale
        playhead.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        playhead.anchorPoint = CGPoint(x: 0.5, y: 1)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: size, y: 0))
        path.addLine(to: CGPoint(x: size / 2, y: size))
        path.closeSubpath()
        playhead.path = path
        redraw([.viewport])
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
        majorTicks.strokeColor = palette.majorTick
        minorTicks.strokeColor = palette.minorTick
        playhead.fillColor = palette.accent
        playhead.strokeColor = palette.increasedContrast ? palette.background : nil
        for label in labels { label.foregroundColor = palette.secondaryLabel }
        chip.foregroundColor = palette.label
        chip.backgroundColor = palette.background
        redraw([.viewport])
    }

    func redraw(_ changes: LoopWaveformController.Changes) {
        if !changes.isDisjoint(with: [.pointer, .viewport]) { updateChip() }
        if changes.contains(.viewport) {
            layer?.sublayerTransform = CATransform3DMakeTranslation(-CGFloat(controller.rubberBandOffset), 0, 0) // the rubber band
        }
        guard changes.contains(.viewport), bounds.width > 0 else { return }
        let viewport = controller.viewport
        guard viewport.duration > 0, viewport.pointsPerSecond > 0 else {
            majorTicks.path = nil
            minorTicks.path = nil
            for label in labels { label.isHidden = true }
            return
        }
        let step = WaveformRuler.step(pointsPerSecond: viewport.pointsPerSecond, minimumSpacing: minimumLabelSpacing)
        let inset = WaveformLaneView.timeInset
        let bottom = bounds.height
        let pixel = 1 / scale
        func x(_ time: TimeInterval) -> CGFloat {
            (inset + CGFloat(viewport.x(for: time))).rounded(toScale: scale) + pixel / 2
        }

        let minor = CGMutablePath()
        if let minorStep = step.minor, minorStep > 0 {
            let perMajor = max(1, Int((step.major / minorStep).rounded())) // every perMajor-th minor tick is a major one
            var index = Int((viewport.startTime / minorStep).rounded(.down))
            while Double(index) * minorStep <= min(viewport.endTime, viewport.duration) {
                let time = Double(index) * minorStep
                if time >= 0, index % perMajor != 0 {
                    minor.move(to: CGPoint(x: x(time), y: bottom))
                    minor.addLine(to: CGPoint(x: x(time), y: bottom - Self.minorTickLength))
                }
                index += 1
            }
        }
        minorTicks.path = minor

        let major = CGMutablePath()
        var used = 0
        var index = (viewport.startTime / step.major).rounded(.down)
        let font = WaveformPalette.rulerFont
        while index * step.major <= min(viewport.endTime, viewport.duration) {
            let time = index * step.major
            index += 1
            guard time >= 0 else { continue }
            let tickX = x(time)
            major.move(to: CGPoint(x: tickX, y: bottom))
            major.addLine(to: CGPoint(x: tickX, y: bottom - Self.majorTickLength))
            let text = WaveformRuler.label(for: time, format: step.format, duration: viewport.duration)
            let width = CGFloat(WaveformPalette.width(of: text, font: font))
            guard tickX + 3 + width <= bounds.width else { continue } // clipped labels are skipped
            let label = labelLayer(at: used)
            used += 1
            label.string = text
            label.frame = CGRect(x: tickX + 3, y: 0, width: width + 1, height: min(bounds.height, font.pointSize + 3))
            label.isHidden = false
        }
        majorTicks.path = major
        for label in labels.dropFirst(used) { label.isHidden = true }
    }

    private func labelLayer(at index: Int) -> CATextLayer {
        if index < labels.count { return labels[index] }
        let label = makeStillLayer(CATextLayer.self)
        label.font = WaveformPalette.rulerFont
        label.fontSize = WaveformPalette.rulerFont.pointSize
        label.contentsScale = scale
        label.foregroundColor = palette.secondaryLabel
        layer?.addSublayer(label)
        labels.append(label)
        return label
    }

    // MARK: Time chip and scrubbing

    /// The pointer hovers over the lane at `time` (`nil`: it left).
    func showHoverTime(_ time: TimeInterval?) {
        hoverTime = time
        updateChip()
    }

    /// Shows the drag's text, else the scrub's time, else the hovered time, centred on its x and kept inside.
    private func updateChip() {
        let controller = controller
        var text: String?
        var time: TimeInterval?
        if let drag = controller.dragChipText, let gesture = controller.gesture {
            text = drag
            time = gesture.currentTime
        } else if let scrub = controller.scrubTime {
            text = LoopText.preciseTime(scrub)
            time = scrub
        } else if let hoverTime, controller.viewport.duration > 0 {
            text = LoopText.preciseTime(hoverTime)
            time = hoverTime
        }
        guard let text, let time else {
            chip.isHidden = true
            return
        }
        chip.contentsScale = scale
        chip.string = text
        let width = CGFloat(WaveformPalette.width(of: text, font: WaveformPalette.rulerFont)) + 8
        let x = WaveformLaneView.timeInset + CGFloat(controller.viewport.x(for: time))
        let left = min(max(0, x - width / 2), max(0, bounds.width - width))
        chip.frame = CGRect(x: left, y: 0, width: width, height: min(bounds.height, WaveformPalette.rulerFont.pointSize + 4))
        chip.isHidden = false
    }

    override func mouseDown(with event: NSEvent) {
        controller.scrub(toLaneX: laneX(event))
    }

    override func mouseDragged(with event: NSEvent) {
        controller.scrub(toLaneX: laneX(event))
    }

    override func mouseUp(with event: NSEvent) {
        controller.endScrub()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    private func laneX(_ event: NSEvent) -> Double {
        Double(convert(event.locationInWindow, from: nil).x - WaveformLaneView.timeInset)
    }

    /// Moves the playhead's triangle, or lets it move on its own to `target` over `duration` while playing.
    func showPlayhead(at time: TimeInterval, movingTo target: TimeInterval? = nil, over duration: TimeInterval = 0) {
        let viewport = controller.viewport
        let x = WaveformLaneView.timeInset + CGFloat(viewport.x(for: time))
        let isHidden = viewport.duration <= 0 || x < 0 || x > bounds.width
        if playhead.isHidden != isHidden { playhead.isHidden = isHidden }
        if playhead.position.y != bounds.height { playhead.position.y = bounds.height }
        playhead.movePlayhead(x: x.rounded(toScale: scale),
                              to: target.map { WaveformLaneView.timeInset + CGFloat(viewport.x(for: $0)) }, over: duration)
    }
}
