import AppKit
import PlayerCore
import SwiftUI

extension View {
    /// Fixed-height rows for the AppKit table behind this SwiftUI `Table` (see ``FixedTableRowHeight``).
    ///
    /// SwiftUI's table coordinator writes its own `rowHeight` (from `defaultMinListRowHeight`) on every data update, so
    /// that value must be `height` too: otherwise rows switch between SwiftUI's height and ours, e.g. from 24 pt
    /// after the library loads to 32 pt after a header sort (user report, v1.0.0).
    func fixedRowHeight(_ height: CGFloat) -> some View {
        background(FixedTableRowHeight(height: height))
            .environment(\.defaultMinListRowHeight, height)
    }
}

/// Turns off AppKit's automatic row heights for the table it's attached to, and gives every row `height`.
///
/// SwiftUI's `Table` enables `usesAutomaticRowHeights`. That pass measures each inserted row (slow with thousands of
/// rows) and throws during large reorders: re-sorting 25 songs from a column header ended in
/// `NSTableRowData _doAutomaticRowHeightsForInsertedAndVisibleRows` enumerating an index range of negative length
/// ({23, -2}), which AppKit swallows in Release (leaving the table half-updated) and which crashes UI-test launches.
/// Every row of our song tables has the same height, so a fixed height loses nothing.
///
/// The probe sits behind the table and finds the table view by its frame, so a list next to the table isn't touched.
/// It re-applies on every update and layout in case the table view is replaced or reconfigured.
struct FixedTableRowHeight: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.height = height
        probe.apply()
    }

    final class Probe: NSView {
        var height: CGFloat = 24

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        override func layout() {
            super.layout()
            apply()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private weak var table: NSTableView?

        func apply() {
            if table?.window == nil { table = tableBehindSelf() }
            guard let table else { return }
            if table.usesAutomaticRowHeights { table.usesAutomaticRowHeights = false }
            if table.rowHeight != height { table.rowHeight = height }
        }

        /// The table view whose scroll view covers this probe (in window coordinates): the smallest scroll view that
        /// covers at least 90% of it, so a list beside the table isn't picked. The scroll view can be taller than the
        /// probe because it extends under the toolbar.
        private func tableBehindSelf() -> NSTableView? {
            guard let root = window?.contentView, bounds.width > 0, bounds.height > 0 else { return nil }
            let target = convert(bounds, to: nil)
            var best: (table: NSTableView, area: CGFloat)?
            func visit(_ view: NSView) {
                if let table = view as? NSTableView, let scroll = table.enclosingScrollView {
                    let frame = scroll.convert(scroll.bounds, to: nil)
                    let overlap = frame.intersection(target)
                    let area = frame.width * frame.height
                    if overlap.width * overlap.height >= 0.9 * target.width * target.height, area < (best?.area ?? .infinity) {
                        best = (table, area)
                    }
                }
                view.subviews.forEach(visit)
            }
            visit(root)
            if let table = best?.table {
                Log.ui.debug("Fixed row height \(self.height, privacy: .public) for a table of \(table.numberOfRows, privacy: .public) rows")
            }
            return best?.table
        }
    }
}
