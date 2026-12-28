import AppKit
import Observation

extension NSResponder {
    /// Observation for the window's AppKit parts: `apply` gets `value` now and each time it changes, while this lives.
    func follow<Value>(_ value: @escaping @Sendable @MainActor () -> Value, apply: @escaping @Sendable @MainActor (Value) -> Void) {
        apply(withObservationTracking(value) {
            Task { @MainActor [weak self] in self?.follow(value, apply: apply) }
        })
    }
}
