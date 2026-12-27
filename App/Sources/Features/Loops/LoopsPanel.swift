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
        // A song change clears the selection (spec §8); a loop created for the new song selects itself afterwards.
        .onChange(of: player.currentTrack?.id) { _, trackID in
            if let selected = LoopsSession.shared.selection, selected.trackID != trackID { LoopsSession.shared.clearSelection() }
        }
    }
}

/// Where the loops of a song are shown.
enum LoopsSurface {
    /// The inspector's Loops tab.
    case panel
    /// The Edit Loops… window (docs/design/loop-waveform-editor.md §2.2): the waveform takes half the height, and the
    /// header and action row move into the window's toolbar.
    case window
}

/// The loops of one song: the panel, or the Edit Loops window's content.
struct LoopsTrackPanel: View {
    let track: Track
    var surface: LoopsSurface = .panel

    @Environment(PlayerController.self) private var player
    @Environment(AppModel.self) private var app
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    /// The waveform strip's state (with `-SMPLoopWaveform YES`), made when the panel first appears.
    @State private var waveform: LoopWaveformController?
    /// List order while an editor is open; the list re-sorts when it closes (spec §5.3).
    @State private var frozenOrder: [LoopSection.ID]?
    @State private var isConfirmingDeleteAll = false
    @FocusState private var focus: LoopField?

    private var session: LoopsSession { .shared }
    /// The selected loop (shared with the waveform and the menu through ``LoopsSession``).
    private var selection: LoopSection.ID? { session.selection(in: track.id) }
    private var selectionBinding: Binding<LoopSection.ID?> {
        Binding(get: { session.selection(in: track.id) }, set: { [trackID = track.id] in LoopsSession.shared.select($0, in: trackID) })
    }
    private var actions: LoopActions { LoopActions(player: player, undoManager: undoManager) }
    private var loops: TrackLoops? { player.currentLoops }
    private var sections: [LoopSection] { loops?.sections ?? [] }
    private var duration: TimeInterval { player.duration }
    private var isTooShort: Bool { duration > 0 && duration < 1 }
    private var isBroken: Bool { player.unplayableTrackIDs.contains(track.id) || !player.hasCurrentItem }
    private var canCreate: Bool { !isTooShort && !isBroken }
    private var target: LoopEditTarget { LoopEditTarget(trackID: track.id, duration: duration, actions: actions) }

    var body: some View {
        content
            .onExitCommand(perform: escape)
            .onChange(of: selection) { _, newSelection in selectionChanged(to: newSelection) }
            .onChange(of: session.createdLoop) { _, _ in selectCreatedLoop() }
            .onAppear(perform: selectCreatedLoop)
            .onChange(of: session.focusRequest) { _, request in
                guard let request else { return }
                session.focusRequest = nil
                // The editor opens with the selection; focus its field once it's there.
                Task { @MainActor in focus = request }
            }
            .alert(LoopText.deleteAllTitle(songTitle: track.displayTitle), isPresented: $isConfirmingDeleteAll) {
                Button("Delete All", role: .destructive, action: deleteAll)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(LoopText.deleteAllMessage(count: sections.count))
            }
    }

    @ViewBuilder
    private var content: some View {
        switch surface {
        case .panel:
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                timeline
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                actionRow
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                LoopMarkHint(actions: actions)
                    .padding(.horizontal, 12)
                Divider()
                    .padding(.top, 12)
                listArea
            }
        case .window:
            VStack(alignment: .leading, spacing: 0) {
                // Half the height for the waveform (at least 190 pt with ruler and minimap), the rest for the list.
                timeline
                    .containerRelativeFrame(.vertical) { height, _ in max(190, height * 0.5) }
                LoopMarkHint(actions: actions)
                    .padding(.horizontal, 12)
                Divider()
                listArea
            }
            .toolbar { windowToolbar }
        }
    }

    @ViewBuilder
    private var timeline: some View {
        if app.environment.usesLoopWaveform {
            if let waveform {
                LoopWaveformStrip(
                    controller: waveform, style: surface == .panel ? .panel : .window, track: track, duration: duration,
                    content: .init(trackID: track.id, loops: loops, activeLoopID: player.activeLoopSectionID, selection: selection,
                                   isInteractive: canCreate)
                )
                .focusedSceneValue(\.loopWaveform, waveform)
            } else {
                Color.clear
                    .frame(height: WaveformStripView.Style.panelHeight)
                    .onAppear { waveform = LoopWaveformController(player: player, store: app.waveforms) }
            }
        } else {
            LoopTimeline(loops: loops, duration: duration, selection: selectionBinding, isInteractive: canCreate, target: target)
        }
    }

    @ViewBuilder
    private var listArea: some View {
        if sections.isEmpty {
            LoopsEmptyState(isTooShort: isTooShort)
        } else {
            LoopsList(sections: displayedSections, selection: selectionBinding, target: target, focus: $focus, confirmDeleteAll: confirmDeleteAll)
            Divider()
            footer
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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
                if app.environment.usesLoopWaveform {
                    Button {
                        openWindow(id: WindowID.loopEditor)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.borderless)
                    .help("Open the loop editor")
                    .accessibilityLabel("Edit Loops…")
                    .accessibilityIdentifier("loops.openEditor")
                }
                Menu {
                    if app.environment.usesLoopWaveform {
                        Button("Edit Loops…") { openWindow(id: WindowID.loopEditor) }
                    }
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

    // MARK: The Edit Loops window's toolbar (§2.2)

    @ToolbarContentBuilder
    private var windowToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 6) {
                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                }
                .help(player.isPlaying ? "Pause" : "Play")
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                TimelineView(.playback(every: 0.5, paused: !player.isPlaying)) { _ in
                    let _ = player.seekRevision
                    Text(verbatim: "\(LoopText.preciseTime(player.currentTime)) / \(LoopText.time(duration))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        ToolbarItemGroup {
            if !sections.isEmpty {
                Toggle("Loops", isOn: Binding(get: { loops?.isEnabled == true }, set: { actions.setEnabled($0) }))
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("loops.enabledSwitch")
            }
            let isMarking = actions.markedStart != nil
            setStartEndButton(isMarking: isMarking)
                .disabled(!canCreate)
                .accessibilityIdentifier("loops.setStartEnd")
            Button {
                actions.addLoop()
            } label: {
                Label("Add Loop", systemImage: "plus")
            }
            .disabled(!canCreate)
            .help("Add a 10-second loop here")
            .accessibilityIdentifier("loops.add")
        }
        ToolbarItemGroup {
            if let waveform {
                Button {
                    let now = CACurrentMediaTime()
                    waveform.zoomStep(in: false, playhead: waveform.playheadTime(at: now), at: now)
                } label: {
                    Label("Zoom Out", systemImage: "minus.magnifyingglass")
                }
                .disabled(waveform.isFitted)
                Button {
                    let now = CACurrentMediaTime()
                    waveform.zoomStep(in: true, playhead: waveform.playheadTime(at: now), at: now)
                } label: {
                    Label("Zoom In", systemImage: "plus.magnifyingglass")
                }
                .disabled(!waveform.canZoomIn)
                Button("Fit") { waveform.animateZoom(toShow: nil, at: CACurrentMediaTime()) }
                    .disabled(waveform.isFitted)
                    .help("Zoom to Fit (⌘0)")
                Toggle(isOn: Binding(get: { waveform.isFollowing }, set: { _ in waveform.perform(.toggleFollow, undoManager: nil) })) {
                    Label("Follow", systemImage: "arrow.right.to.line")
                }
                .help("Follow the playhead (F)")
            }
        }
        ToolbarItem {
            Menu {
                Button("Delete All Loops…", role: .destructive) { isConfirmingDeleteAll = true }
                    .disabled(sections.isEmpty)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .help("Keys in the waveform: A / B set the start / end at the playhead, ← → move the playhead or the selected edge (⌥ finer, ⇧ coarser), ⇥ selects the next loop, Return plays it, ⌫ deletes it, F follows the playhead")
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

    /// Freezes the list order while an editor is open and re-sorts (animated) when it closes or changes.
    private func selectionChanged(to newSelection: LoopSection.ID?) {
        let order: [LoopSection.ID]? = newSelection == nil ? nil : sections.map(\.id)
        if reduceMotion {
            frozenOrder = order
        } else {
            withAnimation { frozenOrder = order }
        }
    }

    private func confirmDeleteAll() {
        isConfirmingDeleteAll = true
    }

    private func deleteAll() {
        session.select(nil, in: track.id)
        actions.deleteAll()
    }

    /// Esc cancels a marked start, otherwise closes the open editor (spec §2).
    private func escape() {
        if actions.markedStart != nil {
            actions.cancelMarking()
        } else {
            session.select(nil, in: track.id)
        }
    }

    /// A new loop is selected and its editor opens (spec §3).
    private func selectCreatedLoop() {
        guard let created = session.createdLoop, created.trackID == track.id else { return }
        session.createdLoop = nil
        if sections.contains(where: { $0.id == created.loopID }) { session.select(created.loopID, in: track.id) }
    }
}
