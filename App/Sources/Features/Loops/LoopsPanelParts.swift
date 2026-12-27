import PlayerCore
import SwiftUI

/// "Started at 0:42.3 — click Set End when the part ends. ⊗", or the red "too short" message (spec §3).
struct LoopMarkHint: View {
    let actions: LoopActions

    var body: some View {
        if let start = actions.markedStart {
            let tooShort = LoopsSession.shared.showsTooShortHint
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(tooShort ? LoopText.tooShortHint : LoopText.markingHint(start: start))
                    .foregroundStyle(tooShort ? Color.red : Color.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                Button { actions.cancelMarking() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("Cancel")
                .accessibilityLabel("Cancel new loop")
                .accessibilityIdentifier("loops.cancelMark")
            }
            .font(.subheadline)
            .padding(.top, 6)
        }
    }
}

/// The list area when the song has no loops (spec §5.4).
struct LoopsEmptyState: View {
    let isTooShort: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if isTooShort {
                    Text("This song is too short for loops.")
                } else {
                    Image(systemName: LoopsStyle.symbol)
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("Loop any part of this song")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Hear a tricky part again and again, like a chorus, a guitar solo, or a sentence in a language lesson.")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("1. Play the song.")
                        Text("2. Click **Set Start** when the part begins.")
                        Text("3. Click **Set End** when it ends.")
                    }
                    Text("Or drag across the waveform, then click **Add Loop**.")
                    Text("Your loop starts playing right away. Want the chorus 3 times with a short break? Change it in the list.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 240)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }
}
