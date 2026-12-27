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

/// The list area when the song has no loops (spec §5.4): a title and one line, like every other empty state
/// (docs/design/ui-polish.md #38). The longer how-to is the help tag on the panel's title.
struct LoopsEmptyState: View {
    let isTooShort: Bool

    var body: some View {
        if isTooShort {
            ContentUnavailableView("No Loops", systemImage: LoopsStyle.symbol, description: Text("This song is too short for loops."))
        } else {
            ContentUnavailableView("No Loops", systemImage: LoopsStyle.symbol, description: Text("Click Set Start where the part begins, then Set End."))
        }
    }
}
