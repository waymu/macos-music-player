import AppKit
import SwiftUI

/// What a ``LoopStepperField`` reports after the user typed a value.
enum LoopFieldCommit {
    case accepted
    /// The value was rejected: the field reverts with a beep and shows `message` (if any) for 3 s.
    case rejected(message: String?)
}

/// The custom `[−] field [+]` stepper of the loop editor and footer (spec §5.3).
///
/// − / + repeat while held; ⌥-click (and ⇧↑/↓ in the field) take the large step. ↑/↓ in the field act
/// like − / +. Return or leaving the field commits; Esc reverts. A field with a pending edit commits when
/// it goes away (e.g. on a song change), through `commit`, which targets the song it was created for.
struct LoopStepperField<Field: Hashable>: View {
    /// Spoken name, e.g. "Start".
    let title: String
    /// The current value as shown (e.g. "0:42.3", "3", "1 sec").
    let text: String
    /// One width for every stepper, so the − and + buttons line up in a column (docs/design/ui-polish.md #36).
    var fieldWidth: CGFloat = 64
    var canDecrement = true
    var canIncrement = true
    var isFieldEnabled = true
    let identifier: String
    let focus: FocusState<Field?>.Binding
    let field: Field
    /// Called with `large: true` for ⌥-click / ⇧-arrow.
    let decrement: (_ large: Bool) -> Void
    let increment: (_ large: Bool) -> Void
    let commit: (String) -> LoopFieldCommit

    @State private var draft = ""
    @State private var isDirty = false
    @State private var error: String?
    @State private var errorTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Button { decrement(Self.isOptionDown) } label: { Image(systemName: "minus") }
                    .buttonStyle(LoopNudgeButtonStyle())
                    .buttonRepeatBehavior(.enabled)
                    .disabled(!canDecrement)
                    .accessibilityLabel(String(localized: "Decrease \(title)", comment: "Stepper − button"))
                    .accessibilityIdentifier("\(identifier).decrement")
                TextField(title, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .frame(width: fieldWidth)
                    .disabled(!isFieldEnabled)
                    .focused(focus, equals: field)
                    .onSubmit(commitDraft)
                    .onExitCommand(perform: revert)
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
                    .onChange(of: draft) { _, _ in
                        if focus.wrappedValue == field, draft != text { isDirty = true }
                    }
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
                    .accessibilityIdentifier("\(identifier).increment")
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { draft = text }
        .onChange(of: text) { _, newText in
            if !isDirty { draft = newText }
        }
        .onChange(of: focus.wrappedValue == field) { _, isFocused in
            if !isFocused { commitDraft() }
        }
        .onDisappear {
            if isDirty { commitDraft() }
            errorTask?.cancel()
        }
    }

    private static var isOptionDown: Bool {
        NSEvent.modifierFlags.contains(.option)
    }

    private func commitDraft() {
        guard isDirty else { return }
        isDirty = false
        switch commit(draft) {
        case .accepted:
            draft = text
        case .rejected(let message):
            NSSound.beep()
            draft = text
            show(message)
        }
    }

    private func revert() {
        isDirty = false
        draft = text
    }

    private func show(_ message: String?) {
        guard let message else { return }
        error = message
        errorTask?.cancel()
        errorTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            error = nil
        }
    }
}
