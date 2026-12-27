import AppKit
import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// The one window (docs/design/v2-simple.md §1): the header in the toolbar, the folder list, the practice bar.
struct MainWindow: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @State private var isDropTargeted = false
    /// "Drop the folder that holds your files…", for a few seconds after files were dropped.
    @State private var showsDropHint = false
    /// The saved state was damaged and set aside: said once, at launch (§3).
    @State private var showsDamagedStateAlert = false

    var body: some View {
        GeometryReader { window in
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if browser.root != nil {
                    PracticeBar(windowHeight: window.size.height) // its own divider on top sets its height
                }
            }
        }
        .frame(minWidth: 720, minHeight: 640)
        .background(WindowTitle(title: browser.root?.lastPathComponent ?? "Simple Music Player"))
        .toolbar(removing: .title)
        .toolbar { header }
        .alert("Your saved loops couldn’t be opened, so the app started fresh. The old file was kept.", isPresented: $showsDamagedStateAlert) {
            Button("OK") {}
        }
        .onAppear { showsDamagedStateAlert = app.store.recoveredFromDamage }
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { isDropTargeted = $0 }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 3).padding(4)
                    .overlay { Text("Drop to open this folder").font(.title3).padding(8).background(.regularMaterial, in: .capsule) }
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
        if let problem = browser.problem {
            ProblemView(problem: problem)
        } else if browser.root == nil {
            EmptyStateView()
        } else if browser.folder != nil, browser.contents.isEmpty, !browser.isReading {
            ContentUnavailableView {
                Label("No audio files in this folder", systemImage: "folder")
            } actions: {
                Button("Open Another Folder…") { FolderPanel.choose(for: app) }
            }
        } else {
            FolderListView()
        }
    }

    @ToolbarContentBuilder
    private var header: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            PathBar()
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Open Folder…") { FolderPanel.choose(for: app) }
                .labelStyle(.titleOnly)
                .accessibilityIdentifier("header.openFolder")
        }
    }

    private func drop(_ urls: [URL]) -> Bool {
        guard let url = urls.first else { return false }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            app.open(url)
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

/// Back, then the path from the opened folder down: each earlier name opens that folder (§1.1).
private struct PathBar: View {
    @Environment(FolderBrowser.self) private var browser

    var body: some View {
        let path = browser.path
        HStack(spacing: 6) {
            if browser.isInSubfolder {
                Button("Back", systemImage: "chevron.backward") { browser.goBack() }
                    .labelStyle(.iconOnly)
                    .help("Back")
                    .accessibilityIdentifier("header.back")
            }
            HStack(spacing: 4) {
                ForEach(Array(path.enumerated()), id: \.offset) { index, folder in
                    if index > 0 { Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary) }
                    if index == path.count - 1 {
                        Text(folder.lastPathComponent).fontWeight(.semibold).lineLimit(1)
                    } else {
                        Button(folder.lastPathComponent) { browser.show(folder) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityHint(Text("Goes to \(folder.lastPathComponent)"))
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("header.path")
        }
        .padding(.horizontal, 4)
    }
}

/// First launch, no folder (§3).
private struct EmptyStateView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 14) {
            Button {
                FolderPanel.choose(for: app)
            } label: {
                Label("Open a Folder with Your Audio Files", systemImage: "folder")
                    .font(.title2)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.extraLarge)
            .accessibilityIdentifier("empty.openFolder")
            Text("or drag a folder here").foregroundStyle(.secondary)
        }
    }
}

/// The folder is gone, or the Mac no longer lets the app read it (§3).
private struct ProblemView: View {
    let problem: FolderBrowser.Problem
    @Environment(AppModel.self) private var app

    var body: some View {
        ContentUnavailableView {
            switch problem {
            case .missing(let name): Label("Can’t find “\(name)”", systemImage: "questionmark.folder")
            case .noAccess(let name): Label("Open “\(name)” again to keep using it", systemImage: "lock")
            }
        } description: {
            if case .missing = problem {
                Text("It may have been moved or renamed, or its drive isn’t connected.")
            }
        } actions: {
            Button("Open Folder…") { FolderPanel.choose(for: app) }
        }
    }
}

/// The window's title is the opened folder's name (the Window menu, Mission Control), while the toolbar shows the
/// path instead of a title.
private struct WindowTitle: NSViewRepresentable {
    let title: String

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.title = title }
    }
}
