import PlayerCore
import SwiftUI

/// Speed · sleep timer · Queue/Lyrics/Loops toggles · volume (B7 right zone).
struct PlayerAccessories: View {
    /// Shows the custom sleep timer sheet (hosted by the player bar).
    let changeSleepTimer: () -> Void

    var body: some View {
        HStack(spacing: Metrics.playerGroupSpacing) {
            SpeedButton()
            SleepTimerChip(requestChange: changeSleepTimer)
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
                .frame(height: Metrics.playerHitSize) // centred on the icon buttons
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
        HStack(spacing: Metrics.playerItemSpacing) {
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
                .font(.system(size: Metrics.playerSymbolSize))
                .foregroundStyle(isShowing || isHighlighted ? Color.accentColor : .secondary)
                .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize)
        }
        .help(isShowing ? "Hide \(title)" : "Show \(title)")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isShowing ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// App volume: mute toggle + slider (persisted by the player, not system volume).
///
/// Muted means volume 0, so it stays in sync with menu and keyboard volume changes; the volume to restore
/// is remembered across launches.
private struct VolumeControl: View {
    @Environment(PlayerController.self) private var player
    @AppStorage("player.volumeBeforeMute") private var volumeBeforeMute = 1.0

    var body: some View {
        let volume = player.volume
        HStack(spacing: 4) {
            Button(action: toggleMute) {
                Image(systemName: symbol(for: volume))
                    .font(.system(size: Metrics.playerSymbolSize))
                    // Monochrome: the waves were drawn as a dimmer layer on top of .secondary (about 1.8:1).
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(.secondary)
                    // Leading: the speaker stays put while the number of waves changes.
                    .frame(width: Metrics.playerHitSize, height: Metrics.playerHitSize, alignment: .leading)
            }
            .help(volume > 0 ? "Mute" : "Unmute")
            .accessibilityLabel(volume > 0 ? "Mute" : "Unmute")
            Slider(value: Binding(get: { Double(volume) }, set: { player.setVolume(Float($0)) }), in: 0...1)
                .controlSize(.small)
                .frame(minWidth: 50, idealWidth: 90, maxWidth: 90)
                .accessibilityLabel("Volume")
                .accessibilityIdentifier("player.volume")
        }
    }

    private func symbol(for volume: Float) -> String {
        switch volume {
        case ...0: "speaker.slash.fill"
        case ..<0.33: "speaker.wave.1.fill"
        case ..<0.66: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }

    private func toggleMute() {
        if player.volume > 0 {
            volumeBeforeMute = Double(player.volume)
            player.setVolume(0)
        } else {
            player.setVolume(Float(volumeBeforeMute > 0.01 ? volumeBeforeMute : 0.5))
        }
    }
}
