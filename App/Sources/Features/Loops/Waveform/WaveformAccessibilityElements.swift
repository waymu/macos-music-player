import AppKit
import PlayerCore

/// The elements are `nonisolated` classes: NSAccessibilityElement's methods are nonisolated, and toolchains differ on
/// how a main-actor-by-default target treats subclasses of it. Each override hands plain values to the main-actor tree.
///
/// Runs `body` on the main actor and returns its result, Sendable or not. Accessibility asks on the main thread, but
/// `NSAccessibilityElement`'s methods are nonisolated, and `MainActor.assumeIsolated` only returns Sendable values.
nonisolated func onMain<T>(_ body: @MainActor () -> T) -> T {
    nonisolated(unsafe) var result: T? // written by the synchronous closure below on this thread, then read: no race
    MainActor.assumeIsolated { result = body() }
    return result! // set by the closure above, which always runs
}

/// The playhead: adjustable; increment and decrement move it 5 s (v2-simple.md §5).
nonisolated final class WaveformPlayheadElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) can go while AppKit still holds an element. Unsafe by hand: set once in `init`, then
    /// only read, on the main thread, where accessibility asks (each use goes through `onMain`).
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?

    init(tree: WaveformAccessibility, parent: NSView) {
        self.tree = tree
        super.init()
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "Playhead", comment: "Accessibility label of the waveform's playhead"))
        setAccessibilityIdentifier("bar.playhead")
        setAccessibilityParent(parent)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityValue() -> Any? { let tree = tree; return onMain { tree?.playheadValue } }
    override func accessibilityFrame() -> NSRect { let tree = tree; return onMain { tree?.playheadFrame ?? .zero } }
    override func accessibilityPerformIncrement() -> Bool { let tree = tree; onMain { tree?.seekPlayhead(by: 5) }; return true }
    override func accessibilityPerformDecrement() -> Bool { let tree = tree; onMain { tree?.seekPlayhead(by: -5) }; return true }
}

/// A loop on the waveform: "Loop 2, 0:31 to 0:35, plays 3 times, on", with the value "playing" while it plays; pressing
/// it selects it (v2-simple.md §5).
nonisolated final class WaveformLoopElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) can go while AppKit still holds an element. Unsafe by hand: set once in `init`, then
    /// only read, on the main thread, where accessibility asks (each use goes through `onMain`).
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?
    private let loopID: LoopSection.ID

    init(tree: WaveformAccessibility, loopID: LoopSection.ID, parent: NSView) {
        self.tree = tree
        self.loopID = loopID
        super.init()
        setAccessibilityRole(.button)
        setAccessibilityParent(parent)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityLabel() -> String? { let (tree, id) = (tree, loopID); return onMain { tree?.label(ofLoop: id) } }
    override func accessibilityValue() -> Any? { let (tree, id) = (tree, loopID); return onMain { tree?.value(ofLoop: id) } }
    override func accessibilityFrame() -> NSRect { let (tree, id) = (tree, loopID); return onMain { tree?.frame(ofLoop: id) ?? .zero } }
    override func isAccessibilitySelected() -> Bool { let (tree, id) = (tree, loopID); return onMain { tree?.isSelected(id) ?? false } }
    override func accessibilityPerformPress() -> Bool { let (tree, id) = (tree, loopID); onMain { tree?.select(id) }; return true }
}
