import PlayerCore
import SwiftUI

/// Settings window: General, Library and Downloads tabs (docs/research/android-ui.md B12,
/// docs/design/youtube-download.md §3.6).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettingsView() }
            Tab("Library", systemImage: "music.note.house") { LibrarySettingsView() }
            Tab("Downloads", systemImage: "arrow.down.circle") { DownloadsSettingsView() }
        }
        .frame(width: 520)
        .scenePadding()
    }
}

private struct GeneralSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = settings
        @Bindable var updates = app.updates
        Form {
            Section("Display") {
                Toggle("Show artwork in song lists", isOn: $settings.showsArtworkInLists)
                Toggle("Show file names instead of song titles", isOn: $settings.showsFileNames)
            }
            Section("Playback") {
                Toggle("Pause when headphones are disconnected", isOn: $settings.pausesWhenHeadphonesDisconnect)
            }
            Section("Playlists") {
                Toggle("Add new songs to the beginning of playlists", isOn: $settings.addsSongsToPlaylistStart)
                Toggle("Warn before adding duplicate songs", isOn: $settings.warnsAboutDuplicates)
            }
            Section("Updates") {
                Toggle("Automatically check for updates", isOn: $updates.automaticallyChecks)
                    .accessibilityIdentifier("settings.updates.automatic")
                Toggle("Include pre-releases", isOn: $updates.includesPrereleases)
                    .accessibilityIdentifier("settings.updates.prereleases")
                LabeledContent {
                    Button("Check Now") { updates.checkNow() }
                        .disabled(updates.isChecking)
                        .accessibilityIdentifier("settings.updates.checkNow")
                } label: {
                    if let lastCheck = updates.lastCheck {
                        Text("Last checked: \(lastCheck.formatted(.relative(presentation: .named)))")
                    } else {
                        Text("Not checked yet")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true) // the window fits each pane: nothing cut off at the bottom
    }
}

private struct LibrarySettingsView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(Navigator.self) private var navigator
    @State private var selectedFolder: LibraryModel.ResolvedFolder.ID?
    @State private var selectedExcluded: URL?
    @State private var folderToRemove: LibraryModel.ResolvedFolder?

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                List(selection: $selectedFolder) {
                    ForEach(library.folders) { folder in
                        HStack {
                            Image(systemName: "folder")
                            Text(FolderAccess.displayPath(folder.url))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !folder.isAvailable {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.yellow)
                                    .help("Folder not found")
                            }
                            Text(songCount(in: folder.url))
                                .foregroundStyle(.secondary)
                        }
                        .tag(folder.id)
                    }
                }
                .frame(minHeight: 90)
                HStack(spacing: 4) {
                    Button { FolderPicker.addFolder(to: library) } label: { Image(systemName: "plus").frame(width: 16, height: 16) }
                        .accessibilityLabel("Add Folder")
                    Button { folderToRemove = library.folders.first { $0.id == selectedFolder } } label: { Image(systemName: "minus").frame(width: 16, height: 16) }
                        .accessibilityLabel("Remove Folder")
                        .disabled(selectedFolder == nil)
                    Spacer()
                    Button("Rescan Library") { library.scan(announcing: true) }
                        .disabled(library.isScanning)
                }
                .controlSize(.small)
            } header: {
                Text("Music Folders")
            } footer: {
                Text("Changes in your music folders are detected automatically. Rescan if something looks out of date.")
                    .foregroundStyle(.secondary)
            }

            Section("Excluded Folders") {
                if library.ignoredFolders.isEmpty {
                    Text("Folders excluded from scanning will appear here.")
                        .foregroundStyle(.secondary)
                } else {
                    List(library.ignoredFolders, id: \.self, selection: $selectedExcluded) { url in
                        Text(FolderAccess.displayPath(url)).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(minHeight: 60)
                }
                HStack(spacing: 4) {
                    Button { excludeFolder() } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Exclude Folder")
                    Button {
                        if let url = selectedExcluded { Task { await library.include(url) } }
                        selectedExcluded = nil
                    } label: { Image(systemName: "minus") }
                        .accessibilityLabel("Include Folder Again")
                        .disabled(selectedExcluded == nil)
                }
                .controlSize(.small)
            }

            Section("Filtering") {
                Stepper(value: $settings.minimumSongDuration, in: AppSettings.minimumSongDurationRange) {
                    HStack {
                        Text("Ignore songs shorter than")
                        TextField("Seconds", value: $settings.minimumSongDuration, format: .number)
                            .frame(width: 44)
                            .multilineTextAlignment(.trailing)
                            .labelsHidden()
                        Text("seconds")
                    }
                }
                .onChange(of: settings.minimumSongDuration) { library.minimumDurationDidChange() }
            }

            if library.missingTrackCount > 0 {
                Section("Missing Files") {
                    HStack {
                        Text("^[\(library.missingTrackCount) song](inflect: true) can’t be found.")
                        Spacer()
                        Button("Review…") { navigator.isMissingFilesPresented = true }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true) // the window fits each pane: nothing cut off at the bottom
        .confirmationDialog(
            folderToRemove.map { LibraryText.removeFolderTitle($0.url.lastPathComponent) } ?? "",
            isPresented: Binding(get: { folderToRemove != nil }, set: { if !$0 { folderToRemove = nil } }),
            presenting: folderToRemove
        ) { folder in
            Button("Remove", role: .destructive) { Task { await library.removeFolder(folder) } }
        } message: { _ in
            Text(LibraryText.removeFolderMessage)
        }
    }

    private func songCount(in folder: URL) -> String {
        let count = library.index.trackCount(inFolder: folder)
        return count.formatted() + " " + String(localized: count == 1 ? "song" : "songs")
    }

    private func excludeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = String(localized: "Exclude")
        panel.directoryURL = library.folders.first?.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await library.exclude(url) }
    }
}
