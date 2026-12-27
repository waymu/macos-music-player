import PlayerCore
import SwiftUI

/// Player-bar chip shown while playback is set to stop (B10, docs/design/sleep-timer.md): "⏲ 12:34" while a
/// sleep timer counts down, "⏹ 2:13" (time left in the song) when playback stops after the current song —
/// from Controls › Stop After Current Song or a timer with "Finish Current Song". Opens a popover.
///
/// "Change…" asks the host to present ``SleepTimerSheet`` once the popover has closed: the chip itself
/// disappears when the timer fires, so it can't host the sheet, and presenting a sheet while a popover
/// is still dismissing can fail.
struct SleepTimerChip: View {
    let requestChange: () -> Void
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(PlayerController.self) private var player
    @State private var isPopoverPresented = false
    @State private var changeRequested = false

    var body: some View {
        if sleepTimer.isRunning || player.stopsAfterCurrentSong {
            Button { isPopoverPresented.toggle() } label: {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    // Same width either way: the bar's minimum width budget counts on it (PlayerBar).
                    Label(StopTime.text(sleepTimer, player), systemImage: sleepTimer.isRunning ? "timer" : "stop.circle")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .frame(height: Metrics.playerHitSize) // centred on the icon buttons, like "1.00×"
                }
            }
            .help(sleepTimer.isRunning ? "Sleep Timer" : "Playback stops after this song")
            .accessibilityLabel(sleepTimer.isRunning ? "Sleep Timer" : "Stop After Current Song")
            .accessibilityValue(StopTime.text(sleepTimer, player))
            .accessibilityIdentifier("player.sleepTimer")
            .popover(isPresented: $isPopoverPresented, arrowEdge: .top) {
                SleepTimerPopover {
                    changeRequested = true
                    isPopoverPresented = false
                }
                .environment(sleepTimer)
                .environment(player)
                .onDisappear {
                    guard changeRequested else { return }
                    changeRequested = false
                    requestChange()
                }
            }
        }
    }
}

/// Time until playback stops, as shown on the chip and in its popover.
private enum StopTime {
    @MainActor
    static func text(_ timer: SleepTimer, _ player: PlayerController) -> String {
        if let remaining = timer.remaining { return Formatting.duration(remaining.rounded(.up)) }
        // Stopping after this song. Loops make the song's end unpredictable: no time then.
        guard player.currentLoops?.isActive != true, player.duration > 0 else { return "–:––" }
        let left = max(0, player.duration - player.currentTime) / Double(max(player.rate, 0.25))
        return Formatting.duration(left.rounded(.up))
    }
}

private struct SleepTimerPopover: View {
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(PlayerController.self) private var player
    let change: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if sleepTimer.isRunning {
                Text("Playback stops in")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(Formatting.duration((sleepTimer.remaining ?? 0).rounded(.up)))
                    .font(.title.monospacedDigit())
                if sleepTimer.finishesCurrentSong {
                    Text("Lets the last song finish")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Playback stops after this song")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Turn Off") {
                    sleepTimer.stop()
                    player.stopsAfterCurrentSong = false
                }
                Button("Change…", action: change)
            }
        }
        .padding(16)
    }
}

/// "Sleep Timer" sheet: stop playback after a custom duration (hours 0–23, minutes 0–59).
struct SleepTimerSheet: View {
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 0
    @State private var minutes = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sleep Timer")
                .font(.headline)
            Text("Stop playback after:")
            HStack(spacing: 16) {
                field(value: $hours, range: 0...23, unit: "hr")
                field(value: $minutes, range: 0...59, unit: "min")
            }
            Toggle("Finish the current song", isOn: Binding(get: { sleepTimer.finishesCurrentSong }, set: { sleepTimer.finishesCurrentSong = $0 }))
                .help("When the time is up, let the song that’s playing end instead of pausing in the middle of it.")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Start") {
                    sleepTimer.start(duration: duration)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(duration == 0)
            }
        }
        .padding(20)
        .frame(width: 300)
        .onAppear {
            // The stored duration comes from user defaults; clamp before converting to Int.
            let seconds = sleepTimer.duration.isFinite ? min(max(sleepTimer.duration, 0), 23 * 3600 + 59 * 60) : 0
            let total = Int(seconds)
            hours = total / 3600
            minutes = total / 60 % 60
        }
    }

    /// The entered duration in seconds. The fields' values are clamped here, not only in their
    /// `onChange`: a text field commits on focus loss, which can happen as Start is clicked, and an
    /// unclamped value (e.g. 16 digits of hours) would overflow the multiplication.
    private var duration: TimeInterval {
        let h = min(max(hours, 0), 23), m = min(max(minutes, 0), 59)
        return TimeInterval(h * 3600 + m * 60)
    }

    private func field(value: Binding<Int>, range: ClosedRange<Int>, unit: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            TextField("", value: value, format: .number)
                .frame(width: 44)
                .multilineTextAlignment(.trailing)
                .onChange(of: value.wrappedValue) { _, new in value.wrappedValue = min(max(new, range.lowerBound), range.upperBound) }
            Stepper("", value: value, in: range)
                .labelsHidden()
            Text(unit)
        }
    }
}
