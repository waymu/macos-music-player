import PlayerCore
import SwiftUI

/// SwiftUI host of a ``WaveformStripView`` (docs/design/loop-waveform-editor.md §7.4). It passes plain values on each
/// update; the AppKit view never reads the SwiftUI environment (stability: no environment reads in hot paths).
struct LoopWaveformStrip: NSViewRepresentable {
    let controller: LoopWaveformController
    let track: Track?
    let duration: TimeInterval
    let content: LoopWaveformController.Content

    func makeNSView(context: Context) -> WaveformStripView {
        WaveformStripView(controller: controller)
    }

    func updateNSView(_ view: WaveformStripView, context: Context) {
        controller.undoManager = context.environment.undoManager
        controller.update(track: track, duration: duration, content: content)
    }

    static func dismantleNSView(_ view: WaveformStripView, coordinator: ()) {
        view.tearDown()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WaveformStripView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 300, height: WaveformStripView.height) // any width, a fixed height
    }
}
