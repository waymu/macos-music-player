import PlayerCore
import SwiftUI

/// The sidebar: library sections and playlists (docs/research/android-ui.md B2).
struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var navigator
    @Environment(PlaylistsModel.self) private var playlists
    @State private var playlistToDelete: Playlist?

    var body: some View {
        @Bindable var navigator = navigator
        List(selection: $navigator.selection) {
            Section("Library") {
                ForEach(SidebarItem.libraryItems, id: \.self) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .tag(item)
                }
                if app.downloads.hasSessionDownloads {
                    DownloadsSidebarRow(isActive: app.downloads.activeCount > 0, failures: app.downloads.failedCount)
                        .tag(SidebarItem.downloads)
                }
            }
            Section("Playlists") {
                ForEach(playlists.playlists) { playlist in
                    // Rows get plain values and closures, never environment objects (TEAM.md stability rule 1).
                    PlaylistSidebarRow(
                        playlist: playlist,
                        isRenaming: navigator.renamingPlaylistID == playlist.id,
                        rename: { [playlists] name throws(PlaylistsModel.RenameError) in try await playlists.rename(playlist.id, to: name) },
                        endRenaming: { [navigator] in navigator.renamingPlaylistID = nil }
                    )
                        .tag(SidebarItem.playlist(playlist.id))
                        .contextMenu { contextMenu(for: playlist) }
                        .dropDestination(for: TrackDragPayload.self) { payloads, _ in
                            let ids = payloads.flatMap(\.trackIDs)
                            Task { await app.addToPlaylist(ids, playlist: playlist.id) }
                            return !ids.isEmpty
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { SidebarFooter() }
        .onDeleteCommand {
            if case .playlist(let id) = navigator.selection { playlistToDelete = playlists.playlist(id) }
        }
        .confirmationDialog(
            playlistToDelete.map { String(localized: "Delete the playlist “\($0.name)”?") } ?? "",
            isPresented: Binding(get: { playlistToDelete != nil }, set: { if !$0 { playlistToDelete = nil } }),
            presenting: playlistToDelete
        ) { playlist in
            Button("Delete", role: .destructive) {
                Task { await playlists.delete([playlist.id]) }
                if navigator.selection == .playlist(playlist.id) { navigator.selection = .songs }
            }
        } message: { _ in
            Text("The songs stay in your library.")
        }
    }

    @ViewBuilder
    private func contextMenu(for playlist: Playlist) -> some View {
        let isEmpty = playlist.trackCount == 0
        Button("Play") { Task { app.play(await trackIDs(playlist), in: .playlist(playlist.id, name: playlist.name)) } }
            .disabled(isEmpty)
        Button("Shuffle") { Task { app.shuffle(await trackIDs(playlist), in: .playlist(playlist.id, name: playlist.name)) } }
            .disabled(isEmpty)
        Button("Play Next") { Task { app.playNext(await trackIDs(playlist)) } }
            .disabled(isEmpty)
        Button("Add to Queue") { Task { app.addToQueue(await trackIDs(playlist)) } }
            .disabled(isEmpty)
        Divider()
        Button("Rename") { navigator.renamingPlaylistID = playlist.id }
        Button("Export Playlist…") { PlaylistExporter.export(playlist, app: app) }
        Divider()
        Button("Delete Playlist…") { playlistToDelete = playlist }
    }

    private func trackIDs(_ playlist: Playlist) async -> [Track.ID] {
        await playlists.entries(of: playlist.id).map(\.trackID)
    }
}

/// A playlist row with inline renaming (Return commits, Esc cancels).
private struct PlaylistSidebarRow: View {
    let playlist: Playlist
    let isRenaming: Bool
    let rename: (String) async throws(PlaylistsModel.RenameError) -> Void
    let endRenaming: () -> Void
    @State private var draftName = ""
    @State private var renameError: PlaylistsModel.RenameError?
    @FocusState private var isFocused: Bool

    var body: some View {
        Label {
            if isRenaming {
                TextField("Playlist Name", text: $draftName)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit(commit)
                    .onExitCommand { endRenaming() }
                    .onAppear {
                        draftName = playlist.name
                        isFocused = true
                    }
                    .onChange(of: isFocused) { _, focused in if !focused, isRenaming { commit() } }
            } else {
                Text(playlist.name)
            }
        } icon: {
            Image(systemName: playlist.isFavorites ? "heart" : "music.note.list")
        }
        .alert(isPresented: Binding(get: { renameError != nil }, set: { if !$0 { renameError = nil } }), error: renameError) {
            Button("OK") { isFocused = true }
        }
    }

    private func commit() {
        let name = draftName
        Task {
            do throws(PlaylistsModel.RenameError) {
                try await rename(name)
                endRenaming()
            } catch {
                renameError = error
            }
        }
    }
}

/// Scanning / missing-files status, and the "+" menu (New Playlist, Add Folder…).
private struct SidebarFooter: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(Navigator.self) private var navigator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if library.isScanning {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(LibraryText.scanStatus(library.scanProgress)).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("sidebar.scanning")
            } else if let summary = library.scanSummary {
                Label(LibraryText.scanSummary(summary), systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("sidebar.scanSummary")
            }
            if library.missingTrackCount > 0 {
                Button {
                    navigator.isMissingFilesPresented = true
                } label: {
                    Label("Missing Files (\(library.missingTrackCount))", systemImage: "exclamationmark.triangle.fill")
                        .symbolRenderingMode(.multicolor)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Menu {
                Button("New Playlist") { Task { await app.newPlaylist() } }
                Button("Import Playlist…") { PlaylistImporter.run(app: app) }
                Divider()
                Button("Add Folder…") { FolderPicker.addFolder(to: library) }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("New Playlist or Folder")
            .accessibilityLabel("Add")
            .accessibilityIdentifier("sidebar.add")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

/// "Downloads", with a small spinner while a download runs and a badge for failures. Plain values only.
private struct DownloadsSidebarRow: View {
    let isActive: Bool
    let failures: Int

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text("Downloads")
                if isActive { ProgressView().controlSize(.mini).accessibilityLabel("Downloading") }
            }
        } icon: {
            Image(systemName: "arrow.down.circle")
        }
        .badge(failures)
        .accessibilityIdentifier("sidebar.downloads")
    }
}
