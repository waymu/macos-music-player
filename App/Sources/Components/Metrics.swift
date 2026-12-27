import CoreGraphics

/// Shared spacing and sizes (docs/design/ui-polish.md #8), on a 4-point grid, so rows and columns line up across
/// views. Themes move their literals here as they touch them.
enum Metrics {
    /// Margin around page content: page headers, section titles.
    static let pagePadding: CGFloat = 20
    /// Between a page header's artwork and its text.
    static let headerArtworkSpacing: CGFloat = 20
    /// Between the lines of a page header's text.
    static let headerLineSpacing: CGFloat = 4
    /// Above a page header's buttons, after its text.
    static let headerButtonsTopPadding: CGFloat = 8
    /// Between buttons in a row.
    static let buttonSpacing: CGFloat = 8
}
