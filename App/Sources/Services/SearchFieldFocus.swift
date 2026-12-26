import AppKit

/// Focuses the toolbar search field that `.searchable(placement: .toolbar)` creates in the main window,
/// so ⌘F works in every library view without each view managing focus.
enum SearchFieldFocus {
    @MainActor
    static func focusToolbarSearch() {
        let window = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.main) == true && $0.isVisible }
            ?? NSApp.keyWindow
        guard let window else { return }
        window.makeKeyAndOrderFront(nil)
        if let item = window.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first {
            item.beginSearchInteraction()
        } else if let field = window.contentView?.firstDescendant(of: NSSearchField.self) {
            window.makeFirstResponder(field)
        }
    }
}

private extension NSView {
    func firstDescendant<T: NSView>(of type: T.Type) -> T? {
        for subview in subviews {
            if let match = subview as? T { return match }
            if let match = subview.firstDescendant(of: type) { return match }
        }
        return nil
    }
}
