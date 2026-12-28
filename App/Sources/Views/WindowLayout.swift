import AppKit
import Observation
import PlayerCore
import SwiftUI

/// The window's layout in AppKit (docs/design/v2-simple.md §1, §8): the sidebar and the detail column side by side in
/// a split view, the practice bar under both, each in a hosting view of its own. A change in one re-lays out only
/// that one, and SwiftUI no longer works out the whole window's size limits on every pass (most of what was left of
/// a folder selection, sampled).
struct WindowLayout: NSViewControllerRepresentable {
    let app: AppModel

    func makeNSViewController(context: Context) -> WindowLayoutController { WindowLayoutController(app: app) }

    func updateNSViewController(_ controller: WindowLayoutController, context: Context) {}
}

@MainActor
final class WindowLayoutController: NSViewController {
    private let app: AppModel
    private let columns: ColumnsController
    private let bar: NSHostingController<AnyView>
    private let barRoom: BarRoom
    private var toggle: SidebarToggle?

    init(app: AppModel) {
        self.app = app
        columns = ColumnsController(app: app)
        // The bar sets its own height (its divider); it's given the window's for keeping the list's three rows.
        let room = BarRoom()
        barRoom = room
        // Its height comes from the bar (BarRoom.barHeight) as a constraint, not by measuring the bar on every update.
        bar = Self.host(PracticeBar(room: room), app: app)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// A SwiftUI view with the app's models, in a hosting controller that tells AppKit only what `sizing` says.
    static func host(_ view: some View, app: AppModel, sizing: NSHostingSizingOptions = []) -> NSHostingController<AnyView> {
        let controller = NSHostingController(rootView: withModels(view, app: app))
        controller.sizingOptions = sizing
        return controller
    }

    private static func withModels(_ view: some View, app: AppModel) -> AnyView {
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
        view = stack
        follow({ [app] in app.browser.hasFolders }) { [bar] in bar.view.isHidden = !$0 }
        follow({ [barRoom] in barRoom.barHeight }) { barHeight.constant = $0 }
    }

    /// The bar is given the window's height again when it changes (a resize), never per action.
    override func viewDidLayout() {
        super.viewDidLayout()
        let height = view.bounds.height
        if barRoom.windowHeight != height { barRoom.windowHeight = height }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard toggle == nil, let window = view.window else { return }
        window.styleMask.insert(.fullSizeContentView) // the sidebar reaches up to the title bar, as a sidebar does
        let toggle = SidebarToggle { [columns] in columns.toggleSidebar(nil) }
        toggle.isSidebarHidden = columns.isSidebarHidden
        window.addTitlebarAccessoryViewController(toggle)
        columns.sidebarHiddenChanged = { [toggle] in toggle.isSidebarHidden = $0 }
        self.toggle = toggle
        follow({ [app] in app.browser.selectedName }) { [window] in window.title = $0 ?? String(localized: "Simple Music Player") }
    }

    /// Applies `value` now and each time it changes.
    private func follow<Value>(_ value: @escaping @Sendable @MainActor () -> Value, apply: @escaping @Sendable @MainActor (Value) -> Void) {
        apply(withObservationTracking(value) {
            Task { @MainActor [weak self] in self?.follow(value, apply: apply) }
        })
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

    init(app: AppModel) {
        self.app = app
        sidebar = NSSplitViewItem(sidebarWithViewController: WindowLayoutController.host(SidebarView(), app: app))
        sidebar.minimumThickness = Sidebar.widths.lowerBound
        sidebar.maximumThickness = Sidebar.widths.upperBound
        sidebar.canCollapse = true
        sidebar.isCollapsed = app.store.state.sidebarHidden
        super.init(nibName: nil, bundle: nil)
        addSplitViewItem(sidebar)
        addSplitViewItem(NSSplitViewItem(viewController: WindowLayoutController.host(DetailView(), app: app)))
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
