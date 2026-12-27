import PlayerCore
import SwiftUI

/// The practice bar (docs/design/v2-simple.md §1.3): playback, the waveform with its loops, the file's Loops switch
/// and pause between loops, and every loop's line. All loop editing happens here: no window, popover or sheet.
struct PracticeBar: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player
    @Environment(FolderBrowser.self) private var browser
    @Environment(\.undoManager) private var undoManager
    /// The loop list's height set with the divider; 0 fits the loops (remembered; double-click the divider to fit).
    @AppStorage("practiceBar.listHeight") private var customListHeight: Double = 0
    @State private var dragStartHeight: CGFloat?

    var body: some View {
        let track = player.currentTrack
        VStack(spacing: 0) {
            divider
            playbackRow
            waveformRow(track)
            if let track {
                PracticeBarLoops(track: track, loops: player.currentLoops, actions: LoopActions(player: player, undoManager: undoManager),
                                 duration: player.duration, listHeight: customListHeight > 0 ? customListHeight : nil)
            } else {
                Color.clear.frame(height: 34 + PracticeBarLoops.rowHeight)
            }
        }
        .background(.bar)
    }

    private var playbackRow: some View {
        let hasFile = player.currentTrack != nil
        return HStack(spacing: 12) {
            transport
            title
            Spacer(minLength: 12)
            PlaybackTimes()
            SpeedControl()
            VolumeControl()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .disabled(!hasFile)
        .opacity(hasFile ? 1 : 0.5)
    }

    @ViewBuilder
    private func waveformRow(_ track: Track?) -> some View {
        Group {
            if let track {
                LoopWaveformStrip(
                    controller: app.waveform, track: track, duration: player.duration,
                    content: .init(trackID: track.id, loops: player.currentLoops, activeLoopID: player.activeLoopSectionID,
                                   selection: LoopsSession.shared.selection(in: track.id), isInteractive: player.duration >= 1)
                )
            } else {
                Text("Double-click a file to play it")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: WaveformStripView.height)
            }
        }
        .padding(.horizontal, 16)
    }

    /// The loop list's height now: the one set with the divider, else the one that fits the loops.
    private var listHeight: CGFloat {
        customListHeight > 0 ? CGFloat(customListHeight) : PracticeBarLoops.fittedListHeight(count: player.currentLoops?.sections.count ?? 0)
    }

    /// Above the bar: drag to set the loop list's height, double-click to fit the loops again (§1.3).
    private var divider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let start = dragStartHeight ?? listHeight
                    dragStartHeight = start
                    customListHeight = Double(min(max(start - drag.translation.height, PracticeBarLoops.rowHeight), 420))
                }
                .onEnded { _ in dragStartHeight = nil })
            .onTapGesture(count: 2) { customListHeight = 0 }
            .accessibilityRepresentation {
                // A slider for VoiceOver: the loop list's height.
                Slider(value: Binding(get: { Double(listHeight) }, set: { customListHeight = $0 }),
                       in: Double(PracticeBarLoops.rowHeight)...420) { Text("Practice bar height") }
            }
            .accessibilityIdentifier("bar.divider")
    }

    private var transport: some View {
        HStack(spacing: 6) {
            Button("Previous File", systemImage: "backward.fill") { player.previous() }
                .accessibilityIdentifier("bar.previous")
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.togglePlayPause() }
                .font(.title2)
                .frame(width: 36, height: 36)
                .accessibilityIdentifier("bar.playPause")
            Button("Next File", systemImage: "forward.fill") { player.next() }
                .disabled(!player.hasNext)
                .accessibilityIdentifier("bar.next")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .frame(minHeight: 28)
    }

    /// The file name; clicking it shows its folder (§1.2).
    private var title: some View {
        Button(player.currentTrack?.name ?? "") {
            if let folder = player.currentTrack?.folderURL { browser.show(folder) }
        }
        .buttonStyle(.plain)
        .lineLimit(1)
        .truncationMode(.middle)
        .help(player.currentTrack?.name ?? "")
        .accessibilityIdentifier("bar.title")
    }
}

/// Elapsed and remaining time, ticking twice a second while playing (none while paused).
private struct PlaybackTimes: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        // Reading seekRevision redraws the paused times after a seek.
        let _ = player.seekRevision
        TimelineView(.playback(every: 0.5, paused: !player.isPlaying)) { _ in
            let elapsed = player.currentTime
            let remaining = max(0, player.duration - elapsed)
            HStack(spacing: 8) {
                Text(Formatting.duration(elapsed)).accessibilityLabel("Elapsed").accessibilityValue(Formatting.duration(elapsed))
                    .accessibilityIdentifier("bar.elapsed")
                Text("−" + Formatting.duration(remaining)).accessibilityLabel("Remaining").accessibilityValue(Formatting.duration(remaining))
                    .accessibilityIdentifier("bar.remaining")
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }
}

/// Speed [−] 0.8× [+] (§1.3).
private struct SpeedControl: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack(spacing: 4) {
            Button("Slower", systemImage: "minus") { player.slower() }
                .disabled(player.rate <= PlayerController.speeds.first ?? 0)
                .accessibilityIdentifier("bar.slower")
            Text(SpeedText.label(player.rate))
                .monospacedDigit()
                .frame(minWidth: 44)
                .accessibilityLabel("Speed")
                .accessibilityValue(Text("\(player.rate.formatted()) times"))
                .accessibilityIdentifier("bar.speed")
            Button("Faster", systemImage: "plus") { player.faster() }
                .disabled(player.rate >= PlayerController.speeds.last ?? 0)
                .accessibilityIdentifier("bar.faster")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
    }
}

private struct VolumeControl: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
            Slider(value: Binding(get: { Double(player.volume) }, set: { player.setVolume(Float($0)) }), in: 0...1)
                .frame(width: 100)
                .accessibilityLabel("Volume")
                .accessibilityIdentifier("bar.volume")
        }
    }
}
