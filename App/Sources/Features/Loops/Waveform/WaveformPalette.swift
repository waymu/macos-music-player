import AppKit
import PlayerCore

/// The resolved colours and accessibility display options of a waveform surface (§3.8). `CGColor`s don't follow the
/// appearance by themselves, so the views resolve a new palette when the appearance or the display options change.
struct WaveformPalette {
    var isDark = false
    var increasedContrast = false
    var reduceMotion = false
    var accent = NSColor.controlAccentColor.cgColor
    /// The loop playing now (LoopsStyle.activeLoopColor).
    var activeLoop = NSColor.systemOrange.cgColor
    var laneBackground = NSColor.quaternarySystemFill.cgColor
    var envelope = NSColor.secondaryLabelColor.cgColor
    var majorTick = NSColor.secondaryLabelColor.cgColor
    var minorTick = NSColor.tertiaryLabelColor.cgColor
    var label = NSColor.labelColor.cgColor
    var secondaryLabel = NSColor.secondaryLabelColor.cgColor
    var chipBackground = NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor
    var background = NSColor.windowBackgroundColor.cgColor
    var dim = NSColor.quaternaryLabelColor.cgColor
    var placeholderLine = NSColor.tertiaryLabelColor.cgColor
    var shimmer = NSColor.labelColor.withAlphaComponent(0.08).cgColor

    /// The palette for `appearance` and the current accessibility display options.
    static func resolve(for appearance: NSAppearance) -> WaveformPalette {
        var palette = WaveformPalette()
        let workspace = NSWorkspace.shared
        palette.increasedContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        palette.reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
        appearance.performAsCurrentDrawingAppearance {
            palette.isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            palette.accent = NSColor.controlAccentColor.cgColor
            palette.activeLoop = LoopsStyle.activeLoopColor().cgColor
            palette.laneBackground = NSColor.quaternarySystemFill.cgColor
            // Translucent, so loop tints show through even where the envelope is at full scale (§3.2, §3.5).
            palette.envelope = NSColor.labelColor.withAlphaComponent(palette.increasedContrast ? 0.75 : 0.45).cgColor
            palette.majorTick = (palette.increasedContrast ? NSColor.labelColor : .secondaryLabelColor).cgColor
            palette.minorTick = (palette.increasedContrast ? NSColor.labelColor : .tertiaryLabelColor).cgColor
            palette.label = NSColor.labelColor.cgColor
            palette.secondaryLabel = NSColor.secondaryLabelColor.cgColor
            palette.chipBackground = NSColor.windowBackgroundColor.withAlphaComponent(0.85).cgColor
            palette.background = NSColor.windowBackgroundColor.cgColor
            palette.dim = NSColor.quaternaryLabelColor.cgColor
            palette.placeholderLine = NSColor.tertiaryLabelColor.cgColor
            palette.shimmer = NSColor.labelColor.withAlphaComponent(palette.isDark ? 0.10 : 0.07).cgColor
        }
        return palette
    }

    /// A loop band's fill (LoopsStyle's opacities: accent, the playing loop's own colour, or grey while Loops are off).
    func fill(_ band: LoopsStyle.Band) -> CGColor {
        let opacity = LoopsStyle.fillOpacity(band, isDark: isDark, increasedContrast: increasedContrast)
        let base = band == .off ? NSColor.secondaryLabelColor.cgColor : band == .active ? activeLoop : accent
        return base.copy(alpha: opacity) ?? base
    }

    func accent(alpha: CGFloat) -> CGColor {
        accent.copy(alpha: alpha) ?? accent
    }

    /// The label-chip font: `.caption2`, semibold, monospaced digits (§3.5).
    static let chipFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .semibold)

    /// The width of `text` in `font`, in points.
    /// Cached: drags and animations lay the loops out every frame, and the same few label texts come back.
    static func width(of text: String, font: NSFont) -> Double {
        let key = "\(font.pointSize)|\(font.fontName)|\(text)"
        if let width = widthCache[key] { return width }
        let width = Double(ceil((text as NSString).size(withAttributes: [.font: font]).width))
        if widthCache.count > 500 { widthCache.removeAll(keepingCapacity: true) }
        widthCache[key] = width
        return width
    }

    private static var widthCache: [String: Double] = [:]
}

/// Layers with implicit animations turned off: every change is drawn at once, as the spec's layers need (§7.4).
func makeStillLayer<Layer: CALayer>(_ type: Layer.Type = CALayer.self) -> Layer {
    let layer = Layer()
    layer.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "path": NSNull(), "hidden": NSNull(),
                     "opacity": NSNull(), "backgroundColor": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(),
                     "contents": NSNull(), "string": NSNull(), "borderColor": NSNull(), "borderWidth": NSNull(),
                     "sublayers": NSNull(), "zPosition": NSNull()]
    return layer
}

extension CALayer {
    /// Puts a playhead layer's x at `x`, or moves it linearly from `x` to `targetX` over `duration`: the render server
    /// animates the move, so a playing song wakes the app only for the next re-sync (§7.4, as built).
    func movePlayhead(x: CGFloat, to targetX: CGFloat?, over duration: TimeInterval) {
        removeAnimation(forKey: "playhead")
        guard let targetX, duration > 0, abs(targetX - x) > 0.01 else {
            if position.x != x { position.x = x }
            return
        }
        position.x = targetX // where it rests if no re-sync comes
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = x
        move.toValue = targetX
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .linear)
        add(move, forKey: "playhead")
    }
}
