import PlayerCore
import SwiftUI

/// Loop bands drawn over the player bar's seek track (docs/design/ab-repeat.md §4.1). Display only:
/// it never takes clicks, so the slider still seeks.
///
/// - Bands are 10 pt tall and centred on the track; the active loop is darker and gets 12 pt end ticks.
/// - Hidden while Loops are off; a marked start shows the dashed pending band growing to the playhead.
/// - Only the pending band reads the clock (while marking and playing).
struct LoopBandsOverlay: View {
    let duration: TimeInterval
    /// The slider knob radius, so bands line up with the slider: `x = r + t / duration × (width − 2r)`.
    var knobRadius: CGFloat = 6

    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let loops = player.currentLoops
        let markedStart: TimeInterval? = if case .marking(let start) = player.loopState { start } else { nil }
        ZStack {
            if duration > 0, let loops, loops.isEnabled, !loops.sections.isEmpty {
                bands(loops.sections, activeID: player.activeLoopSectionID)
            }
            if duration > 0, let markedStart {
                SeekBarPendingBand(player: player, start: markedStart, duration: duration, knobRadius: knobRadius)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .environment(\.layoutDirection, .leftToRight)
    }

    private func bands(_ sections: [LoopSection], activeID: LoopSection.ID?) -> some View {
        let other = LoopsStyle.fill(.other, colorScheme: colorScheme, contrast: contrast)
        let active = LoopsStyle.fill(.active, colorScheme: colorScheme, contrast: contrast)
        let outlined = contrast == .increased
        let (duration, knobRadius) = (duration, knobRadius)
        return Canvas { context, size in
            let map = SeekBarMap(width: size.width, duration: duration, knobRadius: knobRadius)
            let midY = size.height / 2
            var activeEdges: (CGFloat, CGFloat)?
            for section in sections where section.start < duration {
                let x0 = map.x(section.start)
                let rect = CGRect(x: x0, y: midY - 5, width: max(3, map.x(section.end) - x0), height: 10)
                let path = Path(roundedRect: rect, cornerRadius: 2)
                let isActive = section.id == activeID
                context.fill(path, with: .color(isActive ? active : other))
                if outlined { context.stroke(path, with: .color(.accentColor), lineWidth: 1) }
                if isActive { activeEdges = (rect.minX, rect.maxX) }
            }
            if let (a, b) = activeEdges {
                for x in [a, b] {
                    context.fill(Path(CGRect(x: x - 0.75, y: midY - 6, width: 1.5, height: 12)), with: .color(.accentColor))
                }
            }
        }
    }
}

/// Maps song time to x like the slider does.
private struct SeekBarMap {
    let width: CGFloat
    let duration: TimeInterval
    let knobRadius: CGFloat

    func x(_ time: TimeInterval) -> CGFloat {
        let fraction = duration > 0 ? min(max(time / duration, 0), 1) : 0
        return knobRadius + CGFloat(fraction) * max(0, width - 2 * knobRadius)
    }
}

/// The dashed band from the marked start to the playhead (spec §3 A.3, §4.1).
private struct SeekBarPendingBand: View {
    let player: PlayerController
    let start: TimeInterval
    let duration: TimeInterval
    let knobRadius: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let fill = LoopsStyle.fill(.pending, colorScheme: colorScheme, contrast: contrast)
        TimelineView(.animation(minimumInterval: 0.2, paused: !player.isPlaying)) { _ in
            let _ = player.seekRevision
            let now = player.currentTime
            let (start, duration, knobRadius) = (start, duration, knobRadius)
            Canvas { context, size in
                let map = SeekBarMap(width: size.width, duration: duration, knobRadius: knobRadius)
                let x0 = map.x(min(start, now))
                let rect = CGRect(x: x0, y: size.height / 2 - 5, width: max(3, map.x(max(start, now)) - x0), height: 10)
                let path = Path(roundedRect: rect, cornerRadius: 2)
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(.accentColor), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
        }
    }
}
