import AppKit
import PlayerCore

/// The waveform lane's accessibility tree (docs/design/loop-waveform-editor.md §6): a playhead slider, one group per
/// loop (time order, every loop, not only the visible ones) with adjustable start and end sliders, and the draft.
/// Elements are kept per loop so VoiceOver's focus survives updates; their frames and values are computed only when
/// asked. Values are never posted per frame: `.valueChanged` goes out on seeks, edits and zooms.
///
/// The elements are thin: `NSAccessibilityElement`'s methods are nonisolated, so each one hands plain values to this
/// main-actor tree, which does the work (accessibility asks on the main thread).
final class WaveformAccessibility {
    private unowned let lane: WaveformLaneView
    private var controller: LoopWaveformController { lane.controller }
    private lazy var playhead = WaveformPlayheadElement(tree: self, parent: lane)
    private var loops: [LoopSection.ID: WaveformLoopElement] = [:]
    private lazy var selection = WaveformSelectionElement(tree: self, parent: lane)

    init(lane: WaveformLaneView) {
        self.lane = lane
    }

    /// The lane's children, in reading order.
    var children: [Any] {
        var elements: [Any] = [playhead]
        var seen = Set<LoopSection.ID>()
        for (index, section) in controller.playableSections.enumerated() {
            seen.insert(section.id)
            let element = loops[section.id] ?? WaveformLoopElement(tree: self, loopID: section.id, parent: lane)
            loops[section.id] = element
            element.setAccessibilityIdentifier("bar.waveform.loop.\(index)")
            elements.append(element)
        }
        loops = loops.filter { seen.contains($0.key) }
        if controller.draft != nil { elements.append(selection) }
        return elements
    }

    func valueChanged() {
        NSAccessibility.post(element: lane, notification: .valueChanged)
    }

    // MARK: Queries

    private var undoManager: UndoManager? { lane.window?.undoManager }
    private var actions: LoopActions { controller.actions(undoManager) }
    private var duration: TimeInterval { controller.viewport.duration }

    private func indexed(_ id: LoopSection.ID) -> (index: Int, section: LoopSection)? {
        let sections = controller.playableSections
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return nil }
        return (index, sections[index])
    }

    /// A loop's section, or the draft's (`id == nil`).
    private func section(_ id: LoopSection.ID?) -> LoopSection? {
        guard let id else { return controller.draft.map { WaveformGesture.section(for: $0) } }
        return indexed(id)?.section
    }

    /// The screen frame of a time range across the lane's height (clipped to it); a 4 pt line for a single time.
    func frame(from start: TimeInterval, to end: TimeInterval) -> NSRect {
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

    /// "Loop 2, 0:31 to 0:35, plays 3 times, on" (v2-simple.md §5).
    func label(ofLoop id: LoopSection.ID) -> String? {
        guard let (index, section) = indexed(id) else { return nil }
        let plays = section.repeatCount.map { String(localized: "plays \($0) times") } ?? String(localized: "forever")
        let state = section.isEnabled ? String(localized: "on") : String(localized: "off")
        return String(localized: "Loop \(index + 1), \(LoopText.time(section.start)) to \(LoopText.time(section.end)), \(plays), \(state)")
    }

    func value(ofLoop id: LoopSection.ID) -> String { "" }

    func frame(ofLoop id: LoopSection.ID?) -> NSRect {
        guard let section = section(id) else { return .zero }
        return frame(from: section.start, to: section.end)
    }

    func isSelected(_ id: LoopSection.ID) -> Bool { controller.content.selection == id }

    /// An off-screen loop that VoiceOver focuses is scrolled into view, and Follow turns off (§6).
    func reveal(_ id: LoopSection.ID) {
        guard let section = section(id) else { return }
        let viewport = controller.viewport
        guard section.end < viewport.startTime || section.start > viewport.endTime else { return }
        controller.stopFollowing()
        var target = viewport
        target.center(on: (section.start + section.end) / 2)
        controller.animate(to: target, duration: LoopWaveformController.pageDuration, at: CACurrentMediaTime())
    }

    /// Play Loop, Zoom to Loop, Move Earlier / Later (±0.1 s, one Move Loop step per second) and Delete Loop.
    func customActions(ofLoop id: LoopSection.ID) -> [NSAccessibilityCustomAction] {
        [
            Self.action(String(localized: "Play Loop", comment: "Accessibility action")) { [weak self] in
                self?.actions.play(id)
                return self != nil
            },
            Self.action(String(localized: "Zoom to Loop", comment: "Accessibility action")) { [weak self] in
                guard let self, let section = self.section(id) else { return false }
                self.controller.zoom(toShow: section.start...section.end)
                return true
            },
            Self.action(String(localized: "Move Earlier", comment: "Accessibility action: move a loop 0.1 s earlier")) { [weak self] in
                self?.move(id, by: -0.1) ?? false
            },
            Self.action(String(localized: "Move Later", comment: "Accessibility action: move a loop 0.1 s later")) { [weak self] in
                self?.move(id, by: 0.1) ?? false
            },
            Self.action(String(localized: "Delete Loop", comment: "Accessibility action")) { [weak self] in
                self?.actions.delete(id)
                return self != nil
            },
        ]
    }

    /// A custom action whose handler (called on the main thread) runs on the main actor.
    private static func action(_ name: String, _ perform: @escaping @MainActor () -> Bool) -> NSAccessibilityCustomAction {
        NSAccessibilityCustomAction(name: name) { MainActor.assumeIsolated { perform() } }
    }

    private func move(_ id: LoopSection.ID, by delta: TimeInterval) -> Bool {
        guard let section = section(id), let trackID = controller.content.trackID else { return false }
        let moved = section.dragging(.body, by: delta, duration: duration)
        guard moved != section else { return false }
        actions.update(id, in: trackID, duration: duration, action: .move, coalescingKey: "move-\(id)") {
            $0.start = moved.start
            $0.end = moved.end
        }
        valueChanged()
        return true
    }

    // MARK: Edges (a loop's, or the draft's with `id == nil`)

    func value(ofEdge edge: LoopHit.Part, of id: LoopSection.ID?) -> String? {
        section(id).map { LoopText.preciseTime(edge == .start ? $0.start : $0.end) }
    }

    func frame(ofEdge edge: LoopHit.Part, of id: LoopSection.ID?) -> NSRect {
        guard let section = section(id) else { return .zero }
        let time = edge == .start ? section.start : section.end
        return frame(from: time, to: time)
    }

    /// ±0.1 s: a loop's edge through the keys' nudge (coalesced with the editor's steppers); the draft's directly.
    func nudge(_ edge: LoopHit.Part, of id: LoopSection.ID?, by delta: TimeInterval) {
        if let id {
            controller.perform(.nudgeEdge(id, edge, delta), undoManager: undoManager)
        } else if let draft = controller.draft {
            let moved = WaveformGesture.section(for: draft).dragging(edge, by: delta, duration: duration)
            controller.draft = moved.start...moved.end
            controller.onChange?(.pointer)
        }
        valueChanged()
    }

    // MARK: The draft

    var selectionLabel: String? {
        controller.draft.map {
            String(localized: "Selection, \(LoopText.preciseRange($0.lowerBound, $0.upperBound))", comment: "Accessibility label of the waveform selection")
        }
    }

    func selectionActions() -> [NSAccessibilityCustomAction] {
        [
            Self.action(String(localized: "Add Loop", comment: "Accessibility action")) { [weak self] in
                guard let self else { return false }
                return self.controller.addDraft(undoManager: self.undoManager) != nil
            },
            Self.action(String(localized: "Clear Selection", comment: "Accessibility action")) { [weak self] in
                self?.controller.clearDraft()
                return self != nil
            },
        ]
    }
}
