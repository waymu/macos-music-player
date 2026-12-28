import Foundation
import Testing
@testable import SimpleMusicPlayer

/// The loop list's height in the practice bar (docs/design/v2-simple.md §1.4): the one being dragged while a drag
/// lasts, else the one set with the divider (remembered), else the one that fits the loops; never more than leaves the
/// track list its three rows.
@Suite("Practice bar height")
@MainActor
struct BarLayoutTests {
    @Test func theDividersHeightIsRemembered() {
        withDefaults { defaults in
            let layout = BarLayout(defaults: defaults)
            #expect(layout.listHeight(count: 2, windowHeight: 1000) == PracticeBarLoops.fittedListHeight(count: 2), "fits the loops at first")
            layout.customHeight = 200
            #expect(layout.listHeight(count: 2, windowHeight: 1000) == 200)
            #expect(BarLayout(defaults: defaults).customHeight == 200, "the next launch")
            layout.draggedHeight = 150
            #expect(layout.listHeight(count: 2, windowHeight: 1000) == 150, "the drag, until it ends")
            layout.draggedHeight = nil
            layout.customHeight = 0
            #expect(layout.listHeight(count: 2, windowHeight: 1000) == PracticeBarLoops.fittedListHeight(count: 2), "a double-click fits the loops again")
        }
    }

    @Test func theTrackListKeepsThreeRows() {
        withDefaults { defaults in
            let layout = BarLayout(defaults: defaults)
            layout.customHeight = 2000
            let threeRows: CGFloat = 3 * 32 + 24
            #expect(layout.listHeight(count: 2, windowHeight: 700) == 700 - PracticeBar.fixedHeight - threeRows)
            #expect(layout.listHeight(count: 2, windowHeight: 100) == PracticeBarLoops.rowHeight, "one line at least")
        }
    }

    private func withDefaults(_ body: (UserDefaults) -> Void) {
        let suite = "BarLayoutTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("no defaults suite")
            return
        }
        body(defaults)
        defaults.removePersistentDomain(forName: suite)
    }
}
