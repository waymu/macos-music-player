import AppKit
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// The one window (docs/design/v2-simple.md §1): the sidebar of folders, the track list, the practice bar. The toolbar
/// has only the sidebar toggle; the title is the selected folder's name.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @State private var isDropTargeted = false
    /// "Drop the folder that holds your files…", for a few seconds after files were dropped.
    @State private var showsDropHint = false
    /// The saved state was damaged and set aside: said once, at launch (§3).
    @State private var showsDamagedStateAlert = false
    /// The content's height, for the practice bar's loop list (the track list keeps three rows).
    @State private var windowHeight: CGFloat = 640
    @State private var sidebarWidth: CGFloat?
    @State private var savingWidth: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView()
                    .navigationSplitViewColumnWidth(min: 180, ideal: CGFloat(app.store.state.sidebarWidth ?? 220), max: 320)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { saveSidebarWidth($0) }
            } detail: {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(browser.selectedName ?? "Simple Music Player")
            }
            if !browser.roots.isEmpty {
                PracticeBar(windowHeight: windowHeight) // its own divider on top sets its height
            }
        }
        .frame(minWidth: 900, minHeight: 640)
        // Measured rather than read from a GeometryReader, which VoiceOver would see as an unnamed group.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
        // The window's content view and the split view's two columns, groups for VoiceOver, are named too (§5).
        .onChange(of: browser.selectedName, initial: true) { _, name in
            let title = name ?? "Simple Music Player"
            DispatchQueue.main.async {
                guard let content = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true })?.contentView else { return }
                content.setAccessibilityLabel(title)
                guard let columns = content.firstSubview(of: NSSplitView.self)?.arrangedSubviews, columns.count == 2 else { return }
                columns[0].setAccessibilityLabel(String(localized: "Sidebar"))
                columns[1].setAccessibilityLabel(title)
            }
        }
        .alert("Your saved loops couldn’t be opened, so the app started fresh. The old file was kept.", isPresented: $showsDamagedStateAlert) {
            Button("OK") {}
        }
        .onAppear { showsDamagedStateAlert = app.store.recoveredFromDamage }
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

    @ViewBuilder
    private var content: some View {
        if browser.roots.isEmpty {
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

    /// The sidebar's width is remembered once the user stops dragging (§6).
    private func saveSidebarWidth(_ width: CGFloat) {
        guard width >= 180, width != sidebarWidth else { return }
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
        Task {
            try? await Task.sleep(for: .seconds(4))
            showsDropHint = false
        }
        return false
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
    func firstSubview<View: NSView>(of type: View.Type) -> View? {
        for subview in subviews {
            if let match = subview as? View ?? subview.firstSubview(of: type) { return match }
        }
        return nil
    }
}
