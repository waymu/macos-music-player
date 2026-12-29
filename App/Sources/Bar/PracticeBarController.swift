import AppKit
import Observation
import PlayerCore

/// The practice bar (docs/design/v2-simple.md §1.4), in AppKit: the divider, the file's name and folder, playback with
/// its slider and times, speed and volume, the waveform with its loops, and the loop rows (``LoopsController``, under
/// the waveform). With no file it's one line: Play dimmed where it will be and how to start (§3).
///
/// Each part follows only what it shows and sets only what changed, and the rows have fixed heights (laid out by hand,
/// nothing measured), so an action costs the bar only the controls it changes (the 16 ms rule, §8).
@MainActor
final class PracticeBarController: NSViewController {
    private let app: AppModel
    private let room: BarRoom
    private let layout: BarLayout
    private var player: PlayerController { app.player }

    private let full = BarLayoutView()
    private let empty = BarLayoutView()
    private lazy var divider = BarDividerView(layout: layout, room: room) { [shownCount] in shownCount.value }
    /// The number of loop lines the list shows, for the bar's height.
    private let shownCount = ShownLoopCount()
    private let titleLine = BarTitleView()
    private let transport = Transport()
    private let elapsed = BarLabel(label: String(localized: "Elapsed"), identifier: "bar.elapsed")
    private let position = BarSlider(label: String(localized: "Position"), identifier: "bar.position", controlSize: .small)
    private let remaining = BarLabel(label: String(localized: "Remaining"), identifier: "bar.remaining")
    private let slower = Transport.button(String(localized: "Slower"), symbol: "minus", identifier: "bar.slower")
    private let speed = BarLabel(label: String(localized: "Speed"), identifier: "bar.speed")
    private let faster = Transport.button(String(localized: "Faster"), symbol: "plus", identifier: "bar.faster")
    private let speaker = NSImageView(image: NSImage(systemSymbolName: "speaker.fill", accessibilityDescription: nil) ?? NSImage())
    private let volume = BarSlider(label: String(localized: "Volume"), identifier: "bar.volume")
    /// The focused slider's ring, around its knob.
    private let sliderFocusRing = FocusRingView()
    private lazy var waveform = WaveformStripView(controller: app.waveform)
    /// The loop rows: the Loops row and the loop list, below the waveform to the bottom.
    private let loops: LoopsController
    // The empty bar's line.
    private let separator = NSBox()
    private let emptyTransport = Transport()
    private let hint = NSTextField(labelWithString: String(localized: "Double-click a file to play it"))

    /// Where the position slider is being dragged to, until the drag ends.
    private var dragged: TimeInterval?
    /// The file changed during a drag: the rest of it does nothing (it was aimed at the other file).
    private var dragOutlivedItsFile = false
    private var shownTrackID: Track.ID?
    /// When an arrow key last moved the place: a held key moves it at most every 50 ms, as on the waveform.
    private var lastKeyStep: TimeInterval = 0
    /// The times' ticks while playing (twice a second, on the same grid as the loop status line's).
    private var clock: Timer?
    private var occlusion: (any NSObjectProtocol)?
    private var keyState: [any NSObjectProtocol] = []
    /// An NSSlider measures its track each time it's asked its size: once here.
    private lazy var sliderHeights = (small: position.intrinsicContentSize.height, regular: volume.intrinsicContentSize.height)

    init(app: AppModel, room: BarRoom) {
        self.app = app
        self.room = room
        let layout = BarLayout(defaults: app.defaults)
        self.layout = layout
        loops = LoopsController(app: app)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        // Made ahead, off the main thread, for the window's first frame (Pause's too, for the first press).
        SymbolImage.warm(images: (transport.buttons + [slower, faster]).compactMap(\.image) + [speaker.image, Transport.image("pause.fill", title: "", style: .title2)].compactMap { $0 })
        let bar = BarBackground()
        view = bar
        for part in [full, empty] {
            part.autoresizingMask = [.width, .height]
            bar.addSubview(part)
        }
        addChild(loops)
        buildFull()
        buildEmpty()
        full.isHidden = true // until there's a file (showFile)
        // A relaunch's last file shapes the bar from the first frame (its name, its saved loops' rows), before it's
        // loaded (decision 45): the restore then changes no layout. Gone after all, the bar goes back to empty.
        follow({ [app] in app.player.currentTrack != nil || app.expectedFile != nil }) { [weak self] in self?.showFile($0) }
        // The bar's height, which the window's layout gives it: it changes with the number of loops (a frame after
        // the action, with the list: DEFAULT TAKEN), the divider and the window's height only.
        shownCount.value = Self.loopCount(app)
        follow({ [app] in Self.loopCount(app) }) { [shownCount] count in
            AfterFrame.run { if shownCount.value != count { shownCount.value = count } }
        }
        follow({ [app, room, layout, shownCount] in
            guard app.player.currentTrack != nil || app.expectedFile != nil else { return PracticeBar.emptyHeight }
            return PracticeBar.fixedHeight + layout.listHeight(count: shownCount.value, windowHeight: room.windowHeight)
        }) { [room] height in
            if room.barHeight != height { room.barHeight = height }
        }
        follow({ [app] in (app.player.currentTrack ?? app.expectedFile).map { ($0.name, Self.folderNames(of: $0, in: app.browser)) } }) { [titleLine] shown in
            if let shown { titleLine.show(name: shown.0, folders: shown.1) }
        }
        follow({ [app] in app.player.isPlaying }) { [transport] in transport.showPlaying($0) }
        follow({ [app] in app.player.hasNext }) { [transport] in transport.next.isEnabled = $0 }
        follow({ [app] in (app.player.clock.seekRevision, app.player.isPlaying, app.player.currentTrack?.id) }) { [weak self] in
            self?.playbackChanged(trackID: $0.2)
        }
        follow({ [app] in app.player.rate }) { [weak self] in self?.showSpeed($0) }
        follow({ [app] in app.player.volume }) { [volume] in volume.show(Double($0), in: 0...1) }
        follow({ [app] in Self.waveformInput(app) }) { [weak self] in self?.showWaveform($0) }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard occlusion == nil, let window = view.window else { return }
        // The times tick only while they can be seen (queue `.main`: the handler runs on the main thread, TEAM rule 3).
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshTimes()
                self?.updateClock()
            }
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            keyState.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateSliderFocusRing() }
            })
        }
        app.waveform.undoManager = window.undoManager
        updateClock()
    }

    // MARK: The bar

    private func buildFull() {
        titleLine.onClick = { [app] in app.revealPlayingTrack() }
        transport.target(self)
        position.onChange = { [weak self] value, isFinished in self?.positionMoved(to: value, isFinished: isFinished) }
        position.onStep = { [weak self] in self?.stepPosition($0) }
        volume.onChange = { [app] value, _ in app.player.setVolume(Float(value)) }
        for button in [slower, faster] { button.target = self }
        slower.action = #selector(slowerClicked)
        faster.action = #selector(fasterClicked)
        speed.alignment = .center
        speaker.contentTintColor = .secondaryLabelColor
        speaker.setAccessibilityElement(false)
        for slider in [position, volume] {
            slider.onFocusChange = { [weak self] in self?.updateSliderFocusRing() }
        }
        for part in [divider, titleLine] + transport.buttons + [elapsed, position, remaining, slower, speed, faster, speaker, volume, waveform, loops.view,
                                                                 sliderFocusRing] {
            full.addSubview(part)
        }
        full.onLayout = { [weak self] bounds in self?.layoutFull(in: bounds) }
    }

    /// Top-down: divider, title line, playback row, waveform, then the loop rows to the bottom.
    private func layoutFull(in bounds: NSRect) {
        let width = bounds.width
        let inset: CGFloat = 16
        var y: CGFloat = 0
        divider.frame = NSRect(x: 0, y: y, width: width, height: PracticeBar.dividerHeight)
        y += PracticeBar.dividerHeight
        titleLine.frame = NSRect(x: inset, y: y + 6, width: max(0, width - 2 * inset), height: PracticeBar.titleHeight - 6)
        y += PracticeBar.titleHeight
        layoutPlaybackRow(top: y, width: width, inset: inset)
        y += PracticeBar.transportHeight
        waveform.frame = NSRect(x: inset, y: y, width: max(0, width - 2 * inset), height: WaveformStripView.height)
        y += WaveformStripView.height
        loops.view.frame = NSRect(x: 0, y: y, width: width, height: max(0, bounds.height - y))
        updateSliderFocusRing()
    }

    /// Around the knob of the slider that has the keyboard focus in the key window.
    private func updateSliderFocusRing() {
        let isKey = view.window?.isKeyWindow == true
        let focused = [position, volume].first { isKey && $0.hasKeyboardFocus }
        sliderFocusRing.show(around: focused.map { full.convert($0.knobFrame, from: $0) }, cornerRadius: .greatestFiniteMagnitude)
    }

    /// Previous, Play/Pause and Next; the elapsed time, the slider and the remaining time; speed; volume.
    private func layoutPlaybackRow(top: CGFloat, width: CGFloat, inset: CGFloat) {
        let middle = top + PracticeBar.transportHeight / 2
        var x = transport.layout(left: inset, middle: middle) + 12
        // From the right: volume, then speed.
        var right = width - inset
        volume.place(x: right - 100, width: 100, height: sliderHeights.regular, middle: middle)
        right -= 100 + 4
        let speakerSize = speaker.intrinsicContentSize
        speaker.place(x: right - speakerSize.width, width: speakerSize.width, height: speakerSize.height, middle: middle)
        right -= speakerSize.width + 12
        faster.frame = Transport.stepFrame(right: right, middle: middle)
        right -= Transport.step.width + 4
        let speedWidth = max(44, ceil(speed.intrinsicContentSize.width))
        speed.place(x: right - speedWidth, width: speedWidth, height: speed.intrinsicContentSize.height, middle: middle)
        right -= speedWidth + 4
        slower.frame = Transport.stepFrame(right: right, middle: middle)
        right -= Transport.step.width + 12
        // The times and the slider between.
        let elapsedSize = elapsed.intrinsicContentSize
        elapsed.place(x: x, width: ceil(elapsedSize.width), height: elapsedSize.height, middle: middle)
        x += ceil(elapsedSize.width) + 8
        let remainingSize = remaining.intrinsicContentSize
        remaining.place(x: right - ceil(remainingSize.width), width: ceil(remainingSize.width), height: remainingSize.height, middle: middle)
        right -= ceil(remainingSize.width) + 8
        position.place(x: x, width: max(0, right - x), height: sliderHeights.small, middle: middle)
    }

    /// No file yet (§3): one line, Play dimmed where it will be and how to start. The list gets the room.
    private func buildEmpty() {
        separator.boxType = .separator
        emptyTransport.buttons.forEach {
            $0.isEnabled = false
            $0.alphaValue = 0.5
        }
        hint.textColor = .secondaryLabelColor
        hint.setAccessibilityIdentifier("bar.hint")
        for part in [separator] + emptyTransport.buttons + [hint] {
            empty.addSubview(part)
        }
        empty.onLayout = { [weak self] bounds in
            guard let self else { return }
            separator.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
            let middle: CGFloat = 1 + 8 + 18
            let x = emptyTransport.layout(left: 16, middle: middle) + 12
            let size = hint.intrinsicContentSize
            hint.place(x: x, width: max(0, min(ceil(size.width), bounds.width - x - 16)), height: size.height, middle: middle)
        }
    }

    /// The whole bar while there's a file, else the empty one.
    private func showFile(_ hasFile: Bool) {
        guard full.isHidden == hasFile else { return }
        full.isHidden = !hasFile
        empty.isHidden = hasFile
        refreshTimes()
        updateClock()
        #if DEBUG
        // Screenshot runs: `-SMPFocusOnFile bar.position|bar.volume` gives that slider the keyboard focus once there's a
        // file (a click doesn't while keyboard navigation is off), for its focus ring.
        let focus = UserDefaults.standard.string(forKey: "SMPFocusOnFile")
        if hasFile, let slider = [position, volume].first(where: { $0.accessibilityIdentifier() == focus }) {
            view.window?.makeFirstResponder(slider)
        }
        #endif
    }

    /// The loop rows the bar makes room for: the file's loops, or the saved ones of the file a relaunch is restoring.
    private static func loopCount(_ app: AppModel) -> Int {
        app.loops.loops?.sections.count ?? (app.expectedFile == nil ? 0 : app.expectedLoopCount)
    }

    /// ["Japanese Course", "Lesson 1"]: from the file's sidebar folder down to its own folder.
    private static func folderNames(of track: Track, in browser: FolderBrowser) -> [String] {
        let names = browser.folderNames(of: track)
        return names.isEmpty ? [track.folderName] : names
    }

    // MARK: Playback: the slider and its times

    /// A seek, a new file, Play or Pause: the times now, and their ticks while playing.
    private func playbackChanged(trackID: Track.ID?) {
        if trackID != shownTrackID {
            shownTrackID = trackID
            if dragged != nil {
                dragged = nil
                dragOutlivedItsFile = true
            }
        }
        refreshTimes()
        updateClock()
    }

    /// A click or drag seeks when it ends (the times follow the drag); it never makes a loop.
    private func positionMoved(to value: TimeInterval, isFinished: Bool) {
        if isFinished {
            if !dragOutlivedItsFile { player.seek(to: value) }
            dragged = nil
            dragOutlivedItsFile = false
        } else if !dragOutlivedItsFile {
            dragged = value
        }
        refreshTimes()
        updateClock()
    }

    /// ← / → and VoiceOver's increment and decrement: 5 s.
    private func stepPosition(_ direction: Double) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastKeyStep >= 0.05 else { return } // a held key: at most every 50 ms
        lastKeyStep = now
        player.seek(to: PlaybackPosition.stepped(from: player.currentTime, by: direction * PlaybackPosition.step, duration: player.duration))
    }

    /// The times and the slider, which moves only by whole points (§8).
    /// - Parameter tick: from the clock while playing. While the app isn't the active one, the slider then moves once a
    ///   second (as the times change): on macOS 26 each new value costs ~0.7 ms (NSSlider measures its knob through
    ///   SwiftUI), and in a window behind another app it also makes AppKit recompute the window's full-screen sizes.
    private func refreshTimes(tick: Bool = false) {
        guard !full.isHidden else { return }
        let duration = player.duration
        let time = min(dragged ?? player.currentTime, duration)
        let left = max(0, duration - time)
        var resized = elapsed.show(Formatting.duration(time))
        resized = remaining.show("−" + Formatting.duration(left)) || resized
        remaining.spokenValue = Formatting.duration(left)
        position.spokenValue = PlaybackPosition.spokenPosition(time, of: duration)
        let now = ProcessInfo.processInfo.systemUptime
        if !tick || NSApp.isActive || now - sliderShownAt >= 0.95 {
            position.show(PlaybackPosition.sliderValue(time, of: duration, width: position.frame.width), in: 0...max(duration, 1))
            sliderShownAt = now
        }
        if resized { full.needsLayout = true }
    }

    /// When the clock last moved the slider (`refreshTimes(tick:)`).
    private var sliderShownAt: TimeInterval = 0

    /// Ticks twice a second while playing, not dragged and in view; none otherwise.
    private func updateClock() {
        let ticks = player.isPlaying && dragged == nil && !full.isHidden && view.window?.occlusionState.contains(.visible) == true
        guard ticks != (clock != nil) else { return }
        guard ticks else {
            clock?.invalidate()
            clock = nil
            return
        }
        // On multiples of the interval since the reference date, like the SwiftUI timelines, so they tick together.
        let interval: TimeInterval = 0.5
        let first = Date(timeIntervalSinceReferenceDate: (Date.timeIntervalSinceReferenceDate / interval).rounded(.up) * interval)
        let timer = Timer(fire: first, interval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTimes(tick: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        clock = timer
    }

    // MARK: Speed

    /// Speed [−] 0.8× [+] (§1.4).
    private func showSpeed(_ rate: Float) {
        if speed.show(SpeedText.label(rate)) { full.needsLayout = true }
        speed.spokenValue = String(localized: "\(rate.formatted()) times")
        slower.isEnabled = rate > PlayerController.speeds.first ?? 0
        faster.isEnabled = rate < PlayerController.speeds.last ?? 0
    }

    @objc private func slowerClicked() { player.slower() }
    @objc private func fasterClicked() { player.faster() }

    // MARK: Waveform

    private struct WaveformInput: Equatable {
        let track: Track?
        let duration: TimeInterval
        let content: LoopWaveformController.Content
    }

    /// The file, its length and its loops, the playing one and the selected one. (The length is read again after each
    /// load: a load moves the seek revision.)
    private static func waveformInput(_ app: AppModel) -> WaveformInput {
        let player = app.player
        let model = app.loops
        _ = player.clock.seekRevision
        let track = player.currentTrack
        let duration = player.duration
        return WaveformInput(track: track, duration: duration, content: .init(
            trackID: track?.id, loops: model.loops, activeLoopID: model.activeLoopID,
            selection: track.flatMap { model.selection(in: $0.id) }, isInteractive: duration >= 1
        ))
    }

    private var shownWaveform: WaveformInput?

    private func showWaveform(_ input: WaveformInput) {
        guard input != shownWaveform else { return }
        shownWaveform = input
        app.waveform.undoManager = view.window?.undoManager
        app.waveform.update(track: input.track, duration: input.duration, content: input.content)
    }

    // MARK: Transport actions

    @objc fileprivate func previousClicked() { player.previous() }
    @objc fileprivate func playPauseClicked() { player.togglePlayPause() }
    @objc fileprivate func nextClicked() { player.next() }
}

/// The current file's number of loops, set a frame after it changes (``AfterFrame``): a loop made, deleted or undone, or
/// another file, changes the bar's height in the frame after the action's, as the list follows it.
@MainActor
@Observable
private final class ShownLoopCount {
    var value = 0
}

/// Previous, Play/Pause and Next.
@MainActor
private final class Transport {
    // The sizes of preview 3's buttons (SwiftUI's borderless buttons, as wide as their symbols).
    static let small = NSSize(width: 20, height: 28)
    static let large = NSSize(width: 36, height: 36)
    /// Speed − and +: drawn as before, clicked in a wider area.
    static let step = NSSize(width: 13, height: 28)

    let previous = Transport.button(String(localized: "Previous File"), symbol: "backward.fill", identifier: "bar.previous")
    let playPause = Transport.button(String(localized: "Play"), symbol: "play.fill", identifier: "bar.playPause", style: .title2)
    let next = Transport.button(String(localized: "Next File"), symbol: "forward.fill", identifier: "bar.next")
    var buttons: [NSButton] { [previous, playPause, next] }
    private var isPlaying = false

    func target(_ controller: PracticeBarController) {
        for button in buttons { button.target = controller }
        previous.action = #selector(PracticeBarController.previousClicked)
        playPause.action = #selector(PracticeBarController.playPauseClicked)
        next.action = #selector(PracticeBarController.nextClicked)
    }

    /// Play/Pause is labelled with what a press does: "Pause" while playing.
    func showPlaying(_ playing: Bool) {
        guard playing != isPlaying else { return }
        isPlaying = playing
        let title = playing ? String(localized: "Pause") : String(localized: "Play")
        playPause.image = Self.image(playing ? "pause.fill" : "play.fill", title: title, style: .title2)
        playPause.setAccessibilityLabel(title)
    }

    /// Lays the buttons out from `left`, centred on `middle`.
    /// - Returns: their right edge.
    func layout(left: CGFloat, middle: CGFloat) -> CGFloat {
        var x = left
        for (button, size) in [(previous, Self.small), (playPause, Self.large), (next, Self.small)] {
            button.frame = Self.frame(x: x, size: size, middle: middle)
            x += size.width + 6
        }
        return x - 6
    }

    /// A button's frame: `size` is its whole area, which takes the clicks.
    static func frame(x: CGFloat, size: NSSize, middle: CGFloat) -> NSRect {
        NSRect(x: x, y: (middle - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    /// A speed button ending at `right`, its click area 3.5 pt wider on each side (into the gaps).
    static func stepFrame(right: CGFloat, middle: CGFloat) -> NSRect {
        frame(x: right - step.width, size: step, middle: middle).insetBy(dx: -3.5, dy: 0)
    }

    static func button(_ title: String, symbol: String, identifier: String, style: NSFont.TextStyle = .body) -> NSButton {
        let button = NSButton(image: image(symbol, title: title, style: style), target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel(title)
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    static func image(_ symbol: String, title: String, style: NSFont.TextStyle) -> NSImage {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage()
        return image.withSymbolConfiguration(NSImage.SymbolConfiguration(textStyle: style)) ?? image
    }
}

/// The bar's own view: it draws nothing, so the window's background shows, as under SwiftUI's bar material before
/// (preview 3's look, light and dark).
private final class BarBackground: NSView {
    override var isFlipped: Bool { true }
}
