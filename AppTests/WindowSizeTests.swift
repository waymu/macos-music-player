import Testing
@testable import SimpleMusicPlayer

/// The window's first height fits the screen it opens on (docs/design/v2-simple.md §1).
@MainActor
@Suite("Window size")
struct WindowSizeTests {
    @Test func theFirstHeightFitsTheScreenButNotBelowTheMinimum() {
        #expect(AppDelegate.firstHeight(visible: 1000) == 692, "a tall screen: the usual first height")
        #expect(AppDelegate.firstHeight(visible: 640) == 640, "a 13-inch Mac at Larger Text with the Dock: what's left")
        #expect(AppDelegate.firstHeight(visible: 500) == 600, "never below the minimum")
        #expect(AppDelegate.firstHeight(visible: nil) == 692)
    }
}
