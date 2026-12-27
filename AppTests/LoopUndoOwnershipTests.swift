import Foundation
import Testing
@testable import SimpleMusicPlayer

/// With the Loops panel and the Edit Loops window open, the window edited last owns loop undo
/// (docs/design/loop-waveform-editor.md §7.6).
@Suite("Loop undo across windows")
struct LoopUndoOwnershipTests {
    @Test func editingInOneWindowClearsLoopStepsInTheOther() {
        let coordinator = LoopUndoCoordinator()
        let panel = UndoManager(), window = UndoManager()
        panel.groupsByEvent = false
        window.groupsByEvent = false
        coordinator.claim(panel)
        step(panel, coordinator)
        #expect(panel.canUndo)

        coordinator.claim(window)
        step(window, coordinator)
        #expect(!panel.canUndo, "the panel's old snapshot step is gone")
        #expect(window.canUndo)

        let other = NSObject() // steps of other features stay
        panel.beginUndoGrouping()
        panel.registerUndo(withTarget: other) { _ in }
        panel.endUndoGrouping()
        coordinator.claim(window)
        #expect(panel.canUndo)
    }

    private func step(_ manager: UndoManager, _ coordinator: LoopUndoCoordinator) {
        manager.beginUndoGrouping()
        manager.registerUndo(withTarget: coordinator) { _ in }
        manager.endUndoGrouping()
    }
}
