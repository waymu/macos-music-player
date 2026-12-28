import AppKit
import PlayerCore
import SwiftUI

/// The track list's table (docs/design/v2-simple.md §1.3, §8): an NSTableView with fixed 32 pt rows. A folder change
/// reloads only the rows on screen and a new playing file two rows; a SwiftUI List diffed every row and sized each new
/// one, a third of a folder selection.
struct TrackTable: NSViewRepresentable {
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

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = Table()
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
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.playClickedRow)
        table.playSelectedRow = { [weak coordinator = context.coordinator] in coordinator?.playSelectedRow() }
        table.setAccessibilityIdentifier("tracks.list")
        context.coordinator.table = table

        let scrollView = NSScrollView()
        scrollView.documentView = table
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            context.coordinator, selector: #selector(Coordinator.boundsChanged), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(self)
    }

    /// The room it's given: SwiftUI doesn't measure the scroll view (and the table in it) on every update.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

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
            if new.folder != old?.folder {
                table.deselectAll(nil)
                table.scroll(.zero)
                showRows()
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
                    if changed.contains(new.tracks[row].id) { self.show(row, in: rowView) }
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
            guard let row = shown.tracks.firstIndex(where: { $0.id == target }) else {
                if !shown.isReading { Task { shown.reachedTarget() } }
                return
            }
            Task { [weak table] in
                guard let table else { return }
                table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY))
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
            Task { [weak table] in
                await shown.play(track)
                // The practice bar grows from one line for the first file (§3): the row stays in sight, once the list
                // has its new height.
                if barGrows { table?.scrollRowToVisible(row) }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let rowView = tableView.makeView(withIdentifier: RowView.identifier, owner: nil) as? RowView ?? RowView()
            rowView.isLast = row == tracks.count - 1
            return rowView
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let shown else { return nil }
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

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.font = .preferredFont(forTextStyle: .caption1)
        note.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [icon, name, note])
        stack.spacing = 8
        stack.setCustomSpacing(12, after: name)
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        name.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        for view in [icon, name, note] { view.setAccessibilityElement(false) }
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        setAccessibilityIdentifier(Self.identifier.rawValue)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ track: Track, isPlaying: Bool, cantPlay: Bool) {
        self.isPlaying = isPlaying
        icon.image = isPlaying ? Self.speaker : Self.note
        name.stringValue = track.name
        toolTip = track.name
        note.isHidden = !cantPlay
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

    private func updateColours() {
        let onSelection = backgroundStyle == .emphasized
        name.textColor = onSelection ? .alternateSelectedControlTextColor : isPlaying ? .controlAccentColor : .labelColor
        icon.contentTintColor = onSelection ? .alternateSelectedControlTextColor : isPlaying ? .controlAccentColor : .secondaryLabelColor
    }
}
