import AppKit
import PlayerCore

// The track list's table (§8): an NSTableView with fixed 32 pt rows. A folder change updates only the rows it has and a
// new playing file two rows; a SwiftUI List diffed every row and sized each new one, a third of a folder selection.

/// The track list (docs/design/v2-simple.md §1.3): every audio file under the selected folder, in Finder's order walked
/// depth-first, by name only. Double-click or Return plays a track, then the ones after it in this list, across
/// subfolders. "Reading… N files" shows above it while the folder is first read.
@MainActor
final class TrackListController: NSViewController {
    private let app: AppModel
    private let coordinator = TrackTable.Coordinator()
    private let reading = NSTextField(labelWithString: "")
    private var lastFailure: PlaybackFailure?

    init(app: AppModel) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        SymbolImage.warm(images: TrackCell.symbols)
        let table = TrackTable.Table()
        table.style = .inset
        table.headerView = nil
        table.rowHeight = 32
        table.usesAutomaticRowHeights = false
        table.allowsMultipleSelection = false
        table.backgroundColor = .clear
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(TrackTable.Coordinator.playClickedRow)
        table.playSelectedRow = { [weak coordinator] in coordinator?.playSelectedRow() }
        table.setAccessibilityIdentifier("tracks.list")
        coordinator.table = table

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            coordinator, selector: #selector(TrackTable.Coordinator.boundsChanged), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        reading.font = .preferredFont(forTextStyle: .caption1)
        reading.textColor = .secondaryLabelColor
        reading.setAccessibilityIdentifier("tracks.reading")
        let view = NSView()
        for subview in [reading, scrollView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        let below = view.safeAreaLayoutGuide.topAnchor
        // The list's top: right below the title bar, or below "Reading…" while it shows (one of the two is active).
        let listTop = scrollView.topAnchor.constraint(equalTo: below, constant: 0)
        self.listTop = listTop
        readingRoom = scrollView.topAnchor.constraint(equalTo: reading.bottomAnchor, constant: 2)
        NSLayoutConstraint.activate([
            reading.topAnchor.constraint(equalTo: below, constant: 2),
            reading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            listTop,
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        self.view = view

        let app = app
        follow({ [app] in
            let browser = app.browser
            return TrackTable(
                tracks: browser.tracks, folder: browser.selection, isReading: browser.isReading,
                playingID: app.player.currentTrack?.id, unplayable: app.player.unplayable,
                label: browser.selectedName ?? String(localized: "Files"), scrollTarget: browser.scrollTarget,
                play: { await app.play($0) }, reachedTarget: { browser.scrollTarget = nil }, scrolled: { browser.listScrolled(top: $0) }
            )
        }) { [coordinator] in coordinator.update($0) }
        follow({ [app] in app.browser.isReading ? app.browser.tracks.count : nil }) { [weak self] in self?.showReading($0) }
        // A file that's gone (moved or deleted): the list is read again (§3).
        lastFailure = app.player.lastFailure
        follow({ [app] in app.player.lastFailure }) { [weak self] failure in
            guard let self, failure != lastFailure else { return }
            lastFailure = failure
            if failure?.isMissing == true { app.browser.refresh() }
        }
    }

    private var listTop: NSLayoutConstraint?
    private var readingRoom: NSLayoutConstraint?

    private func showReading(_ count: Int?) {
        reading.isHidden = count == nil
        if let listTop, let readingRoom, readingRoom.isActive != (count != nil) {
            // Off first, so the two tops are never both required.
            NSLayoutConstraint.deactivate([count == nil ? readingRoom : listTop])
            NSLayoutConstraint.activate([count == nil ? listTop : readingRoom])
        }
        // Singular and plural spelled out: automatic grammar agreement (`inflect: true`) loads the language tagger on
        // first use, ~20 ms on the main thread at launch.
        if let count {
            reading.stringValue = count == 1 ? String(localized: "Reading… 1 file") : String(localized: "Reading… \(count.formatted()) files")
        }
    }
}

/// What the track list shows, and what it does with a double-click, Return and scrolling.
struct TrackTable {
    let tracks: [Track]
    /// The selected folder: a new one deselects and scrolls to the top.
    let folder: String?
    let isReading: Bool
    let playingID: Track.ID?
    let unplayable: Set<Track.ID>
    /// VoiceOver's name for the list: the folder's.
    let label: String
    /// A row to show at the top (a reveal, or the saved place at launch). `reachedTarget` is called once it's there,
    /// or once the list is read without it (its file is gone).
    let scrollTarget: Track.ID?
    let play: (Track) async -> Void
    let reachedTarget: () -> Void
    /// The top row, a second after scrolling stops (§6).
    let scrolled: (Track.ID) -> Void

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        weak var table: Table?
        private var shown: TrackTable?
        private var saving: Task<Void, Never>?

        private var tracks: [Track] { shown?.tracks ?? [] }

        func update(_ new: TrackTable) {
            guard let table else { return }
            let old = shown
            shown = new
            table.setAccessibilityLabel(new.label)
            // The table learns the new rows before anything moves it: a scroll or a selection lays out the rows it shows,
            // and asks for their views by index, so those must be the new list's (an old list scrolled far down and a
            // short new one trapped in viewFor in 2.1.1 preview 7).
            if new.folder != old?.folder {
                // The count first, then the move to the top, then the rows' contents once, where they end up (showing
                // them before the scroll would fill the rows at the old place, only for the scroll to replace them).
                table.noteNumberOfRowsChanged()
                table.deselectAll(nil)
                table.scroll(.zero)
                table.enumerateAvailableRowViews { rowView, row in self.show(row, in: rowView) }
            } else if new.tracks != old?.tracks {
                // The list filling in, or read again: the selected file stays selected.
                let selected = old.flatMap { old in old.tracks.indices.contains(table.selectedRow) ? old.tracks[table.selectedRow].id : nil }
                showRows()
                if let selected, let row = new.tracks.firstIndex(where: { $0.id == selected }), row != table.selectedRow {
                    table.selectRowIndexes([row], byExtendingSelection: false)
                }
            } else if new.playingID != old?.playingID || new.unplayable != old?.unplayable {
                var changed = Set([new.playingID, old?.playingID].compactMap { $0 })
                changed.formUnion(new.unplayable.symmetricDifference(old?.unplayable ?? []))
                table.enumerateAvailableRowViews { rowView, row in
                    if new.tracks.indices.contains(row), changed.contains(new.tracks[row].id) { self.show(row, in: rowView) }
                }
            }
            if let target = new.scrollTarget, target != old?.scrollTarget || new.tracks != old?.tracks || new.isReading != old?.isReading {
                scroll(to: target)
            }
        }

        /// The new rows: the views the table has (on screen and just around it) show them in place, and the others are
        /// made as they scroll in. A reload would make every view again, half a folder selection.
        private func showRows() {
            guard let table else { return }
            table.noteNumberOfRowsChanged()
            table.enumerateAvailableRowViews { rowView, row in self.show(row, in: rowView) }
        }

        private func show(_ row: Int, in rowView: NSTableRowView) {
            guard let shown, shown.tracks.indices.contains(row) else { return }
            let track = shown.tracks[row]
            (rowView as? RowView)?.isLast = row == shown.tracks.count - 1
            (rowView.view(atColumn: 0) as? TrackCell)?.show(track, isPlaying: track.id == shown.playingID, cantPlay: shown.unplayable.contains(track.id))
        }

        /// Once the table has its rows' frames (the next turn of the run loop, when it's new).
        private func scroll(to target: Track.ID) {
            guard let shown else { return }
            guard shown.tracks.contains(where: { $0.id == target }) else {
                if !shown.isReading { Task { shown.reachedTarget() } }
                return
            }
            Task { [weak self, weak table] in
                guard let self, let table else { return }
                // The list may have changed meanwhile: the row is looked up again in what the table has now.
                if let row = tracks.firstIndex(where: { $0.id == target }) {
                    table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY))
                }
                shown.reachedTarget()
            }
        }

        @objc func boundsChanged() {
            saving?.cancel()
            saving = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self, let table, let shown, shown.scrollTarget == nil else { return }
                let top = table.rows(in: table.visibleRect).location
                if shown.tracks.indices.contains(top) { shown.scrolled(shown.tracks[top].id) }
            }
        }

        @objc func playClickedRow() { play(row: table?.clickedRow ?? -1) }

        func playSelectedRow() { play(row: table?.selectedRow ?? -1) }

        private func play(row: Int) {
            guard let shown, shown.tracks.indices.contains(row) else { return }
            let barGrows = shown.playingID == nil
            let track = shown.tracks[row]
            Task { [weak self, weak table] in
                await shown.play(track)
                // The practice bar grows from one line for the first file (§3): the row stays in sight, once the list
                // has its new height (looked up again: the list may have changed meanwhile).
                if barGrows, let row = self?.tracks.firstIndex(where: { $0.id == track.id }) { table?.scrollRowToVisible(row) }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowView = tableView.makeView(withIdentifier: RowView.identifier, owner: nil) as? RowView ?? RowView()
            rowView.isLast = row == tracks.count - 1
            return rowView
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            // Never a trap on a row the list doesn't have: an empty row instead (the table is told of every change
            // before it can ask, so this shouldn't happen).
            guard let shown, shown.tracks.indices.contains(row) else { return nil }
            let cell = tableView.makeView(withIdentifier: TrackCell.identifier, owner: nil) as? TrackCell ?? TrackCell()
            let track = shown.tracks[row]
            cell.show(track, isPlaying: track.id == shown.playingID, cantPlay: shown.unplayable.contains(track.id))
            return cell
        }
    }

    /// Return plays the selected track, as a double-click does.
    final class Table: NSTableView {
        var playSelectedRow: (() -> Void)?

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { playSelectedRow?() } else { super.keyDown(with: event) }
        }
    }
}

/// A row with a separator under it from the name to its end, as a List draws them: none under the last row, or by
/// the selection.
private final class RowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("tracks.rowView")
    var isLast = false { didSet { if isLast != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.identifier
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard !isLast, !isSelected, !isNextRowSelected, let cell = view(atColumn: 0) as? NSView else { return }
        let line = 1 / (window?.backingScaleFactor ?? 2)
        NSColor.separatorColor.setFill()
        NSRect(x: cell.frame.minX + TrackCell.nameInset, y: bounds.maxY - line, width: bounds.maxX - cell.frame.minX - TrackCell.nameInset, height: line).fill()
    }
}

/// A track's row: the music note (the speaker while it plays) and the name; "Can't play this file" at the end of one
/// that can't be played. The playing row is accent-coloured, except on the selection, where it takes the selection's
/// text colour.
private final class TrackCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("tracks.row")
    /// Where the name starts: after the inset, the icon and the gap.
    static let nameInset: CGFloat = 4 + 20 + 8

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: String(localized: "Can’t play this file"))
    private var isPlaying = false
    private static let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
    private static let speaker = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)
    /// Made ahead, off the main thread, for the window's first frame (``SymbolImage/warm(images:)``).
    static var symbols: [NSImage] { [note, speaker].compactMap { $0 } }

    /// The parts' heights and the note's width, measured once: the rows are laid out by hand, so a list that fills in
    /// solves no constraints (each new row is laid out as it's added, for the key view loop).
    private static let metrics: (icon: CGFloat, name: CGFloat, note: NSSize) = {
        let note = NSTextField(labelWithString: String(localized: "Can’t play this file"))
        note.font = .preferredFont(forTextStyle: .caption1)
        let icon = [TrackCell.note, TrackCell.speaker].map { NSImageView(image: $0 ?? NSImage()).intrinsicContentSize.height }.max() ?? 16
        return (icon, NSTextField(labelWithString: "Ag").intrinsicContentSize.height, note.intrinsicContentSize)
    }()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        name.lineBreakMode = .byTruncatingMiddle
        note.font = .preferredFont(forTextStyle: .caption1)
        note.textColor = .secondaryLabelColor
        for view in [icon, name, note] {
            addSubview(view)
            view.setAccessibilityElement(false)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        setAccessibilityIdentifier(Self.identifier.rawValue)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// What the row shows now: a row shown again as it is changes nothing (after a folder change's scroll the table
    /// has just made most of its rows for the new list, and they're all filled in again).
    private var showing: (id: Track.ID, isPlaying: Bool, cantPlay: Bool)?

    func show(_ track: Track, isPlaying: Bool, cantPlay: Bool) {
        if let showing, showing.id == track.id, showing.isPlaying == isPlaying, showing.cantPlay == cantPlay { return }
        showing = (track.id, isPlaying, cantPlay)
        self.isPlaying = isPlaying
        icon.image = isPlaying ? Self.speaker : Self.note
        name.stringValue = track.name
        toolTip = track.name
        if note.isHidden == cantPlay {
            note.isHidden = !cantPlay
            needsLayout = true
        }
        alphaValue = cantPlay ? 0.5 : 1
        updateColours()
        // "02 At the Station, playing" (§5); Return or a double-click plays it.
        var label = [track.name]
        if isPlaying { label.append(String(localized: "playing")) }
        if cantPlay { label.append(String(localized: "can’t play this file")) }
        setAccessibilityLabel(label.joined(separator: ", "))
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColours() }
    }

    /// The icon 20 pt wide at 4, the name 8 after it, "Can't play this file" 12 after the name at the end, 4 from the
    /// edge; all centred.
    override func layout() {
        super.layout()
        let (middle, metrics) = (bounds.midY, Self.metrics)
        icon.place(x: 4, width: 20, height: metrics.icon, middle: middle)
        var end = bounds.width - 4
        if !note.isHidden {
            let width = ceil(metrics.note.width)
            note.place(x: end - width, width: width, height: metrics.note.height, middle: middle)
            end -= width + 12
        }
        name.place(x: Self.nameInset, width: max(0, end - Self.nameInset), height: metrics.name, middle: middle)
    }

    private func updateColours() {
        let onSelection = backgroundStyle == .emphasized
        name.textColor = onSelection ? .alternateSelectedControlTextColor : isPlaying ? .controlAccentColor : .labelColor
        icon.contentTintColor = onSelection ? .alternateSelectedControlTextColor : isPlaying ? .controlAccentColor : .secondaryLabelColor
    }
}
