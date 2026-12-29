import AppKit
import PlayerCore
import Testing
@testable import ABLoopPlayer

/// The track list's table and its data agree before the table lays anything out (§8): a list scrolled far down and a
/// short new one used to trap in viewFor (2.1.1 preview 7), because the folder change scrolled to the top before the
/// table knew the new row count.
@Suite("Track table")
@MainActor
struct TrackTableTests {
    private func tracks(_ count: Int, in folder: String) -> [Track] {
        (0..<count).map { Track(url: URL(fileURLWithPath: "/\(folder)/\($0) Track.mp3"), size: 1000) }
    }

    private func list(_ tracks: [Track], folder: String, scrollTarget: Track.ID? = nil) -> TrackTable {
        TrackTable(
            tracks: tracks, folder: folder, isReading: false, playingID: tracks.last?.id, unplayable: [], label: folder,
            scrollTarget: scrollTarget, play: { _ in }, reachedTarget: {}, scrolled: { _ in }
        )
    }

    /// A table in a window, as the app has it: 32 pt rows in a scroll view a few dozen rows high.
    private func makeTable() -> (TrackTable.Coordinator, TrackTable.Table, NSWindow) {
        let coordinator = TrackTable.Coordinator()
        let table = TrackTable.Table()
        table.rowHeight = 32
        table.headerView = nil
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
        table.dataSource = coordinator
        table.delegate = coordinator
        coordinator.table = table
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 640))
        scrollView.documentView = table
        let window = NSWindow(contentRect: scrollView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false // ARC owns it
        window.contentView = scrollView
        return (coordinator, table, window)
    }

    @Test func aShortFolderAfterALongListScrolledDownShowsOnlyItsRows() {
        let (coordinator, table, window) = makeTable()
        defer { window.close() }
        let long = tracks(900, in: "Documents")
        coordinator.update(list(long, folder: "/Documents"))
        table.scrollRowToVisible(899) // the playing row, far down
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(table.rows(in: table.visibleRect).location > 800)

        let short = tracks(3, in: "Unit 1")
        coordinator.update(list(short, folder: "/Documents/Unit 1"))
        window.contentView?.layoutSubtreeIfNeeded()
        table.displayIfNeeded()
        #expect(table.numberOfRows == 3)
        #expect(table.rows(in: table.visibleRect).location == 0)
        #expect(table.rows(in: table.visibleRect).length <= 3)
    }

    @Test func aListThatShrinksInPlaceOrGoesEmptyNeverAsksForARowItLacks() {
        let (coordinator, table, window) = makeTable()
        defer { window.close() }
        let long = tracks(900, in: "Documents")
        coordinator.update(list(long, folder: "/Documents"))
        table.scrollRowToVisible(899)
        window.contentView?.layoutSubtreeIfNeeded()
        // The same folder read again with fewer files (the saved list, then a validation that found files gone).
        coordinator.update(list(Array(long.prefix(5)), folder: "/Documents"))
        window.contentView?.layoutSubtreeIfNeeded()
        table.displayIfNeeded()
        #expect(table.numberOfRows == 5)
        coordinator.update(list([], folder: "/Documents"))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(table.numberOfRows == 0)
        // A stale row, as AppKit could ask for one: an empty row, not a trap.
        #expect(coordinator.tableView(table, viewFor: nil, row: 7) == nil)
    }
}
