import PlayerCore
import SwiftUI

// Supporting types and layers of `LoopTimeline`.

struct LoopTimeRange: Equatable {
    var start: TimeInterval
    var end: TimeInterval
}

/// Maps song time to x positions on the timeline, and back.
struct LoopTimelineMap {
    let width: CGFloat
    let duration: TimeInterval
    let inset: CGFloat

    private var usableWidth: CGFloat { max(1, width - 2 * inset) }

    func x(_ time: TimeInterval) -> CGFloat {
        guard duration > 0 else { return inset }
        return inset + CGFloat(min(max(time / duration, 0), 1)) * usableWidth
    }

    func time(_ x: CGFloat) -> TimeInterval {
        guard duration > 0 else { return 0 }
        return min(max(Double((x - inset) / usableWidth), 0), 1) * duration
    }

    func seconds(forDistance distance: CGFloat) -> TimeInterval {
        Double(distance / usableWidth) * duration
    }
}

/// What a press on the timeline started on.
enum LoopTimelineTarget: Equatable {
    case empty
    case band(LoopSection.ID)
    case body(LoopSection.ID)
    case startHandle(LoopSection.ID)
    case endHandle(LoopSection.ID)

    var loopID: LoopSection.ID? {
        switch self {
        case .empty: nil
        case .band(let id), .body(let id), .startHandle(let id), .endHandle(let id): id
        }
    }

    /// Dragging from empty space or an unselected band draws a new loop.
    var createsLoop: Bool {
        switch self {
        case .empty, .band: true
        case .body, .startHandle, .endHandle: false
        }
    }
}


/// The pointer position over the timeline; only the hover label observes it.
@MainActor
@Observable
final class LoopTimelineHover {
    var x: CGFloat?
}

struct LoopTimelineHoverLabel: View {
    let hover: LoopTimelineHover
    let map: LoopTimelineMap

    var body: some View {
        if let x = hover.x {
            LoopTimelineFloatingLabel(text: LoopText.preciseTime(map.time(x)), x: x, width: map.width)
        }
    }
}

/// A small label under the track, centred on `x` and kept inside the timeline.
struct LoopTimelineFloatingLabel: View {
    let text: String
    let x: CGFloat
    let width: CGFloat

    var body: some View {
        let estimatedWidth = CGFloat(text.count) * 6.5 + 8
        let center = min(max(x, estimatedWidth / 2), max(estimatedWidth / 2, width - estimatedWidth / 2))
        Text(verbatim: text)
            .foregroundStyle(.primary)
            .padding(.horizontal, 4)
            .background(.background, in: RoundedRectangle(cornerRadius: 3))
            .fixedSize()
            .position(x: center, y: 7)
    }
}

/// The playhead and the growing "pending" band of a marked start; the timeline's only clock reader.
struct LoopTimelineLiveLayer: View {
    let map: LoopTimelineMap
    let height: CGFloat
    @Environment(PlayerController.self) private var player

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.2, paused: !player.isPlaying)) { _ in
            let _ = player.seekRevision
            let now = player.currentTime
            ZStack(alignment: .topLeading) {
                if case .marking(let start) = player.loopState {
                    let (a, b) = (min(start, now), max(start, now))
                    LoopPendingBand(cornerRadius: 4)
                        .frame(width: max(3, map.x(b) - map.x(a)), height: LoopTimeline.bandHeight)
                        .offset(x: map.x(a), y: (height - LoopTimeline.bandHeight) / 2)
                }
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(width: 2, height: height)
                    .offset(x: map.x(now) - 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(false)
    }
}

/// The dashed band from a marked start to the playhead (spec §4.1 "Pending band").
struct LoopPendingBand: View {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(LoopsStyle.fill(.pending, colorScheme: colorScheme, contrast: contrast))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            )
    }
}
