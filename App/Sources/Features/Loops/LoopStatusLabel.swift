import PlayerCore
import SwiftUI

/// Player-bar subtitle shown instead of the artist line while loops are in use (docs/design/ab-repeat.md §7):
/// "Chorus · 2 of 5", "Chorus · again in 2 sec", "Next: Bridge in 3 sec", "Past the last loop",
/// "New loop from 0:42.3…". Click shows the Loops tab.
///
/// The text polls the clock only while a loop is playing and the music plays; otherwise it is frozen.
/// It reports a zero minimum width, so the changing text never changes the bar's minimum size.
struct LoopStatusLabel: View {
    @Environment(PlayerController.self) private var player
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if player.loopState != .inactive {
            Button(action: showLoops) {
                HStack(spacing: 4) {
                    Image(systemName: LoopsStyle.symbol)
                        .font(.system(size: 10))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    LoopStatusText(player: player)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 0, alignment: .leading)
            .help(helpText)
            .accessibilityIdentifier("loops.status")
        }
    }

    /// "Artist — Album · Click to show Loops".
    private var helpText: String {
        let subtitle = [Formatting.artistName(player.currentTrack?.artist), player.currentTrack?.album]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        return String(localized: "\(subtitle) · Click to show Loops", comment: "Help tag of the loop status in the player bar")
    }

    private func showLoops() {
        navigator.inspectorTab = .loops
        navigator.isInspectorPresented = true
    }
}

private struct LoopStatusText: View {
    let player: PlayerController

    var body: some View {
        if case .playing = player.loopState {
            TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying)) { _ in
                let _ = player.seekRevision
                text
            }
        } else {
            text
        }
    }

    private var text: some View {
        let loops = player.currentLoops
        let phase = LoopPhase(state: player.loopState, status: player.loopStatus, loops: loops, repeatMode: player.repeatMode)
        return Text(phase?.subtitle(loops: loops) ?? "")
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityLabel(phase?.spokenSubtitle(loops: loops) ?? "")
            .accessibilityAddTraits(.updatesFrequently)
    }
}
