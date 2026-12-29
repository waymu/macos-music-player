import AppKit
import PlayerCore

/// Pointer, cursor, context-menu and the first keys of the waveform lane (docs/design/v2-simple.md §2.2, §4).
/// The lane translates events into lane-space x positions; ``LoopWaveformController`` applies the rules.
extension WaveformLaneView {
    /// `x` of a window point in the lane's time area (the viewport's coordinates).
    func laneX(_ event: NSEvent) -> Double {
        Double(convert(event.locationInWindow, from: nil).x - Self.timeInset)
    }

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    /// A click in an inactive window only activates it; it doesn't seek.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    // The focus ring is the strip's (``FocusRingView``): AppKit's own costs a frame's budget to draw on a view this big.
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

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount >= 2 {
            controller.doubleClick(atLaneX: laneX(event))
            return
        }
        controller.press(atLaneX: laneX(event))
        updateCursor(for: event)
    }

    override func mouseDragged(with event: NSEvent) {
        controller.drag(toLaneX: laneX(event))
        updateCursor(for: event)
    }

    override func mouseUp(with event: NSEvent) {
        controller.release(undoManager: window?.undoManager)
        updateCursor(for: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        controller.cancelGesture()
        super.rightMouseDown(with: event)
    }

    // MARK: Trackpad and wheel

    /// Pinch: zoom by 1 + magnification, the time under the pointer staying under it.
    override func magnify(with event: NSEvent) {
        controller.zoom(by: 1 + Double(event.magnification), around: laneX(event))
    }

    /// Smart zoom (two-finger double-tap, Magic Mouse double-tap): fit ↔ the previous zoom.
    override func smartMagnify(with event: NSEvent) {
        controller.smartZoom(around: laneX(event), at: CACurrentMediaTime())
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            commandScroll(event)
            return
        }
        guard event.hasPreciseScrollingDeltas else {
            // A mouse wheel: vertical or ⇧ (horizontal) notches pan 10% of the visible width each; no rubber band.
            let notches = event.scrollingDeltaX != 0 ? event.scrollingDeltaX : event.scrollingDeltaY
            controller.pan(by: -Double(notches) * 0.1 * controller.viewport.width, elastic: false)
            return
        }
        // Trackpad: the axis is decided when the fingers start (.began) and kept through the momentum that follows
        // them, so a vertical flick's momentum never pans; a gesture first seen mid-way (.changed, or momentum) decides
        // then. A vertical gesture goes to the next responder (the list below) untouched.
        if event.phase == .mayBegin { return }
        if event.phase == .began || (scrollAxis == nil && (event.phase == .changed || event.momentumPhase == .began)) {
            scrollAxis = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) ? .vertical : .horizontal
        }
        let momentumEnded = event.momentumPhase == .ended || event.momentumPhase == .cancelled
        if scrollAxis == .vertical {
            nextResponder?.scrollWheel(with: event)
            if momentumEnded { scrollAxis = nil }
            return
        }
        if event.scrollingDeltaX != 0 {
            controller.pan(by: -Double(event.scrollingDeltaX), elastic: true)
        }
        // The rubber band springs back when the fingers lift (.cancelled counts as .ended), and again if momentum
        // stretched it further.
        if event.phase == .ended || event.phase == .cancelled || momentumEnded {
            controller.endPan(at: CACurrentMediaTime())
        }
        if momentumEnded { scrollAxis = nil }
    }

    /// ⌘-scroll zooms around the pointer.
    private func commandScroll(_ event: NSEvent) {
        guard let factor = Self.zoomFactor(ofCommandScroll: event) else { return }
        controller.zoom(by: factor, around: laneX(event))
    }

    /// A ⌘-scroll's zoom (the lane's and the minimap's): exp(Δ × 0.01) per precise point, ×1.25 per wheel notch;
    /// pushing the fingers or the wheel away from you zooms in, whatever the scroll direction setting. `nil` if it
    /// didn't move.
    static func zoomFactor(ofCommandScroll event: NSEvent) -> Double? {
        var delta = Double(event.scrollingDeltaY)
        if event.isDirectionInvertedFromDevice { delta = -delta }
        guard delta != 0 else { return nil }
        return event.hasPreciseScrollingDeltas ? exp(delta * 0.01) : pow(1.25, delta > 0 ? 1 : -1)
    }

    // MARK: Cursor and hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(for: event)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(for: event)
    }

    /// Resize cursors over edges, a hand over the selected loop's body (closed while moving it), else the arrow.
    func updateCursor(for event: NSEvent) {
        guard controller.content.isInteractive else {
            NSCursor.arrow.set()
            return
        }
        let target: WaveformGesture.Target
        if let gesture = controller.gesture, gesture.isDragging {
            target = gesture.makesNewLoop(selected: controller.content.selection) ? .empty : gesture.target
        } else {
            target = WaveformGesture(x: laneX(event), time: 0, viewport: controller.viewport, sections: controller.playableSections,
                                     selected: controller.content.selection).target
        }
        let isDragging = controller.gesture?.isDragging == true
        let cursor: NSCursor = switch target {
        case .loop(let hit) where hit.part != .body: .columnResize
        case .loop(let hit) where hit.sectionID == controller.content.selection: isDragging ? .closedHand : .openHand
        default: .arrow
        }
        cursor.set()
    }

    // MARK: Keys (v2-simple.md §4): ←/→ move the playhead 1 s, ⌫ deletes the selected loop, Esc deselects

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // ⌘ / ⌥ / ⌃ chords are menu shortcuts (Back 5 Seconds, Next Loop, …): not ours.
        guard flags.isDisjoint(with: [.command, .option, .control]) else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: controller.seekByKey(-1)
        case 124: controller.seekByKey(1)
        case 51, 117: if !controller.deleteSelectedLoop(undoManager: window?.undoManager) { NSSound.beep() } // ⌫, ⌦
        case 53: cancelOperation(nil)
        default: super.keyDown(with: event) // Tab moves on to the next bar control
        }
    }

    /// Esc sent by the responder chain (e.g. from a menu): back out one step, then pass on.
    override func cancelOperation(_ sender: Any?) {
        if controller.escape() { return }
        nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
    }

    // MARK: Context menu: Turn Off / On and Delete for a loop (v2-simple.md §2.2)

    override func menu(for event: NSEvent) -> NSMenu? {
        guard controller.content.isInteractive, let trackID = controller.content.trackID,
              let hit = controller.viewport.hitTest(x: laneX(event), sections: controller.playableSections,
                                                    selected: controller.content.selection, edgeTolerance: WaveformGesture.edgeTolerance)
        else { return nil }
        controller.loops.select(hit.sectionID, in: trackID)
        return WaveformMenus.loopMenu(for: hit.sectionID, controller: controller, undoManager: window?.undoManager)
    }
}
