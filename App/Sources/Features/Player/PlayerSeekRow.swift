import PlayerCore
import SwiftUI

/// Elapsed time · seek slider · total (or remaining) time (B7 centre zone, row 2).
///
/// The only part of the bar driven by the playback clock: a `TimelineView` that ticks once a second while
/// playing (the times show whole seconds; each tick re-renders the window) and is paused otherwise. Explicit seeks bump `seekRevision`, which refreshes it while paused.
struct PlayerSeekRow: View {
    @Environment(PlayerController.self) private var player
    @AppStorage("player.showsRemainingTime") private var showsRemainingTime = false
    /// `true` while the user drags (or clicks) the slider: its value is previewed, then sought on release.
    @State private var isEditing = false
    /// Thumb position while editing.
    @State private var dragPosition: TimeInterval = 0

    var body: some View {
        let duration = player.duration
        let enabled = player.hasCurrentItem && duration > 0
        let _ = player.seekRevision
        let _ = player.currentTrack
        TimelineView(.playback(every: 1, paused: !player.isPlaying || isEditing)) { _ in
            let position = isEditing ? dragPosition : (enabled ? min(player.currentTime, duration) : 0)
            let total = showsRemainingTime && enabled
                ? "-\(Formatting.duration(duration - position))"
                : Formatting.duration(enabled ? duration : 0)
            HStack(spacing: 6) {
                Text(Formatting.duration(position))
                    .frame(width: 44, alignment: .trailing)
                    .accessibilityHidden(true)
                Slider(
                    value: Binding(get: { position }, set: { setPosition($0) }),
                    in: 0...max(duration, 1),
                    onEditingChanged: editingChanged
                )
                .controlSize(.small)
                .disabled(!enabled)
                .accessibilityLabel("Position")
                .accessibilityValue("\(Formatting.duration(position)) of \(Formatting.duration(duration))")
                .accessibilityIdentifier("player.seek")
                Button { showsRemainingTime.toggle() } label: {
                    Text(total).frame(width: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .help(showsRemainingTime ? "Show Total Time" : "Show Remaining Time")
                .accessibilityLabel(showsRemainingTime ? "Remaining time" : "Total time")
                .accessibilityValue(total)
                .accessibilityHint(showsRemainingTime ? "Shows the total time" : "Shows the remaining time")
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        // Outside the clock-driven content; inset to the slider (44 pt label + 6 pt spacing each side).
        .overlay { LoopBandsOverlay(duration: duration).padding(.horizontal, 50).allowsHitTesting(false) }
    }

    /// While dragging, only preview; otherwise (VoiceOver increment/decrement, keyboard) seek right away.
    private func setPosition(_ position: TimeInterval) {
        if isEditing {
            dragPosition = position
        } else {
            player.seek(to: position)
        }
    }

    /// Seeks once, on release (clicking the track is a press and release too).
    private func editingChanged(_ editing: Bool) {
        if editing {
            dragPosition = min(player.currentTime, player.duration)
            isEditing = true
        } else {
            isEditing = false
            player.seek(to: dragPosition)
        }
    }
}
