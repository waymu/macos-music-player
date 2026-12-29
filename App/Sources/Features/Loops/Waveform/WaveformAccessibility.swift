import AppKit
import PlayerCore

/// The waveform's accessibility tree (v2-simple.md §5, §7): the playhead (`bar.playhead`) and one element per loop
/// in time order (`bar.waveform.loop.N`). Elements are kept per loop so VoiceOver's focus survives updates; frames
/// and labels are computed only when asked, and nothing is posted per frame.
///
/// The elements are thin: `NSAccessibilityElement`'s methods are nonisolated, so each one hands plain values to this
/// main-actor tree, which does the work (accessibility asks on the main thread).
final class WaveformAccessibility {
    private unowned let lane: WaveformLaneView
    private var controller: LoopWaveformController { lane.controller }
    private lazy var playhead = WaveformPlayheadElement(tree: self, parent: lane)
    private var loops: [LoopSection.ID: WaveformLoopElement] = [:]

    init(lane: WaveformLaneView) {
        self.lane = lane
    }

    /// The lane's children, in reading order.
    var children: [Any] {
        var elements: [Any] = [playhead]
        var seen = Set<LoopSection.ID>()
        // Numbered like the loop list's lines (loops.row.N, "Loop N"), so one past the file's end leaves a gap.
        for (index, section) in (controller.content.loops?.sections ?? []).enumerated() where !LoopText.isPastEnd(section, duration: duration) {
            seen.insert(section.id)
            let element = loops[section.id] ?? WaveformLoopElement(tree: self, loopID: section.id, parent: lane)
            loops[section.id] = element
            element.setAccessibilityIdentifier("bar.waveform.loop.\(index)")
            elements.append(element)
        }
        loops = loops.filter { seen.contains($0.key) }
        return elements
    }

    func valueChanged() {
        NSAccessibility.post(element: lane, notification: .valueChanged)
    }

    private var duration: TimeInterval { controller.viewport.duration }

    private func indexed(_ id: LoopSection.ID) -> (index: Int, section: LoopSection)? {
        let sections = controller.content.loops?.sections ?? []
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return nil }
        return (index, sections[index])
    }

    /// The screen frame of a time range across the lane's height (clipped to it); a 4 pt line for a single time.
    private func frame(from start: TimeInterval, to end: TimeInterval) -> NSRect {
        let viewport = controller.viewport
        let x0 = WaveformLaneView.timeInset + CGFloat(viewport.x(for: start))
        let x1 = WaveformLaneView.timeInset + CGFloat(viewport.x(for: end))
        let rect = NSRect(x: min(x0, x1) - 2, y: 0, width: max(4, abs(x1 - x0) + 4), height: lane.bounds.height).intersection(lane.bounds)
        return NSAccessibility.screenRect(fromView: lane, rect: rect.isNull ? .zero : rect)
    }

    // MARK: Playhead

    /// "0:42 of 2:10".
    var playheadValue: String { String(localized: "\(LoopText.time(controller.player.currentTime)) of \(LoopText.time(duration))") }
    var playheadFrame: NSRect { frame(from: controller.player.currentTime, to: controller.player.currentTime) }

    func seekPlayhead(by delta: TimeInterval) {
        controller.player.seek(to: min(max(0, controller.player.currentTime + delta), duration))
        valueChanged()
    }

    // MARK: Loops

    /// "Loop 2, 0:31 to 0:35, plays 3 times, on".
    func label(ofLoop id: LoopSection.ID) -> String? {
        guard let (index, section) = indexed(id) else { return nil }
        // Not `inflect: true`: its first use loads the language tagger (~20 ms).
        let plays = section.repeatCount.map { $0 == 1 ? String(localized: "plays 1 time") : String(localized: "plays \($0) times") }
            ?? String(localized: "forever")
        let state = section.isEnabled ? String(localized: "on") : String(localized: "off")
        return String(localized: "Loop \(index + 1), \(LoopText.time(section.start)) to \(LoopText.time(section.end)), \(plays), \(state)")
    }

    /// "playing" for the loop playing now (its band's colour, outline and ▶), else nothing.
    func value(ofLoop id: LoopSection.ID) -> String? {
        controller.content.activeLoopID == id && controller.content.loops?.isEnabled == true ? String(localized: "playing") : nil
    }

    func frame(ofLoop id: LoopSection.ID) -> NSRect {
        guard let section = indexed(id)?.section else { return .zero }
        return frame(from: section.start, to: section.end)
    }

    func isSelected(_ id: LoopSection.ID) -> Bool { controller.content.selection == id }

    func select(_ id: LoopSection.ID) {
        guard let trackID = controller.content.trackID else { return }
        controller.loops.select(id, in: trackID)
    }
}
