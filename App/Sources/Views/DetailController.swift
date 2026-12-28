import AppKit
import PlayerCore
import SwiftUI

/// What the detail column shows (§1.3, §3): the track list, or, when there's no list to show, the first launch's
/// Add a Folder, a sidebar folder that's gone, "Select a folder" or "No audio files in this folder". The list is
/// AppKit's; the other states are a small hosted view that's in the column only while one of them shows.
@MainActor
final class DetailController: NSViewController {
    private let app: AppModel
    private lazy var list = TrackListController(app: app)
    private var state: NSHostingView<AnyView>?
    private var shown: Content?

    private enum Content: Equatable {
        case firstLaunch, problem(FolderBrowser.Root.ID, FolderBrowser.Root.Problem), noSelection, noFiles, tracks
    }

    init(app: AppModel) {
        self.app = app
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        view = NSView()
        follow({ [app] in Self.content(app.browser) }) { [weak self] in self?.show($0) }
    }

    private static func content(_ browser: FolderBrowser) -> Content {
        if !browser.hasFolders { return .firstLaunch }
        if let root = browser.selectedRoot, let problem = root.problem { return .problem(root.id, problem) }
        if browser.selection == nil { return .noSelection }
        if browser.tracks.isEmpty, !browser.isReading { return .noFiles }
        return .tracks
    }

    private func show(_ content: Content) {
        guard content != shown else { return }
        shown = content
        if content == .tracks {
            state?.removeFromSuperview()
            state = nil
            if list.parent == nil {
                addChild(list)
                fill(with: list.view)
            }
            list.view.isHidden = false
            return
        }
        list.view.isHidden = true
        let root = WindowLayoutController.withModels(stateView(content), app: app)
        if let state {
            state.rootView = root
        } else {
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            fill(with: host)
            state = host
        }
    }

    @ViewBuilder
    private func stateView(_ content: Content) -> some View {
        switch content {
        case .firstLaunch: EmptyStateView()
        case let .problem(id, problem):
            if let root = app.browser.roots.first(where: { $0.id == id }) { ProblemView(root: root, problem: problem) }
        case .noSelection: ContentUnavailableView("Select a folder", systemImage: "sidebar.left")
        case .noFiles: ContentUnavailableView("No audio files in this folder", systemImage: "folder")
        case .tracks: EmptyView()
        }
    }

    private func fill(with subview: NSView) {
        subview.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(subview)
        NSLayoutConstraint.activate([
            subview.leadingAnchor.constraint(equalTo: view.leadingAnchor), subview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            subview.topAnchor.constraint(equalTo: view.topAnchor), subview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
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
