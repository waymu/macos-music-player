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

    /// "0:42 of 2:10, 3 loops" (v2-simple.md §5); computed when asked, never posted per frame.
    override func accessibilityValue() -> Any? {
        let count = controller.content.loops?.sections.count ?? 0
        let time = String(localized: "\(LoopText.time(controller.player.currentTime)) of \(LoopText.time(controller.viewport.duration))")
        return count == 0 ? time : String(localized: "\(time), \(LoopText.loopCount(count))")
    }
}
