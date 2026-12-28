import AppKit
import Observation
import PlayerCore
import SwiftUI

/// The window's content, in AppKit (docs/design/v2-simple.md §1, §8): the sidebar and the detail column side by side
/// in a split view, the practice bar under both, each in a hosting view of its own. A change in one re-lays out only
/// that one; with no SwiftUI root above them, SwiftUI never works out the whole window's size limits (most of what was
/// left of a folder selection, traced).
@MainActor
final class WindowLayoutController: NSViewController {
    private let app: AppModel
    private let columns: ColumnsController
    private let bar: NSHostingController<AnyView>
    private let barRoom: BarRoom
    private var toggle: SidebarToggle?
    private var firstResponder: NSKeyValueObservation?

    private let sidebar: SidebarState

    init(app: AppModel, sidebar: SidebarState) {
        self.app = app
        self.sidebar = sidebar
        columns = ColumnsController(app: app)
        // The bar sets its own height (its divider); it's given the window's for keeping the list's three rows.
        let room = BarRoom()
        barRoom = room
        // Its height comes from the bar (BarRoom.barHeight) as a constraint, not by measuring the bar on every update.
        bar = Self.host(PracticeBar(room: room), app: app)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A SwiftUI view with the app's models, in a hosting controller that tells AppKit nothing about its size.
    static func host(_ view: some View, app: AppModel) -> NSHostingController<AnyView> {
        let controller = NSHostingController(rootView: withModels(view, app: app))
        controller.sizingOptions = []
        return controller
    }

    static func withModels(_ view: some View, app: AppModel) -> AnyView {
        AnyView(view.environment(app).environment(app.player).environment(app.browser).environment(app.loops)
            .defaultAppStorage(app.defaults))
    }

    override func loadView() {
        addChild(columns)
        addChild(bar)
        let stack = NSStackView(views: [columns.view, bar.view])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.alignment = .leading
        for view in [columns.view, bar.view] { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        columns.view.setContentHuggingPriority(.defaultLow, for: .vertical)
        bar.view.setContentHuggingPriority(.required, for: .vertical)
        let barHeight = bar.view.heightAnchor.constraint(equalToConstant: barRoom.barHeight)
        barHeight.isActive = true
        view = DropZone(app: app, content: stack)
        follow({ [app] in app.browser.hasFolders }) { [bar] in bar.view.isHidden = !$0 }
        follow({ [barRoom] in barRoom.barHeight }) { barHeight.constant = $0 }
    }

    /// The bar is given the window's height again when it changes (a resize), never per action.
    override func viewDidLayout() {
        super.viewDidLayout()
        // Below the title bar, which the window's content reaches under: the list's three rows are counted from there.
        let height = view.bounds.height - view.safeAreaInsets.top
        if barRoom.windowHeight != height { barRoom.windowHeight = height }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard toggle == nil, let window = view.window else { return }
        let toggle = SidebarToggle { [columns] in columns.toggleSidebar(nil) }
        toggle.isSidebarHidden = columns.isSidebarHidden
        window.addTitlebarAccessoryViewController(toggle)
        sidebar.toggle = { [columns] in columns.toggleSidebar(nil) }
        sidebar.isHidden = columns.isSidebarHidden
        columns.sidebarHiddenChanged = { [toggle, sidebar] in
            toggle.isSidebarHidden = $0
            sidebar.isHidden = $0
        }
        self.toggle = toggle
        // VoiceOver's name for the split view's own view around the sidebar (the audit), which is a group.
        columns.sidebarContainer.setAccessibilityLabel(String(localized: "Sidebar"))
        // Which part has the keyboard focus: File › Remove from Sidebar (⌫) acts only while the sidebar has it.
        let sidebar = columns.sidebarView
        firstResponder = window.observe(\.firstResponder, options: [.initial, .new]) { [app] window, _ in
            MainActor.assumeIsolated {
                let inSidebar = (window.firstResponder as? NSView)?.isDescendant(of: sidebar) ?? false
                if app.browser.sidebarHasFocus != inSidebar { app.browser.sidebarHasFocus = inSidebar }
            }
        }
        // The title, and VoiceOver's names for the detail column and the bar (the audit).
        follow({ [app] in app.browser.selectedName }) { [weak self, window] name in
            let title = name ?? String(localized: "Simple Music Player")
            window.title = title
            self?.columns.detailView.setAccessibilityLabel(title)
            self?.bar.view.setAccessibilityLabel(title)
        }
    }
}

/// The sidebar and the detail column. The sidebar's width stays within 180–320 pt, 220 at first, and it and whether
/// the sidebar is hidden are remembered (§1, §6).
@MainActor
final class ColumnsController: NSSplitViewController {
    private let app: AppModel
    private let sidebar: NSSplitViewItem
    private var savingWidth: Task<Void, Never>?
    private var placed = false
    var sidebarHiddenChanged: ((Bool) -> Void)?
    var isSidebarHidden: Bool { sidebar.isCollapsed }
    var sidebarView: NSView { sidebar.viewController.view }
    /// The split view's own view around the sidebar (its glass), which is a group too.
    var sidebarContainer: NSView { splitView.arrangedSubviews.first ?? sidebarView }
    var detailView: NSView { splitViewItems[1].viewController.view }

    init(app: AppModel) {
        self.app = app
        sidebar = NSSplitViewItem(sidebarWithViewController: SidebarController(app: app))
        sidebar.minimumThickness = Sidebar.widths.lowerBound
        sidebar.maximumThickness = Sidebar.widths.upperBound
        sidebar.canCollapse = true
        sidebar.isCollapsed = app.store.state.sidebarHidden
        super.init(nibName: nil, bundle: nil)
        addSplitViewItem(sidebar)
        addSplitViewItem(NSSplitViewItem(viewController: DetailController(app: app)))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !placed, splitView.bounds.width > 0 else { return }
        placed = true
        if !sidebar.isCollapsed { splitView.setPosition(Sidebar.firstWidth(saved: app.store.state.sidebarWidth), ofDividerAt: 0) }
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard placed else { return }
        let hidden = sidebar.isCollapsed
        if hidden != app.store.state.sidebarHidden {
            app.store.update { $0.sidebarHidden = hidden }
            sidebarHiddenChanged?(hidden)
        }
        let width = sidebar.viewController.view.frame.width
        guard !hidden, Sidebar.widths.contains(width), Double(width) != app.store.state.sidebarWidth else { return }
        savingWidth?.cancel()
        savingWidth = Task { [app] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            app.store.update { $0.sidebarWidth = Double(width) }
        }
    }
}

/// Folders dropped anywhere on the window are added; dropped files get a hint for a few seconds (§3). The highlight
/// and the hint are a SwiftUI overlay that's in the window only while one of them shows.
@MainActor
private final class DropZone: NSView {
    private let app: AppModel
    private let state = DropState()
    private var overlay: NSView?
    private var hidingHint: Task<Void, Never>?

    init(app: AppModel, content: NSView) {
        self.app = app
        super.init(frame: .zero)
        fill(with: content)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        state.isTargeted = true
        updateOverlay()
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        state.isTargeted = false
        updateOverlay()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        state.isTargeted = false
        defer { updateOverlay() }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        guard folders.isEmpty else {
            folders.forEach(app.open)
            return true
        }
        state.showsHint = true
        hidingHint?.cancel() // another drop of files shows it for 4 s again
        hidingHint = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            state.showsHint = false
            updateOverlay()
        }
        return false
    }

    private func updateOverlay() {
        let shows = state.isTargeted || state.showsHint
        if shows, overlay == nil {
            let host = PassThroughHostingView(rootView: DropOverlay(state: state))
            host.sizingOptions = []
            fill(with: host)
            overlay = host
        } else if !shows {
            overlay?.removeFromSuperview()
            overlay = nil
        }
    }

    private func fill(with view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

@MainActor @Observable
private final class DropState {
    var isTargeted = false
    var showsHint = false
}

private struct DropOverlay: View {
    let state: DropState

    var body: some View {
        ZStack {
            if state.isTargeted {
                RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 3).padding(4)
                    .overlay { Text("Drop to add this folder").font(.title3).padding(8).background(.regularMaterial, in: .capsule) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if state.showsHint {
                Text("Drop the folder that holds your files, not the files themselves.")
                    .padding(10).background(.regularMaterial, in: .capsule).padding(.bottom, 24)
            }
        }
    }
}

/// Shows without taking clicks: the window's parts under it keep them.
private final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Whether the sidebar shows, for View › Show/Hide Sidebar (⌃⌘S): the same state as the window's toggle.
@MainActor @Observable
final class SidebarState {
    var isHidden = false
    @ObservationIgnored var toggle: () -> Void = {}
}

/// View › Show/Hide Sidebar (⌃⌘S), in place of SwiftUI's, which follows only SwiftUI's split views.
struct SidebarCommand: Commands {
    let sidebar: SidebarState

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button(sidebar.isHidden ? "Show Sidebar" : "Hide Sidebar") { sidebar.toggle() }
                .keyboardShortcut("s", modifiers: [.control, .command])
        }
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
