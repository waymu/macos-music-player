import AppKit
import PlayerCore

/// The practice bar's loop rows (docs/design/v2-simple.md §1.4, rows 4–5): the file's Loops switch, its pause between
/// loops and the status line, over the loop list (``LoopListController``). The bar sets the view's frame: the Loops
/// row is ``PracticeBar/loopsRowHeight`` high and the list gets the rest. Both follow a file change a frame later
/// (``ShownFile``).
@MainActor
final class LoopsController: NSViewController {
    private let app: AppModel
    private let file = ShownFile()
    private var player: PlayerController { app.player }
    private var model: LoopsModel { app.loops }
    private let list: LoopListController
    private let toggle = NSSwitch()
    private let pauseTitle = NSTextField(labelWithString: String(localized: "Pause between loops"))
    private let pauseBetween = StepperField(identifier: "loops.pauseBetween", fieldWidth: 64)
    private let status = NSTextField(labelWithString: "")
    /// Reads the engine's loop status twice a second while playing; not at all while paused.
    private var statusTimer: Timer?
    private var shown = Shown()

    /// What the Loops row shows: the file shown and its loops.
    private struct Shown: Equatable {
        var trackID: Track.ID?
        var loops: TrackLoops?
    }

    init(app: AppModel) {
        self.app = app
        list = LoopListController(app: app, file: file)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        // Standing alone, not grouped with anything (an rc.1 lesson).
        let toggleTitle = NSTextField(labelWithString: String(localized: "Loops"))
        toggle.target = self
        toggle.action = #selector(toggled)
        toggle.setAccessibilityLabel(String(localized: "Loops"))
        toggle.setAccessibilityIdentifier("loops.toggle")
        pauseTitle.textColor = .secondaryLabelColor
        pauseBetween.title = String(localized: "Pause between loops")
        status.textColor = .secondaryLabelColor
        status.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        status.alignment = .right
        status.lineBreakMode = .byTruncatingTail
        status.setAccessibilityIdentifier("loops.status")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = Row(views: [toggleTitle, toggle, pauseTitle, pauseBetween, spacer, status])
        row.titles = [toggleTitle, pauseTitle]
        row.spacing = 6
        row.distribution = .fill // the spacer takes the room, so the status is at the trailing end
        row.setCustomSpacing(8, after: toggleTitle)
        row.setCustomSpacing(16, after: toggle)

        let view = NSView()
        for subview in [row, list.view] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        addChild(list)
        // These two give way, quietly, while the bar has no size yet (its first layout at launch is 0 × 0): the row and
        // the list's titles have fixed sizes.
        let trailing = row.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        trailing.priority = .init(999)
        let bottom = list.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        bottom.priority = .init(999)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: view.topAnchor),
            row.heightAnchor.constraint(equalToConstant: PracticeBar.loopsRowHeight),
            row.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            trailing,
            status.widthAnchor.constraint(greaterThanOrEqualToConstant: 230), // reserved, so the status never shifts the controls
            list.view.topAnchor.constraint(equalTo: row.bottomAnchor),
            list.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            list.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottom,
        ])
        self.view = view
        follow({ [app] in app.player.currentTrack }) { [file, app] _ in file.follow(app.player) }
        follow({ [weak self] in self?.read() ?? Shown() }) { [weak self] in self?.apply($0) }
        follow({ [weak self] in self?.statusText() ?? "" }) { [weak self] in self?.showStatus($0) }
        follow({ [app] in app.player.isPlaying }) { [weak self] in self?.pollStatus($0) }
        follow({ [app] in app.player.activeLoopSectionID }) { [weak self] in self?.announce($0) }
    }

    /// The current file's loops (live, as they're edited); the file shown's saved ones in the frame before the rows
    /// follow a file change.
    private func read() -> Shown {
        guard let track = file.track ?? player.currentTrack else { return Shown() }
        return Shown(trackID: track.id, loops: player.currentTrack?.id == track.id ? player.currentLoops : app.store.loops(for: track))
    }

    private func apply(_ new: Shown) {
        guard new != shown else { return }
        // Typing ends, committed to the file it was typed for, before the row shows another file.
        if new.trackID != shown.trackID { pauseBetween.finishTyping() }
        shown = new
        let count = new.loops?.sections.count ?? 0
        toggle.state = new.loops?.isEnabled == true ? .on : .off
        toggle.isEnabled = count > 0
        let seconds = new.loops?.pauseBetweenSections ?? 0
        let canPause = count >= 2
        pauseTitle.textColor = canPause ? .secondaryLabelColor : .tertiaryLabelColor
        pauseBetween.text = LoopText.pause(seconds)
        pauseBetween.spokenText = LoopText.spokenPause(seconds)
        pauseBetween.canDecrement = canPause && seconds > LoopSection.pauseRange.lowerBound
        pauseBetween.canIncrement = canPause && seconds < LoopSection.pauseRange.upperBound
        pauseBetween.isFieldEnabled = canPause
        pauseBetween.decrement = { [weak self] in self?.setPauseBetweenLoops(LoopText.nudgedPause(seconds, up: false)) }
        pauseBetween.increment = { [weak self] in self?.setPauseBetweenLoops(LoopText.nudgedPause(seconds, up: true)) }
        pauseBetween.commit = { [weak self] text in
            guard let self, let seconds = LoopText.parsePause(text) else { return false }
            setPauseBetweenLoops(seconds)
            return true
        }
    }

    private var actions: LoopActions { LoopActions(player: player, loops: model, undoManager: view.window?.undoManager) }

    /// The switch shows the model's state right after the click (it changes the model at once, or not at all): a click
    /// that changed nothing (no file loaded yet, at launch) doesn't leave it flipped.
    @objc private func toggled() {
        actions.setEnabled(toggle.state == .on)
        let isOn = read().loops?.isEnabled == true
        if (toggle.state == .on) != isOn { toggle.state = isOn ? .on : .off }
    }

    private func setPauseBetweenLoops(_ seconds: TimeInterval) {
        if let trackID = shown.trackID { actions.setPauseBetweenLoops(seconds, in: trackID) }
    }

    // MARK: The status line (§2.3)

    /// "Loop 2 · 1 of 3", "Loop 3 next in 2 s", …; the engine's part is read again by the timer while playing.
    private func statusText() -> String {
        _ = player.clock.seekRevision
        if model.showsTooShortHint { return LoopText.tooShort }
        let loops = read().loops
        return LoopPhase.status(LoopPhase(state: player.loopState, status: player.loopStatus, loops: loops), loops: loops)
    }

    private func showStatus(_ text: String) {
        if status.stringValue != text { status.stringValue = text }
    }

    private func pollStatus(_ isPlaying: Bool) {
        statusTimer?.invalidate()
        statusTimer = nil
        guard isPlaying else { return }
        // On multiples of the interval since the reference date, like the bar's times, so they tick together.
        let interval: TimeInterval = 0.5
        let first = Date(timeIntervalSinceReferenceDate: (Date.timeIntervalSinceReferenceDate / interval).rounded(.up) * interval)
        let timer = Timer(fire: first, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self.map { $0.showStatus($0.statusText()) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    /// VoiceOver hears the loop's number when playback moves to another loop (§5).
    private func announce(_ id: LoopSection.ID?) {
        guard let id, player.isPlaying else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: LoopPhase.name(id, read().loops), .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    /// The Loops row: VoiceOver reads its titles with the controls they name, not on their own.
    private final class Row: NSStackView {
        var titles: [NSView] = []

        override func accessibilityChildren() -> [Any]? {
            super.accessibilityChildren()?.filter { child in !titles.contains { $0 === child as AnyObject } }
        }
    }
}
