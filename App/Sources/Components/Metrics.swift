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

    // MARK: Player bar (docs/design/ui-polish.md #6, #7)

    /// Every icon button in the player bar except Play/Pause: shuffle, previous, next, repeat, the inspector
    /// toggles and mute share one symbol size and hit frame.
    static let playerSymbolSize: CGFloat = 15
    static let playerHitSize: CGFloat = 28
    /// Play/Pause, the one larger control.
    static let playerPrimarySymbolSize: CGFloat = 20
    static let playerPrimaryHitSize: CGFloat = 36
    /// Between the transport buttons, and between the groups on the right.
    static let playerGroupSpacing: CGFloat = 16
    /// Between buttons within a group on the right (their hit frames already leave room).
    static let playerItemSpacing: CGFloat = 4

    // MARK: Inspector (docs/design/ui-polish.md #5, #34)

    /// Leading and trailing inset of inspector headers and content; lyrics and queue rows start here too.
    static let inspectorPadding: CGFloat = 12
    /// Hit frame of inspector header buttons.
    static let inspectorHitSize: CGFloat = 22
    static let inspectorButtonSpacing: CGFloat = 4

    // MARK: Now Playing tab (theme T-P1)

    /// Inset around the tab's content; the artwork is the tab's width less twice this.
    static let nowPlayingInset: CGFloat = 16
    static let nowPlayingMinimumArtwork: CGFloat = 120
    /// Hit frame of the action row's buttons.
    static let nowPlayingActionSize: CGFloat = 32
}
