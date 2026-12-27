import PlayerCore
import SwiftUI

/// SwiftUI host of a ``WaveformStripView`` (docs/design/loop-waveform-editor.md §7.4). It passes plain values on each
/// update; the AppKit view never reads the SwiftUI environment (stability: no environment reads in hot paths).
struct LoopWaveformStrip: NSViewRepresentable {
    let controller: LoopWaveformController
    let style: WaveformStripView.Style
    let track: Track?
    let duration: TimeInterval
    let content: LoopWaveformController.Content

    func makeNSView(context: Context) -> WaveformStripView {
        WaveformStripView(controller: controller, style: style)
    }

    func updateNSView(_ view: WaveformStripView, context: Context) {
        controller.undoManager = context.environment.undoManager
        controller.surface = style == .panel ? .panel : .window
        controller.update(track: track, duration: duration, content: content)
    }

    static func dismantleNSView(_ view: WaveformStripView, coordinator: ()) {
        view.tearDown()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveformStripView, context: Context) -> CGSize? {
        // Any width; in the panel a fixed height, in the window whatever it's offered.
        let width = proposal.width ?? 300
        switch style {
        case .panel: return CGSize(width: width, height: WaveformStripView.Style.panelHeight)
        case .window: return CGSize(width: width, height: proposal.height ?? 190)
        }
    }
}
