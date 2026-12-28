import AppKit
import SwiftUI

/// The `[−] value [+]` stepper of the practice bar (v2-simple.md §1.3).
///
/// − / + repeat while held; ⌥-click (and ⇧↑/↓ while typing) take the large step. A click on the value types a new
/// one: ↑/↓ act like − / +, Return or leaving commits, Esc reverts. The text field exists only while typing, so showing
/// another file's loops creates no AppKit views (the 16 ms stall budget, §8). A typed value commits to what it was
/// typed for, also when the line shows another loop by then (its `field` changes, which ends the typing).
struct LoopStepperField<Field: Hashable>: View {
    /// Spoken name, e.g. "Loop 1, plays".
    let title: String
    /// The current value as shown (e.g. "3", "1 s").
    let text: String
    /// One width for every stepper, so the − and + buttons line up in a column.
    var fieldWidth: CGFloat = 64
    var canDecrement = true
    var canIncrement = true
    var isFieldEnabled = true
    let identifier: String
    let focus: FocusState<Field?>.Binding
    /// What's edited (a loop, or a file's pause between loops).
    let field: Field
    /// Called with `large: true` for ⌥-click / ⇧-arrow.
    let decrement: (_ large: Bool) -> Void
    let increment: (_ large: Bool) -> Void
    /// Applies a typed value; `false` rejects it (a beep, and the value shows again).
    let commit: (String) -> Bool

    @State private var typing: Typing?

    /// While typing: what was typed (`nil` while it's the value, which shows meanwhile), and the commit of what was
    /// shown when typing began.
    private struct Typing {
        var draft: String?
        let commit: (String) -> Bool
    }

    var body: some View {
        HStack(spacing: 3) {
            Button { decrement(Self.isOptionDown) } label: { Image(systemName: "minus") }
                .buttonStyle(LoopNudgeButtonStyle())
                .buttonRepeatBehavior(.enabled)
                .disabled(!canDecrement)
                .accessibilityLabel(String(localized: "Decrease \(title)", comment: "Stepper − button"))
                .accessibilityIdentifier("\(identifier).less")
            Group {
                if typing != nil {
                    textField
                } else {
                    Button(text) { typing = Typing(commit: commit) }
                        .buttonStyle(LoopValueButtonStyle())
                        .pointerStyle(.horizontalText)
                }
            }
            .monospacedDigit()
            .frame(width: fieldWidth)
            .disabled(!isFieldEnabled)
            .accessibilityLabel(title)
            .accessibilityValue(text)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: if canIncrement { increment(false) }
                case .decrement: if canDecrement { decrement(false) }
                @unknown default: break
                }
            }
            .accessibilityIdentifier(identifier)
            Button { increment(Self.isOptionDown) } label: { Image(systemName: "plus") }
                .buttonStyle(LoopNudgeButtonStyle())
                .buttonRepeatBehavior(.enabled)
                .disabled(!canIncrement)
                .accessibilityLabel(String(localized: "Increase \(title)", comment: "Stepper + button"))
                .accessibilityIdentifier("\(identifier).more")
        }
        .onChange(of: focus.wrappedValue == field) { _, isFocused in
            if !isFocused { endTyping() }
        }
        .onDisappear(perform: endTyping)
    }

    private var textField: some View {
        TextField(title, text: Binding(get: { typing?.draft ?? text }, set: { typing?.draft = $0 == text ? nil : $0 }))
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
        .multilineTextAlignment(.center)
        .focused(focus, equals: field)
        .onAppear { Task { focus.wrappedValue = field } } // once it's in the window: right away, it sometimes isn't taken
        .onSubmit(commitDraft)
        .onExitCommand { typing?.draft = nil }
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            commitDraft()
            let large = press.modifiers.contains(.shift)
            if press.key == .upArrow {
                if canIncrement { increment(large) }
            } else if canDecrement {
                decrement(large)
            }
            return .handled
        }
    }

    private static var isOptionDown: Bool {
        NSEvent.modifierFlags.contains(.option)
    }

    private func commitDraft() {
        guard let draft = typing?.draft, let commit = typing?.commit else { return }
        typing?.draft = nil
        if !commit(draft) { NSSound.beep() }
    }

    private func endTyping() {
        commitDraft()
        typing = nil
    }
}

/// A stepper's value while it isn't being typed: drawn like the text field a click turns it into.
private struct LoopValueButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 22)
            .background(.background, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}
