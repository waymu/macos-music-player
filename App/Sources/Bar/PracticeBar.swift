import PlayerCore
import SwiftUI

/// The practice bar (docs/design/v2-simple.md §1.3, §1.4): the file's name and folder, playback with a plain slider,
/// the waveform with its loops, the file's Loops switch and pause between loops, and every loop's line. All loop
/// editing happens here: no window, popover or sheet.
///
/// What changes often has its own small view that reads it (Play/Pause, the playing loop, the times, the status line),
/// so a loop starting or a press of Play doesn't evaluate the whole bar again (the 16 ms budget, §8).
struct PracticeBar: View {
    /// The window's content height: the loop list never grows into the folder list's last three rows (§1.3).
    let windowHeight: CGFloat
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player
    @Environment(FolderBrowser.self) private var browser
    /// The loop list's height set with the divider; 0 fits the loops (remembered; double-click the divider to fit).
    @AppStorage("practiceBar.listHeight") private var customListHeight: Double = 0
    /// The height while the divider is being dragged (stored when the drag ends).
    @State private var draggedHeight: CGFloat?
    @State private var dragStartHeight: CGFloat?

    /// The bar without its loop list: divider, title line, playback row, waveform and the Loops row.
    private static let fixedHeight: CGFloat = 7 + titleHeight + 44 + WaveformStripView.height + 34
    private static let titleHeight: CGFloat = 22
    /// Three folder-list rows with the list's insets.
    private static let folderListMinimum: CGFloat = 3 * 32 + 24

    var body: some View {
        let track = player.currentTrack
        VStack(spacing: 0) {
            divider
            titleRow(track)
            playbackRow(track)
            Group {
                if let track {
                    BarWaveform(track: track)
                } else {
                    Text("Double-click a file to play it")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: WaveformStripView.height)
                }
            }
            .padding(.horizontal, 16)
            if let track {
                PracticeBarLoops(track: track, loops: player.currentLoops, duration: player.duration, listHeight: listHeight)
            } else {
                Color.clear.frame(height: 34 + PracticeBarLoops.rowHeight)
            }
        }
        .background(.bar)
    }

    /// Row 1: the file's name, then its folder, dimmed; the folder shortens first, then the name in the middle (in full
    /// in its help tag and for VoiceOver). A click shows the playing file in the list (§1.4).
    private func titleRow(_ track: Track?) -> some View {
        let folders = track.map(folderNames) ?? []
        let path = folders.joined(separator: " › ")
        return Button {
            app.revealPlayingTrack()
        } label: {
            HStack(spacing: 6) {
                Text(track?.name ?? "")
                    .truncationMode(.middle)
                    .layoutPriority(1)
                if !path.isEmpty {
                    Text("·  " + path)
                        .foregroundStyle(.secondary)
                        .truncationMode(.head)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(track?.name ?? "")
        // "02 At the Station, in Japanese Course, Lesson 1" (§5): the name is the label, so UI tests find the file.
        .accessibilityLabel(track?.name ?? "")
        .accessibilityValue(folders.isEmpty ? "" : String(localized: "in \(folders.joined(separator: ", "))", comment: "VoiceOver: the playing file's folder"))
        .accessibilityIdentifier("bar.title")
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .frame(height: Self.titleHeight)
    }

    /// ["Japanese Course", "Lesson 1"]: from the opened folder down to the file's folder.
    private func folderNames(_ track: Track) -> [String] {
        let folder = track.folderURL.standardizedFileURL.pathComponents
        guard let root = browser.root?.standardizedFileURL.pathComponents, folder.starts(with: root) else {
            return [track.folderURL.lastPathComponent]
        }
        return Array(folder.dropFirst(root.count - 1))
    }

    /// Row 2: Previous, Play/Pause and Next, the playback slider with its times, speed and volume.
    private func playbackRow(_ track: Track?) -> some View {
        HStack(spacing: 12) {
            BarTransport()
            PlaybackPosition()
            SpeedControl()
            VolumeControl()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .disabled(track == nil)
        .opacity(track == nil ? 0.5 : 1)
    }

    /// The loop list's height now: the one being dragged or set with the divider, else the one that fits the loops;
    /// never more than the window leaves after the folder list's three rows.
    private var listHeight: CGFloat {
        let wanted = draggedHeight ?? (customListHeight > 0 ? CGFloat(customListHeight)
            : PracticeBarLoops.fittedListHeight(count: player.currentLoops?.sections.count ?? 0))
        return clamped(wanted)
    }

    private func clamped(_ height: CGFloat) -> CGFloat {
        let room = windowHeight - Self.fixedHeight - Self.folderListMinimum
        return min(max(height, PracticeBarLoops.rowHeight), max(PracticeBarLoops.rowHeight, room))
    }

    /// Above the bar: drag to set the loop list's height, double-click to fit the loops again (§1.3).
    private var divider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let start = dragStartHeight ?? listHeight
                    dragStartHeight = start
                    draggedHeight = clamped(start - drag.translation.height)
                }
                .onEnded { _ in
                    if let draggedHeight { customListHeight = Double(draggedHeight) } // stored once, when the drag ends
                    draggedHeight = nil
                    dragStartHeight = nil
                })
            .onTapGesture(count: 2) { customListHeight = 0 }
            .accessibilityRepresentation {
                // A slider for VoiceOver: the loop list's height.
                Slider(value: Binding(get: { Double(listHeight) }, set: { customListHeight = $0 }),
                       in: Double(PracticeBarLoops.rowHeight)...Double(max(listHeight, clamped(.infinity)))) { Text("Practice bar height") }
            }
            .accessibilityIdentifier("bar.divider")
    }

}

/// Previous, Play/Pause and Next.
private struct BarTransport: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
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
}

/// The waveform with the file's loops, the playing one and the selected one.
private struct BarWaveform: View {
    let track: Track
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player

    var body: some View {
        LoopWaveformStrip(
            controller: app.waveform, track: track, duration: player.duration,
            content: .init(trackID: track.id, loops: player.currentLoops, activeLoopID: player.activeLoopSectionID,
                           selection: LoopsSession.shared.selection(in: track.id), isInteractive: player.duration >= 1)
        )
    }
}

/// The plain playback slider (§1.4), with the elapsed time on its left and the remaining time on its right. A click
/// or drag seeks when it ends (the times follow the drag); it never makes a loop. Focused, the arrow keys move 5 s, as
/// do VoiceOver's increment and decrement. It's read twice a second while playing, with the times (not at all while
/// paused), and only changes when it moves by a point: it costs no CPU worth measuring (§8).
struct PlaybackPosition: View {
    @Environment(PlayerController.self) private var player
    /// Where the slider is being dragged to, until the drag ends.
    @State private var dragged: TimeInterval?
    @State private var sliderWidth: CGFloat = 0

    /// The step of the arrow keys and VoiceOver.
    static let step: TimeInterval = 5

    var body: some View {
        // Reading seekRevision redraws the paused position after a seek or a new file.
        let _ = player.seekRevision
        TimelineView(.playback(every: 0.5, paused: !player.isPlaying || dragged != nil)) { _ in
            let duration = player.duration
            let elapsed = min(dragged ?? player.currentTime, duration)
            HStack(spacing: 8) {
                Text(Formatting.duration(elapsed)).accessibilityLabel("Elapsed").accessibilityValue(Formatting.duration(elapsed))
                    .accessibilityIdentifier("bar.elapsed")
                Slider(value: Binding(get: { Self.sliderValue(elapsed, of: duration, width: sliderWidth) }, set: { position in
                    if dragged != nil { dragged = position } else { player.seek(to: position) }
                }), in: 0...max(duration, 1)) { isEditing in
                    if isEditing {
                        dragged = player.currentTime
                    } else if let target = dragged {
                        dragged = nil
                        player.seek(to: target)
                    }
                }
                .controlSize(.small)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sliderWidth = $0 }
                .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
                    step(press.key == .rightArrow ? 1 : -1)
                    return .handled
                }
                .accessibilityLabel("Position")
                .accessibilityValue(Self.spokenPosition(elapsed, of: duration))
                .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
                .accessibilityIdentifier("bar.position")
                Text("−" + Formatting.duration(max(0, duration - elapsed))).accessibilityLabel("Remaining")
                    .accessibilityValue(Formatting.duration(max(0, duration - elapsed)))
                    .accessibilityIdentifier("bar.remaining")
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    private func step(_ direction: Double) {
        player.seek(to: Self.stepped(from: player.currentTime, by: direction * Self.step, duration: player.duration))
    }

    /// `elapsed` rounded to the slider's points, so it changes (and redraws) only when it moves by a point.
    static func sliderValue(_ elapsed: TimeInterval, of duration: TimeInterval, width: CGFloat) -> TimeInterval {
        guard width > 0, duration > 0 else { return elapsed }
        let perPoint = duration / Double(width)
        return min((elapsed / perPoint).rounded() * perPoint, duration)
    }

    /// The place `delta` seconds from `time`, within the file.
    static func stepped(from time: TimeInterval, by delta: TimeInterval, duration: TimeInterval) -> TimeInterval {
        min(max(0, time + delta), max(0, duration))
    }

    /// "0:42 of 2:10" (VoiceOver, §5).
    static func spokenPosition(_ elapsed: TimeInterval, of duration: TimeInterval) -> String {
        String(localized: "\(Formatting.duration(elapsed)) of \(Formatting.duration(duration))", comment: "VoiceOver: playback position")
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
