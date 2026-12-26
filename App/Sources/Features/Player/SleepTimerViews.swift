import PlayerCore
import SwiftUI

/// Player-bar chip shown while a sleep timer runs: "⏲ 12:34"; opens a popover (B10).
///
/// "Change…" asks the host to present ``SleepTimerSheet`` once the popover has closed: the chip itself
/// disappears when the timer fires, so it can't host the sheet, and presenting a sheet while a popover
/// is still dismissing can fail.
struct SleepTimerChip: View {
    let requestChange: () -> Void
    @Environment(SleepTimer.self) private var sleepTimer
    @State private var isPopoverPresented = false
    @State private var changeRequested = false

    var body: some View {
        if let remaining = sleepTimer.remaining {
            Button { isPopoverPresented.toggle() } label: {
                Label(Formatting.duration(remaining.rounded(.up)), systemImage: "timer")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Color.accentColor)
            }
            .help("Sleep Timer")
            .accessibilityLabel("Sleep Timer")
            .accessibilityValue(Formatting.duration(remaining.rounded(.up)))
            .accessibilityIdentifier("player.sleepTimer")
            .popover(isPresented: $isPopoverPresented, arrowEdge: .top) {
                SleepTimerPopover {
                    changeRequested = true
                    isPopoverPresented = false
                }
                .environment(sleepTimer)
                .onDisappear {
                    guard changeRequested else { return }
                    changeRequested = false
                    requestChange()
                }
            }
        }
    }
}

private struct SleepTimerPopover: View {
    @Environment(SleepTimer.self) private var sleepTimer
    let change: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("Playback stops in")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(Formatting.duration((sleepTimer.remaining ?? 0).rounded(.up)))
                .font(.title.monospacedDigit())
            HStack {
                Button("Turn Off") { sleepTimer.stop() }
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
