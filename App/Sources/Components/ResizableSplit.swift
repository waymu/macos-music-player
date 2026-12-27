import SwiftUI

/// Two panes side by side: `pane`, on `edge`, has the width the user drags the divider to (double-clicking it restores
/// the default), and `content` takes the rest. Used for the library's list + detail panes and for the inspector,
/// next to or inside a NavigationSplitView (docs/TEAM.md stability rule 2): no HSplitView, and no geometry is ever fed
/// back into a size or minimum size the split view sees. The chosen width is clamped to the measured width when drawn
/// (as AlbumsView's grid does), and the container reports a zero minimum width, so its size never depends on it.
struct ResizableSplit<Pane: View, Content: View>: View {
    /// The pane's width as the user chose it; the caller persists it (e.g. `@AppStorage`).
    @Binding var paneWidth: Double
    let defaultWidth: Double
    var edge: HorizontalEdge = .leading
    /// Hiding the pane keeps `content` in place (same identity), so its state survives a toggle.
    var isPaneShown = true
    var range: ClosedRange<Double> = 180...480
    /// Width the content keeps when the window is narrow (the pane gives way first, down to `range`'s minimum).
    var contentMinimum: Double = 300
    /// What the divider resizes, for VoiceOver ("List Width").
    var dividerLabel: String
    var dividerIdentifier: String
    @ViewBuilder var pane: Pane
    @ViewBuilder var content: Content

    /// The width while dragging; stored into `paneWidth` once, when the drag ends (not every frame).
    @State private var dragWidth: Double?
    @State private var dragStartWidth: Double?
    /// The container's width, measured (as AlbumsView's grid does): only the drawn pane width depends on it.
    @State private var available = 0.0

    var body: some View {
        let width = shown(dragWidth ?? paneWidth, available: available)
        HStack(spacing: 0) {
            if isPaneShown, edge == .leading {
                pane.frame(width: width).frame(maxHeight: .infinity)
                divider(width: width, available: available)
            }
            // Zero minimums: content that's wider than its share (a pushed page's table) must not push the pane out
            // of the window. (Not clipped: that took the toolbar's inset away from a split view inside.)
            content.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            if isPaneShown, edge == .trailing {
                divider(width: width, available: available)
                pane.frame(width: width).frame(maxHeight: .infinity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { available = $0 }
    }

    private func shown(_ width: Double, available: Double) -> Double {
        let upper = max(range.lowerBound, min(range.upperBound, available - contentMinimum))
        return min(max(width, range.lowerBound), upper)
    }

    private func divider(width: Double, available: Double) -> some View {
        Rectangle()
            .fill(.separator)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                // A 9 pt grab area centred on the 1 pt line; above the panes (zIndex) so both halves are reachable.
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = dragStartWidth ?? width
                                dragStartWidth = start
                                let delta = edge == .leading ? value.translation.width : -value.translation.width
                                dragWidth = shown(start + delta, available: available)
                            }
                            .onEnded { _ in
                                if let dragWidth { paneWidth = dragWidth }
                                dragWidth = nil
                                dragStartWidth = nil
                            }
                    )
                    .onTapGesture(count: 2) { paneWidth = defaultWidth }
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(dividerLabel)
            .accessibilityValue("\(Int(width.rounded())) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: paneWidth = shown(width + 20, available: available)
                case .decrement: paneWidth = shown(width - 20, available: available)
                @unknown default: break
                }
            }
            .accessibilityIdentifier(dividerIdentifier)
            .help("Drag to resize; double-click to restore the default width")
    }
}
