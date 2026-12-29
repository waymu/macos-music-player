import AppKit

/// The bar's sliders (playback position, volume), told their value only when it changes, so a seek or a loop jump
/// costs them nothing (§8). A click or drag ends when the slider's tracking loop does, whether or not it sends an
/// action for the mouse-up; ← / → and VoiceOver's increment and decrement go to `onStep` when it's set.
final class BarSlider: NSSlider {
    /// A drag moved it (`isFinished` false), or a click, a drag or the keyboard put it there (`isFinished` true).
    var onChange: ((_ value: Double, _ isFinished: Bool) -> Void)?
    /// ← / → while it has focus, and VoiceOver's increment and decrement (+1 or −1); the slider's own step if `nil`.
    var onStep: ((Double) -> Void)?
    /// What VoiceOver reads; a percentage of the range if `nil`.
    var spokenValue: String?
    /// A click or drag is in progress (``mouseDown(with:)``).
    private(set) var isTracking = false
    /// Whether it's the window's first responder (keyboard navigation on), set before the window says so; and
    /// `onFocusChange` when that changes or the knob moves while it is. Its focus ring is drawn by the bar
    /// (``FocusRingView``): AppKit's own costs a frame's budget to draw.
    private(set) var hasKeyboardFocus = false
    var onFocusChange: (() -> Void)?
    private let label: String
    private let identifierForTests: String

    init(label: String, identifier: String, controlSize: NSControl.ControlSize = .regular) {
        self.label = label
        identifierForTests = identifier
        super.init(frame: .zero)
        self.controlSize = controlSize
        isContinuous = true
        focusRingType = .none
        target = self
        action = #selector(moved)
    }

    /// The knob's frame, in the slider's coordinates.
    var knobFrame: NSRect { (cell as? NSSliderCell)?.knobRect(flipped: isFlipped) ?? .zero }

    override var doubleValue: Double {
        didSet { if hasKeyboardFocus { onFocusChange?() } }
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        hasKeyboardFocus = true
        onFocusChange?()
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        hasKeyboardFocus = false
        onFocusChange?()
        return true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows `value` in `range`, setting only what changed; not while the user holds it (the drag owns the value until
    /// it ends).
    func show(_ value: Double, in range: ClosedRange<Double>) {
        if minValue != range.lowerBound { minValue = range.lowerBound }
        if maxValue != range.upperBound { maxValue = range.upperBound }
        if !isTracking, doubleValue != value { doubleValue = value }
    }

    /// A move during a click or drag, or a change from the keyboard (finished at once).
    @objc private func moved() {
        onChange?(doubleValue, !isTracking)
        if hasKeyboardFocus { onFocusChange?() }
    }

    override func mouseDown(with event: NSEvent) {
        isTracking = true
        super.mouseDown(with: event) // tracks until the mouse is released
        isTracking = false
        onChange?(doubleValue, true)
    }

    override func keyDown(with event: NSEvent) {
        guard let onStep, let key = event.specialKey, key == .leftArrow || key == .rightArrow else { return super.keyDown(with: event) }
        onStep(key == .rightArrow ? 1 : -1)
    }

    // MARK: Accessibility: the slider itself is the one element (not its cell or knob), read as `spokenValue`

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityIdentifier() -> String { identifierForTests }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    /// "0:42 of 2:10" (§5), like the waveform's playhead.
    override func accessibilityValue() -> Any? {
        spokenValue ?? ((doubleValue - minValue) / max(maxValue - minValue, .ulpOfOne)).formatted(.percent.precision(.fractionLength(0)))
    }

    /// Not the knob (an unnamed knob is a control without a description).
    override func accessibilityChildren() -> [Any]? { [] }

    nonisolated override func accessibilityHitTest(_ point: NSPoint) -> Any? { self }

    override func accessibilityPerformIncrement() -> Bool { step(1) }

    override func accessibilityPerformDecrement() -> Bool { step(-1) }

    private func step(_ sign: Double) -> Bool {
        if let onStep { onStep(sign); return true }
        let step = (maxValue - minValue) / 10
        doubleValue = min(max(doubleValue + sign * step, minValue), maxValue)
        onChange?(doubleValue, true)
        return true
    }
}
