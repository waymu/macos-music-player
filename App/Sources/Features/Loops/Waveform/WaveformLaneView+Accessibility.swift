import AppKit
import PlayerCore

/// The waveform as an accessibility group, `bar.waveform` (v2-simple.md §5): its value and its children
/// (``WaveformAccessibility``).
extension WaveformLaneView {
    // MARK: Accessibility (§5)

    override func accessibilityChildren() -> [Any]? {
        accessibilityTree.children + [followButton].filter { !$0.isHidden }
    }

    /// "0:42 of 2:10, 3 loops" (v2-simple.md §5); computed when asked, never posted per frame.
    override func accessibilityValue() -> Any? {
        let count = controller.content.loops?.sections.count ?? 0
        let time = String(localized: "\(LoopText.time(controller.player.currentTime)) of \(LoopText.time(controller.viewport.duration))")
        let value = count == 0 ? time : String(AttributedString(localized: "\(time), ^[\(count) loop](inflect: true)").characters)
        return controller.dragChipText.map { "\(value), \($0)" } ?? value // while a loop is dragged, its chip too
    }
}
