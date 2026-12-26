import AppKit
import PlayerCore
import SwiftUI

/// The panel timeline (spec §4.2): bands for every loop, the playhead, and direct manipulation —
/// click to seek, drag across to make a loop, click a band to select it, double-click to play it,
/// drag the selected band to move it, drag its handles to resize it. Each drag is one undo step.
///
/// Only ``LoopTimelineLiveLayer`` reads the clock; bands re-render only when loops, selection or a drag change.
struct LoopTimeline: View {
    let loops: TrackLoops?
    let duration: TimeInterval
    @Binding var selection: LoopSection.ID?
    /// `false` for a missing file or a song under 1 s (spec §5.4, §8).
    let isInteractive: Bool
    let target: LoopEditTarget

    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var drag: LoopTimelineDrag?
    @State private var hover = LoopTimelineHover()
    @State private var hoverTarget: LoopTimelineTarget = .empty
    @State private var lastClick: (id: LoopSection.ID, date: Date)?

    static let trackHeight: CGFloat = 32
    static let bandHeight: CGFloat = 20
    private static let captionHeight: CGFloat = 14
    private static let inset: CGFloat = 4
    private static let hitWidth: CGFloat = 16
    private static let dragThreshold: CGFloat = 4

    private var sections: [LoopSection] { loops?.sections ?? [] }
    private var playable: [LoopSection] { sections.filter { !LoopText.isPastEnd($0, duration: duration) } }

    var body: some View {
        GeometryReader { geometry in
            let map = LoopTimelineMap(width: geometry.size.width, duration: duration, inset: Self.inset)
            VStack(spacing: 3) {
                track(map)
                captions(map)
            }
        }
        .frame(height: Self.trackHeight + 3 + Self.captionHeight)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier("loops.timeline")
    }

    // MARK: Track

    private func track(_ map: LoopTimelineMap) -> some View {
        let activeID = player.activeLoopSectionID
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6)
                .fill(.quaternary)
            ForEach(orderedBands) { section in
                band(section, range: displayedRange(of: section), activeID: activeID, map: map)
            }
            if let drag, drag.moved, drag.target.createsLoop, let range = drag.range {
                LoopPendingBand(cornerRadius: 4)
                    .frame(width: max(3, map.x(range.end) - map.x(range.start)), height: Self.bandHeight)
                    .offset(x: map.x(range.start), y: (Self.trackHeight - Self.bandHeight) / 2)
            }
            if let selected = selectedSection {
                handles(for: displayedRange(of: selected), map: map)
            }
            if sections.isEmpty, drag == nil {
                Text("Drag across to make a loop")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            LoopTimelineLiveLayer(map: map, height: Self.trackHeight)
        }
        .frame(height: Self.trackHeight)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sections.map(\.id))
        .contentShape(Rectangle())
        .gesture(dragGesture(map), including: isInteractive ? .all : .none)
        .onContinuousHover { phase in hoverChanged(phase, map: map) }
        .pointerStyle(pointerStyle)
        .opacity(isInteractive ? 1 : 0.5)
    }

    private func band(_ section: LoopSection, range: LoopTimeRange, activeID: LoopSection.ID?, map: LoopTimelineMap) -> some View {
        let x0 = map.x(range.start)
        let kind: LoopsStyle.Band = loops?.isEnabled != true ? .off : (section.id == activeID ? .active : .other)
        let isSelected = section.id == selection
        return RoundedRectangle(cornerRadius: 4)
            .fill(LoopsStyle.fill(kind, colorScheme: colorScheme, contrast: contrast))
            .overlay {
                if isSelected || contrast == .increased {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 1)
                }
            }
            .frame(width: max(3, map.x(range.end) - x0), height: Self.bandHeight)
            .offset(x: x0, y: (Self.trackHeight - Self.bandHeight) / 2)
            .transition(.opacity)
    }

    private func handles(for range: LoopTimeRange, map: LoopTimelineMap) -> some View {
        ZStack(alignment: .topLeading) {
            handle.offset(x: map.x(range.start) - 3, y: (Self.trackHeight - Self.bandHeight) / 2)
            handle.offset(x: map.x(range.end) - 3, y: (Self.trackHeight - Self.bandHeight) / 2)
        }
    }

    private var handle: some View {
        Capsule()
            .fill(Color.accentColor)
            .overlay(Capsule().strokeBorder(.background, lineWidth: 1))
            .frame(width: 6, height: Self.bandHeight)
    }

    // MARK: Captions

    private func captions(_ map: LoopTimelineMap) -> some View {
        ZStack(alignment: .topLeading) {
            HStack {
                Text(verbatim: LoopText.time(0))
                Spacer()
                Text(verbatim: LoopText.time(duration))
            }
            if let drag, drag.moved, let range = drag.range {
                LoopTimelineFloatingLabel(text: LoopText.preciseRange(range.start, range.end), x: map.x(drag.currentX.map(map.time) ?? range.end), width: map.width)
            } else {
                LoopTimelineHoverLabel(hover: hover, map: map)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .frame(height: Self.captionHeight)
    }

    // MARK: Model

    private var selectedSection: LoopSection? {
        guard let selection else { return nil }
        return playable.first { $0.id == selection }
    }

    /// Playable bands, the selected one last so it draws on top.
    private var orderedBands: [LoopSection] {
        playable.filter { $0.id != selection } + playable.filter { $0.id == selection }
    }

    private func displayedRange(of section: LoopSection) -> LoopTimeRange {
        if let drag, drag.moved, drag.target.loopID == section.id, !drag.target.createsLoop, let range = drag.range { return range }
        return LoopTimeRange(start: section.start, end: section.end)
    }

    private var accessibilityValue: String {
        let activeName = player.activeLoopSectionID.flatMap { id in
            loops?.index(of: id).map { LoopText.name(of: sections[$0], position: $0 + 1) }
        }
        return LoopText.timelineValue(count: sections.count, playingName: activeName)
    }

    // MARK: Hit testing

    /// What is under `x`: the selected loop's handles win, then its body, then the latest-starting band
    /// (16 pt minimum hit width), else empty space.
    private func hitTest(_ x: CGFloat, map: LoopTimelineMap) -> LoopTimelineTarget {
        if let selected = selectedSection {
            let startX = map.x(selected.start), endX = map.x(selected.end)
            let toStart = abs(x - startX), toEnd = abs(x - endX)
            if min(toStart, toEnd) <= Self.hitWidth / 2 {
                return toStart <= toEnd ? .startHandle(selected.id) : .endHandle(selected.id)
            }
            if x >= startX, x <= endX { return .body(selected.id) }
        }
        for section in playable.reversed() {
            let startX = map.x(section.start), endX = max(map.x(section.end), startX + 3)
            let pad = max(0, (Self.hitWidth - (endX - startX)) / 2)
            if x >= startX - pad, x <= endX + pad { return .band(section.id) }
        }
        return .empty
    }

    private var pointerStyle: PointerStyle? {
        let target = drag.map { $0.moved ? $0.target : hoverTarget } ?? hoverTarget
        let isDragging = drag?.moved == true
        switch target {
        case .body: return isDragging ? .grabActive : .grabIdle
        case .startHandle, .endHandle: return .columnResize
        case .empty, .band: return nil
        }
    }

    private func hoverChanged(_ phase: HoverPhase, map: LoopTimelineMap) {
        switch phase {
        case .active(let location):
            hover.x = location.x
            let target = isInteractive ? hitTest(location.x, map: map) : .empty
            if target != hoverTarget { hoverTarget = target }
        case .ended:
            hover.x = nil
            if hoverTarget != .empty { hoverTarget = .empty }
        }
    }

    // MARK: Gestures

    private func dragGesture(_ map: LoopTimelineMap) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                var current = drag ?? LoopTimelineDrag(target: hitTest(value.startLocation.x, map: map), startX: value.startLocation.x)
                if !current.moved, abs(value.translation.width) > Self.dragThreshold { current.moved = true }
                if current.moved {
                    current.currentX = value.location.x
                    current.range = draftRange(for: current.target, startX: current.startX, x: value.location.x, map: map)
                }
                drag = current
            }
            .onEnded { value in
                guard let current = drag else { return }
                drag = nil
                if current.moved, let range = current.range {
                    commit(current.target, range: range)
                } else {
                    click(current.target, x: value.location.x, map: map)
                }
            }
    }

    private func draftRange(for target: LoopTimelineTarget, startX: CGFloat, x: CGFloat, map: LoopTimelineMap) -> LoopTimeRange? {
        let minimum = LoopSection.minimumLength
        switch target {
        case .empty, .band:
            let a = LoopText.snapped(map.time(startX)), b = LoopText.snapped(map.time(x))
            return LoopTimeRange(start: max(0, min(a, b)), end: min(duration, max(a, b)))
        case .body(let id):
            guard let section = playable.first(where: { $0.id == id }) else { return nil }
            let length = section.end - section.start
            let moved = LoopText.snapped(section.start + map.seconds(forDistance: x - startX))
            let start = min(max(0, moved), max(0, duration - length))
            return LoopTimeRange(start: start, end: start + length)
        case .startHandle(let id):
            guard let section = playable.first(where: { $0.id == id }) else { return nil }
            let start = min(max(0, LoopText.snapped(map.time(x))), max(0, section.end - minimum))
            return LoopTimeRange(start: start, end: section.end)
        case .endHandle(let id):
            guard let section = playable.first(where: { $0.id == id }) else { return nil }
            let end = max(min(duration, LoopText.snapped(map.time(x))), section.start + minimum)
            return LoopTimeRange(start: section.start, end: end)
        }
    }

    private func commit(_ target: LoopTimelineTarget, range: LoopTimeRange) {
        let actions = self.target.actions
        let trackID = self.target.trackID
        switch target {
        case .empty, .band:
            actions.createLoop(from: range.start, to: range.end)
        case .body(let id):
            actions.update(id, in: trackID, duration: duration, action: .move) { $0.start = range.start; $0.end = range.end }
        case .startHandle(let id):
            actions.update(id, in: trackID, duration: duration, action: .changeStart) { $0.start = range.start }
        case .endHandle(let id):
            actions.update(id, in: trackID, duration: duration, action: .changeEnd) { $0.end = range.end }
        }
    }

    private func click(_ target: LoopTimelineTarget, x: CGFloat, map: LoopTimelineMap) {
        guard let id = target.loopID else {
            player.seek(to: map.time(x))
            return
        }
        if let last = lastClick, last.id == id, Date.now.timeIntervalSince(last.date) < NSEvent.doubleClickInterval {
            lastClick = nil
            self.target.actions.play(id)
        } else {
            lastClick = (id, .now)
            selection = id
        }
    }
}

private struct LoopTimelineDrag {
    let target: LoopTimelineTarget
    let startX: CGFloat
    var moved = false
    var currentX: CGFloat?
    var range: LoopTimeRange?
}
