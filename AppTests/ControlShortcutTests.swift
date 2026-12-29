import AppKit
import Testing
@testable import ABLoopPlayer

/// The Controls shortcuts the key monitor runs before the menus: the same keys as their menu items (§4; tests map
/// row 14). A key press that's none of them goes on to the menus as before.
@Suite("Control shortcuts")
@MainActor
struct ControlShortcutTests {
    private func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags, keyCode: UInt16 = 0) -> ControlShortcut? {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: keyCode)
        return event.flatMap(ControlShortcut.init)
    }

    /// The key a menu item answers to on this Mac's keyboard layout (SwiftUI moves punctuation shortcuts: on a JIS
    /// keyboard Faster's ⌘= is on the ; key), or `standard` without a menu bar.
    private func menuKey(_ title: String, standard: String) -> String {
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.title == title { return item }
                if let found = item.submenu.flatMap(find) { return found }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(find).map(\.keyEquivalent).flatMap { $0.isEmpty ? nil : $0 } ?? standard
    }

    private let right = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
    private let left = String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))

    @Test func theMenusKeys() {
        // Arrow keys also carry the numeric-pad and function flags.
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        #expect(press(right, arrow.union(.command)) == .nextFile)
        #expect(press(left, arrow.union(.command)) == .previousFile)
        #expect(press(right, arrow.union([.command, .option])) == .forward5Seconds)
        #expect(press(left, arrow.union([.command, .option])) == .back5Seconds)
        #expect(press(right, arrow.union([.command, .shift])) == .nextLoop)
        #expect(press(left, arrow.union([.command, .shift])) == .previousLoop)
        #expect(press("l", [.command, .control]) == .loopsOnOff)
        #expect(press(menuKey("Start Loop Here", standard: "["), [.command, .option]) == .startLoopHere)
        #expect(press(menuKey("End Loop Here", standard: "]"), [.command, .option]) == .endLoopHere)
        #expect(press(menuKey("Slower", standard: "-"), .command) == .slower)
        #expect(press(menuKey("Faster", standard: "="), .command) == .faster)
        #expect(press("0", .command) == .normalSpeed)
        #expect(press("\u{7F}", [], keyCode: 51) == .deleteLoop, "⌫ (its key equivalent is U+0008, the key types U+007F)")
    }

    /// A plain Return or Enter on the track list plays the row without AppKit's menu search first (§8); Return in a field,
    /// on a button or with a modifier goes the usual way (fields commit, default buttons press).
    @Test func returnOnTheTrackListSkipsTheMenuSearch() throws {
        func key(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                          context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                                          keyCode: keyCode))
        }
        let table = TrackTable.Table()
        #expect(AppDelegate.playsRowAtOnce(try key(36), firstResponder: table), "Return on the list")
        #expect(AppDelegate.playsRowAtOnce(try key(76), firstResponder: table), "Enter on the list")
        #expect(!AppDelegate.playsRowAtOnce(try key(36), firstResponder: NSTextView()), "a field's editor commits as before")
        #expect(!AppDelegate.playsRowAtOnce(try key(36), firstResponder: NSButton()), "a focused button")
        #expect(!AppDelegate.playsRowAtOnce(try key(36), firstResponder: NSTableView()), "another list (the sidebar, the loop lines)")
        #expect(!AppDelegate.playsRowAtOnce(try key(36, .command), firstResponder: table), "with a modifier")
        #expect(!AppDelegate.playsRowAtOnce(try key(49), firstResponder: table), "not Return")
    }

    @Test func otherKeysGoOnToTheMenus() {
        #expect(press(right, [.numericPad, .function]) == nil, "an arrow alone (the list, a text field)")
        #expect(press(right, [.command, .control, .numericPad, .function]) == nil)
        #expect(press("l", .command) == nil)
        #expect(press("o", .command) == nil, "Add Folder… stays a menu shortcut")
        #expect(press("\u{7F}", .command, keyCode: 51) == nil, "⌘⌫ isn't Delete Loop")
        #expect(press("0", [.command, .option]) == nil)
    }
}
