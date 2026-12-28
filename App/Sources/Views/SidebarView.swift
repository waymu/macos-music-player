import PlayerCore
import SwiftUI

/// The sidebar (docs/design/v2-simple.md §1.2): the folders you added, under "Folders", as trees of the subfolders
/// that have audio below them. One click shows a folder's tracks; → / ← open and close it; the speaker marks where the
/// playing file is.
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser

    var body: some View {
        List(selection: Binding(get: { browser.selection }, set: { path in
            if let path { browser.show(URL(fileURLWithPath: path, isDirectory: true)) }
        })) {
            Section {
                ForEach(browser.roots) { root in
                    if let scan = root.scan {
                        FolderNode(folder: scan)
                    } else {
                        RootRow(root: root).tag(root.id)
                    }
                }
            } header: {
                // VoiceOver hears "Folders" from the list itself; the header's own group would be an unnamed one.
                Text("Folders").accessibilityHidden(true)
            }
        }
        .listStyle(.sidebar)
        // On the list itself, before the inset: otherwise its + button takes these too.
        .accessibilityLabel("Folders")
        .accessibilityIdentifier("sidebar.list")
        .contextMenu(forSelectionType: String.self) { paths in
            if let path = paths.first, browser.roots.contains(where: { $0.id == path }) {
                Button("Remove from Sidebar") { browser.remove(path) }
            }
        }
        // ⌫ removes the selected folder you added while the sidebar has focus (File › Remove from Sidebar).
        .focusedValue(\.sidebarFolder, browser.selection.flatMap { path in browser.roots.contains { $0.id == path } ? path : nil })
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button { FolderPanel.choose(for: app) } label: { Image(systemName: "plus").padding(4) }
                    .buttonStyle(.borderless)
                    .help("Add a folder")
                    .accessibilityLabel("Add Folder")
                    .accessibilityIdentifier("sidebar.add")
                Spacer()
            }
            .padding(.horizontal, 10).padding(.bottom, 8)
        }
    }
}

extension FocusedValues {
    /// The sidebar folder you added that's selected while the sidebar has focus: what File › Remove from Sidebar removes.
    @Entry var sidebarFolder: FolderBrowser.Root.ID?
}

/// A folder and, when it's open, the folders below it that have audio.
private struct FolderNode: View {
    let folder: ScannedFolder
    @Environment(FolderBrowser.self) private var browser
    @Environment(PlayerController.self) private var player

    var body: some View {
        let path = folder.url.libraryPath
        if folder.folders.isEmpty {
            label.tag(path)
        } else {
            DisclosureGroup(isExpanded: Binding(get: { browser.openFolders.contains(path) }, set: { isOpen in
                if isOpen { browser.openFolders.insert(path) } else { browser.openFolders.remove(path) }
            })) {
                ForEach(folder.folders, id: \.url) { AnyView(FolderNode(folder: $0)) }
            } label: {
                label
            }
            .tag(path)
        }
    }

    private var label: some View {
        let isPlaying = browser.showsPlayingMark(folder, playing: player.currentTrack)
        return HStack(spacing: 6) {
            Label(folder.name, systemImage: "folder").lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if isPlaying {
                // Not accent-coloured on the selection's accent background.
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundStyle(browser.selection == folder.url.libraryPath ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                    .accessibilityLabel("playing")
            }
        }
        .help(folder.name)
    }
}

/// A folder you added that isn't read yet, or can't be (§3).
private struct RootRow: View {
    let root: FolderBrowser.Root

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(root.name, systemImage: root.problem == nil ? "folder" : "questionmark.folder").lineLimit(1)
            if root.problem != nil {
                Text("Folder not found").font(.caption).foregroundStyle(.secondary)
            }
        }
        .opacity(root.problem == nil ? 1 : 0.6)
        .help(root.name)
    }
}
