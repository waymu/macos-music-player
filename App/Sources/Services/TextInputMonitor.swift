import AppKit
import Observation

/// Tracks whether the user is typing in a text field, so single-key and caret-moving shortcuts
/// (Space, ⌘←/⌘→, ⌫) can be disabled and reach the field instead of triggering playback commands.
@MainActor
@Observable
final class TextInputMonitor {
    private(set) var isEditingText = false

    @ObservationIgnored private var appObservation: NSKeyValueObservation?
    @ObservationIgnored private var windowObservation: NSKeyValueObservation?

    func start() {
        guard appObservation == nil else { return }
        appObservation = NSApp.observe(\.keyWindow, options: [.initial, .new]) { [weak self] app, _ in
            MainActor.assumeIsolated { self?.watch(app.keyWindow) }
        }
    }

    private func watch(_ window: NSWindow?) {
        windowObservation = window?.observe(\.firstResponder, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.isEditingText = window.firstResponder is NSText }
        }
        if window == nil { isEditingText = false }
    }
}
