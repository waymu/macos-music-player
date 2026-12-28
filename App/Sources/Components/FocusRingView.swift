import AppKit

/// A keyboard-focus ring drawn as one shape layer, for a view with `focusRingType = .none`. AppKit's automatic ring
/// renders a blurred bitmap of the view's mask on each frame of its fade-in: on the waveform lane that was most of a
/// focus change's 20–30 ms (a VM sample; the 16 ms rule, §8). This one is a path, shown and hidden at once.
///
/// It goes over the focused view, in a superview that doesn't clip it, ``outset`` points larger on each side
/// (``show(around:cornerRadius:)``); it takes no clicks and isn't an accessibility element.
final class FocusRingView: NSView {
    static let outset: CGFloat = 3
    private let ring = CAShapeLayer()
    private var cornerRadius: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ring.fillColor = nil
        ring.lineWidth = Self.outset
        layer?.addSublayer(ring)
        isHidden = true
        setAccessibilityElement(false)
        updateColor()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows the ring around `rect` (in the superview's coordinates), a shape with corners of `cornerRadius`; hides it
    /// for `nil`.
    func show(around rect: NSRect?, cornerRadius: CGFloat) {
        guard let rect else {
            if !isHidden { isHidden = true }
            return
        }
        let frame = rect.insetBy(dx: -Self.outset, dy: -Self.outset)
        if self.frame != frame || self.cornerRadius != cornerRadius {
            self.cornerRadius = cornerRadius
            self.frame = frame
            updatePath()
        }
        if isHidden { isHidden = false }
    }

    private func updatePath() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        let middle = bounds.insetBy(dx: Self.outset / 2, dy: Self.outset / 2)
        let radius = min(cornerRadius + Self.outset / 2, middle.height / 2, middle.width / 2)
        ring.path = CGPath(roundedRect: middle, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.strokeColor = NSColor.keyboardFocusIndicatorColor.cgColor
        }
    }
}
