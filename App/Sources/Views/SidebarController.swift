import AppKit
import PlayerCore

/// The sidebar (docs/design/v2-simple.md §1.2), in AppKit: the folders you added, under "Folders", as trees of the
/// subfolders that have audio below them. One click shows a folder's tracks; → / ← open and close it (⌥ for every
/// folder below); the speaker marks where the playing file is. An outline view of its own: SwiftUI's list worked out
/// every row again on each selection, the biggest part of one (traced).
@MainActor
final class SidebarController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    private let app: AppModel
    private var browser: FolderBrowser { app.browser }
    private let outline = NSOutlineView()
    private let header = Item(path: "", name: String(localized: "Folders"), problem: nil)
    /// Applying the model's state to the outline (expanding, selecting): the outline's callbacks don't echo it back.
    private var applying = false
    /// The outline has its first rows: later changes go in folder by folder.
    private var loaded = false

    init(app: AppModel) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        SymbolImage.warm(images: FolderCell.symbols)
        outline.style = .sourceList
        outline.headerView = nil
        outline.floatsGroupRows = false
        outline.indentationPerLevel = 14
        outline.allowsMultipleSelection = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask // as wide as the sidebar: the speaker at the row's end
        outline.addTableColumn(column)
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.outlineTableColumn = column
        outline.dataSource = self
        outline.delegate = self
        outline.menu = NSMenu()
        outline.menu?.delegate = self
        outline.setAccessibilityLabel(String(localized: "Folders"))
        outline.setAccessibilityIdentifier("sidebar.list")

        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false

        let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: nil)!, target: self, action: #selector(addFolder))
        add.isBordered = false
        add.toolTip = String(localized: "Add a folder")
        add.setAccessibilityLabel(String(localized: "Add Folder"))
        add.setAccessibilityIdentifier("sidebar.add")

        let view = NSView()
        for subview in [scroll, add] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: add.topAnchor, constant: -6),
            add.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            add.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            add.widthAnchor.constraint(equalToConstant: 24),
            add.heightAnchor.constraint(equalToConstant: 24),
        ])
        self.view = view

        follow({ [browser] in browser.roots }) { [weak self] _ in self?.reload() }
        follow({ [browser] in browser.openFolders }) { [weak self] in self?.expand($0) }
        follow({ [browser] in browser.selection }) { [weak self] in self?.select($0) }
        follow({ [browser] in browser.playingFolderPath }) { [weak self] _ in self?.showPlayingMark() }
    }

    // MARK: The model's state on the outline

    private var playingShown: String?

    /// The sidebar folders again after a change. A folder whose read, name and problem are the same keeps its rows and
    /// what's open in it; only the folders that changed are taken out and put in, as one row each. The rows below are
    /// made as they're opened, so a folder read after launch costs its open rows, not its whole tree (Huge: ~1,000).
    private func reload() {
        let old = header.children
        let kept = Dictionary(old.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        header.children = browser.roots.map { root in
            let source = Item.Source(scan: root.scan, name: root.name, problem: root.problem)
            if let item = kept[root.id], item.source == source { return item }
            let item = root.scan.map(Item.init(folder:)) ?? Item(path: root.id, name: root.name, problem: root.problem)
            item.source = source
            return item
        }
        applying = true
        if loaded {
            outline.beginUpdates()
            for change in header.children.map(ObjectIdentifier.init).difference(from: old.map(ObjectIdentifier.init)) {
                switch change {
                case let .remove(offset, _, _): outline.removeItems(at: [offset], inParent: header, withAnimation: [])
                case let .insert(offset, _, _): outline.insertItems(at: [offset], inParent: header, withAnimation: [])
                }
            }
            outline.endUpdates()
        } else {
            loaded = true
            outline.reloadData()
            outline.expandItem(header)
        }
        applying = false
        expand(browser.openFolders)
        select(browser.selection)
        if playingShown != browser.playingFolderPath { showPlayingMark() } // it may have moved with the change; kept rows show it
    }

    /// Opens and closes rows to match `open`, from the top down (a row opens once its folder's row shows).
    private func expand(_ open: Set<String>) {
        applying = true
        defer { applying = false }
        func walk(_ item: Item) {
            guard item.hasChildren else { return }
            if open.contains(item.path) {
                if !outline.isItemExpanded(item) { outline.expandItem(item) }
                item.children.forEach(walk)
            } else if outline.isItemExpanded(item) {
                outline.collapseItem(item)
            }
        }
        header.children.forEach(walk)
    }

    private func select(_ path: String?) {
        let row = path.flatMap(item(at:)).map { outline.row(forItem: $0) } ?? -1
        guard row != outline.selectedRow else { return }
        applying = true
        defer { applying = false }
        if row >= 0 {
            outline.selectRowIndexes([row], byExtendingSelection: false)
            outline.scrollRowToVisible(row)
        } else {
            outline.deselectAll(nil)
        }
    }

    private func showPlayingMark() {
        let shown = playingShown
        playingShown = browser.playingFolderPath
        for path in Set([shown, playingShown].compactMap { $0 }) {
            if let item = item(at: path) { outline.reloadItem(item) }
        }
    }

    /// The row of the folder at `path`, its parents' rows made on the way down if they weren't yet.
    private func item(at path: String) -> Item? {
        var item = header.children.first { path.isPath(within: $0.path) }
        while let parent = item, parent.path != path {
            item = parent.children.first { path.isPath(within: $0.path) }
        }
        return item
    }

    // MARK: The outline's data

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        item == nil ? 1 : (item as? Item)?.children.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        item == nil ? header : (item as! Item).children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item as? Item === header || (item as? Item)?.hasChildren == true
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { item as? Item === header }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { item as? Item !== header }

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool { item as? Item !== header }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { item as? Item !== header }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? Item)?.problem == nil ? 28 : 40
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? Item else { return nil }
        if item === header {
            let cell = outlineView.makeView(withIdentifier: HeaderCell.identifier, owner: nil) as? HeaderCell ?? HeaderCell()
            cell.textField?.stringValue = item.name
            return cell
        }
        let cell = outlineView.makeView(withIdentifier: FolderCell.identifier, owner: nil) as? FolderCell ?? FolderCell()
        cell.show(item, isPlaying: item.path == browser.playingFolderPath)
        return cell
    }

    // MARK: What the user does

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !applying, let item = outline.item(atRow: outline.selectedRow) as? Item, item !== header,
              item.path != browser.selection
        else { return }
        browser.show(URL(fileURLWithPath: item.path, isDirectory: true))
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !applying, let item = notification.userInfo?["NSObject"] as? Item, item !== header else { return }
        browser.openFolders.insert(item.path)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !applying, let item = notification.userInfo?["NSObject"] as? Item, item !== header else { return }
        browser.openFolders.remove(item.path)
    }

    /// Remove from Sidebar, on a folder you added.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let item = outline.item(atRow: outline.clickedRow) as? Item, browser.roots.contains(where: { $0.id == item.path })
        else { return }
        let remove = NSMenuItem(title: String(localized: "Remove from Sidebar"), action: #selector(removeClicked), keyEquivalent: "")
        remove.target = self
        remove.representedObject = item.path
        menu.addItem(remove)
    }

    @objc private func removeClicked(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String { browser.remove(path) }
    }

    @objc private func addFolder() { FolderPanel.choose(for: app) }

    /// A row: a folder, with the ones below it that have audio, or a folder you added that isn't read (yet). Its child
    /// rows are made when they're first asked for: when it's opened, or a folder inside it is looked up.
    final class Item: NSObject {
        let path: String
        let name: String
        let problem: FolderBrowser.Root.Problem?
        /// A sidebar folder's row: what it was made from (an unchanged read compares quickly: its arrays are shared).
        var source: Source?
        private let folder: ScannedFolder?
        private var made: [Item]?

        var children: [Item] {
            get {
                if let made { return made }
                let children = folder?.folders.map(Item.init(folder:)) ?? []
                made = children
                return children
            }
            set { made = newValue }
        }

        /// Whether it has child rows, without making them.
        var hasChildren: Bool {
            if let made { return !made.isEmpty }
            return folder?.entries.contains { if case .folder = $0 { true } else { false } } ?? false
        }

        struct Source: Equatable {
            let scan: ScannedFolder?
            let name: String
            let problem: FolderBrowser.Root.Problem?
        }

        init(path: String, name: String, problem: FolderBrowser.Root.Problem?, folder: ScannedFolder? = nil) {
            self.path = path
            self.name = name
            self.problem = problem
            self.folder = folder
        }

        convenience init(folder: ScannedFolder) {
            self.init(path: folder.path, name: folder.name, problem: nil, folder: folder)
        }
    }
}

/// "Folders", above the folders you added.
private final class HeaderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.header")

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        let text = NSTextField(labelWithString: "")
        text.font = .preferredFont(forTextStyle: .subheadline)
        text.textColor = .secondaryLabelColor
        text.translatesAutoresizingMaskIntoConstraints = false
        addSubview(text)
        textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A folder's row: its icon and name, the speaker while the playing file is in it (or in a closed folder in it), and
/// "Folder not found", dimmed, for a folder you added that's gone (§3).
private final class FolderCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("sidebar.row")
    private static let folder = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
    private static let missing = NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: nil)
    private static let speaker = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil)
    /// Made ahead, off the main thread, for the window's first frame (``SymbolImage/warm(images:)``).
    static var symbols: [NSImage] { [folder, missing, speaker].compactMap { $0 } }

    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let note = NSTextField(labelWithString: String(localized: "Folder not found"))
    private let playing = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        imageView = icon
        textField = name
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.font = .preferredFont(forTextStyle: .caption1)
        note.textColor = .secondaryLabelColor
        playing.image = Self.speaker
        playing.setAccessibilityLabel(String(localized: "playing"))
        let texts = NSStackView(views: [name, note])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        texts.setHuggingPriority(.defaultLow, for: .horizontal) // the speaker at the row's end
        let row = NSStackView(views: [icon, texts, playing])
        row.distribution = .fill
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
        ])
        playing.setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ item: SidebarController.Item, isPlaying: Bool) {
        name.stringValue = item.name
        toolTip = item.name
        icon.image = item.problem == nil ? Self.folder : Self.missing
        note.isHidden = item.problem == nil
        playing.isHidden = !isPlaying
        alphaValue = item.problem == nil ? 1 : 0.6
        updateColours()
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColours() }
    }

    /// The speaker is accent-coloured, except on the selection's accent background.
    private func updateColours() {
        playing.contentTintColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .controlAccentColor
    }
}
