import DownloadCore
import DownloadMetadata
import PlayerCore
import SwiftUI

/// The main window: sidebar · content · inspector, with the player bar along the bottom
/// (docs/research/android-ui.md B1).
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @Environment(LibraryModel.self) private var library
    // Collapsed states, in the app's defaults store (a throwaway suite in tests) rather than scene storage: a normal
    // quit doesn't restore the window ("Close windows when quitting an application" is on by default), and its scene
    // storage goes with it. The sidebar's width is AppKit's split view autosave.
    @AppStorage("layout.inspectorTab") private var storedInspectorTab = InspectorTab.queue
    @AppStorage("layout.inspectorShown") private var storedInspectorShown = true
    @AppStorage("layout.sidebarShown") private var sidebarShown = true
    @AppStorage("layout.inspectorWidth") private var inspectorWidth = 300.0
    @SceneStorage("sidebarSelection") private var storedSelection = SidebarSelectionStorage()

    var body: some View {
        @Bindable var navigator = navigator
        VStack(spacing: 0) {
            // The inspector is a pane beside the split view, not `.inspector` and not in the detail column: as a system
            // column it's full height and splits the toolbar, and the detail column's content is replaced when a page
            // is pushed (NavigationSplitView pushes at the column level). Beside the split view it sits under the
            // toolbar and stays across pushes.
            ResizableSplit(
                paneWidth: $inspectorWidth, defaultWidth: 300, edge: .trailing, isPaneShown: navigator.isInspectorPresented,
                // The content keeps 640 pt, so in a small window the inspector yields first, down to 260 pt (UI polish #29).
                range: 260...420, contentMinimum: 640,
                dividerLabel: String(localized: "Inspector Width"), dividerIdentifier: "inspector.divider"
            ) {
                InspectorView()
            } content: {
                NavigationSplitView(columnVisibility: sidebarVisibility) {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 280)
                } detail: {
                    NavigationStack(path: $navigator.path) {
                        ContentRouter(item: navigator.selection)
                            .navigationDestination(for: Route.self) { RouteView(route: $0) }
                    }
                }
            }
            PlayerBar()
        }
        .frame(minWidth: 900, minHeight: 560)
        // Presented content is hosted separately: re-inject the models explicitly.
        .sheet(item: $navigator.infoTrackID.asIdentifiable) { item in
            GetInfoView(trackID: item.id).menuEnvironment(app)
        }
        .sheet(isPresented: $navigator.isMissingFilesPresented) {
            MissingFilesView().menuEnvironment(app)
        }
        .sheet(item: $navigator.downloadSheetRequest) { request in
            DownloadSheet(model: DownloadSheetModel(downloads: app.downloads, prefill: request.prefill)) {
                navigator.downloadSheetRequest = nil
            }
            .menuEnvironment(app)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Download", systemImage: "arrow.down.circle") { navigator.showDownloadSheet() }
                    .help("Download from YouTube")
                    .accessibilityIdentifier("toolbar.download")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(navigator.isInspectorPresented ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right") {
                    navigator.isInspectorPresented.toggle()
                }
                .help(navigator.isInspectorPresented ? "Hide Inspector" : "Show Inspector")
                .accessibilityIdentifier("toolbar.inspector")
            }
            // The window's own buttons keep their group; each page's actions follow in a group of their own, so the
            // toolbar doesn't regroup from page to page (UI polish #45).
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        .onDrop(of: [.url], delegate: YouTubeLinkDrop { link in navigator.showDownloadSheet(prefill: link) })
        .onAppear(perform: restoreSceneState)
        #if DEBUG
        // Performance check without a test driver attached: `-SMPDebugCycleSections <rounds>` switches through the
        // library sections every 3 s (pair it with -SMPHangWatchdog).
        .task {
            let rounds = UserDefaults.standard.integer(forKey: "SMPDebugCycleSections")
            guard rounds > 0 else { return }
            try? await Task.sleep(for: .seconds(15))
            for item in Array(repeating: SidebarItem.libraryItems, count: rounds).joined() {
                Log.ui.notice("Debug cycle: \(String(describing: item), privacy: .public)")
                navigator.selection = item
                try? await Task.sleep(for: .seconds(3))
            }
            Log.ui.notice("Debug cycle: done")
        }
        #endif
        .alert("Library Reset", isPresented: Binding(get: { app.databaseRecoveryNote != nil }, set: { if !$0 { app.databaseRecoveryNote = nil } })) {
            Button("OK") {}
        } message: {
            Text(app.databaseRecoveryNote ?? "")
        }
        // Queue problems no song row can show, e.g. Add to Queue on a full queue (docs/design/queues.md, Limits).
        .alert(
            app.player.queueNotice?.title ?? "",
            isPresented: Binding(get: { app.player.queueNotice != nil }, set: { if !$0 { app.player.dismissQueueNotice() } }),
            presenting: app.player.queueNotice
        ) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
        .onChange(of: navigator.selection) { _, item in
            if !app.environment.usesEphemeralDefaults { storedSelection = SidebarSelectionStorage(item) }
            // After this update's actions, which include the split view popping the detail stack for the new selection.
            Task { @MainActor in navigator.applyPendingPath() }
        }
        .onChange(of: navigator.inspectorTab) { _, tab in storedInspectorTab = tab }
        .onChange(of: navigator.isInspectorPresented) { _, shown in storedInspectorShown = shown }
    }

    /// The sidebar's collapsed state (View › Hide Sidebar, ⌃⌘S, the toolbar button), remembered.
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(get: { sidebarShown ? .all : .detailOnly }, set: { sidebarShown = $0 != .detailOnly })
    }

    private func restoreSceneState() {
        navigator.inspectorTab = storedInspectorTab
        navigator.isInspectorPresented = storedInspectorShown
        // Test and demo runs share the bundle's saved scene state with real runs; never restore it there.
        guard !app.environment.usesEphemeralDefaults else { return }
        // Downloads are per session: a restored Downloads selection falls back to Songs.
        if let item = storedSelection.item, item != .downloads { navigator.selection = item }
    }
}

/// `@SceneStorage`-compatible wrapper for the sidebar selection.
struct SidebarSelectionStorage: RawRepresentable {
    var item: SidebarItem?

    init(_ item: SidebarItem? = .songs) { self.item = item }

    init?(rawValue: String) {
        item = rawValue.data(using: .utf8).flatMap { try? JSONDecoder().decode(SidebarItem.self, from: $0) }
    }

    var rawValue: String {
        item.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

/// Wraps an optional id so it can drive `.sheet(item:)`.
struct IdentifiableID<ID: Hashable>: Identifiable {
    let id: ID
}

extension Binding where Value == Track.ID? {
    /// Adapts an optional track id to `.sheet(item:)`.
    var asIdentifiable: Binding<IdentifiableID<Track.ID>?> {
        Binding<IdentifiableID<Track.ID>?>(
            get: { wrappedValue.map { IdentifiableID(id: $0) } },
            set: { wrappedValue = $0?.id }
        )
    }
}

/// A YouTube link dropped on the window opens the download sheet. File drops aren't taken (other views handle them).
struct YouTubeLinkDrop: DropDelegate {
    let open: @MainActor @Sendable (String) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.url]) && !info.hasItemsConforming(to: [.fileURL])
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let provider = info.itemProviders(for: [.url]).first else { return false }
        let open = self.open
        _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in
            guard let text = url?.absoluteString, YouTubeLink(text) != nil else { return }
            Task { @MainActor in open(text) }
        }
        return true
    }
}
