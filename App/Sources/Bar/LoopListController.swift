import AppKit
import PlayerCore

/// The loop list's metrics, shared with the bar's height rule.
enum LoopListMetrics {
    static let rowHeight: CGFloat = 30
    static let titlesHeight: CGFloat = 16
    /// Room under the last line, so it (and the playing line's band) doesn't touch the window's bottom edge and corners.
    static let bottomInset: CGFloat = 10
    /// Lines shown before the list scrolls (by default, without the divider).
    static let fittedRows = 4

    /// The list height that shows `count` loops (the hint line when there are none), up to ``fittedRows``.
    static func fittedHeight(count: Int) -> CGFloat {
        count == 0 ? rowHeight : titlesHeight + CGFloat(min(count, fittedRows)) * rowHeight + bottomInset
    }
}

/// The practice bar's loop list (docs/design/v2-simple.md §1.4, row 4): every loop of the file shown, one line each in
/// time order, edited in place. Lines are kept by position, so another file's loops change what they show, not which
/// views exist, and an edit sets only the lines it changed. Selection is shared with the waveform (``LoopsModel``).
@MainActor
final class LoopListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let app: AppModel
    private let file: ShownFile
    private var player: PlayerController { app.player }
    private var model: LoopsModel { app.loops }
    private let table = LoopTable()
    private let titles = TitlesView()
    private let scroll = NSScrollView()
    private let hint = NSTextField(labelWithString: String(localized: "Drag across the waveform to make a loop"))
    private var shown = Shown()
    /// Whether the pointer is over the list (it doesn't scroll by itself then: the user may be about to edit a line).
    private var isPointerOver = false
    /// Selects the line a click goes to, on its controls too, while the list is in a window.
    private var clickMonitor: Any?

    /// What the lines show: the file shown and its length, its loops, the selected one and the playing one.
    fileprivate struct Shown: Equatable {
        var trackID: Track.ID?
        var duration: TimeInterval = 0
        var sections: [LoopSection] = []
        var selection: LoopSection.ID?
        var active: LoopSection.ID?
    }

    /// The columns, which the titles line up with.
    fileprivate enum Column {
        static let spacing: CGFloat = 10
        static let on: CGFloat = 24
        static let number: CGFloat = 34
        static let part: CGFloat = 150
        static let stepper: CGFloat = 120
        static let forever: CGFloat = 80
    }

    /// `file` is the file the bar shows, a frame behind a file change.
    init(app: AppModel, file: ShownFile) {
        self.app = app
        self.file = file
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let columns: [(String, CGFloat)] = [
            (String(localized: "On"), Column.on), (String(localized: "Loop"), Column.number), (String(localized: "Part"), Column.part),
            (String(localized: "Plays"), Column.stepper), ("", Column.forever), (String(localized: "Pause between plays"), Column.stepper),
        ]
        for (index, (title, width)) in columns.enumerated() {
            let label = title.isEmpty ? NSView() : NSTextField(labelWithString: title)
            if let label = label as? NSTextField {
                label.font = .preferredFont(forTextStyle: .caption1)
                label.textColor = .secondaryLabelColor
                label.alignment = index == 0 ? .center : .left
                label.lineBreakMode = .byClipping
            }
            label.widthAnchor.constraint(equalToConstant: width).isActive = true
            titles.addArrangedSubview(label)
        }
        titles.spacing = Column.spacing

        table.headerView = nil
        table.style = .plain
        table.rowHeight = LoopListMetrics.rowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none // the selected loop's tint is its line's
        table.backgroundColor = .clear
        table.refusesFirstResponder = true // a click selects the loop; the keys stay where they were
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("loop"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.menu = NSMenu()
        table.menu?.delegate = table
        table.list = self
        table.setAccessibilityLabel(String(localized: "Loops"))

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: LoopListMetrics.bottomInset, right: 0) // a longer list ends there too

        hint.textColor = .secondaryLabelColor
        hint.setAccessibilityIdentifier("loops.hint")

        let view = PointerView()
        view.list = self
        for subview in [titles, scroll, hint] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            titles.topAnchor.constraint(equalTo: view.topAnchor),
            titles.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            titles.heightAnchor.constraint(equalToConstant: LoopListMetrics.titlesHeight),
            scroll.topAnchor.constraint(equalTo: titles.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hint.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        self.view = view
        while spares.count < LoopListMetrics.fittedRows { spares.append(makeSpare()) }
        follow({ [weak self] in self?.read() ?? Shown() }, apply: { [weak self] in self?.apply($0) })
    }

    /// The current file's loops (live, as they're edited); the file shown's saved ones in the frame before the list
    /// follows a file change.
    private func read() -> Shown {
        guard let track = file.track ?? player.currentTrack else { return Shown() }
        let loops = player.currentTrack?.id == track.id ? player.currentLoops : app.store.loops(for: track)
        return Shown(trackID: track.id, duration: file.track == nil ? player.duration : file.duration, sections: loops?.sections ?? [],
                     selection: model.selection(in: track.id), active: player.activeLoopSectionID)
    }

    private func apply(_ new: Shown) {
        let old = shown
        guard new != old else { return }
        shown = new
        hint.isHidden = !new.sections.isEmpty
        titles.isHidden = new.sections.isEmpty
        scroll.isHidden = new.sections.isEmpty
        if new.sections.count != old.sections.count { changeRows(from: old, to: new) }
        // Only the lines whose loop, place, file, selection or ▶ changed are set again.
        table.enumerateAvailableRowViews { rowView, row in
            guard let line = rowView.view(atColumn: 0) as? LoopLine, new.sections.indices.contains(row) else { return }
            if line.shows != new.line(row) { line.show(new.line(row), in: self) }
        }
        if new.selection != old.selection, let row = new.row(of: new.selection) {
            scrollToShow(row)
        }
        // The loop that starts playing brings its line into view, unless the user may be editing a line. A line in view
        // isn't scrolled to: no scroll on every loop jump (§8).
        if new.active != old.active || new.trackID != old.trackID, let row = new.row(of: new.active), !isPointerOver, !isTyping {
            scrollToShow(row)
        }
    }

    /// A loop made, deleted or brought back on the file shown changes only the row count, at the end: the lines in view
    /// keep their views and show the loops now at their places (``apply(_:)``), the same picture. Inserting or removing
    /// the loop's own row moved row views into and out of the window, each of their controls, and laid out a new row's
    /// key view loop: most of a delete's turn (sampled). Only while the keyboard focus is in a line, or VoiceOver is on,
    /// does the row itself go in or out, so that the focus and VoiceOver's cursor stay on their loop.
    private func changeRows(from old: Shown, to new: Shown) {
        let before = old.sections.map(\.id), after = new.sections.map(\.id)
        let followsLoops = isFocusInList || NSWorkspace.shared.isVoiceOverEnabled
        if followsLoops, new.trackID == old.trackID, let row = Self.onlyDifference(before, after) {
            table.insertRows(at: [row], withAnimation: [])
        } else if followsLoops, new.trackID == old.trackID, let row = Self.onlyDifference(after, before) {
            table.removeRows(at: [row], withAnimation: [])
        } else {
            table.noteNumberOfRowsChanged()
        }
    }

    /// The place of the one element `longer` has and `shorter` doesn't, when that's their only difference.
    private static func onlyDifference<T: Equatable>(_ shorter: [T], _ longer: [T]) -> Int? {
        guard longer.count == shorter.count + 1 else { return nil }
        let row = shorter.indices.first { shorter[$0] != longer[$0] } ?? shorter.count
        return Array(longer[..<row] + longer[(row + 1)...]) == shorter ? row : nil
    }

    /// The keyboard focus is on one of the lines' controls, or in one's field (its editor is inside it while typing).
    private var isFocusInList: Bool { (view.window?.firstResponder as? NSView)?.isDescendant(of: table) == true }

    /// Whether a value is being typed in a line.
    private var isTyping: Bool { (view.window?.firstResponder as? NSText)?.isDescendant(of: table) == true }

    private func scrollToShow(_ row: Int) {
        let visible = table.visibleRect
        let rect = table.rect(ofRow: row)
        if visible.height > 0, rect.minY >= visible.minY - 0.5, rect.maxY <= visible.maxY + 0.5 { return }
        table.scrollRowToVisible(row)
    }

    // MARK: The lines

    func numberOfRows(in tableView: NSTableView) -> Int { shown.sections.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let line = tableView.makeView(withIdentifier: LoopLine.identifier, owner: nil) as? LoopLine ?? spares.popLast() ?? LoopLine()
        if shown.sections.indices.contains(row) { line.show(shown.line(row), in: self) }
        makeSpares()
        return line
    }

    /// Lines made ahead, as many as the list shows: a new loop's line, or a restored file's lines, are ready, and making
    /// one is most of a first loop made, deleted or brought back (sampled; §8). They're made with the list, in launch,
    /// before the window shows: made later, one could wait on dyld's lock while the engine and the restored file load
    /// their audio units (a 35 ms turn after the first idle, sampled). Lines the table takes are made again one a frame.
    /// The table reuses the lines it takes out.
    private var spares: [LoopLine] = []
    /// A spare line is waiting for its frame: every line the table asks for calls `makeSpares()`, and blocks queued
    /// together run in the same pass, so they'd make both lines in one busy period.
    private var isMakingSpare = false

    private func makeSpares() {
        guard spares.count < LoopListMetrics.fittedRows, !isMakingSpare else { return }
        isMakingSpare = true
        AfterFrame.run { [weak self] in
            guard let self else { return }
            isMakingSpare = false
            guard spares.count < LoopListMetrics.fittedRows else { return }
            spares.append(makeSpare())
            makeSpares()
        }
    }

    /// A line laid out in its own frame, so it's measured here and not in the frame that shows it; before the list has
    /// a width, at the window's least width (the line is laid out again, by hand, when it shows).
    private func makeSpare() -> LoopLine {
        let line = LoopLine()
        line.frame = NSRect(x: 0, y: 0, width: table.bounds.width > 0 ? table.bounds.width : 900, height: LoopListMetrics.rowHeight)
        line.layoutSubtreeIfNeeded()
        return line
    }

    /// The bitmaps of the lines' symbols, made off the main thread (``SymbolImage``), for the window's appearance.
    fileprivate func warmSymbols() {
        guard let window = view.window else { return }
        SymbolImage.warm(LoopLine.symbols, for: view.effectiveAppearance, scale: window.backingScaleFactor)
    }

    /// A loop as the model has it now: a line shows it again after a click that changed nothing.
    fileprivate func section(_ id: LoopSection.ID) -> LoopSection? { read().sections.first { $0.id == id } }

    fileprivate var actions: LoopActions { LoopActions(player: player, loops: model, undoManager: view.window?.undoManager) }
    fileprivate var defaultPlays: Int { player.loopDefaults.repeatCount ?? 3 }

    // A click anywhere on a line selects its loop at once (not after the double-click wait), also on one of its
    // controls, which take the click themselves.
    override func viewDidAppear() {
        super.viewDidAppear()
        warmSymbols()
        makeSpares()
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.select(at: event)
            return event
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        clickMonitor.map(NSEvent.removeMonitor)
        clickMonitor = nil
    }

    private func select(at event: NSEvent) {
        guard event.window === table.window, let trackID = shown.trackID else { return }
        let point = table.convert(event.locationInWindow, from: nil)
        guard table.visibleRect.contains(point), let section = shown.sections[safe: table.row(at: point)],
              model.selection(in: trackID) != section.id
        else { return }
        model.select(section.id, in: trackID)
    }

    @objc private func doubleClicked() {
        if let section = shown.sections[safe: table.clickedRow] { actions.play(section.id) }
    }

    fileprivate func delete(_ id: LoopSection.ID, in trackID: Track.ID) {
        if model.selection(in: trackID) == id { model.select(nil, in: trackID) }
        actions.delete(id)
    }

    /// The clicked line's context menu: Turn Off (or On) and Delete.
    fileprivate func menuItems(for row: Int) -> [NSMenuItem] {
        guard let section = shown.sections[safe: row] else { return [] }
        let toggle = NSMenuItem(title: section.isEnabled ? String(localized: "Turn Off") : String(localized: "Turn On"),
                                action: #selector(toggleFromMenu), keyEquivalent: "")
        let delete = NSMenuItem(title: String(localized: "Delete"), action: #selector(deleteFromMenu), keyEquivalent: "")
        for item in [toggle, delete] {
            item.target = self
            item.representedObject = section.id
        }
        return [toggle, delete]
    }

    @objc private func toggleFromMenu(_ item: NSMenuItem) {
        guard let trackID = shown.trackID, let section = shown.sections.first(where: { $0.id == item.representedObject as? LoopSection.ID })
        else { return }
        actions.setLoop(section.id, enabled: !section.isEnabled, in: trackID, duration: shown.duration)
    }

    @objc private func deleteFromMenu(_ item: NSMenuItem) {
        if let trackID = shown.trackID, let id = item.representedObject as? LoopSection.ID { delete(id, in: trackID) }
    }

    /// The column titles: hidden from VoiceOver, as each line's controls carry their names.
    private final class TitlesView: NSStackView {
        override func accessibilityChildren() -> [Any]? { [] }
    }

    private final class LoopTable: NSTableView, NSMenuDelegate {
        weak var list: LoopListController?

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            list?.menuItems(for: clickedRow).forEach(menu.addItem)
        }
    }

    private final class PointerView: NSView {
        weak var list: LoopListController?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            list?.warmSymbols()
        }

        override func mouseEntered(with event: NSEvent) { list?.isPointerOver = true }
        override func mouseExited(with event: NSEvent) { list?.isPointerOver = false }
    }
}

extension LoopListController.Shown {
    /// What line `row` shows.
    func line(_ row: Int) -> LoopLine.Content {
        let section = sections[row]
        return LoopLine.Content(section: section, index: row, trackID: trackID, duration: duration,
                                isSelected: selection == section.id, isPlaying: active == section.id)
    }

    func row(of id: LoopSection.ID?) -> Int? { id.flatMap { id in sections.firstIndex { $0.id == id } } }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// One loop's line: On, its number (▶ while it plays), its part, Plays, Forever, Pause between plays, and Delete. A
/// loop that's off is dimmed; Forever dims the plays.
@MainActor
private final class LoopLine: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("loops.line")
    private typealias Column = LoopListController.Column

    struct Content: Equatable {
        var section: LoopSection
        var index: Int
        var trackID: Track.ID?
        var duration: TimeInterval
        var isSelected: Bool
        var isPlaying: Bool
    }

    /// What the line shows (nil before it's first set).
    private(set) var shows: Content?
    private weak var list: LoopListController?
    private let enabled = LoopLine.checkbox("")
    private let number = NSTextField(labelWithString: "")
    private let part = NSTextField(labelWithString: "")
    private let plays = StepperField(fieldWidth: 44)
    private let forever = LoopLine.checkbox(String(localized: "Forever"), gap: 3)
    private let pause = StepperField(fieldWidth: 52)
    private let delete = LineButton(sizeKey: "delete")
    /// What a loop that's off dims.
    private let dimmed = NSView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        enabled.target = self
        enabled.action = #selector(enabledClicked)
        forever.target = self
        forever.action = #selector(foreverClicked)
        delete.image = SymbolImage.image(Self.trash)
        delete.imagePosition = .imageOnly
        delete.isBordered = false
        delete.target = self
        delete.action = #selector(deleteClicked)
        part.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        for view in [number, part, plays, forever, pause] { dimmed.addSubview(view) }
        for view in [enabled, dimmed, delete] { addSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Laid out by hand in the list's columns, each control centred, Delete at the trailing end: the lines a restored
    /// file's loops bring have no constraints to solve as they're inserted (§8).
    override func layout() {
        super.layout()
        let inset: CGFloat = 16
        func place(_ view: NSView, at x: CGFloat, width: CGFloat? = nil) {
            let size = view.intrinsicContentSize
            let rect = NSRect(x: x, y: bounds.midY - size.height / 2, width: width ?? size.width, height: size.height)
            view.frame = backingAlignedRect(view.frame(forAlignmentRect: rect), options: .alignAllEdgesNearest) // as Auto Layout
        }
        place(enabled, at: inset, width: Column.on)
        var x: CGFloat = 0
        for (view, width) in [(number, Column.number), (part, Column.part), (plays, Column.stepper), (forever, Column.forever),
                              (pause, Column.stepper)] as [(NSView, CGFloat)] {
            place(view, at: x, width: width)
            x += width + Column.spacing
        }
        dimmed.frame = NSRect(x: inset + Column.on + Column.spacing, y: 0, width: x - Column.spacing, height: bounds.height)
        place(delete, at: bounds.width - inset - delete.intrinsicContentSize.width)
    }

    /// A checkbox drawn as the loop bar's 14 pt squares, ticked in the accent colour; `gap` before its title.
    private static func checkbox(_ title: String, gap: CGFloat = 0) -> NSButton {
        let box = LineButton(sizeKey: "box \(title)")
        box.setButtonType(.switch)
        box.image = SymbolImage.image(Self.box(ticked: false, gap: gap))
        box.alternateImage = SymbolImage.image(Self.box(ticked: true, gap: gap))
        if title.isEmpty { box.imagePosition = .imageOnly } // centred in its column
        // With images of its own, a checkbox draws its title dimmed: set it in the label colour.
        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]
        box.attributedTitle = NSAttributedString(string: title, attributes: attributes)
        box.attributedAlternateTitle = box.attributedTitle
        return box
    }

    /// A line's button, measured once for all lines: measuring one builds its cell's view graph (5–7 ms a line for the
    /// checkboxes, sampled, which `NSButton(checkboxWithTitle:…)` spends on `sizeToFit`), and its size never changes.
    private final class LineButton: NSButton {
        private static var sizes: [String: NSSize] = [:]
        private let sizeKey: String

        init(sizeKey: String) {
            self.sizeKey = sizeKey
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override var intrinsicContentSize: NSSize {
            if let size = Self.sizes[sizeKey] { return size }
            let size = super.intrinsicContentSize
            Self.sizes[sizeKey] = size
            return size
        }
    }

    /// The 14 pt square of a box, ticked in the accent colour, with `gap` of room before its title.
    private static func box(ticked: Bool, gap: CGFloat) -> SymbolImage.Symbol {
        SymbolImage.Symbol(name: ticked ? "checkmark.square.fill" : "square", pointSize: 14, weight: .regular,
                           color: ticked ? .controlAccentColor : .secondaryLabelColor, gap: gap)
    }

    private static let trash = SymbolImage.Symbol(name: "trash", pointSize: NSFont.systemFontSize, weight: .regular,
                                                  color: .secondaryLabelColor)

    /// Every symbol a line draws: their bitmaps are made ahead (``LoopListController``'s warm-up).
    static let symbols = [box(ticked: false, gap: 0), box(ticked: true, gap: 0), box(ticked: false, gap: 3), box(ticked: true, gap: 3),
                          trash, StepperField.minus, StepperField.plus]

    /// Sets only what changed, so a control redraws only when what it shows does: a new selection redraws the tint, the
    /// playing loop its number.
    func show(_ content: Content, in list: LoopListController) {
        let old = shows
        // Typing ends, committed to the loop it was typed for, before the line shows another loop.
        if old?.section.id != content.section.id {
            plays.finishTyping()
            pause.finishTyping()
        }
        shows = content
        self.list = list
        let section = content.section
        let index = content.index
        if old?.isSelected != content.isSelected { needsDisplay = true }
        if old?.index != index || old?.isPlaying != content.isPlaying {
            number.stringValue = content.isPlaying ? "▶ \(index + 1)" : "\(index + 1)"
            number.textColor = content.isPlaying ? LoopsStyle.activeLoopColor() : .labelColor // as its band on the waveform
            number.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: content.isPlaying ? .semibold : .regular)
        }
        guard old?.section != section || old?.index != index else { return }
        let name = String(localized: "Loop \(index + 1)")

        Self.set(enabled, \.state, section.isEnabled ? .on : .off)
        Self.set(part, \.stringValue, LoopText.preciseRange(section.start, section.end))

        let count = section.repeatCount
        plays.title = String(localized: "\(name), plays")
        plays.text = count.map(String.init) ?? "∞"
        plays.canDecrement = (count ?? 0) > LoopSection.repeatCountRange.lowerBound
        plays.canIncrement = count.map { $0 < LoopSection.repeatCountRange.upperBound } ?? false
        plays.isFieldEnabled = count != nil
        Self.set(plays, \.alphaValue, count == nil ? 0.4 : 1) // Forever dims the number
        plays.elementIdentifier = "loops.row.\(index).times"
        plays.decrement = { [weak self] in self?.setPlays((count ?? 2) - 1) }
        plays.increment = { [weak self] in self?.setPlays((count ?? 0) + 1) }
        plays.commit = { [weak self] text in
            guard let self, let plays = LoopText.parsePlays(text) else { return false }
            setPlays(plays)
            return true
        }
        Self.set(forever, \.state, count == nil ? .on : .off)

        let seconds = section.pauseBetweenRepeats
        pause.title = String(localized: "\(name), pause between plays")
        pause.text = LoopText.pause(seconds)
        pause.spokenText = LoopText.spokenPause(seconds)
        pause.canDecrement = seconds > LoopSection.pauseRange.lowerBound
        pause.canIncrement = seconds < LoopSection.pauseRange.upperBound
        pause.elementIdentifier = "loops.row.\(index).pause"
        pause.decrement = { [weak self] in self?.update(.changePause) { $0.pauseBetweenRepeats = LoopText.nudgedPause(seconds, up: false) } }
        pause.increment = { [weak self] in self?.update(.changePause) { $0.pauseBetweenRepeats = LoopText.nudgedPause(seconds, up: true) } }
        pause.commit = { [weak self] text in
            guard let self, let seconds = LoopText.parsePause(text) else { return false }
            update(.changePause) { $0.pauseBetweenRepeats = seconds }
            return true
        }
        Self.set(dimmed, \.alphaValue, section.isEnabled ? 1 : 0.5) // a loop that's off is dimmed

        guard old?.index != index else { return }
        enabled.setAccessibilityLabel(String(localized: "\(name) on"))
        enabled.setAccessibilityIdentifier("loops.row.\(index).enabled")
        part.setAccessibilityLabel(String(localized: "\(name), part"))
        part.setAccessibilityIdentifier("loops.row.\(index).part")
        forever.setAccessibilityLabel(String(localized: "\(name), play forever"))
        forever.setAccessibilityIdentifier("loops.row.\(index).forever")
        delete.toolTip = String(localized: "Delete \(name)")
        delete.setAccessibilityLabel(String(localized: "Delete \(name)"))
        delete.setAccessibilityIdentifier("loops.row.\(index).delete")
        setAccessibilityIdentifier("loops.row.\(index)")
    }

    /// The line's label for VoiceOver: "Loop 1, 0:02 to 0:06", read when asked (it follows the line's loop and place).
    override func accessibilityLabel() -> String? {
        guard let shows else { return nil }
        let section = shows.section
        return String(localized: "Loop \(shows.index + 1), \(Formatting.duration(section.start)) to \(Formatting.duration(section.end))")
    }

    /// Sets `value` only when it differs: AppKit redraws a control on each set, even to the same value.
    private static func set<Root: AnyObject, Value: Equatable>(_ root: Root, _ keyPath: ReferenceWritableKeyPath<Root, Value>, _ value: Value) {
        if root[keyPath: keyPath] != value { root[keyPath: keyPath] = value }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard shows?.isSelected == true else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.15).setFill()
        bounds.intersection(dirtyRect).fill() // views don't clip their drawing: dirtyRect can reach past the bounds
    }

    @objc private func enabledClicked() {
        if let list, let shows, let trackID = shows.trackID {
            list.actions.setLoop(shows.section.id, enabled: enabled.state == .on, in: trackID, duration: shows.duration)
        }
        showModelValue()
    }

    @objc private func foreverClicked() {
        let plays = forever.state == .on ? nil : list?.defaultPlays ?? 3
        update(.changePlays) { $0.repeatCount = plays }
        showModelValue()
    }

    /// The boxes as the model has them, right after a click (it changes the model at once, or not at all): one that
    /// changed nothing (no file loaded yet, at launch) doesn't stay ticked or cleared.
    private func showModelValue() {
        guard let shows else { return }
        let section = list?.section(shows.section.id) ?? shows.section
        Self.set(enabled, \.state, section.isEnabled ? .on : .off)
        Self.set(forever, \.state, section.repeatCount == nil ? .on : .off)
    }

    @objc private func deleteClicked() {
        guard let list, let shows, let trackID = shows.trackID else { return }
        list.delete(shows.section.id, in: trackID)
    }

    private func setPlays(_ count: Int) {
        let clamped = min(max(count, LoopSection.repeatCountRange.lowerBound), LoopSection.repeatCountRange.upperBound)
        update(.changePlays) { $0.repeatCount = clamped }
    }

    private func update(_ action: LoopUndoAction, _ change: (inout LoopSection) -> Void) {
        guard let list, let shows, let trackID = shows.trackID else { return }
        list.actions.update(shows.section.id, in: trackID, duration: shows.duration, action: action, change)
    }
}
