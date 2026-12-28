import PlayerCore
import SwiftUI

/// The practice bar (docs/design/v2-simple.md §1.4): the file's name and folder, playback with a plain slider,
/// the waveform with its loops, the file's Loops switch and pause between loops, and every loop's line. All loop
/// editing happens here: no window, popover or sheet.
///
/// What changes often has its own small view that reads it (Play/Pause, the playing loop, the times, the status line),
/// so a loop starting or a press of Play doesn't evaluate the whole bar again (the 16 ms budget, §8).
struct PracticeBar: View {
    /// The window's content height: the loop list never grows into the track list's last three rows (§1.4).
    let room: BarRoom
    @Environment(PlayerController.self) private var player
    @State private var layout = BarLayout()
    @State private var shown = ShownFile()

    /// The bar without its loop list: divider, title line, playback row, waveform and the Loops row.
    private static let fixedHeight: CGFloat = 7 + titleHeight + 44 + WaveformStripView.height + 34
    private static let titleHeight: CGFloat = 22
    /// Three track-list rows with the list's insets.
    private static let trackListMinimum: CGFloat = 3 * 32 + 24

    // The container reads only which file is current; each part reads its own slice (the 16 ms budget, §8).
    var body: some View {
        Group {
            if let track = player.currentTrack {
                VStack(spacing: 0) {
                    BarDivider(room: room, layout: layout)
                    BarTitle(track: track)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                        .frame(height: Self.titleHeight)
                    playbackRow
                    BarWaveform(track: track)
                        .padding(.horizontal, 16)
                    // The loop list follows a file change a frame later (ShownFile).
                    PracticeBarLoops(track: shown.track ?? track, duration: shown.track == nil ? player.duration : shown.duration,
                                     layout: layout, room: room)
                }
            } else {
                emptyBar
            }
        }
        .background(.bar)
        .onChange(of: player.currentTrack, initial: true) { shown.follow(player) }
        // The bar's own height, for the window's layout (a constraint, so a bar update doesn't measure the bar again):
        // it changes with the number of loop lines, the divider and the window's height only.
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if room.barHeight != height { room.barHeight = height }
        }
    }

    /// No file yet (§3): one line, Play dimmed where it will be and how to start. The list gets the room.
    private var emptyBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                BarTransport()
                    .disabled(true)
                    .opacity(0.5)
                Text("Double-click a file to play it")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("bar.hint")
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    /// Row 2: Previous, Play/Pause and Next, the playback slider with its times, speed and volume.
    private var playbackRow: some View {
        HStack(spacing: 12) {
            BarTransport()
            PlaybackPosition()
            SpeedControl()
            VolumeControl()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// The loop list's height: the one being dragged or set with the divider (`custom`, 0 for none), else the one that
    /// fits `count` loops; never more than the window leaves after the track list's three rows.
    static func loopListHeight(count: Int, custom: Double, dragged: CGFloat?, windowHeight: CGFloat) -> CGFloat {
        clamped(dragged ?? (custom > 0 ? CGFloat(custom) : PracticeBarLoops.fittedListHeight(count: count)), windowHeight: windowHeight)
    }

    static func clamped(_ height: CGFloat, windowHeight: CGFloat) -> CGFloat {
        let room = windowHeight - fixedHeight - trackListMinimum
        return min(max(height, PracticeBarLoops.rowHeight), max(PracticeBarLoops.rowHeight, room))
    }
}

/// The file the loop list shows: the current one, a frame after it changes. A file change's update is split in two,
/// each with its own frame (the title, playback row and waveform, then the loop list), instead of one long one (§8).
@Observable
final class ShownFile {
    private(set) var track: Track?
    private(set) var duration: TimeInterval = 0

    /// After this turn's update has been drawn: a timer runs once the run loop has committed it and slept.
    func follow(_ player: PlayerController) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1)) { [weak self, weak player] in
            MainActor.assumeIsolated {
                guard let self, let player else { return }
                if self.track != player.currentTrack { self.track = player.currentTrack }
                if self.duration != player.duration { self.duration = player.duration }
            }
        }
    }
}

/// The loop list's height while the divider is being dragged (stored when the drag ends): read by the loop list only.
@Observable
final class BarLayout {
    var draggedHeight: CGFloat?
}

/// Between the bar and the window's layout: the window's content height, set by the layout when it changes (a
/// resize, never per action), so the loop list keeps the track list's three rows; and the bar's height, set by the bar
/// when it changes, which the layout gives the bar's view.
@Observable
final class BarRoom {
    var windowHeight: CGFloat = 640
    var barHeight: CGFloat = 49
}

/// Above the bar: drag to set the loop list's height, double-click to fit the loops again (§1.4).
private struct BarDivider: View {
    let room: BarRoom
    let layout: BarLayout
    @Environment(LoopsModel.self) private var model
    /// The loop list's height set with the divider; 0 fits the loops (remembered; double-click the divider to fit).
    @AppStorage("practiceBar.listHeight") private var customListHeight: Double = 0
    @State private var dragStartHeight: CGFloat?

    private var listHeight: CGFloat {
        PracticeBar.loopListHeight(count: model.loops?.sections.count ?? 0, custom: customListHeight,
                                   dragged: layout.draggedHeight, windowHeight: room.windowHeight)
    }

    var body: some View {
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
                    layout.draggedHeight = PracticeBar.clamped(start - drag.translation.height, windowHeight: room.windowHeight)
                }
                .onEnded { _ in
                    if let dragged = layout.draggedHeight { customListHeight = Double(dragged) } // stored once, when the drag ends
                    layout.draggedHeight = nil
                    dragStartHeight = nil
                })
            .onTapGesture(count: 2) { customListHeight = 0 }
            .accessibilityRepresentation {
                // A slider for VoiceOver: the loop list's height.
                Slider(value: Binding(get: { Double(listHeight) }, set: { customListHeight = $0 }),
                       in: Double(PracticeBarLoops.rowHeight)...Double(max(listHeight, PracticeBar.clamped(.infinity, windowHeight: room.windowHeight)))) {
                    Text("Practice bar height")
                }
            }
            .accessibilityIdentifier("bar.divider")
    }
}

/// Row 1: the file's name, then its folder, dimmed; the folder shortens first, then the name in the middle (in full
/// in its help tag and for VoiceOver). A click shows the playing file in the list (§1.4). Its own view: it reads the
/// sidebar folders, which change with every read of a folder.
private struct BarTitle: View {
    let track: Track
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser

    var body: some View {
        let folders = folderNames
        let path = folders.joined(separator: " › ")
        Button {
            app.revealPlayingTrack()
        } label: {
            HStack(spacing: 6) {
                Text(track.name)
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
        .help(track.name)
        // "02 At the Station, in Japanese Course, Lesson 1" (§5): the name is the label, so UI tests find the file.
        .accessibilityLabel(track.name)
        .accessibilityValue(String(localized: "in \(folders.joined(separator: ", "))", comment: "VoiceOver: the playing file's folder"))
        .accessibilityIdentifier("bar.title")
    }

    /// ["Japanese Course", "Lesson 1"]: from the track's sidebar folder down to its own folder.
    private var folderNames: [String] {
        let names = browser.folderNames(of: track)
        return names.isEmpty ? [track.folderURL.lastPathComponent] : names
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
    @Environment(LoopsModel.self) private var model

    var body: some View {
        LoopWaveformStrip(
            controller: app.waveform, track: track, duration: player.duration,
            content: .init(trackID: track.id, loops: model.loops, activeLoopID: model.activeLoopID,
                           selection: model.selection(in: track.id), isInteractive: player.duration >= 1)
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
    /// The file changed during a drag: the rest of it does nothing (it was aimed at the other file).
    @State private var dragOutlivedItsFile = false
    /// When an arrow key last moved the place: a held key moves it at most every 50 ms, as on the waveform.
    @State private var lastKeyStep = KeyStep()
    @State private var sliderWidth: CGFloat = 0

    private final class KeyStep {
        var time: TimeInterval = 0
    }

    /// The step of the arrow keys and VoiceOver.
    static let step: TimeInterval = 5

    var body: some View {
        // Reading seekRevision redraws the paused position after a seek or a new file.
        let _ = player.clock.seekRevision
        TimelineView(.playback(every: 0.5, paused: !player.isPlaying || dragged != nil)) { _ in
            let duration = player.duration
            let elapsed = min(dragged ?? player.currentTime, duration)
            HStack(spacing: 8) {
                Text(Formatting.duration(elapsed)).accessibilityLabel("Elapsed").accessibilityValue(Formatting.duration(elapsed))
                    .accessibilityIdentifier("bar.elapsed")
                BarSlider(
                    value: Self.sliderValue(elapsed, of: duration, width: sliderWidth), range: 0...max(duration, 1), controlSize: .small,
                    label: String(localized: "Position"), spokenValue: Self.spokenPosition(elapsed, of: duration), identifier: "bar.position",
                    onChange: { position, isFinished in
                        if isFinished {
                            if !dragOutlivedItsFile { player.seek(to: position) }
                            dragged = nil
                            dragOutlivedItsFile = false
                        } else if !dragOutlivedItsFile {
                            dragged = position
                        }
                    },
                    onStep: { direction in
                        let now = ProcessInfo.processInfo.systemUptime
                        guard now - lastKeyStep.time >= 0.05 else { return } // a held key: at most every 50 ms
                        lastKeyStep.time = now
                        step(direction)
                    }
                )
                .accessible()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sliderWidth = $0 }
                Text("−" + Formatting.duration(max(0, duration - elapsed))).accessibilityLabel("Remaining")
                    .accessibilityValue(Formatting.duration(max(0, duration - elapsed)))
                    .accessibilityIdentifier("bar.remaining")
            }
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .onChange(of: player.currentTrack?.id) {
            if dragged != nil {
                dragged = nil
                dragOutlivedItsFile = true
            }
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

/// Speed [−] 0.8× [+] (§1.4).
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
            BarSlider(value: Double(player.volume), range: 0...1, label: String(localized: "Volume"), identifier: "bar.volume",
                      onChange: { value, _ in player.setVolume(Float(value)) })
                .accessible()
                .frame(width: 100)
        }
    }
}
