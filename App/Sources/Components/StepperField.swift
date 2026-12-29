import AppKit

/// The practice bar's `[−] value [+]` stepper in AppKit (docs/design/v2-simple.md §1.4): − and + repeat while held; the
/// value is a field (Return or leaving commits what's typed, Esc reverts, ↑/↓ act like − and +; after Return or Esc
/// the field stays, with its value selected). Its identifier is ``elementIdentifier``; the buttons' are
/// `<identifier>.less` and `<identifier>.more`.
@MainActor
final class StepperField: NSView, NSTextFieldDelegate {
    /// Spoken name, e.g. "Loop 1, plays".
    var title = "" { didSet { if title != oldValue { updateAccessibility() } } }
    /// The value as shown ("3", "1 s").
    var text = "" { didSet { if text != oldValue, !hasDraft { showValue() } } }
    /// The value for VoiceOver, when it differs ("1 second").
    var spokenText: String? {
        get { field.spokenText }
        set { field.spokenText = newValue }
    }
    var canDecrement = true { didSet { if canDecrement != oldValue { less.isEnabled = canDecrement } } }
    var canIncrement = true { didSet { if canIncrement != oldValue { more.isEnabled = canIncrement } } }
    var isFieldEnabled = true { didSet { if isFieldEnabled != oldValue { field.isEnabled = isFieldEnabled } } }
    var decrement: () -> Void = {}
    var increment: () -> Void = {}
    /// Applies a typed value; `false` rejects it (a beep, and the value shows again).
    var commit: (String) -> Bool = { _ in false }
    var elementIdentifier = "" { didSet { if elementIdentifier != oldValue { identify() } } }

    private let less = NudgeButton()
    private let more = NudgeButton()
    private let field = ValueField()
    /// The field's focus ring: AppKit's own fades in over several frames, each a blurred render (``FocusRingView``).
    private let ring = FocusRingView()
    /// Whether the field holds something typed that isn't committed yet.
    private var hasDraft = false
    private let fieldWidth: CGFloat

    init(identifier: String = "", fieldWidth: CGFloat) {
        self.fieldWidth = fieldWidth
        super.init(frame: .zero)
        for (button, symbol) in [(less, Self.minus), (more, Self.plus)] {
            button.image = SymbolImage.image(symbol) // drawn from a bitmap made once (SymbolImage)
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.isContinuous = true // repeats while held
            button.setPeriodicDelay(0.4, interval: 0.08)
            button.target = self
            button.action = button === less ? #selector(lessPressed) : #selector(morePressed)
        }
        field.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.alignment = .center
        field.bezelStyle = .roundedBezel
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = self
        field.focusRingType = .none
        field.focused = { [weak self] in self?.showRing($0) }
        for view in [less, field, more, ring] { addSubview(view) }
        elementIdentifier = identifier
        identify() // observers don't run in init
        updateAccessibility()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // Laid out by hand, `[−] value [+]` from the leading edge, centred: a loop's line made as it shows has no
    // constraints to solve (§8).
    private static let buttonSide: CGFloat = 22
    private static let gap: CGFloat = 3
    private static var measuredFieldHeight: CGFloat?

    /// The field's height, measured once: its font and bezel never change.
    private var fieldHeight: CGFloat {
        if let height = Self.measuredFieldHeight { return height }
        let height = field.intrinsicContentSize.height
        Self.measuredFieldHeight = height
        return height
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 2 * (Self.buttonSide + Self.gap) + fieldWidth, height: max(Self.buttonSide, fieldHeight))
    }

    override func layout() {
        super.layout()
        let (side, gap, middle) = (Self.buttonSide, Self.gap, bounds.midY)
        let places: [(NSView, CGFloat, CGFloat, CGFloat)] = [
            (less, 0, side, side), (field, side + gap, fieldWidth, fieldHeight), (more, side + gap + fieldWidth + gap, side, side),
        ]
        for (view, x, width, height) in places {
            let rect = NSRect(x: x, y: middle - height / 2, width: width, height: height)
            view.frame = backingAlignedRect(view.frame(forAlignmentRect: rect), options: .alignAllEdgesNearest) // as Auto Layout
        }
    }

    static let minus = SymbolImage.Symbol(name: "minus", pointSize: 10, weight: .semibold, color: .labelColor)
    static let plus = SymbolImage.Symbol(name: "plus", pointSize: 10, weight: .semibold, color: .labelColor)

    /// Ends typing, committing what was typed (before the stepper shows another value's).
    func finishTyping() {
        if field.currentEditor() != nil { window?.makeFirstResponder(nil) }
    }

    @objc private func lessPressed() { if canDecrement { decrement() } }

    @objc private func morePressed() { if canIncrement { increment() } }

    private func identify() {
        field.setAccessibilityIdentifier(elementIdentifier)
        less.setAccessibilityIdentifier("\(elementIdentifier).less")
        more.setAccessibilityIdentifier("\(elementIdentifier).more")
    }

    private func updateAccessibility() {
        less.setAccessibilityLabel(String(localized: "Decrease \(title)", comment: "Stepper − button"))
        more.setAccessibilityLabel(String(localized: "Increase \(title)", comment: "Stepper + button"))
        field.setAccessibilityLabel(title)
    }

    // MARK: Typing

    private func showRing(_ isFocused: Bool) {
        ring.show(around: isFocused ? field.convert(field.bounds, to: self) : nil, cornerRadius: 6)
    }

    /// Commits what was typed, if anything; the value shows again either way.
    private func commitDraft() {
        guard hasDraft else { return }
        hasDraft = false
        if field.stringValue != text, !commit(field.stringValue) { NSSound.beep() }
        showValue()
    }

    /// The value in the field; while it's being typed in, selected, so what's typed next replaces it.
    private func showValue() {
        field.stringValue = text
        field.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ notification: Notification) { hasDraft = true }

    func controlTextDidEndEditing(_ notification: Notification) { commitDraft() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        // Return commits and Esc puts the value back; both keep the field for the next value (leaving it commits).
        case #selector(NSResponder.cancelOperation(_:)):
            hasDraft = false
            showValue()
        case #selector(NSResponder.insertNewline(_:)):
            commitDraft()
        case #selector(NSResponder.moveUp(_:)):
            commitDraft()
            morePressed()
        case #selector(NSResponder.moveDown(_:)):
            commitDraft()
            lessPressed()
        default:
            return false
        }
        return true
    }

    /// − or +: a small rounded square, faint while it can't step further.
    private final class NudgeButton: NSButton {
        override var isEnabled: Bool { didSet { alphaValue = isEnabled ? 1 : 0.4 } }

        override func draw(_ dirtyRect: NSRect) {
            (isHighlighted ? NSColor.tertiaryLabelColor : .quaternaryLabelColor).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
            super.draw(dirtyRect)
        }
    }

    /// The value: VoiceOver hears it spoken out ("1 second") while it isn't being typed.
    private final class ValueField: NSTextField {
        var spokenText: String?
        var focused: (Bool) -> Void = { _ in }

        /// Whether this click started typing: it selects the whole value, so what's typed replaces it.
        private var selectsAllAfterClick = false

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became {
                selectsAllAfterClick = NSApp.currentEvent?.type == .leftMouseDown // Tab selects it all by itself
                focused(true)
            }
            return became
        }

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event) // the field editor's click, until the mouse goes up
            if selectsAllAfterClick {
                selectsAllAfterClick = false
                currentEditor()?.selectAll(nil)
            }
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            focused(false)
        }

        override func accessibilityValue() -> String? {
            currentEditor() == nil ? spokenText ?? super.accessibilityValue() : super.accessibilityValue()
        }
    }
}
