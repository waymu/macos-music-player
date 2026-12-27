import AppKit
import PlayerCore

/// Pointer, cursor, context-menu and the first keys of the waveform lane (docs/design/loop-waveform-editor.md §4.2,
/// §4.7, §5.2). The lane translates events into lane-space x positions; ``LoopWaveformController`` applies the rules.
extension WaveformLaneView {
    /// `x` of a window point in the lane's time area (the viewport's coordinates).
    func laneX(_ event: NSEvent) -> Double {
        Double(convert(event.locationInWindow, from: nil).x - Self.timeInset)
    }

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    /// A click in an inactive window only activates it; it doesn't seek (§7.4).
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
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

    // MARK: Trackpad and wheel (§4.1)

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
        // Trackpad: the axis is decided at .began and holds for the whole gesture, momentum included. A vertical
        // gesture goes to the next responder (the list below) untouched. A gesture first seen at .changed is a pan.
        // The axis is decided when the fingers start (.began) and kept through the momentum that follows them, so a
        // vertical flick's momentum never pans; a gesture first seen mid-way (.changed, or momentum) decides then.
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

    /// ⌘-scroll zooms around the pointer: exp(Δ × 0.01) per precise point, ×1.25 per wheel notch; pushing the fingers
    /// or the wheel away from you zooms in, whatever the scroll direction setting.
    private func commandScroll(_ event: NSEvent) {
        var delta = Double(event.scrollingDeltaY)
        if event.isDirectionInvertedFromDevice { delta = -delta }
        guard delta != 0 else { return }
        let factor = event.hasPreciseScrollingDeltas ? exp(delta * 0.01) : pow(1.25, delta > 0 ? 1 : -1)
        controller.zoom(by: factor, around: laneX(event))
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
        hoverChanged?(controller.time(atLaneX: laneX(event)))
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        hoverChanged?(nil)
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(for: event)
    }

    /// Resize cursors over edges, a hand over the selected loop's body (closed while moving it), else the arrow (§4.2).
    func updateCursor(for event: NSEvent) {
        guard controller.content.isInteractive else {
            NSCursor.arrow.set()
            return
        }
        let target: WaveformGesture.Target
        if let gesture = controller.gesture, gesture.isDragging {
            target = gesture.drawsNewDraft(selected: controller.content.selection) ? .empty : gesture.target
        } else {
            target = WaveformGesture(x: laneX(event), time: 0, viewport: controller.viewport, sections: controller.playableSections,
                                     selected: controller.content.selection, draft: controller.draft).target
        }
        let isDragging = controller.gesture?.isDragging == true
        let cursor: NSCursor = switch target {
        case .loop(let hit) where hit.part != .body: .columnResize
        case .draft(.start), .draft(.end): .columnResize
        case .loop(let hit) where hit.sectionID == controller.content.selection: isDragging ? .closedHand : .openHand
        case .draft(.body): isDragging ? .closedHand : .openHand
        default: .arrow
        }
        cursor.set()
    }

    // MARK: Keys (§5.2): handled here only, never as menu key equivalents

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // ⌘ / ⌃ chords are menu shortcuts (zoom, Next Loop, …): not ours.
        guard flags.isDisjoint(with: [.command, .control]), let key = Self.key(for: event) else {
            super.keyDown(with: event)
            return
        }
        let size: WaveformKeys.Size = flags.contains(.option) ? .fine : flags.contains(.shift) ? .coarse : .normal
        let action = WaveformKeys.action(for: key, size: size, state: controller.keyState,
                                         hasNext: controller.hasNeighbour(forward: true), hasPrevious: controller.hasNeighbour(forward: false))
        if !controller.perform(action, undoManager: window?.undoManager) {
            if key == .escape {
                nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: nil)
            } else {
                super.keyDown(with: event) // Tab past the last loop: focus moves on
            }
        }
    }

    private static func key(for event: NSEvent) -> WaveformKeys.Key? {
        switch event.keyCode {
        case 48: return event.modifierFlags.contains(.shift) ? .backTab : .tab
        case 51, 117: return .delete // ⌫, ⌦
        case 123: return .left
        case 124: return .right
        case 36, 76: return .enter // Return, keypad Enter
        case 53: return .escape
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": return .a
        case "b": return .b
        case "f": return .f
        default: return nil
        }
    }

    /// ⌘= zooms in like ⌘+ (US layout: + needs ⇧), whichever the menu's equivalent matches (§5.1).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, event.charactersIgnoringModifiers == "=", controller.canZoomIn else {
            return super.performKeyEquivalent(with: event)
        }
        let now = CACurrentMediaTime()
        controller.zoomStep(in: true, playhead: controller.playheadTime(at: now), at: now)
        return true
    }

    /// Esc sent by the responder chain (e.g. from a menu): back out one step, then pass on (§5.2).
    override func cancelOperation(_ sender: Any?) {
        if controller.escape() { return }
        nextResponder?.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender)
    }

    override func becomeFirstResponder() -> Bool {
        focusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged?(false)
        return true
    }

    // MARK: Context menus (§4.7)

    override func menu(for event: NSEvent) -> NSMenu? {
        guard controller.content.isInteractive, controller.viewport.duration > 0 else { return nil }
        let x = laneX(event)
        let time = controller.time(atLaneX: x)
        let target = WaveformGesture(x: x, time: time, viewport: controller.viewport, sections: controller.playableSections,
                                     selected: controller.content.selection, draft: controller.draft).target
        let undo = window?.undoManager
        switch target {
        case .loop(let hit):
            if let trackID = controller.content.trackID { LoopsSession.shared.select(hit.sectionID, in: trackID) }
            controller.draft = nil
            return WaveformMenus.loopMenu(for: hit.sectionID, controller: controller, undoManager: undo)
        case .draft:
            return WaveformMenus.draftMenu(controller: controller, undoManager: undo)
        case .empty:
            return WaveformMenus.laneMenu(at: time, controller: controller, undoManager: undo)
        }
    }
}
