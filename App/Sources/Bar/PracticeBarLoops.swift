import PlayerCore
import SwiftUI

/// The practice bar's loop rows (docs/design/v2-simple.md §1.4, rows 4–5): the file's Loops switch, its pause between
/// loops and the status line; then every loop, one line each in time order, edited in place. Selection is shared with
/// the waveform through ``LoopsModel``. What changes while playing (the playing loop's ▶, the selection, the status
/// line) is read by small views of its own, so a loop starting doesn't evaluate every line again.
struct PracticeBarLoops: View {
    /// The file shown, a frame behind the current one when it changes (``ShownFile``), and its length.
    let track: Track
    let duration: TimeInterval
    /// The divider's drag, for the loop list's height (it fits up to four lines by default, then scrolls).
    let layout: BarLayout
    let room: BarRoom

    static let rowHeight: CGFloat = 30
    static let titlesHeight: CGFloat = 16
    static let fittedRows = 4

    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player
    @Environment(LoopsModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("practiceBar.listHeight") private var customListHeight: Double = 0
    @FocusState private var focus: Field?
    /// Whether the pointer is over the loop lines (the list doesn't scroll by itself then: the user may be about to edit
    /// one), and the part of the lines in view (a loop starting on a line in view scrolls nothing). Not observed, so
    /// neither evaluates the lines again.
    @State private var listState = ListState()

    private final class ListState {
        var isPointerOver = false
        var visibleRect = CGRect.zero

        /// Whether line `index` is wholly in view.
        func showsLine(_ index: Int) -> Bool {
            let top = CGFloat(index) * PracticeBarLoops.rowHeight
            return visibleRect.height > 0 && top >= visibleRect.minY - 0.5 && top + PracticeBarLoops.rowHeight <= visibleRect.maxY + 0.5
        }
    }

    /// What a stepper edits: it changes when the bar shows another file, which ends any typing (committed to the file
    /// it was typed for).
    enum Field: Hashable {
        case pauseBetweenLoops(Track.ID)
        case plays(LoopSection.ID)
        case pause(LoopSection.ID)
    }

    /// What an unused line of the pool holds (hidden).
    private static let unusedSlot = LoopSection(start: 0, end: 1)

    /// The list height that shows `count` loops (the hint line when there are none), up to ``fittedRows``.
    static func fittedListHeight(count: Int) -> CGFloat {
        count == 0 ? rowHeight : titlesHeight + CGFloat(min(count, fittedRows)) * rowHeight
    }

    /// The current file's loops (live, as they're edited); the file shown's saved ones in the frame before the list
    /// follows a file change.
    private var loops: TrackLoops? { player.currentTrack?.id == track.id ? model.loops : app.store.loops(for: track) }
    private var sections: [LoopSection] { loops?.sections ?? [] }
    private var listHeight: CGFloat {
        PracticeBar.loopListHeight(count: sections.count, custom: customListHeight, dragged: layout.draggedHeight, windowHeight: room.windowHeight)
    }
    private var actions: LoopActions { LoopActions(player: player, loops: model, undoManager: undoManager) }

    var body: some View {
        VStack(spacing: 0) {
            switchRow
                .padding(.horizontal, 16)
                .frame(height: 34)
            // The list stays when a file has no loops (the hint covers it), so the next file's loops don't build it anew.
            list
                .opacity(sections.isEmpty ? 0 : 1)
                .accessibilityHidden(sections.isEmpty)
                .overlay {
                    if sections.isEmpty {
                        Text("Drag across the waveform to make a loop")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("loops.hint")
                    }
                }
                .frame(height: listHeight)
        }
    }

    // MARK: Row 3: the file's loops

    private var switchRow: some View {
        HStack(spacing: 16) {
            // Standing alone, not grouped with anything (an rc.1 lesson).
            Toggle("Loops", isOn: Binding(get: { loops?.isEnabled == true }, set: { actions.setEnabled($0) }))
                .toggleStyle(.switch)
                .disabled(sections.isEmpty)
                .accessibilityIdentifier("loops.toggle")
            HStack(spacing: 6) {
                Text("Pause between loops").foregroundStyle(.secondary)
                LoopStepperField(
                    title: String(localized: "Pause between loops"),
                    text: LoopText.pause(loops?.pauseBetweenSections ?? 0),
                    spokenText: LoopText.spokenPause(loops?.pauseBetweenSections ?? 0),
                    canDecrement: (loops?.pauseBetweenSections ?? 0) > LoopSection.pauseRange.lowerBound,
                    canIncrement: (loops?.pauseBetweenSections ?? 0) < LoopSection.pauseRange.upperBound,
                    identifier: "loops.pauseBetween",
                    focus: $focus,
                    field: .pauseBetweenLoops(track.id),
                    decrement: { setPauseBetweenLoops(up: false) },
                    increment: { setPauseBetweenLoops(up: true) },
                    commit: { text in
                        guard let seconds = LoopText.parsePause(text) else { return false }
                        actions.setPauseBetweenLoops(seconds, in: track.id)
                        return true
                    }
                )
            }
            .disabled(sections.count < 2)
            Spacer(minLength: 8)
            LoopStatusLine(loops: loops)
        }
    }

    private func setPauseBetweenLoops(up: Bool) {
        actions.setPauseBetweenLoops(LoopText.nudgedPause(loops?.pauseBetweenSections ?? 0, up: up), in: track.id)
    }

    // MARK: Row 4: every loop

    private var list: some View {
        VStack(spacing: 0) {
            columnTitles
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) { // a file has a handful of loops: no lazy stack (its cells add unlabelled wrappers)
                        // A pool of lines by position, at least four, the unused ones hidden: another file's loops (or
                        // none) change what the lines show, not which lines exist, so a file change creates no controls.
                        ForEach(0..<max(Self.fittedRows, sections.count), id: \.self) { index in
                            LoopLine(section: sections.indices.contains(index) ? sections[index] : Self.unusedSlot, index: index,
                                     trackID: track.id, duration: duration, isShown: sections.indices.contains(index), focus: $focus)
                                .equatable()
                                .id(index)
                        }
                    }
                    .frame(height: CGFloat(sections.count) * Self.rowHeight, alignment: .top) // scrolls over the loops only
                    .clipped()
                }
                .background {
                    SelectionFollower(trackID: track.id) { id in
                        if let index = sections.firstIndex(where: { $0.id == id }) { withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(index) } }
                    }
                    // The loop that starts playing brings its line into view, unless a line is being edited. A line already in
                    // view isn't scrolled to: no scroll (and no animation) on every loop jump (§8).
                    ActiveLoopFollower(trackID: track.id) { id in
                        guard !listState.isPointerOver, focus == nil, let index = sections.firstIndex(where: { $0.id == id }),
                              !listState.showsLine(index)
                        else { return }
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(index) }
                    }
                }
                // One observer for the whole list, called when it scrolls or resizes (not per line, not per update).
                .onScrollGeometryChange(for: CGRect.self, of: { $0.visibleRect }) { _, rect in listState.visibleRect = rect }
                .onHover { listState.isPointerOver = $0 }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Loops")
            }
        }
    }

    private var columnTitles: some View {
        HStack(spacing: Column.spacing) {
            Text("On").frame(width: Column.on)
            Text("Loop").frame(width: Column.number, alignment: .leading)
            Text("Part").frame(width: Column.part, alignment: .leading)
            Text("Plays").frame(width: Column.stepper, alignment: .leading)
            Text("").frame(width: Column.forever)
            Text("Pause between plays").frame(width: Column.stepper, alignment: .leading)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: Self.titlesHeight)
        .accessibilityHidden(true)
    }

    fileprivate enum Column {
        static let spacing: CGFloat = 10
        static let on: CGFloat = 24
        static let number: CGFloat = 34
        static let part: CGFloat = 150
        static let stepper: CGFloat = 120
        static let forever: CGFloat = 80
    }
}

/// One loop's line, edited in place. Equatable on what it shows (its loop, place and file), so when the file's loops
/// change (the Loops switch, another loop edited) only the lines whose loop changed are evaluated again.
private struct LoopLine: View, Equatable {
    let section: LoopSection
    let index: Int
    let trackID: Track.ID
    let duration: TimeInterval
    /// `false` for an unused line of the pool: hidden, out of reach of the pointer, the keyboard and VoiceOver.
    let isShown: Bool
    let focus: FocusState<PracticeBarLoops.Field?>.Binding
    @Environment(PlayerController.self) private var player
    @Environment(LoopsModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    private typealias Column = PracticeBarLoops.Column

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        // Two unused lines of the pool are equal whatever they hold: hidden, another file's loops don't redraw them.
        if !lhs.isShown, !rhs.isShown { return lhs.index == rhs.index }
        return lhs.section == rhs.section && lhs.index == rhs.index && lhs.trackID == rhs.trackID && lhs.duration == rhs.duration
            && lhs.isShown == rhs.isShown
    }

    private var actions: LoopActions { LoopActions(player: player, loops: model, undoManager: undoManager) }

    var body: some View {
        let name = String(localized: "Loop \(index + 1)")
        HStack(spacing: Column.spacing) {
            Toggle(String(localized: "\(name) on"), isOn: Binding(
                get: { section.isEnabled },
                set: { actions.setLoop(section.id, enabled: $0, in: trackID, duration: duration) }
            ))
            .toggleStyle(LoopCheckboxStyle(showsLabel: false))
            .frame(width: Column.on)
            .accessibilityIdentifier("loops.row.\(index).enabled")
            Group {
                LoopNumber(id: section.id, number: index + 1)
                    .frame(width: Column.number, alignment: .leading)
                Text(LoopText.preciseRange(section.start, section.end))
                    .frame(width: Column.part, alignment: .leading)
                    .accessibilityLabel(String(localized: "\(name), part"))
                    .accessibilityValue(LoopText.preciseRange(section.start, section.end))
                    .accessibilityIdentifier("loops.row.\(index).part")
                playsStepper(name: name)
                    .frame(width: Column.stepper, alignment: .leading)
                    .opacity(section.repeatCount == nil ? 0.4 : 1) // Forever dims the number
                Toggle("Forever", isOn: Binding(
                    get: { section.repeatCount == nil },
                    set: { forever in update(section, .changePlays) { $0.repeatCount = forever ? nil : player.loopDefaults.repeatCount ?? 3 } }
                ))
                .toggleStyle(LoopCheckboxStyle())
                .frame(width: Column.forever, alignment: .leading)
                .accessibilityLabel(String(localized: "\(name), play forever"))
                .accessibilityIdentifier("loops.row.\(index).forever")
                pauseStepper(name: name)
                    .frame(width: Column.stepper, alignment: .leading)
            }
            .opacity(section.isEnabled ? 1 : 0.5) // a loop that's off is dimmed
            Spacer(minLength: 0)
            Button(String(localized: "Delete \(name)"), systemImage: "trash") { delete(section.id) }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain) // drawn by SwiftUI: no AppKit button to make for each line
                .foregroundStyle(.secondary)
                .help(String(localized: "Delete \(name)"))
                .accessibilityIdentifier("loops.row.\(index).delete")
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
        .frame(height: PracticeBarLoops.rowHeight)
        .background { SelectionHighlight(id: section.id, trackID: trackID) }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { actions.play(section.id) }
        // At once, not after the double-click wait.
        .simultaneousGesture(TapGesture().onEnded { model.select(section.id, in: trackID) })
        .contextMenu {
            Button(section.isEnabled ? "Turn Off" : "Turn On") {
                actions.setLoop(section.id, enabled: !section.isEnabled, in: trackID, duration: duration)
            }
            Button("Delete") { delete(section.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "\(name), \(LoopText.time(section.start)) to \(LoopText.time(section.end))"))
        .accessibilityIdentifier("loops.row.\(index)")
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .disabled(!isShown)
        .accessibilityHidden(!isShown)
    }

    private func playsStepper(name: String) -> some View {
        let count = section.repeatCount
        return LoopStepperField(
            title: String(localized: "\(name), plays"),
            text: count.map(String.init) ?? "∞",
            fieldWidth: 44,
            canDecrement: (count ?? 0) > LoopSection.repeatCountRange.lowerBound,
            canIncrement: count.map { $0 < LoopSection.repeatCountRange.upperBound } ?? false,
            isFieldEnabled: count != nil,
            identifier: "loops.row.\(index).times",
            focus: focus,
            field: .plays(section.id),
            decrement: { setPlays(section, (count ?? 2) - 1) },
            increment: { setPlays(section, (count ?? 0) + 1) },
            commit: { text in
                guard let plays = LoopText.parsePlays(text) else { return false }
                setPlays(section, plays)
                return true
            }
        )
    }

    private func pauseStepper(name: String) -> some View {
        let pause = section.pauseBetweenRepeats
        return LoopStepperField(
            title: String(localized: "\(name), pause between plays"),
            text: LoopText.pause(pause),
            spokenText: LoopText.spokenPause(pause),
            fieldWidth: 52,
            canDecrement: pause > LoopSection.pauseRange.lowerBound,
            canIncrement: pause < LoopSection.pauseRange.upperBound,
            identifier: "loops.row.\(index).pause",
            focus: focus,
            field: .pause(section.id),
            decrement: { update(section, .changePause) { $0.pauseBetweenRepeats = LoopText.nudgedPause(pause, up: false) } },
            increment: { update(section, .changePause) { $0.pauseBetweenRepeats = LoopText.nudgedPause(pause, up: true) } },
            commit: { text in
                guard let seconds = LoopText.parsePause(text) else { return false }
                update(section, .changePause) { $0.pauseBetweenRepeats = seconds }
                return true
            }
        )
    }

    private func setPlays(_ section: LoopSection, _ count: Int) {
        let clamped = min(max(count, LoopSection.repeatCountRange.lowerBound), LoopSection.repeatCountRange.upperBound)
        update(section, .changePlays) { $0.repeatCount = clamped }
    }

    private func update(_ section: LoopSection, _ action: LoopUndoAction, _ change: (inout LoopSection) -> Void) {
        actions.update(section.id, in: trackID, duration: duration, action: action, change)
    }

    private func delete(_ id: LoopSection.ID) {
        if model.selection(in: trackID) == id { model.select(nil, in: trackID) }
        actions.delete(id)
    }
}

/// A line's number, with ▶ while its loop plays, in the playing loop's colour.
private struct LoopNumber: View {
    let id: LoopSection.ID
    let number: Int
    @Environment(LoopsModel.self) private var model

    var body: some View {
        let isPlaying = model.activeLoopID == id
        Text(isPlaying ? "▶ \(number)" : "\(number)")
            .fontWeight(isPlaying ? .semibold : nil)
            .foregroundStyle(isPlaying ? Color(nsColor: LoopsStyle.activeLoopColor()) : .primary) // as its band on the waveform
    }
}

/// The selected line's tint.
private struct SelectionHighlight: View {
    let id: LoopSection.ID
    let trackID: Track.ID
    @Environment(LoopsModel.self) private var model

    var body: some View {
        model.selection(in: trackID) == id ? Color.accentColor.opacity(0.15) : .clear
    }
}

/// Calls `scroll` with the loop that starts playing, to bring its line into view; also when the list shows another
/// file (a frame after the file changed, when its lines are there).
private struct ActiveLoopFollower: View {
    let trackID: Track.ID
    let scroll: (LoopSection.ID) -> Void
    @Environment(LoopsModel.self) private var model

    var body: some View {
        Color.clear
            .onChange(of: model.activeLoopID) { _, id in if let id { scroll(id) } }
            .onChange(of: trackID) { if let id = model.activeLoopID { scroll(id) } }
    }
}

/// Calls `scroll` with the loop selected (in the list or on the waveform), to bring its line into view.
private struct SelectionFollower: View {
    let trackID: Track.ID
    let scroll: (LoopSection.ID?) -> Void
    @Environment(LoopsModel.self) private var model

    var body: some View {
        Color.clear.onChange(of: model.selection(in: trackID)) { _, id in scroll(id) }
    }
}

/// A checkbox drawn by SwiftUI: no AppKit button to make for each loop line.
private struct LoopCheckboxStyle: ToggleStyle {
    var showsLabel = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 14))
                .foregroundStyle(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            if showsLabel { configuration.label }
        }
        .contentShape(Rectangle())
        .onTapGesture { configuration.isOn.toggle() }
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The status line (§2.3), in reserved space so it never shifts the controls. It reads the engine's loop status
/// twice a second while playing, and not at all while paused.
private struct LoopStatusLine: View {
    let loops: TrackLoops?
    @Environment(PlayerController.self) private var player
    @Environment(LoopsModel.self) private var model

    var body: some View {
        TimelineView(.playback(every: 0.5, paused: !player.isPlaying)) { _ in
            let _ = player.clock.seekRevision
            let phase = LoopPhase(state: player.loopState, status: player.loopStatus, loops: loops)
            Text(model.showsTooShortHint ? LoopText.tooShort : LoopPhase.status(phase, loops: loops))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 230, alignment: .trailing)
                .accessibilityIdentifier("loops.status")
        }
        // VoiceOver hears the loop's number when playback moves to another loop (§5).
        .onChange(of: model.activeLoopID) { _, id in
            guard let id, player.isPlaying else { return }
            AccessibilityNotification.Announcement(LoopPhase.name(id, loops)).post()
        }
    }
}
