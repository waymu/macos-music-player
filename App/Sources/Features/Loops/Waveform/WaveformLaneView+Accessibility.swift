import AppKit
import PlayerCore

/// The waveform lane as an accessibility element (docs/design/loop-waveform-editor.md §6): its value, zoom and Add Loop
/// actions, and its children (``WaveformAccessibility``).
extension WaveformLaneView {
    // MARK: Accessibility (§6)

    override func accessibilityChildren() -> [Any]? {
        accessibilityTree.children + [addButton, followButton].filter { !$0.isHidden }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let undo = window?.undoManager
        return [
            NSAccessibilityCustomAction(name: String(localized: "Zoom In", comment: "Accessibility action")) { [weak self] in
                guard let self, self.controller.canZoomIn else { return false }
                let now = CACurrentMediaTime()
                self.controller.zoomStep(in: true, playhead: self.controller.playheadTime(at: now), at: now)
                return true
            },
            NSAccessibilityCustomAction(name: String(localized: "Zoom Out", comment: "Accessibility action")) { [weak self] in
                guard let self, self.controller.canZoomOut else { return false }
                let now = CACurrentMediaTime()
                self.controller.zoomStep(in: false, playhead: self.controller.playheadTime(at: now), at: now)
                return true
            },
            NSAccessibilityCustomAction(name: String(localized: "Zoom to Fit", comment: "Accessibility action")) { [weak self] in
                self?.controller.zoomToFit()
                return true
            },
            NSAccessibilityCustomAction(name: String(localized: "Add Loop", comment: "Accessibility action")) { [weak self] in
                self?.controller.addLoopFromMenu(undoManager: undo)
                return true
            },
        ]
    }

    /// Computed when asked, not on every viewport change (§6).
    override func accessibilityValue() -> Any? {
        let viewport = controller.viewport
        let count = controller.content.loops?.sections.count ?? 0
        let sections = controller.content.loops?.sections ?? []
        let playing = controller.content.activeLoopID.flatMap { id in
            sections.firstIndex { $0.id == id }.map { LoopText.name(of: sections[$0], position: $0 + 1) }
        }
        var value = String(localized: "Showing \(LoopText.time(viewport.startTime)) to \(LoopText.time(viewport.endTime)), \(LoopText.timelineValue(count: count, playingName: playing))",
                           comment: "Accessibility value of the loop editor's waveform")
        switch controller.waveform {
        case .loading: value = String(localized: "Loading, \(value)", comment: "Accessibility value prefix while the waveform loads")
        case .failed: value = String(localized: "Waveform not available, \(value)", comment: "Accessibility value prefix when there's no waveform")
        case .complete: break
        }
        return value
    }
}
