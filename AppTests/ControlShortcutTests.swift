import AppKit
import Testing
@testable import SimpleMusicPlayer

/// The Controls shortcuts the key monitor runs before the menus: the same keys as their menu items (§4; tests map
/// row 14). A key press that's none of them goes on to the menus as before.
@Suite("Control shortcuts")
@MainActor
struct ControlShortcutTests {
    private func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags) -> ControlShortcut? {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: 0)
        return event.flatMap(ControlShortcut.init)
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
    }

    @Test func otherKeysGoOnToTheMenus() {
        #expect(press(right, [.numericPad, .function]) == nil, "an arrow alone (the list, a text field)")
        #expect(press(right, [.command, .control, .numericPad, .function]) == nil)
        #expect(press("l", .command) == nil)
        #expect(press("[", [.command, .option]) == nil, "Start Loop Here stays a menu shortcut")
    }
}
