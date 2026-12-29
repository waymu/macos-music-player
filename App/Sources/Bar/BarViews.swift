import AppKit

extension NSView {
    /// Places the view by its alignment rect (the rect its intrinsic size measures), centred on `middle`.
    func place(x: CGFloat, width: CGFloat, height: CGFloat, middle: CGFloat) {
        frame = frame(forAlignmentRect: NSRect(x: x, y: (middle - height / 2).rounded(), width: width, height: height))
    }

    /// Adds `subview`, pinned to fill the view.
    func fill(with subview: NSView) {
        subview.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subview)
        NSLayoutConstraint.activate([
            subview.leadingAnchor.constraint(equalTo: leadingAnchor), subview.trailingAnchor.constraint(equalTo: trailingAnchor),
            subview.topAnchor.constraint(equalTo: topAnchor), subview.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

extension Timer {
    /// A timer that runs `action` twice a second on the main run loop, on multiples of the interval since the reference
    /// date: the bar's times and the loop status line tick together.
    static func barTick(_ action: @escaping @MainActor @Sendable () -> Void) -> Timer {
        let interval: TimeInterval = 0.5
        let first = Date(timeIntervalSinceReferenceDate: (Date.timeIntervalSinceReferenceDate / interval).rounded(.up) * interval)
        let timer = Timer(fire: first, interval: interval, repeats: true) { _ in MainActor.assumeIsolated { action() } }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }
}

/// A view that lays out its subviews itself, top-down, when its size changes (`onLayout`): the bar's rows have fixed
/// heights, so no constraint is solved when a label or a value changes.
final class BarLayoutView: NSView {
    var onLayout: ((NSRect) -> Void)?

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        let resized = newSize != frame.size
        super.setFrameSize(newSize)
        if resized { needsLayout = true }
    }

    override func layout() {
        super.layout()
        onLayout?(bounds)
    }
}

/// A one-line label of the bar whose text changes (the times, the speed): digits keep their width, and VoiceOver
/// reads `spokenValue` if it's set.
final class BarLabel: NSTextField {
    var spokenValue: String?

    convenience init(label: String, identifier: String) {
        self.init(labelWithString: "")
        font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        textColor = .secondaryLabelColor
        setAccessibilityLabel(label)
        setAccessibilityIdentifier(identifier)
    }

    /// Shows `text` if it's new.
    /// - Returns: whether its length changed (its width: a new layout).
    @discardableResult
    func show(_ text: String) -> Bool {
        guard stringValue != text else { return false }
        let resized = stringValue.count != text.count
        stringValue = text
        return resized
    }

    override func accessibilityValue() -> String? {
        spokenValue ?? super.accessibilityValue()
    }
}

/// Row 1 (§1.4): the file's name, then its folder, dimmed; the folder shortens first, then the name in the middle (in
/// full in its help tag and for VoiceOver). A click shows the playing file in the list.
final class BarTitleView: NSView {
    var onClick: (() -> Void)?
    private let name = NSTextField(labelWithString: "")
    private let folder = NSTextField(labelWithString: "")
    private var shown: Shown?

    private struct Shown: Equatable {
        let name: String
        let folders: [String]
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        name.lineBreakMode = .byTruncatingMiddle
        folder.lineBreakMode = .byTruncatingHead
        folder.textColor = .secondaryLabelColor
        for field in [name, folder] {
            field.setAccessibilityElement(false)
            addSubview(field)
        }
        // "02 At the Station, in Japanese Course, Lesson 1" (§5): the name is the label, so UI tests find the file.
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityIdentifier("bar.title")
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// The file's name and its folders, from its sidebar folder down (["Japanese Course", "Lesson 1"]).
    func show(name newName: String, folders: [String]) {
        let new = Shown(name: newName, folders: folders)
        guard new != shown else { return }
        shown = new
        let path = folders.joined(separator: " › ")
        name.stringValue = newName
        folder.stringValue = path.isEmpty ? "" : "·  " + path
        folder.isHidden = path.isEmpty
        toolTip = newName
        setAccessibilityLabel(newName)
        setAccessibilityValue(String(localized: "in \(folders.joined(separator: ", "))", comment: "VoiceOver: the playing file's folder"))
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = name.intrinsicContentSize
        let y = (bounds.height - size.height) / 2
        let nameWidth = min(ceil(size.width), bounds.width)
        name.frame = name.frame(forAlignmentRect: NSRect(x: 0, y: y, width: nameWidth, height: size.height))
        let x = nameWidth + 6
        folder.frame = folder.frame(forAlignmentRect: NSRect(x: x, y: y, width: max(0, bounds.width - x), height: size.height))
    }

    // A button: it acts when the mouse goes up over it, or on Space while it has the focus (with keyboard navigation
    // on, as AppKit's buttons).
    override func mouseDown(with event: NSEvent) {}

    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var canBecomeKeyView: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
    }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        onClick?()
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }
}

/// Above the bar (§1.4): drag to set the loop list's height, double-click to fit the loops again. VoiceOver sees a
/// slider: the loop list's height.
final class BarDividerView: NSView {
    private let layout: BarLayout
    private let room: BarRoom
    /// The current file's number of loops.
    private let loopCount: () -> Int
    private var dragStart: (y: CGFloat, height: CGFloat)?

    init(layout: BarLayout, room: BarRoom, loopCount: @escaping () -> Int) {
        self.layout = layout
        self.room = room
        self.loopCount = loopCount
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "Practice bar height"))
        setAccessibilityIdentifier("bar.divider")
        setAccessibilityEnabled(true)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var listHeight: CGFloat { layout.listHeight(count: loopCount(), windowHeight: room.windowHeight) }
    private var maximumHeight: CGFloat { max(listHeight, PracticeBar.clamped(.infinity, windowHeight: room.windowHeight)) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: (bounds.height - 1) / 2, width: bounds.width, height: 1).fill(using: .sourceOver)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .rowResize)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            layout.customHeight = 0 // fit the loops again
            return
        }
        dragStart = (event.locationInWindow.y, listHeight)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let moved = event.locationInWindow.y - start.y // up: a taller list
        guard layout.draggedHeight != nil || abs(moved) >= 2 else { return }
        let height = PracticeBar.clamped(start.height + moved, windowHeight: room.windowHeight)
        if layout.draggedHeight != height { layout.draggedHeight = height }
    }

    override func mouseUp(with event: NSEvent) {
        if let dragged = layout.draggedHeight { layout.customHeight = Double(dragged) } // stored once, when the drag ends
        layout.draggedHeight = nil
        dragStart = nil
    }

    // MARK: Accessibility

    override func accessibilityValue() -> Any? { Double(listHeight) }
    override func accessibilityMinValue() -> Any? { Double(LoopListMetrics.rowHeight) }
    override func accessibilityMaxValue() -> Any? { Double(maximumHeight) }

    override func setAccessibilityValue(_ value: Any?) {
        guard let number = value as? NSNumber else { return }
        layout.customHeight = Double(PracticeBar.clamped(CGFloat(number.doubleValue), windowHeight: room.windowHeight))
    }

    override func accessibilityPerformIncrement() -> Bool { step(1) }
    override func accessibilityPerformDecrement() -> Bool { step(-1) }

    private func step(_ sign: CGFloat) -> Bool {
        let range = maximumHeight - LoopListMetrics.rowHeight
        layout.customHeight = Double(PracticeBar.clamped(listHeight + sign * max(range / 10, 1), windowHeight: room.windowHeight))
        return true
    }
}
