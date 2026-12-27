import AppKit
import PlayerCore

/// The waveform's context menus (docs/design/loop-waveform-editor.md §4.7). Titles match the loop list's menu and the
/// glossary; Plays and Pause go through ``LoopActions/update(_:in:duration:action:coalescingKey:_:)`` like the editor, so
/// they learn defaults the same way.
enum WaveformMenus {
    /// Plays choices (current value checked, and added when it isn't one of them).
    static let playsChoices: [Int?] = [1, 2, 3, 4, 5, 10, nil]
    /// Pause-between-plays choices, in seconds.
    static let pauseChoices: [TimeInterval] = [0, 1, 2, 3, 5]

    static func loopMenu(for id: LoopSection.ID, controller: LoopWaveformController, undoManager: UndoManager?) -> NSMenu? {
        guard let trackID = controller.content.trackID, let section = controller.playableSections.first(where: { $0.id == id }) else { return nil }
        let duration = controller.viewport.duration
        let actions = controller.actions(undoManager)
        let menu = NSMenu()
        menu.addItem(item(String(localized: "Play Loop", comment: "Waveform loop menu")) { actions.play(id) })

        let plays = NSMenu()
        var playsValues = playsChoices
        if !playsValues.contains(section.repeatCount) { playsValues.append(section.repeatCount) }
        for count in playsValues {
            let item = item(LoopText.plays(count)) {
                actions.update(id, in: trackID, duration: duration, action: .changePlays) { $0.repeatCount = count }
            }
            item.state = count == section.repeatCount ? .on : .off
            plays.addItem(item)
        }
        menu.addItem(submenu(String(localized: "Plays", comment: "Waveform loop menu: play count submenu"), plays))

        let pauses = NSMenu()
        var pauseValues = pauseChoices
        if !pauseValues.contains(section.pauseBetweenRepeats) { pauseValues.append(section.pauseBetweenRepeats) }
        for seconds in pauseValues {
            let title = seconds == 0 ? String(localized: "No Pause", comment: "Waveform loop menu: no pause between plays") : LoopText.pause(seconds)
            let item = item(title) {
                actions.update(id, in: trackID, duration: duration, action: .changePause) { $0.pauseBetweenRepeats = seconds }
            }
            item.state = seconds == section.pauseBetweenRepeats ? .on : .off
            pauses.addItem(item)
        }
        menu.addItem(submenu(String(localized: "Pause Between Plays", comment: "Waveform loop menu: pause submenu"), pauses))

        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Zoom to Loop", comment: "Waveform loop menu")) {
            controller.zoom(toShow: section.start...section.end)
        })
        menu.addItem(item(String(localized: "Rename", comment: "Waveform loop menu")) {
            LoopsSession.shared.select(id, in: trackID)
            LoopsSession.shared.focusRequest = .init(field: .name(id), surface: controller.surface)
        })
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "Delete Loop", comment: "Waveform loop menu")) { actions.delete(id) })
        return menu
    }

    static func draftMenu(controller: LoopWaveformController, undoManager: UndoManager?) -> NSMenu {
        let menu = NSMenu()
        let add = item(String(localized: "Add Loop", comment: "Waveform selection menu")) { controller.addDraft(undoManager: undoManager) }
        add.isEnabled = controller.canAddDraft
        menu.autoenablesItems = false
        menu.addItem(add)
        menu.addItem(item(String(localized: "Clear Selection", comment: "Waveform selection menu")) { controller.clearDraft() })
        menu.addItem(.separator())
        if let draft = controller.draft {
            menu.addItem(item(String(localized: "Zoom to Selection", comment: "Waveform selection menu")) { controller.zoom(toShow: draft) })
        }
        return menu
    }

    static func laneMenu(at time: TimeInterval, controller: LoopWaveformController, undoManager: UndoManager?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let add = item(String(localized: "Add Loop Here", comment: "Waveform menu: a 10-second loop from the click")) {
            controller.addLoop(at: time, undoManager: undoManager)
        }
        add.isEnabled = controller.viewport.duration >= 1
        menu.addItem(add)
        menu.addItem(.separator())
        let zoomIn = item(String(localized: "Zoom In", comment: "Waveform menu")) { controller.zoomStep(in: true, around: time) }
        zoomIn.isEnabled = controller.canZoomIn
        let zoomOut = item(String(localized: "Zoom Out", comment: "Waveform menu")) { controller.zoomStep(in: false, around: time) }
        zoomOut.isEnabled = controller.canZoomOut
        let fit = item(String(localized: "Zoom to Fit", comment: "Waveform menu")) { controller.zoomToFit() }
        fit.isEnabled = !controller.isFitted
        for item in [zoomIn, zoomOut, fit] { menu.addItem(item) }
        return menu
    }

    private static func submenu(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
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
