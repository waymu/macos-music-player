import PlayerCore
import SwiftUI

/// Elapsed time · seek slider · total (or remaining) time (B7 centre zone, row 2).
///
/// The only part of the bar driven by the playback clock: a `TimelineView` that ticks 4×/s while playing
/// and is paused otherwise. Explicit seeks bump `seekRevision`, which refreshes it while paused.
struct PlayerSeekRow: View {
    @Environment(PlayerController.self) private var player
    @AppStorage("player.showsRemainingTime") private var showsRemainingTime = false
    /// Thumb position while the user drags; `nil` otherwise.
    @State private var dragPosition: TimeInterval?

    var body: some View {
        let duration = player.duration
        let enabled = player.hasCurrentItem && duration > 0
        let _ = player.seekRevision
        let _ = player.currentTrack
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying || dragPosition != nil)) { _ in
            let position = dragPosition ?? (enabled ? min(player.currentTime, duration) : 0)
            HStack(spacing: 6) {
                Text(Formatting.duration(position))
                    .frame(width: 44, alignment: .trailing)
                    .accessibilityHidden(true)
                Slider(
                    value: Binding(get: { position }, set: { dragPosition = $0 }),
                    in: 0...max(duration, 1),
                    onEditingChanged: editingChanged
                )
                .controlSize(.small)
                .overlay { LoopBandsOverlay(duration: duration).allowsHitTesting(false) }
                .disabled(!enabled)
                .accessibilityLabel("Position")
                .accessibilityValue("\(Formatting.duration(position)) of \(Formatting.duration(duration))")
                .accessibilityIdentifier("player.seek")
                Button { showsRemainingTime.toggle() } label: {
                    Text(showsRemainingTime && enabled ? "-\(Formatting.duration(duration - position))" : Formatting.duration(enabled ? duration : 0))
                        .frame(width: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(showsRemainingTime ? "Show Total Time" : "Show Remaining Time")
                .accessibilityLabel(showsRemainingTime ? "Remaining time" : "Total time")
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    /// Seeks once, on release (clicking the track is a press and release too).
    private func editingChanged(_ isEditing: Bool) {
        if isEditing {
            dragPosition = dragPosition ?? player.currentTime
        } else if let target = dragPosition {
            player.seek(to: target)
            dragPosition = nil
        }
    }
}
