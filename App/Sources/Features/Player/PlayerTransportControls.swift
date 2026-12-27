import PlayerCore
import SwiftUI

/// Shuffle · Previous · Play/Pause · Next · Repeat (B7 centre zone, row 1).
struct PlayerTransportControls: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        let enabled = player.hasCurrentItem
        HStack(spacing: Metrics.playerGroupSpacing) {
            Button { player.toggleShuffle() } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: Metrics.playerSymbolSize))
                    .foregroundStyle(player.isShuffled ? Color.accentColor : .secondary)
                    .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize)
            }
            .help(player.isShuffled ? "Shuffle On" : "Shuffle Off")
            .accessibilityLabel("Shuffle")
            .accessibilityValue(player.isShuffled ? "On" : "Off")
            .accessibilityIdentifier("player.shuffle")

            PlayerHoldButton(action: player.previous, repeatAction: player.skipBackward) {
                Image(systemName: "backward.fill")
                    .font(.system(size: Metrics.playerSymbolSize))
                    .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize)
            }
            .help("Previous (hold to rewind)")
            .accessibilityLabel("Previous")
            .accessibilityIdentifier("player.previous")
            .disabled(!enabled)

            // Play whenever it's disabled (an empty queue showed Pause).
            let showsPause = player.isPlaying && enabled
            Button { player.togglePlayPause() } label: {
                Image(systemName: showsPause ? "pause.fill" : "play.fill")
                    .font(.system(size: Metrics.playerPrimarySymbolSize))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: Metrics.playerPrimaryHitSize, height: Metrics.playerPrimaryHitSize)
            }
            .buttonStyle(PrimaryTransportButtonStyle())
            .accessibilityLabel(showsPause ? "Pause" : "Play")
            .accessibilityIdentifier("player.playPause")
            .disabled(!enabled)

            PlayerHoldButton(action: player.next, repeatAction: player.skipForward) {
                Image(systemName: "forward.fill")
                    .font(.system(size: Metrics.playerSymbolSize))
                    .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize)
            }
            .help("Next (hold to fast-forward)")
            .accessibilityLabel("Next")
            .accessibilityIdentifier("player.next")
            .disabled(!enabled)

            RepeatButton()
        }
        .buttonStyle(.borderless)
        .contentShape(.rect)
    }
}

/// Click cycles Off → All → One → Off; right-click offers every mode, including Stop After Each Song.
private struct RepeatButton: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        let mode = player.repeatMode
        Button { player.setRepeatMode(Self.nextOnClick(mode)) } label: {
            Image(systemName: Self.symbol(mode))
                .font(.system(size: Metrics.playerSymbolSize))
                .foregroundStyle(mode == .off ? .secondary : Color.accentColor)
                .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize)
        }
        .help(Self.title(mode))
        .accessibilityLabel("Repeat")
        .accessibilityValue(Self.title(mode))
        .accessibilityIdentifier("player.repeat")
        .contextMenu {
            Picker("Repeat", selection: Binding(get: { player.repeatMode }, set: { player.setRepeatMode($0) })) {
                ForEach([RepeatMode.off, .all, .one, .stopAfterCurrent], id: \.self) { Text(Self.title($0)).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }

    /// The button's cycle intentionally differs from `RepeatMode.next` (B7).
    static func nextOnClick(_ mode: RepeatMode) -> RepeatMode {
        switch mode {
        case .off: .all
        case .all: .one
        case .one, .stopAfterCurrent: .off
        }
    }

    static func symbol(_ mode: RepeatMode) -> String {
        switch mode {
        case .off, .all: "repeat"
        case .one: "repeat.1"
        case .stopAfterCurrent: "arrow.right.to.line"
        }
    }

    static func title(_ mode: RepeatMode) -> LocalizedStringKey {
        switch mode {
        case .off: "Repeat Off"
        case .all: "Repeat All"
        case .one: "Repeat One"
        case .stopAfterCurrent: "Stop After Each Song"
        }
    }
}

/// A borderless button that runs `repeatAction` every 400 ms while held (after an initial 400 ms),
/// instead of `action` on release. Keeps normal button semantics for keyboard and accessibility.
struct PlayerHoldButton<Label: View>: View {
    let action: () -> Void
    let repeatAction: () -> Void
    var interval: Duration = .milliseconds(400)
    @ViewBuilder let label: Label

    @State private var didRepeat = false
    @State private var repeatTask: Task<Void, Never>?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            if didRepeat { didRepeat = false } else { action() }
        } label: {
            label
        }
        .buttonStyle(PressReportingButtonStyle(onPressChange: pressChanged))
        .onDisappear { stopRepeating() }
        .onChange(of: isEnabled) { _, enabled in if !enabled { stopRepeating() } }
    }

    private func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    private func pressChanged(_ isPressed: Bool) {
        stopRepeating()
        guard isPressed, isEnabled else { return }
        didRepeat = false
        repeatTask = Task {
            try? await Task.sleep(for: interval)
            while !Task.isCancelled {
                didRepeat = true
                repeatAction()
                try? await Task.sleep(for: interval)
            }
        }
    }
}

/// Borderless look (dimmed while pressed) that reports press changes.
/// Play/Pause: primary like Previous and Next, tertiary when disabled. A borderless button draws its label in its own
/// lighter gray whatever the label's style, which made the main control the dimmest one in the bar.
private struct PrimaryTransportButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
    }
}

private struct PressReportingButtonStyle: ButtonStyle {
    let onPressChange: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? .primary : .tertiary)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
            .onChange(of: configuration.isPressed) { _, pressed in onPressChange(pressed) }
    }
}
