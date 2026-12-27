import PlayerCore
import SwiftUI

/// Focusable text fields of the Loops panel.
enum LoopField: Hashable {
    case name(LoopSection.ID)
    case start(LoopSection.ID)
    case end(LoopSection.ID)
    case plays(LoopSection.ID)
    case pause(LoopSection.ID)
    case pauseBetweenLoops
}

/// The song an edit applies to, captured when the editor was created so pending edits still apply to
/// that song after the current song changes (spec §6).
struct LoopEditTarget {
    let trackID: Track.ID
    let duration: TimeInterval
    let actions: LoopActions
}

/// The in-place editor of the selected loop (spec §5.3): Start, End, Play, Loop forever, Pause, Delete.
struct LoopEditorView: View {
    let section: LoopSection
    let target: LoopEditTarget
    let focus: FocusState<LoopField?>.Binding

    private var player: PlayerController { target.actions.player }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                label("Start")
                timeStepper(isStart: true)
                flagButton(isStart: true)
            }
            GridRow {
                label("End")
                timeStepper(isStart: false)
                flagButton(isStart: false)
            }
            GridRow {
                label("Play")
                playsStepper
                unit("times")
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Toggle("Loop forever", isOn: foreverBinding)
                    .toggleStyle(.checkbox)
                    .font(.subheadline)
                    .help("Keeps repeating until you skip or pick another loop.")
                    .accessibilityIdentifier("loops.editor.forever")
                    .gridCellColumns(2)
            }
            GridRow {
                label("Pause")
                pauseStepper
                unit("between plays")
            }
            GridRow {
                Button("Delete Loop", role: .destructive) { target.actions.delete(section.id) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .font(.subheadline)
                    .accessibilityIdentifier("loops.editor.delete")
                    .gridCellColumns(3)
                    .gridCellAnchor(.trailing)
            }
        }
    }

    // MARK: Rows

    private func label(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .gridColumnAlignment(.trailing)
    }

    private func unit(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func timeStepper(isStart: Bool) -> some View {
        let value = isStart ? section.start : section.end
        let range = isStart ? LoopText.startRange(of: section) : LoopText.endRange(of: section, duration: target.duration)
        let title = isStart ? String(localized: "Start", comment: "Loop editor field") : String(localized: "End", comment: "Loop editor field")
        return LoopStepperField(
            title: title,
            text: LoopText.preciseTime(value),
            canDecrement: value > range.lowerBound + 0.001,
            canIncrement: value < range.upperBound - 0.001,
            identifier: isStart ? "loops.editor.start" : "loops.editor.end",
            focus: focus,
            field: isStart ? LoopField.start(section.id) : .end(section.id),
            decrement: { large in nudgeTime(isStart: isStart, by: -(large ? LoopText.largeTimeStep : LoopText.timeStep)) },
            increment: { large in nudgeTime(isStart: isStart, by: large ? LoopText.largeTimeStep : LoopText.timeStep) },
            commit: { text in commitTime(text, isStart: isStart) }
        )
    }

    private var playsStepper: some View {
        let count = section.repeatCount
        return LoopStepperField(
            title: String(localized: "Play", comment: "Loop editor field: number of plays"),
            text: count.map(String.init) ?? "∞",
            canDecrement: (count ?? 0) > LoopSection.repeatCountRange.lowerBound,
            canIncrement: count.map { $0 < LoopSection.repeatCountRange.upperBound } ?? false,
            isFieldEnabled: count != nil,
            identifier: "loops.editor.plays",
            focus: focus,
            field: LoopField.plays(section.id),
            decrement: { _ in setPlays((count ?? 2) - 1) },
            increment: { _ in setPlays((count ?? 0) + 1) },
            commit: { text in
                guard let plays = LoopText.parsePlays(text) else { return .rejected(message: nil) }
                setPlays(plays)
                return .accepted
            }
        )
    }

    private var pauseStepper: some View {
        let pause = section.pauseBetweenRepeats
        return LoopStepperField(
            title: String(localized: "Pause between plays", comment: "Loop editor field"),
            text: LoopText.pause(pause),
            canDecrement: pause > LoopSection.pauseRange.lowerBound,
            canIncrement: pause < LoopSection.pauseRange.upperBound,
            identifier: "loops.editor.pause",
            focus: focus,
            field: LoopField.pause(section.id),
            decrement: { _ in setPause(LoopText.nudgedPause(pause, up: false)) },
            increment: { _ in setPause(LoopText.nudgedPause(pause, up: true)) },
            commit: { text in
                guard let seconds = LoopText.parsePause(text) else { return .rejected(message: nil) }
                setPause(seconds)
                return .accepted
            }
        )
    }

    private func flagButton(isStart: Bool) -> some View {
        Button {
            setTimeToNow(isStart: isStart)
        } label: {
            Image(systemName: isStart ? "flag.fill" : "flag.checkered")
                .font(.system(size: 11))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(isStart ? "Set start to the current position" : "Set end to the current position")
        .modifier(FlagButtonAccessibility(player: player, isStart: isStart))
        .accessibilityIdentifier(isStart ? "loops.editor.startToNow" : "loops.editor.endToNow")
        .disabled(!player.hasCurrentItem || player.currentTrack?.id != target.trackID)
    }

    private var foreverBinding: Binding<Bool> {
        Binding(
            get: { section.repeatCount == nil },
            set: { forever in
                target.actions.update(section.id, in: target.trackID, duration: target.duration, action: .changePlays) {
                    $0.repeatCount = forever ? nil : 3
                }
            }
        )
    }

    // MARK: Edits

    private func nudgeTime(isStart: Bool, by delta: TimeInterval) {
        let key = "\(isStart ? "start" : "end")-\(section.id)"
        target.actions.update(section.id, in: target.trackID, duration: target.duration, action: isStart ? .changeStart : .changeEnd, coalescingKey: key) { loop in
            if isStart {
                loop.start = min(max(loop.start + delta, LoopText.startRange(of: loop).lowerBound), LoopText.startRange(of: loop).upperBound)
            } else {
                let range = LoopText.endRange(of: loop, duration: target.duration)
                loop.end = min(max(loop.end + delta, range.lowerBound), range.upperBound)
            }
        }
    }

    private func commitTime(_ text: String, isStart: Bool) -> LoopFieldCommit {
        guard let time = LoopText.parseTime(text) else { return .rejected(message: nil) }
        return applyTime(time, isStart: isStart)
    }

    private func applyTime(_ time: TimeInterval, isStart: Bool) -> LoopFieldCommit {
        if isStart {
            guard LoopText.startRange(of: section).contains(time) else { return .rejected(message: LoopText.startTooLate(end: section.end)) }
        } else {
            guard time >= section.start + LoopSection.minimumLength else { return .rejected(message: LoopText.endTooEarly(start: section.start)) }
        }
        let range = LoopText.endRange(of: section, duration: target.duration)
        target.actions.update(section.id, in: target.trackID, duration: target.duration, action: isStart ? .changeStart : .changeEnd) { loop in
            if isStart { loop.start = time } else { loop.end = min(time, range.upperBound) }
        }
        return .accepted
    }

    private func setTimeToNow(isStart: Bool) {
        if case .rejected = applyTime(player.currentTime, isStart: isStart) { NSSound.beep() }
    }

    private func setPlays(_ count: Int) {
        let clamped = min(max(count, LoopSection.repeatCountRange.lowerBound), LoopSection.repeatCountRange.upperBound)
        target.actions.update(section.id, in: target.trackID, duration: target.duration, action: .changePlays) { $0.repeatCount = clamped }
    }

    private func setPause(_ seconds: TimeInterval) {
        target.actions.update(section.id, in: target.trackID, duration: target.duration, action: .changePause) { $0.pauseBetweenRepeats = seconds }
    }
}

/// "Set start to current position, 0:47.2" — the position is read live only while VoiceOver runs.
private struct FlagButtonAccessibility: ViewModifier {
    let player: PlayerController
    let isStart: Bool
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        if voiceOver {
            TimelineView(.playback(every: 1, paused: !player.isPlaying)) { _ in
                content.accessibilityLabel(label(LoopText.preciseTime(player.currentTime)))
            }
        } else {
            content.accessibilityLabel(isStart ? "Set start to current position" : "Set end to current position")
        }
    }

    private func label(_ time: String) -> String {
        isStart
            ? String(localized: "Set start to current position, \(time)", comment: "VoiceOver: flag button in the loop editor")
            : String(localized: "Set end to current position, \(time)", comment: "VoiceOver: flag button in the loop editor")
    }
}

/// The selected loop's name field (spec §5.3, §6): it starts with the loop's name, or "Loop N" as plain text in the
/// primary color (a gray placeholder read as less important than the row's detail line, docs/design/ui-polish.md #37).
/// Max 60 characters, Return or leaving commits, Esc reverts, clearing returns to "Loop N".
struct LoopNameField: View {
    let section: LoopSection
    /// "Loop N": the text while the loop has no name, and the placeholder while the field is empty.
    let defaultName: String
    let target: LoopEditTarget
    let focus: FocusState<LoopField?>.Binding

    @State private var draft = ""
    @State private var isDirty = false

    /// What the field shows when nothing is being typed.
    private var shownName: String { section.name ?? defaultName }

    var body: some View {
        TextField(defaultName, text: $draft)
            .textFieldStyle(.plain)
            .font(.headline)
            .lineLimit(1)
            .focused(focus, equals: .name(section.id))
            .onSubmit(commit)
            .onExitCommand {
                isDirty = false
                draft = shownName
            }
            .onAppear { draft = shownName }
            .onChange(of: section.name) { _, name in if !isDirty { draft = name ?? defaultName } }
            .onChange(of: draft) { _, text in
                if text.count > LoopText.maximumNameLength { draft = String(text.prefix(LoopText.maximumNameLength)) }
                if focus.wrappedValue == .name(section.id), draft != shownName { isDirty = true }
            }
            .onChange(of: focus.wrappedValue == .name(section.id)) { _, focused in if !focused { commit() } }
            .onDisappear { if isDirty { commit() } }
            .accessibilityLabel("Name")
            .accessibilityIdentifier("loops.editor.name")
    }

    private func commit() {
        guard isDirty else { return }
        isDirty = false
        let typed = LoopText.sanitizedName(draft)
        // The default name typed back keeps an unnamed loop unnamed, so it stays "Loop N" when the numbers change.
        let name = section.name == nil && typed == defaultName ? nil : typed
        target.actions.update(section.id, in: target.trackID, duration: target.duration, action: .rename) { $0.name = name }
        draft = name ?? defaultName
    }
}
