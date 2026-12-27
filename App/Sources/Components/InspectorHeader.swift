import SwiftUI

/// The header of an inspector tab (docs/design/ui-polish.md #5, #34): the title, with the tab's buttons on the right
/// centred on the title line, and a secondary line under the title. Queue and Lyrics share it, so the tabs line up.
struct InspectorHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    /// Accessibility identifier of the title text (UI tests read the queue's name).
    var titleIdentifier: String?
    /// Accessibility identifier of the subtitle text (UI tests read the queue's summary).
    var subtitleIdentifier: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Metrics.inspectorButtonSpacing) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .modifier(OptionalIdentifier(identifier: titleIdentifier))
                Spacer(minLength: 4)
                trailing
            }
            .frame(minHeight: Metrics.inspectorHitSize)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .modifier(OptionalIdentifier(identifier: subtitleIdentifier))
        }
        .padding(.horizontal, Metrics.inspectorPadding)
        .padding(.vertical, 8)
    }
}

/// A symbol for an inspector header button, in the shared hit frame.
struct InspectorIcon: View {
    let systemName: String
    var isHighlighted = false

    var body: some View {
        Image(systemName: systemName)
            .foregroundStyle(isHighlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: Metrics.inspectorHitSize, height: Metrics.inspectorHitSize)
    }
}

private struct OptionalIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier { content.accessibilityIdentifier(identifier) } else { content }
    }
}
