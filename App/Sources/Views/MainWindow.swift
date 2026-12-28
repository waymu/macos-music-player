import AppKit
import PlayerCore
import SwiftUI

/// The sidebar's width (§1): 220 pt at first, then as you leave it, within 180–320 pt.
enum Sidebar {
    static let widths: ClosedRange<CGFloat> = 180...320

    static func firstWidth(saved: Double?) -> CGFloat {
        saved.map { min(max(CGFloat($0), widths.lowerBound), widths.upperBound) } ?? 220
    }
}

/// The window's one sidebar toggle (§1), next to its buttons whether the sidebar shows or not. The split view's own
/// moves with the sidebar's edge, and macOS 27 adds a second one while the sidebar is hidden; this one is ours.
final class SidebarToggle: NSTitlebarAccessoryViewController {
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

/// First launch, no folders (§3).
struct EmptyStateView: View {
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
struct ProblemView: View {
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
