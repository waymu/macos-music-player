import AppKit
import DownloadCore
import DownloadMetadata
import PlayerCore
import SwiftUI

/// 160 pt artwork with a menu (Choose Image…, Remove Artwork) and drop support.
struct ArtworkPicker: View {
    @Binding var artwork: Data?
    let isLoading: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                if let artwork, let image = NSImage(data: artwork) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "music.note").font(.system(size: 48)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 160, height: 160)
            .clipShape(.rect(cornerRadius: 8))
            .dropDestination(for: Data.self) { items, _ in
                guard let data = items.first, let square = ArtworkCropper.squareJPEG(from: data) else { return false }
                artwork = square
                return true
            }
            .accessibilityLabel(artwork == nil ? "No artwork" : "Artwork")
            Menu("Artwork") {
                Button("Choose Image…", action: choose)
                Button("Remove Artwork") { artwork = nil }.disabled(artwork == nil)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .controlSize(.small)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        artwork = ArtworkCropper.squareJPEG(from: data)
    }
}

/// The original YouTube title and what was detected, with Open on YouTube.
struct SourceLine: View {
    let title: String
    let summary: String
    let link: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).lineLimit(2).textSelection(.enabled)
            HStack(spacing: 6) {
                Text(summary).lineLimit(1)
                if let link {
                    Link("Open on YouTube", destination: link)
                }
            }
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("download.source")
    }
}

/// Save to: the last used folder, the library folders, Choose Folder…; plus the "not in your library" note.
struct SaveToPicker: View {
    @Bindable var model: DownloadSheetModel
    @State private var chosen: [SaveFolder] = []
    private static let chooseTag = "choose"

    private var options: [SaveFolder] {
        var seen = Set<String>()
        return ([model.downloads.lastFolder].compactMap(\.self) + model.downloads.libraryFolders + chosen + [model.folder].compactMap(\.self))
            .filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Save to:", selection: Binding(
                get: { model.folder?.id ?? "" },
                set: { id in
                    if id == Self.chooseTag { chooseFolder() } else { model.folder = options.first { $0.id == id } }
                }
            )) {
                if model.folder == nil { Text("Choose a Folder").tag("") }
                ForEach(options) { folder in
                    Label(folder.name, systemImage: "folder").tag(folder.id)
                }
                Divider()
                Text("Choose Folder…").tag(Self.chooseTag)
            }
            .fixedSize()
            .accessibilityIdentifier("download.saveTo")
            if let folder = model.folder, !model.isFolderInLibrary {
                Label("Songs saved here won’t appear in your library.", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Toggle("Add “\(folder.name)” to the library", isOn: $model.addsFolderToLibrary)
                    .font(.callout)
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose where to save downloaded songs.")
        panel.directoryURL = model.folder?.url ?? FolderAccess.userMusicFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let folder = model.downloads.folder(fromPanel: url)
        chosen.append(folder)
        model.folder = folder
    }
}
