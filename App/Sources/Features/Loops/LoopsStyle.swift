import AppKit
import SwiftUI

/// Shared visual constants of the Loops UI (spec §9).
enum LoopsStyle {
    /// The Loops symbol (player-bar button, inspector, status, empty state).
    static let symbol = "point.forward.to.point.capsulepath"

    /// What a band on the seek bar or timeline stands for.
    enum Band {
        case other, active, pending
        /// Any band while Loops are off (timeline only; the seek bar hides them).
        case off
    }

    /// Band fill (spec §4.1 table; +0.15 with Increase Contrast).
    static func fill(_ band: Band, colorScheme: ColorScheme, contrast: ColorSchemeContrast) -> Color {
        let opacity = fillOpacity(band, isDark: colorScheme == .dark, increasedContrast: contrast == .increased)
        return band == .off ? Color.secondary.opacity(opacity) : Color.accentColor.opacity(opacity)
    }

    /// The opacity of a band's fill colour (accent, or secondary when Loops are off); shared with the AppKit waveform.
    static func fillOpacity(_ band: Band, isDark: Bool, increasedContrast: Bool) -> Double {
        let opacity: Double = switch band {
        case .other: isDark ? 0.30 : 0.25
        case .active: isDark ? 0.55 : 0.50
        case .pending: 0.20
        case .off: 0.25
        }
        return opacity + (increasedContrast ? 0.15 : 0)
    }
}

extension LoopsStyle {
    /// The colour of the loop playing now (its band on the waveform, its ▶ in the list): orange beside the usual blue
    /// accent and most others, blue when the accent is itself warm (red, orange, yellow), so it always stands out from
    /// the other loops' accent tint (v2-simple.md §1.4).
    static func activeLoopColor(accent: NSColor = .controlAccentColor) -> NSColor {
        guard let rgb = accent.usingColorSpace(.sRGB), rgb.saturationComponent > 0.2 else { return .systemOrange }
        let hue = rgb.hueComponent
        return hue < 0.17 || hue > 0.94 ? .systemBlue : .systemOrange
    }
}

/// The small square − / + buttons of the loop steppers (spec §5.3: 22×22, 10 pt semibold glyph).
struct LoopNudgeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .semibold))
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(configuration.isPressed ? HierarchicalShapeStyle.tertiary : .quaternary)
            )
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}
