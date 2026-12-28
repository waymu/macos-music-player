import AppKit
import SwiftUI

/// The bar's AppKit sliders (playback position, volume), told only their value. SwiftUI's `Slider` sets every property
/// of its `NSSlider` on each update and asks it for its size, and the slider measures its track again each time; this
/// one answers its size at once and changes only what changed, so a seek or a loop jump costs it nothing (§8).
struct BarSlider: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Double>
    var controlSize: NSControl.ControlSize = .regular
    let label: String
    /// What VoiceOver reads; a percentage of the range if `nil`.
    var spokenValue: String?
    let identifier: String
    /// A drag moved it (`isFinished` false), or a click or drag ended there (`isFinished` true).
    let onChange: (_ value: Double, _ isFinished: Bool) -> Void
    /// ← / → while it has focus, and VoiceOver's increment and decrement (+1 or −1); the slider's own step if `nil`.
    var onStep: ((Double) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Slider {
        let slider = Slider()
        slider.controlSize = controlSize
        slider.isContinuous = true
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.moved(_:))
        slider.coordinator = context.coordinator
        slider.setAccessibilityElement(false) // SwiftUI's representation is the element (``accessible()``)
        context.coordinator.height = slider.intrinsicContentSize.height
        update(slider, context: context)
        return slider
    }

    func updateNSView(_ slider: Slider, context: Context) {
        update(slider, context: context)
    }

    private func update(_ slider: Slider, context: Context) {
        context.coordinator.onChange = onChange
        slider.onStep = onStep
        if slider.minValue != range.lowerBound { slider.minValue = range.lowerBound }
        if slider.maxValue != range.upperBound { slider.maxValue = range.upperBound }
        // Not while the user holds it: the drag owns the value until it ends.
        if !context.coordinator.isTracking, slider.doubleValue != value { slider.doubleValue = value }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Slider, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 100, height: context.coordinator.height) // any width, its own height
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: ((Double, Bool) -> Void)?
        var height: CGFloat = 0
        /// A click or drag is in progress (``Slider/mouseDown(with:)``).
        fileprivate(set) var isTracking = false

        /// A move during a click or drag, or a change from the keyboard (finished at once).
        @objc func moved(_ slider: NSSlider) {
            onChange?(slider.doubleValue, !isTracking)
        }

        /// The click or drag ended: its value is the one to act on.
        fileprivate func trackingEnded(at value: Double) {
            isTracking = false
            onChange?(value, true)
        }
    }

    /// An `NSSlider` whose ← / → go to `onStep`, and whose click or drag ends when its tracking loop does (whether or
    /// not the slider sends an action for the mouse-up).
    final class Slider: NSSlider {
        var onStep: ((Double) -> Void)?
        fileprivate weak var coordinator: Coordinator?

        override func mouseDown(with event: NSEvent) {
            coordinator?.isTracking = true
            super.mouseDown(with: event) // tracks until the mouse is released
            coordinator?.trackingEnded(at: doubleValue)
        }

        override func keyDown(with event: NSEvent) {
            guard let onStep, let key = event.specialKey, key == .leftArrow || key == .rightArrow else { return super.keyDown(with: event) }
            onStep(key == .rightArrow ? 1 : -1)
        }
    }

    /// With SwiftUI's accessibility: one slider element named `label`, read as `spokenValue`, stepped by `onStep`, where
    /// the pointer is (VoiceOver and the UI tests see it as they saw SwiftUI's slider).
    func accessible() -> some View {
        accessibilityRepresentation {
            SwiftUI.Slider(value: Binding(get: { value }, set: { onChange($0, true) }), in: range) { Text(label) }
                .accessibilityValue(spokenValue.map { Text($0) } ?? Text(value, format: .percent.precision(.fractionLength(0))))
                .accessibilityAdjustableAction { direction in
                    let sign: Double = direction == .increment ? 1 : -1
                    if let onStep { return onStep(sign) }
                    let step = (range.upperBound - range.lowerBound) / 10
                    onChange(min(max(value + sign * step, range.lowerBound), range.upperBound), true)
                }
        }
        .accessibilityIdentifier(identifier)
    }
}
