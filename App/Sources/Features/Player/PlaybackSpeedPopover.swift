import PlayerCore
import SwiftUI

/// Playback speed popover (B11): value, −/slider/+ (± repeat while held), and Reset. Applies live.
struct PlaybackSpeedPopover: View {
    @Environment(PlayerController.self) private var player
    private static let step: Float = 0.05

    var body: some View {
        let rate = player.rate
        VStack(spacing: 10) {
            Text("Playback Speed")
                .font(.headline)
            Text(Self.format(rate))
                .font(.title2.monospacedDigit())
                .accessibilityIdentifier("speed.value")
            HStack(spacing: 8) {
                PlayerHoldButton(action: { nudge(-1) }, repeatAction: { nudge(-1) }, interval: .milliseconds(150)) {
                    Image(systemName: "minus").frame(width: 20, height: 20)
                }
                .disabled(rate <= PlayerController.rateRange.lowerBound)
                .accessibilityLabel("Slower")
                Slider(
                    value: Binding(get: { Double(rate) }, set: { player.setRate(Self.snapped(Float($0))) }),
                    in: Double(PlayerController.rateRange.lowerBound)...Double(PlayerController.rateRange.upperBound)
                )
                .controlSize(.small)
                .accessibilityLabel("Playback Speed")
                .accessibilityValue(Self.format(rate))
                PlayerHoldButton(action: { nudge(1) }, repeatAction: { nudge(1) }, interval: .milliseconds(150)) {
                    Image(systemName: "plus").frame(width: 20, height: 20)
                }
                .disabled(rate >= PlayerController.rateRange.upperBound)
                .accessibilityLabel("Faster")
            }
            HStack {
                Text(Self.format(PlayerController.rateRange.lowerBound))
                Spacer()
                Text(Self.format(PlayerController.rateRange.upperBound))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 28)
            Button("Reset") { player.setRate(1) }
                .disabled(rate == 1)
        }
        .padding(16)
        .frame(width: 260)
    }

    private func nudge(_ direction: Float) {
        player.setRate(Self.snapped(player.rate + direction * Self.step))
    }

    /// Rounds to the 0.05 grid and clamps to the allowed range.
    static func snapped(_ rate: Float) -> Float {
        let range = PlayerController.rateRange
        return min(max((rate / step).rounded() * step, range.lowerBound), range.upperBound)
    }

    /// "1.25×".
    static func format(_ rate: Float) -> String {
        "\(rate.formatted(.number.precision(.fractionLength(2))))×"
    }
}
