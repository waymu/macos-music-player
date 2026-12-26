import PlayerCore
import SwiftUI

/// The Loops tab of the inspector (docs/design/ab-repeat.md §5).
///
/// Layout stability: the panel reports a zero minimum size to the inspector, so nothing inside it (text
/// wrapping, the hint line, the in-place editor) can change the split-view child's min size.
struct LoopsPanel: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        Group {
            if let track = player.currentTrack {
                LoopsTrackPanel(track: track)
                    .id(track.id) // follow the current song: editor closes, selection resets (spec §8)
            } else {
                ContentUnavailableView("Not Playing", systemImage: LoopsStyle.symbol, description: Text("Play a song to add loops to it."))
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
    }
}

/// The panel for one song.
private struct LoopsTrackPanel: View {
    let track: Track

    @Environment(PlayerController.self) private var player
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selection: LoopSection.ID?
    /// List order while an editor is open; the list re-sorts when it closes (spec §5.3).
    @State private var frozenOrder: [LoopSection.ID]?
    @State private var isConfirmingDeleteAll = false
    @FocusState private var focus: LoopField?

    private var session: LoopsSession { .shared }
    private var actions: LoopActions { LoopActions(player: player, undoManager: undoManager) }
    private var loops: TrackLoops? { player.currentLoops }
    private var sections: [LoopSection] { loops?.sections ?? [] }
    private var duration: TimeInterval { player.duration }
    private var isTooShort: Bool { duration > 0 && duration < 1 }
    private var isBroken: Bool { player.unplayableTrackIDs.contains(track.id) || !player.hasCurrentItem }
    private var canCreate: Bool { !isTooShort && !isBroken }
    private var target: LoopEditTarget { LoopEditTarget(trackID: track.id, duration: duration, actions: actions) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.top, 8)
            LoopTimeline(loops: loops, duration: duration, selection: $selection, isInteractive: canCreate, target: target)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            actionRow
                .padding(.horizontal, 12)
                .padding(.top, 8)
            LoopMarkHint(actions: actions)
                .padding(.horizontal, 12)
            Divider()
                .padding(.top, 12)
            if sections.isEmpty {
                LoopsEmptyState(isTooShort: isTooShort)
            } else {
                LoopsList(sections: displayedSections, selection: $selection, target: target, focus: $focus) {
                    isConfirmingDeleteAll = true
                }
                Divider()
                footer
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .onExitCommand(perform: escape)
        .onChange(of: selection) { _, newSelection in
            let update = { frozenOrder = newSelection == nil ? nil : sections.map(\.id) }
            if reduceMotion { update() } else { withAnimation(update) }
        }
        .onChange(of: session.createdLoop) { _, _ in selectCreatedLoop() }
        .onAppear(perform: selectCreatedLoop)
        .alert(LoopText.deleteAllTitle(songTitle: track.displayTitle), isPresented: $isConfirmingDeleteAll) {
            Button("Delete All", role: .destructive) {
                selection = nil
                actions.deleteAll()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(LoopText.deleteAllMessage(count: sections.count))
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text("Loops")
                    .font(.headline)
                    .help("Pick parts of a song to hear again. Each part plays as many times as you like, then the next part plays.")
                Spacer(minLength: 4)
                if !sections.isEmpty {
                    Toggle("Loops", isOn: Binding(get: { loops?.isEnabled == true }, set: { actions.setEnabled($0) }))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .accessibilityIdentifier("loops.enabledSwitch")
                }
                Menu {
                    Button("Delete All Loops…", role: .destructive) { isConfirmingDeleteAll = true }
                        .disabled(sections.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
                .accessibilityIdentifier("loops.moreMenu")
            }
            Text(track.displayTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    // MARK: Set Start / Set End and +

    private var actionRow: some View {
        let isMarking = actions.markedStart != nil
        let isProminent = sections.isEmpty || isMarking
        return HStack(spacing: 8) {
            Group {
                if isProminent {
                    setStartEndButton(isMarking: isMarking).buttonStyle(.glassProminent)
                } else {
                    setStartEndButton(isMarking: isMarking).buttonStyle(.glass)
                }
            }
            .help(isMarking ? "Mark where the loop ends (⌥⌘])" : "Mark where the loop begins (⌥⌘[)")
            .accessibilityIdentifier("loops.setStartEnd")
            Button {
                actions.addLoop()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13))
            }
            .buttonStyle(.glass)
            .help("Add a 10-second loop here")
            .accessibilityLabel("Add Loop")
            .accessibilityIdentifier("loops.add")
        }
        .controlSize(.large)
        .disabled(!canCreate)
    }

    private func setStartEndButton(isMarking: Bool) -> some View {
        Button {
            if isMarking { actions.markEnd() } else { actions.markStart() }
        } label: {
            Label(isMarking ? "Set End" : "Set Start", systemImage: isMarking ? "flag.checkered" : "flag.fill")
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if sections.count >= 2, let loops {
                HStack(spacing: 8) {
                    Text("Pause between loops")
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    LoopStepperField(
                        title: String(localized: "Pause between loops", comment: "Loops footer field"),
                        text: LoopText.pause(loops.pauseBetweenSections),
                        fieldWidth: 56,
                        canDecrement: loops.pauseBetweenSections > LoopSection.pauseRange.lowerBound,
                        canIncrement: loops.pauseBetweenSections < LoopSection.pauseRange.upperBound,
                        identifier: "loops.pauseBetweenLoops",
                        focus: $focus,
                        field: LoopField.pauseBetweenLoops,
                        decrement: { _ in actions.setPauseBetweenLoops(LoopText.nudgedPause(loops.pauseBetweenSections, up: false), in: track.id) },
                        increment: { _ in actions.setPauseBetweenLoops(LoopText.nudgedPause(loops.pauseBetweenSections, up: true), in: track.id) },
                        commit: { [actions, trackID = track.id] text in
                            guard let seconds = LoopText.parsePause(text) else { return .rejected(message: nil) }
                            actions.setPauseBetweenLoops(seconds, in: trackID)
                            return .accepted
                        }
                    )
                }
            }
            if let loops {
                Text(LoopFooter.text(loops: loops, duration: duration, repeatMode: player.repeatMode))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("loops.footer")
            }
        }
    }

    // MARK: State

    /// Time order, except while an editor is open: then the order from when it opened (new loops last).
    private var displayedSections: [LoopSection] {
        guard let frozenOrder else { return sections }
        let byID = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, $0) })
        let known = Set(frozenOrder)
        return frozenOrder.compactMap { byID[$0] } + sections.filter { !known.contains($0.id) }
    }

    /// Esc cancels a marked start, otherwise closes the open editor (spec §2).
    private func escape() {
        if actions.markedStart != nil {
            actions.cancelMarking()
        } else {
            selection = nil
        }
    }

    /// A new loop is selected and its editor opens (spec §3).
    private func selectCreatedLoop() {
        guard let created = session.createdLoop, created.trackID == track.id else { return }
        session.createdLoop = nil
        if sections.contains(where: { $0.id == created.loopID }) { selection = created.loopID }
    }
}

/// "Started at 0:42.3 — click Set End when the part ends. ⊗", or the red "too short" message (spec §3).
private struct LoopMarkHint: View {
    let actions: LoopActions

    var body: some View {
        if let start = actions.markedStart {
            let tooShort = LoopsSession.shared.showsTooShortHint
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(tooShort ? LoopText.tooShortHint : LoopText.markingHint(start: start))
                    .foregroundStyle(tooShort ? Color.red : Color.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
                Button { actions.cancelMarking() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.borderless)
                .help("Cancel")
                .accessibilityLabel("Cancel new loop")
                .accessibilityIdentifier("loops.cancelMark")
            }
            .font(.subheadline)
            .padding(.top, 6)
        }
    }
}

/// The list area when the song has no loops (spec §5.4).
private struct LoopsEmptyState: View {
    let isTooShort: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if isTooShort {
                    Text("This song is too short for loops.")
                } else {
                    Image(systemName: LoopsStyle.symbol)
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("Loop any part of this song")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("Hear a tricky part again and again, like a chorus, a guitar solo, or a sentence in a language lesson.")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("1. Play the song.")
                        Text("2. Click **Set Start** when the part begins.")
                        Text("3. Click **Set End** when it ends.")
                    }
                    Text("Your loop starts playing right away. Want the chorus 3 times with a short break? Change it in the list.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 240)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }
}
