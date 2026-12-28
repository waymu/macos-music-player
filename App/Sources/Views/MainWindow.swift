import AppKit
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// The one window (docs/design/v2-simple.md §1): the sidebar of folders, the track list, the practice bar. The title bar
/// has only the sidebar toggle, next to the window's buttons, and the title: the selected folder's name.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @State private var isDropTargeted = false
    /// "Drop the folder that holds your files…", for a few seconds after files were dropped.
    @State private var showsDropHint = false
    @State private var hidingDropHint: Task<Void, Never>?
    /// The saved state was damaged and set aside: said once, at launch (§3).
    @State private var showsDamagedStateAlert = false
    /// The content's height, for the practice bar's loop list (the track list keeps three rows).
    @State private var windowHeight: CGFloat = 640
    @State private var sidebarWidth: CGFloat?
    /// Whether the sidebar shows: one toggle of ours drives it, as do View › Hide Sidebar (⌃⌘S) and dragging it closed.
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var toggle: SidebarToggle?
    @State private var savingWidth: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView(columnVisibility: $columns) {
                SidebarView()
                    .navigationSplitViewColumnWidth(
                        min: Sidebar.widths.lowerBound, ideal: Sidebar.firstWidth(saved: app.store.state.sidebarWidth),
                        max: Sidebar.widths.upperBound
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { saveSidebarWidth($0) }
                    // The split view's own toggle moves with the sidebar's edge (and macOS 27 adds another one when
                    // it's hidden): ours stays next to the window's buttons.
                    .toolbar(removing: .sidebarToggle)
            } detail: {
                DetailView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onChange(of: columns) {
                app.store.update { $0.sidebarHidden = columns == .detailOnly }
                toggle?.isSidebarHidden = columns == .detailOnly
            }
            if browser.hasFolders {
                PracticeBar(windowHeight: windowHeight) // its own divider on top sets its height
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        // Measured rather than read from a GeometryReader, which VoiceOver would see as an unnamed group.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        .alert("Your saved loops couldn’t be opened, so the app started fresh. The old file was kept.", isPresented: $showsDamagedStateAlert) {
            Button("OK") {}
        }
        .onAppear {
            if app.store.state.sidebarHidden { columns = .detailOnly }
            if toggle == nil, let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
                let toggle = SidebarToggle { [columns = $columns] in
                    withAnimation { columns.wrappedValue = columns.wrappedValue == .detailOnly ? .all : .detailOnly }
                }
                toggle.isSidebarHidden = columns == .detailOnly
                window.addTitlebarAccessoryViewController(toggle)
                self.toggle = toggle
            }
            showsDamagedStateAlert = app.store.recoveredFromDamage
            browser.follow(app.player)
        }
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 3).padding(4)
                    .overlay { Text("Drop to add this folder").font(.title3).padding(8).background(.regularMaterial, in: .capsule) }
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if showsDropHint {
                Text("Drop the folder that holds your files, not the files themselves.")
                    .padding(10).background(.regularMaterial, in: .capsule).padding(.bottom, 24)
            }
        }
    }

    /// The sidebar's width is remembered once the user stops dragging (§6).
    private func saveSidebarWidth(_ width: CGFloat) {
        guard Sidebar.widths.contains(width), width != sidebarWidth else { return }
        sidebarWidth = width
        savingWidth?.cancel()
        savingWidth = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            app.store.update { $0.sidebarWidth = Double(width) }
        }
    }

    private func drop(_ urls: [URL]) -> Bool {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        guard folders.isEmpty else {
            folders.forEach(app.open)
            return true
        }
        showsDropHint = true
        hidingDropHint?.cancel() // another drop of files shows it for 4 s again
        hidingDropHint = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { showsDropHint = false }
        }
        return false
    }
}

/// The sidebar's width (§1): 220 pt at first, then as you leave it, within 180–320 pt.
private enum Sidebar {
    static let widths: ClosedRange<CGFloat> = 180...320

    static func firstWidth(saved: Double?) -> CGFloat {
        saved.map { min(max(CGFloat($0), widths.lowerBound), widths.upperBound) } ?? 220
    }
}

/// The window's one sidebar toggle (§1), next to its buttons whether the sidebar shows or not. The split view's own
/// moves with the sidebar's edge, and macOS 27 adds a second one while the sidebar is hidden; this one is ours.
private final class SidebarToggle: NSTitlebarAccessoryViewController {
    private let button = NSButton()
    private let toggled: () -> Void
    var isSidebarHidden = false {
        didSet {
            let title = isSidebarHidden ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar")
            button.setAccessibilityLabel(title)
            button.toolTip = title
        }
    }

    init(toggled: @escaping () -> Void) {
        self.toggled = toggled
        super.init(nibName: nil, bundle: nil)
        button.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)
        button.bezelStyle = .toolbar
        button.target = self
        button.action = #selector(toggle)
        button.setAccessibilityIdentifier("window.sidebarToggle")
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 44, height: 28))
        button.frame = container.bounds
        button.autoresizingMask = [.width, .height]
        container.addSubview(button)
        view = container
        layoutAttribute = .leading
        isSidebarHidden = false
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggle() { toggled() }
}

/// What the detail column shows, and the window's title: their own view, so a folder selection doesn't re-evaluate
/// the window.
private struct DetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser

    var body: some View {
        Group {
            if !browser.hasFolders {
                EmptyStateView()
            } else if let root = browser.selectedRoot, let problem = root.problem {
                ProblemView(root: root, problem: problem)
            } else if browser.selection == nil {
                ContentUnavailableView("Select a folder", systemImage: "sidebar.left")
            } else if browser.tracks.isEmpty, !browser.isReading {
                ContentUnavailableView("No audio files in this folder", systemImage: "folder")
            } else {
                TrackListView()
            }
        }
        .navigationTitle(browser.selectedName ?? "Simple Music Player")
        // VoiceOver names for the window's groups that SwiftUI and the split view leave unnamed (§5, the audit): once
        // their views exist, after each selection.
        .task(id: browser.selectedName) {
            try? await Task.sleep(for: .milliseconds(300))
            let title = browser.selectedName ?? "Simple Music Player"
            let content = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.contentView
            content?.nameUnnamedGroups(title)
            content?.keepSidebarWidth(within: Sidebar.widths, else: Sidebar.firstWidth(saved: app.store.state.sidebarWidth))
        }
    }
}

/// First launch, no folders (§3).
private struct EmptyStateView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Button {
                FolderPanel.choose(for: app)
            } label: {
                Label("Add a Folder with Your Audio Files", systemImage: "folder.badge.plus")
                    .font(.title2)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .accessibilityIdentifier("empty.addFolder")
            Text("or drag a folder here").foregroundStyle(.secondary)
        }
    }
}

/// A sidebar folder is gone, or the Mac no longer lets the app read it (§3).
private struct ProblemView: View {
    let root: FolderBrowser.Root
    let problem: FolderBrowser.Root.Problem
    @Environment(FolderBrowser.self) private var browser

    var body: some View {
        ContentUnavailableView {
            switch problem {
            case .missing: Label("Can’t find “\(root.name)”", systemImage: "questionmark.folder")
            case .noAccess: Label("Add “\(root.name)” again to keep using it", systemImage: "lock")
            }
        } description: {
            if problem == .missing {
                Text("It may have been moved or renamed, or its drive isn’t connected.")
            }
        } actions: {
            Button("Locate…") { if let url = FolderPanel.chooseFolder(prompt: String(localized: "Locate")) { browser.locate(root.id, at: url) } }
                .accessibilityIdentifier("folder.locate")
            Button("Remove from Sidebar") { browser.remove(root.id) }
                .accessibilityIdentifier("folder.remove")
        }
    }
}

private extension NSView {
    /// Names this view and every unnamed group below it: in the sidebar's column "Folders" inside its list and
    /// "Sidebar" around it; `title` elsewhere. Groups named here before are named again (the title changes).
    func nameUnnamedGroups(_ title: String) {
        setAccessibilityLabel(title)
        let sidebar = (firstSubview { $0 is NSSplitView } as? NSSplitView)?.arrangedSubviews.first
        var stack = subviews
        while let view = stack.popLast() {
            stack.append(contentsOf: view.subviews)
            let namedHere = view.accessibilityIdentifier() == Self.namedHere
            guard view.accessibilityRole() == .group, namedHere || (view.accessibilityLabel() ?? "").isEmpty else { continue }
            let inSidebar = sidebar.map { view.isDescendant(of: $0) } ?? false
            let inList = view.firstSuperview(of: NSOutlineView.self) != nil
            view.setAccessibilityLabel(inSidebar ? String(localized: inList ? "Folders" : "Sidebar") : title)
            view.setAccessibilityIdentifier(Self.namedHere)
        }
    }

    private static let namedHere = "smp.named"

    /// Keeps an open sidebar within `widths`. AppKit restores the split view's saved frames over SwiftUI's column
    /// width, limits included (preview 1 opened at 120 pt on the user's Mac), so the sidebar item gets the limits too,
    /// and a sidebar outside them is set to `width`. One the user collapsed stays collapsed.
    func keepSidebarWidth(within widths: ClosedRange<CGFloat>, else width: CGFloat) {
        guard let split = firstSubview(where: { $0 is NSSplitView }) as? NSSplitView, let sidebar = split.arrangedSubviews.first
        else { return }
        let item = (split.delegate as? NSSplitViewController)?.splitViewItems.first
        item?.minimumThickness = widths.lowerBound
        item?.maximumThickness = widths.upperBound
        if item?.isCollapsed != true, !sidebar.isHidden, !widths.contains(sidebar.frame.width) {
            split.setPosition(width, ofDividerAt: 0)
        }
    }

    func firstSubview(where matches: (NSView) -> Bool) -> NSView? {
        for subview in subviews {
            if matches(subview) { return subview }
            if let match = subview.firstSubview(where: matches) { return match }
        }
        return nil
    }

    func firstSuperview<View: NSView>(of type: View.Type) -> View? {
        var view = superview
        while let current = view {
            if let match = current as? View { return match }
            view = current.superview
        }
        return nil
    }
}
