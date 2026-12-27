import AppKit
import PlayerCore

/// The elements are `nonisolated` classes: NSAccessibilityElement's methods are nonisolated, and toolchains differ on
/// how a main-actor-by-default target treats subclasses of it. Each override hands plain values to the main-actor tree.
///
/// Runs `body` on the main actor and returns its result, Sendable or not. Accessibility asks on the main thread, but
/// `NSAccessibilityElement`'s methods are nonisolated, and `MainActor.assumeIsolated` only returns Sendable values.
nonisolated func onMain<T>(_ body: @MainActor () -> T) -> T {
    nonisolated(unsafe) var result: T?
    MainActor.assumeIsolated { result = body() }
    return result! // set by the closure above, which always runs
}

/// The playhead: a slider; increment and decrement seek ±1 s.
nonisolated final class WaveformPlayheadElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) goes with each song change while AppKit may still hold an element.
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?

    init(tree: WaveformAccessibility, parent: NSView) {
        self.tree = tree
        super.init()
        setAccessibilityRole(.slider)
        setAccessibilityLabel(String(localized: "Playhead", comment: "Accessibility label of the waveform's playhead"))
        setAccessibilityIdentifier("loops.waveform.playhead")
        setAccessibilityParent(parent)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityValue() -> Any? { let tree = tree; return onMain { tree?.playheadValue } }
    override func accessibilityFrame() -> NSRect { let tree = tree; return onMain { tree?.playheadFrame ?? .zero } }
    override func accessibilityPerformIncrement() -> Bool { let tree = tree; onMain { tree?.seekPlayhead(by: 1) }; return true }
    override func accessibilityPerformDecrement() -> Bool { let tree = tree; onMain { tree?.seekPlayhead(by: -1) }; return true }
}

/// A loop: a group whose label reads its row, whose value is its live state, with actions and start/end sliders.
nonisolated final class WaveformLoopElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) goes with each song change while AppKit may still hold an element.
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?
    private let loopID: LoopSection.ID
    /// Read by accessibility on the main thread only (the overrides are nonisolated).
    nonisolated(unsafe) private let edges: [WaveformEdgeElement]

    init(tree: WaveformAccessibility, loopID: LoopSection.ID, parent: NSView) {
        self.tree = tree
        self.loopID = loopID
        edges = [WaveformEdgeElement(tree: tree, loopID: loopID, edge: .start), WaveformEdgeElement(tree: tree, loopID: loopID, edge: .end)]
        super.init()
        setAccessibilityRole(.group)
        setAccessibilityParent(parent)
        for edge in edges { edge.setAccessibilityParent(self) }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityChildren() -> [Any]? { edges }
    override func accessibilityLabel() -> String? { let (tree, id) = (tree, loopID); return onMain { tree?.label(ofLoop: id) } }
    override func accessibilityValue() -> Any? { let (tree, id) = (tree, loopID); return onMain { tree?.value(ofLoop: id) } }
    override func accessibilityFrame() -> NSRect { let (tree, id) = (tree, loopID); return onMain { tree?.frame(ofLoop: id) ?? .zero } }
    override func isAccessibilitySelected() -> Bool { let (tree, id) = (tree, loopID); return onMain { tree?.isSelected(id) ?? false } }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let (tree, id) = (tree, loopID)
        return onMain { tree?.customActions(ofLoop: id) }
    }

    override func setAccessibilityFocused(_ focused: Bool) {
        super.setAccessibilityFocused(focused)
        let (tree, id) = (tree, loopID)
        if focused { onMain { tree?.reveal(id) } }
    }
}

/// A start or end edge (of a loop, or of the draft when `loopID` is `nil`): a slider; increment/decrement move it ±0.1 s.
nonisolated final class WaveformEdgeElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) goes with each song change while AppKit may still hold an element.
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?
    private let loopID: LoopSection.ID?
    private let edge: LoopHit.Part

    init(tree: WaveformAccessibility, loopID: LoopSection.ID?, edge: LoopHit.Part) {
        self.tree = tree
        self.loopID = loopID
        self.edge = edge
        super.init()
        setAccessibilityRole(.slider)
        setAccessibilityLabel(edge == .start ? String(localized: "Start", comment: "Accessibility label of a loop's start edge")
                                             : String(localized: "End", comment: "Accessibility label of a loop's end edge"))
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityValue() -> Any? { let (tree, id, edge) = (tree, loopID, edge); return onMain { tree?.value(ofEdge: edge, of: id) } }
    override func accessibilityFrame() -> NSRect { let (tree, id, edge) = (tree, loopID, edge); return onMain { tree?.frame(ofEdge: edge, of: id) ?? .zero } }
    override func accessibilityPerformIncrement() -> Bool { nudge(by: 0.1) }
    override func accessibilityPerformDecrement() -> Bool { nudge(by: -0.1) }

    /// The owner's identifier plus ".start" / ".end" (e.g. `loops.waveform.loop.0.end`).
    override func accessibilityIdentifier() -> String {
        let owner = (accessibilityParent() as? NSAccessibilityElement)?.accessibilityIdentifier() ?? "loops.waveform.selection"
        return "\(owner).\(edge == .start ? "start" : "end")"
    }

    nonisolated private func nudge(by delta: TimeInterval) -> Bool {
        let (tree, id, edge) = (tree, loopID, edge)
        onMain { tree?.nudge(edge, of: id, by: delta) }
        return true
    }
}

/// The draft ("Selection, 0:42.3 to 1:05.5"): a group with Add Loop and Clear Selection, and start/end sliders.
nonisolated final class WaveformSelectionElement: NSAccessibilityElement {
    /// Weak: the lane (and its tree) goes with each song change while AppKit may still hold an element.
    nonisolated(unsafe) private weak var tree: WaveformAccessibility?
    /// Read by accessibility on the main thread only (the overrides are nonisolated).
    nonisolated(unsafe) private let edges: [WaveformEdgeElement]

    init(tree: WaveformAccessibility, parent: NSView) {
        self.tree = tree
        edges = [WaveformEdgeElement(tree: tree, loopID: nil, edge: .start), WaveformEdgeElement(tree: tree, loopID: nil, edge: .end)]
        super.init()
        setAccessibilityRole(.group)
        setAccessibilityIdentifier("loops.waveform.selection")
        setAccessibilityParent(parent)
        for edge in edges { edge.setAccessibilityParent(self) }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityChildren() -> [Any]? { edges }
    override func accessibilityLabel() -> String? { let tree = tree; return onMain { tree?.selectionLabel } }
    override func accessibilityFrame() -> NSRect { let tree = tree; return onMain { tree?.frame(ofLoop: nil) ?? .zero } }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { let tree = tree; return onMain { tree?.selectionActions() } }
}
