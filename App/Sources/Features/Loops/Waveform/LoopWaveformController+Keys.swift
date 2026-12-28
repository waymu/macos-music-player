import AppKit
import PlayerCore

/// The waveform's own keys (v2-simple.md §4): ←/→ move the playhead 1 s, ⌫ deletes the selected loop, Esc deselects.
extension LoopWaveformController {
    /// Playhead moves by keys seek at most this often; the playhead layer moves at once.
    static let seekThrottle: TimeInterval = 0.05

    /// ←/→: seeks, throttled; repeats within the throttle add up.
    func seekByKey(_ delta: TimeInterval) {
        seek(to: (pendingSeek ?? player.currentTime) + delta)
    }

    /// ⌫ and Controls › Loops › Delete Loop: deletes the selected loop (⌘Z brings it back). `false` with none selected.
    @discardableResult
    func deleteSelectedLoop(undoManager: UndoManager?) -> Bool {
        guard let trackID = content.trackID, let id = content.selection else { return false }
        LoopsSession.shared.select(nil, in: trackID)
        actions(undoManager).delete(id)
        return true
    }

    /// Seeks, throttled: a burst of arrow presses seeks at most every 50 ms, the last one always.
    private func seek(to time: TimeInterval) {
        let target = min(max(0, time), max(0, viewport.duration))
        pendingSeek = target
        let now = CACurrentMediaTime()
        if now - lastKeySeek >= Self.seekThrottle {
            lastKeySeek = now
            pendingSeek = nil
            player.seek(to: target)
        } else if !isSeekScheduled {
            isSeekScheduled = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                self.isSeekScheduled = false
                if let pending = self.pendingSeek {
                    self.pendingSeek = nil
                    self.lastKeySeek = CACurrentMediaTime()
                    self.player.seek(to: pending)
                }
            }
        }
    }
}
