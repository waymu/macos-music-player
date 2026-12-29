import AppKit
import PlayerCore
import Testing
@testable import ABLoopPlayer

/// The track list's table never asks for a row its list doesn't have (§8; the crash in 2.1.1 preview 7, in viewFor
/// during the folder change's scroll to the top). The direct check is the stale row below, which traps without the
/// fix. The folder-change cases run the user's steps; in a test host AppKit doesn't prepare the rows inside the scroll
/// the way the app's window did, so they pass on the old code too (the desktop repro on the Documents fixture covers that).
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
        table.style = .inset
        table.usesAutomaticRowHeights = false
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 640))
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.contentView.postsBoundsChangedNotifications = true
        let window = NSWindow(contentRect: scrollView.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false // ARC owns it
        window.contentView = scrollView
        window.orderFront(nil)
        return (coordinator, table, window)
    }

    @Test func aShortFolderAfterALongListScrolledDownShowsOnlyItsRows() {
        let (coordinator, table, window) = makeTable()
        defer { window.close() }
        let long = tracks(900, in: "Documents")
        coordinator.update(list(long, folder: "/Documents"))
        table.scrollRowToVisible(899) // the playing row, far down
        window.contentView?.layoutSubtreeIfNeeded()
        window.display()
        #expect(table.rows(in: table.visibleRect).location > 800)
        #expect(table.rowView(atRow: 899, makeIfNecessary: false) != nil, "the rows down there are made")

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

    @Test func aSubfolderWithNoAudioAfterALongListScrolledDown() {
        let (coordinator, table, window) = makeTable()
        defer { window.close() }
        coordinator.update(list(tracks(900, in: "Documents"), folder: "/Documents"))
        table.scrollRowToVisible(899)
        window.contentView?.layoutSubtreeIfNeeded()
        coordinator.update(list([], folder: "/Documents/Empty"))
        window.contentView?.layoutSubtreeIfNeeded()
        table.displayIfNeeded()
        #expect(table.numberOfRows == 0)
    }

    /// The user's relaunch (preview 7, the second crash): the queue's list scrolled to the saved place deep in it, then
    /// the restored selection, a short subfolder without the playing track, lands while that scroll is still pending.
    @Test func aRelaunchThatRestoresAShortSubfolderAfterTheQueuesSavedPlace() async {
        let (coordinator, table, window) = makeTable()
        defer { window.close() }
        let long = tracks(900, in: "Documents")
        coordinator.update(list(long, folder: "/Documents", scrollTarget: long[850].id))
        coordinator.update(list(tracks(4, in: "Unit 1"), folder: "/Documents/Unit 1", scrollTarget: long[850].id))
        await Task.yield() // the saved place's scroll, a turn later
        window.contentView?.layoutSubtreeIfNeeded()
        table.displayIfNeeded()
        #expect(table.numberOfRows == 4)
        #expect(table.rows(in: table.visibleRect).location == 0)

        // And the other order: the scroll to the saved place runs, then the short subfolder comes.
        let (coordinator2, table2, window2) = makeTable()
        defer { window2.close() }
        coordinator2.update(list(long, folder: "/Documents", scrollTarget: long[850].id))
        try? await Task.sleep(for: .milliseconds(50)) // the scroll to the saved place, a turn later
        window2.contentView?.layoutSubtreeIfNeeded()
        #expect(table2.rows(in: table2.visibleRect).location > 800, "at the saved place")
        coordinator2.update(list(tracks(4, in: "Unit 1"), folder: "/Documents/Unit 1"))
        window2.contentView?.layoutSubtreeIfNeeded()
        table2.displayIfNeeded()
        #expect(table2.numberOfRows == 4)
    }
}
