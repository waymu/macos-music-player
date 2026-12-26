import PlayerCore
import SwiftUI

/// Speed · sleep timer · Queue/Lyrics/Loops toggles · volume (B7 right zone).
struct PlayerAccessories: View {
    var body: some View {
        HStack(spacing: 14) {
            SpeedButton()
            SleepTimerChip()
            InspectorToggles()
            VolumeControl()
        }
        .buttonStyle(.borderless)
    }
}

/// "1.00×"; opens the speed popover (B11).
private struct SpeedButton: View {
    @Environment(PlayerController.self) private var player
    @State private var isPresented = false
    @State private var isHovered = false

    var body: some View {
        let rate = player.rate
        Button { isPresented.toggle() } label: {
            Text(PlaybackSpeedPopover.format(rate))
                .font(.subheadline.monospacedDigit())
                .fixedSize()
                .foregroundStyle(rate == 1 ? .secondary : Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.quaternary.opacity(isHovered ? 1 : 0), in: .capsule)
        }
        .onHover { isHovered = $0 }
        .disabled(!player.hasCurrentItem)
        .help("Playback Speed")
        .accessibilityLabel("Playback Speed")
        .accessibilityValue(PlaybackSpeedPopover.format(rate))
        .accessibilityIdentifier("player.speed")
        // Presented content is hosted separately; pass the player explicitly.
        .popover(isPresented: $isPresented, arrowEdge: .top) { PlaybackSpeedPopover().environment(player) }
    }
}

/// Inspector tab toggles: accent while their tab is showing; clicking the showing one hides the inspector.
private struct InspectorToggles: View {
    @Environment(Navigator.self) private var navigator
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack(spacing: 10) {
            toggle(.queue, symbol: "list.bullet", title: String(localized: "Queue"), identifier: "player.queue")
            toggle(.lyrics, symbol: "quote.bubble", title: String(localized: "Lyrics"), identifier: "player.lyrics")
            toggle(.loops, symbol: "point.forward.to.point.capsulepath", title: String(localized: "Loops"), identifier: "player.loops",
                   isHighlighted: player.currentLoops?.isActive == true)
        }
    }

    private func toggle(_ tab: InspectorTab, symbol: String, title: String, identifier: String,
                        isHighlighted: Bool = false) -> some View {
        let isShowing = navigator.isInspectorPresented && navigator.inspectorTab == tab
        return Button { navigator.toggleInspector(tab) } label: {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(isShowing || isHighlighted ? Color.accentColor : .secondary)
                .frame(width: 24, height: 24)
        }
        .help(isShowing ? "Hide \(title)" : "Show \(title)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isShowing ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// App volume: mute toggle + slider (persisted by the player, not system volume).
private struct VolumeControl: View {
    @Environment(PlayerController.self) private var player
    /// Volume to restore when unmuting; non-nil while muted.
    @State private var volumeBeforeMute: Float?

    var body: some View {
        let volume = player.volume
        HStack(spacing: 4) {
            Button(action: toggleMute) {
                Image(systemName: symbol(for: volume))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22, alignment: .leading)
            }
            .help(volumeBeforeMute == nil ? "Mute" : "Unmute")
            .accessibilityLabel(volumeBeforeMute == nil ? "Mute" : "Unmute")
            Slider(value: Binding(get: { Double(volume) }, set: { setVolume(Float($0)) }), in: 0...1)
                .controlSize(.small)
                .frame(minWidth: 50, idealWidth: 90, maxWidth: 90)
                .accessibilityLabel("Volume")
                .accessibilityIdentifier("player.volume")
        }
    }

    private func symbol(for volume: Float) -> String {
        if volumeBeforeMute != nil { return "speaker.slash.fill" }
        switch volume {
        case ...0: return "speaker.fill"
        case ..<0.33: return "speaker.wave.1.fill"
        case ..<0.66: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    private func toggleMute() {
        if let restored = volumeBeforeMute {
            volumeBeforeMute = nil
            player.setVolume(restored > 0 ? restored : 0.5)
        } else {
            volumeBeforeMute = player.volume
            player.setVolume(0)
        }
    }

    private func setVolume(_ volume: Float) {
        volumeBeforeMute = nil
        player.setVolume(volume)
    }
}
