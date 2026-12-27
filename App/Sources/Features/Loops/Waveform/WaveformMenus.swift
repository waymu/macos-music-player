import AppKit
import PlayerCore

/// A loop's right-click menu on the waveform (v2-simple.md §2.2): Turn Off / Turn On and Delete, like its line.
enum WaveformMenus {
    static func loopMenu(for id: LoopSection.ID, controller: LoopWaveformController, undoManager: UndoManager?) -> NSMenu? {
        guard let trackID = controller.content.trackID, let section = controller.playableSections.first(where: { $0.id == id }) else { return nil }
        let actions = controller.actions(undoManager)
        let duration = controller.viewport.duration
        let menu = NSMenu()
        menu.addItem(item(section.isEnabled ? String(localized: "Turn Off") : String(localized: "Turn On")) {
            actions.setLoop(id, enabled: !section.isEnabled, in: trackID, duration: duration)
        })
        menu.addItem(item(String(localized: "Delete")) { controller.deleteSelectedLoop(undoManager: undoManager) })
        return menu
    }
}

/// The target of a menu item that runs a closure (menus run on the main thread). Not an `NSMenuItem` subclass: its
/// initializers' actor isolation differs between SDKs.
final class MenuAction: NSObject {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func run(_ sender: Any?) {
        handler()
    }
}

extension WaveformMenus {
    /// A menu item that runs `handler`; the item keeps its target alive (`target` is weak).
    static func item(_ title: String, handler: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.run(_:)), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}
