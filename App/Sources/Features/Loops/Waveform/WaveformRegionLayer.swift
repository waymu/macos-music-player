import AppKit
import PlayerCore

/// The drawn shape of one loop on the waveform lane (docs/design/loop-waveform-editor.md §3.5): its tint over the full
/// lane height, its edges and label chip, plus the handles when it's selected and the end ticks when it's playing.
/// Pooled by the lane (one per visible loop); only frames, colours and text change. A plain class owning a container
/// layer rather than a `CALayer` subclass: Core Animation's nonisolated initializers don't mix with main-actor state.
final class WaveformRegionLayer {
    struct Appearance: Equatable {
        var x0: CGFloat
        var x1: CGFloat
        var band: LoopsStyle.Band
        var isActive: Bool
        var isSelected: Bool
        /// The selected edge (keyboard nudges move it): its handle gets a focus ring (§3.5).
        var selectedEdge: LoopHit.Part? = nil
        /// The chip's text and top-left corner, or `nil` when no form of the label fits.
        var label: String?
        var labelOrigin: CGPoint = .zero
    }

    static let handleWidth: CGFloat = 6
    static let tickLength: CGFloat = 12
    static let chipHeight: CGFloat = 14

    /// The tint, drawn under the envelope (§3.1); the lane adds it to its tint container.
    let tint = makeStillLayer()
    /// Edges, outline, ticks, handles and the chip, drawn over the envelope; the lane adds it above the envelope.
    let layer = makeStillLayer()
    private let startEdge = makeStillLayer()
    private let endEdge = makeStillLayer()
    private let startTick = makeStillLayer()
    private let endTick = makeStillLayer()
    private let outline = makeStillLayer()
    private let startHandle = makeStillLayer()
    private let endHandle = makeStillLayer()
    private let chip = makeStillLayer(CATextLayer.self)
    private var shown: (appearance: Appearance, height: CGFloat, scale: CGFloat)?

    init() {
        for sublayer in [outline, startEdge, endEdge, startTick, endTick, chip, startHandle, endHandle] {
            layer.addSublayer(sublayer)
        }
        for handle in [startHandle, endHandle] {
            handle.cornerRadius = Self.handleWidth / 2
            handle.borderWidth = 1
        }
        chip.font = WaveformPalette.chipFont
        chip.fontSize = WaveformPalette.chipFont.pointSize
        chip.alignmentMode = .center
        chip.cornerRadius = 3
        chip.truncationMode = .none
    }

    /// Lays the loop out in a lane of `height` points (its own coordinate space starts at the lane's top-left).
    func apply(_ appearance: Appearance, height: CGFloat, palette: WaveformPalette, scale: CGFloat) {
        if let shown, shown.appearance == appearance, shown.height == height, shown.scale == scale { return }
        shown = (appearance, height, scale)
        for sublayer in [layer, tint, outline, startEdge, endEdge, startTick, endTick, startHandle, endHandle] {
            sublayer.contentsScale = scale
        }
        let width = max(1 / scale, appearance.x1 - appearance.x0)
        layer.frame = CGRect(x: appearance.x0, y: 0, width: width, height: height)
        tint.frame = layer.frame
        let bounds = layer.bounds
        tint.backgroundColor = palette.fill(appearance.band)

        // Edges: 1 pt accent at 60%; the playing loop's are 1.5 pt full accent with 12 pt ticks at the top.
        let edgeWidth: CGFloat = appearance.isActive ? 2 : 1
        let edgeColor = appearance.band == .off ? palette.secondaryLabel : palette.accent(alpha: appearance.isActive ? 1 : 0.6)
        startEdge.frame = CGRect(x: 0, y: 0, width: edgeWidth, height: height)
        endEdge.frame = CGRect(x: width - edgeWidth, y: 0, width: edgeWidth, height: height)
        for edge in [startEdge, endEdge] { edge.backgroundColor = appearance.isActive ? palette.activeLoop : edgeColor }
        for tick in [startTick, endTick] {
            tick.isHidden = !appearance.isActive
            tick.backgroundColor = palette.activeLoop
        }
        startTick.frame = CGRect(x: 0, y: 0, width: min(Self.tickLength, width / 2), height: 2)
        endTick.frame = CGRect(x: max(width / 2, width - Self.tickLength), y: 0, width: min(Self.tickLength, width / 2), height: 2)

        // Selected: an outline and two capsule handles. Increase Contrast outlines every loop.
        // The playing loop: a solid 2 pt outline in its colour, so it reads without colour too (with its ▶ label).
        outline.frame = bounds
        outline.borderWidth = appearance.isActive ? 2 : appearance.isSelected || palette.increasedContrast ? 1 : 0
        outline.borderColor = appearance.isActive ? palette.activeLoop : palette.accent
        for (handle, x, part) in [(startHandle, 0.0, LoopHit.Part.start), (endHandle, width, .end)] {
            handle.isHidden = !appearance.isSelected
            handle.frame = CGRect(x: x - Self.handleWidth / 2, y: 0, width: Self.handleWidth, height: height)
            handle.backgroundColor = palette.accent
            let isFocused = appearance.selectedEdge == part
            handle.borderColor = isFocused ? NSColor.keyboardFocusIndicatorColor.cgColor : palette.background
            handle.borderWidth = isFocused ? 2 : 1
        }

        if let label = appearance.label {
            chip.isHidden = false
            chip.contentsScale = scale
            chip.string = label
            chip.foregroundColor = appearance.isActive ? NSColor.white.cgColor : palette.label
            chip.backgroundColor = appearance.isActive ? palette.activeLoop : palette.chipBackground
            let textWidth = CGFloat(WaveformPalette.width(of: label, font: WaveformPalette.chipFont))
            chip.frame = CGRect(x: appearance.labelOrigin.x - appearance.x0, y: appearance.labelOrigin.y,
                                width: textWidth + 6, height: Self.chipHeight)
        } else {
            chip.isHidden = true
        }
    }

    /// Forces the next ``apply(_:height:palette:scale:)`` to redraw (after an appearance change).
    func invalidate() {
        shown = nil
    }
}
