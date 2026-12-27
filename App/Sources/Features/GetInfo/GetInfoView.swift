import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// Get Info: edit a song's tags (written to the file) and see file details (docs/research/android-ui.md B13).
struct GetInfoView: View {
    let trackID: Track.ID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var tab: GetInfoTab = .details
    @State private var original: TagDraft?
    @State private var draft = TagDraft()
    @State private var isSaving = false
    @State private var saveError: String?


    private var track: Track? { app.track(trackID) }
    private var canEdit: Bool { track.map { TagWriter.canEdit($0.url) } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Section", selection: $tab) {
                Text("Details").tag(GetInfoTab.details)
                Text("Artwork").tag(GetInfoTab.artwork)
                Text("Lyrics").tag(GetInfoTab.lyrics)
                Text("File").tag(GetInfoTab.file)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Group {
                switch tab {
                case .details:
                    Form { TagFields(draft: $draft, placeholderTitle: track?.fileNameWithoutExtension ?? "", showsComment: true, index: app.library.index) }
                        .formStyle(.columns)
                        .padding(.horizontal, 20)
                case .artwork: ArtworkTab(draft: $draft)
                case .lyrics: LyricsTab(lyrics: $draft.lyrics)
                case .file: if let track { FileTab(track: track, baseName: $draft.fileName) }
                }
            }
            .disabled(isSaving || (!canEdit && tab != .file))
            .frame(height: 330, alignment: .top) // every tab starts under the tabs, so switching doesn't jump

            if !canEdit, tab != .file {
                Text("This file format doesn’t support editing tags.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            footer
        }
        .frame(width: 540)
        .task {
            tab = app.navigator.infoTab
            await load()
        }
        .alert("Couldn’t Save Changes", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
            Button("OK") {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, size: 48, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(track?.displayTitle ?? "").font(.headline).lineLimit(1)
                Text([track?.artist, track?.album].compactMap { $0 }.joined(separator: " — "))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(20)
    }

    private var footer: some View {
        HStack {
            if isSaving {
                ProgressView().controlSize(.small)
                Text("Saving…").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("OK") { Task { await save() } }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
        }
        .padding(20)
    }

    private func load() async {
        guard let track else { return }
        let lyrics = try? await app.database.lyrics(for: track.id)
        let artwork = track.metadata.hasArtwork ? await app.artwork.artworkData(for: track.url) : nil
        let loaded = TagDraft(track: track, lyrics: lyrics, artwork: artwork)
        original = loaded
        draft = loaded
    }

    private func save() async {
        guard let track, let original else { return dismiss() }
        let edit = draft.edit(comparedTo: original)
        let renamesFile = draft.fileName != original.fileName
        guard !edit.isEmpty || renamesFile else { return dismiss() }
        guard canEdit || edit.isEmpty else {
            saveError = String(localized: "This file format doesn’t support editing tags.")
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            if !edit.isEmpty {
                try await TagWriter().write(edit, to: track.url)
                // Re-read the file and store its tags exactly (so cleared fields are cleared in the library too).
                try await LibraryEntryRefresh.refresh(track, in: app)
            }
            if renamesFile {
                try await TrackFileRename.rename(track, to: draft.fileName, in: app)
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

private struct ArtworkTab: View {
    @Binding var draft: TagDraft

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                if let data = draft.artwork, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note").font(.system(size: 64)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 240, height: 240)
            .clipShape(.rect(cornerRadius: 8))
            // Any picture is accepted; it's stored as JPEG/PNG of a sensible size (the writers' formats).
            .dropDestination(for: Data.self) { items, _ in
                guard let data = items.first.flatMap(ArtworkNormalizer.normalized) else { return false }
                draft.artwork = data
                return true
            }
            .onPasteCommand(of: [.image]) { providers in
                _ = providers.first?.loadDataRepresentation(for: .image) { @Sendable data, _ in
                    guard let artwork = data.flatMap(ArtworkNormalizer.normalized) else { return }
                    Task { @MainActor in draft.artwork = artwork }
                }
            }
            HStack {
                Button("Choose Image…", action: chooseImage)
                Button("Remove Artwork") { draft.artwork = nil }
                    .disabled(draft.artwork == nil)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              let artwork = ArtworkNormalizer.normalized(data) else { return }
        draft.artwork = artwork
    }
}

private struct LyricsTab: View {
    @Binding var lyrics: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $lyrics)
                .font(.body)
                .editableTextArea()
                .frame(height: 280)
                .overlay(alignment: .topLeading) {
                    if lyrics.isEmpty {
                        Text("Lyrics").foregroundStyle(.tertiary).padding(.leading, 9).padding(.top, 4).allowsHitTesting(false)
                    }
                }
            Text("Plain text or synced LRC ([mm:ss.xx] per line).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
    }
}

private struct FileTab: View {
    let track: Track
    /// Editable name without the extension, which is kept (parity T-7).
    @Binding var baseName: String
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            LabeledContent("File Name") {
                HStack(spacing: 2) {
                    TextField("File Name", text: $baseName)
                        .labelsHidden()
                        .accessibilityIdentifier("getInfo.fileName")
                    if !track.url.pathExtension.isEmpty {
                        Text(".\(track.url.pathExtension)").foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Location") {
                HStack(spacing: 4) {
                    Text(FolderAccess.displayPath(track.folderURL)).lineLimit(1).truncationMode(.middle)
                    Button { app.showInFinder([track.id]) } label: { Image(systemName: "arrow.right.circle") }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                }
            }
            LabeledContent("Kind", value: UTType(filenameExtension: track.url.pathExtension)?.localizedDescription ?? track.formatName)
            LabeledContent("Duration", value: Duration.seconds(track.duration).formatted(.time(pattern: track.duration >= 3600 ? .hourMinuteSecond : .minuteSecond)))
            LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: track.stamp.size, countStyle: .file))
            if let bitRate = track.metadata.bitRate {
                LabeledContent("Bit Rate", value: "\(bitRate / 1000) kbps")
            }
            if let sampleRate = track.metadata.sampleRate {
                LabeledContent("Sample Rate", value: (sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1))) + " kHz")
            }
            if let channels = track.metadata.channelCount {
                LabeledContent("Channels", value: channels == 1 ? String(localized: "Mono") : channels == 2 ? String(localized: "Stereo") : "\(channels)")
            }
            LabeledContent("Date Added", value: track.dateAdded.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Date Modified", value: track.dateModified.formatted(date: .abbreviated, time: .shortened))
        }
        .formStyle(.columns)
        .padding(.horizontal, 20)
        .textSelection(.enabled)
    }
}

/// Renames a song's file from Get Info › File: same folder and extension, the library entry keeps its id.
enum TrackFileRename {
    nonisolated enum RenameError: LocalizedError, Equatable {
        case empty
        case invalidCharacter
        case exists(String)

        var errorDescription: String? {
            switch self {
            case .empty: String(localized: "The file name can’t be empty.")
            case .invalidCharacter: String(localized: "File names can’t contain “/” or “:”.")
            case .exists(let name): String(localized: "A file named “\(name)” already exists in this folder.")
            }
        }
    }

    /// The renamed file's URL, or `nil` when the name doesn't change.
    nonisolated static func destination(for url: URL, baseName: String) throws(RenameError) -> URL? {
        let name = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .empty }
        guard !name.contains("/"), !name.contains(":") else { throw .invalidCharacter }
        let ext = url.pathExtension
        let destination = url.deletingLastPathComponent().appending(path: ext.isEmpty ? name : "\(name).\(ext)")
        return destination.lastPathComponent == url.lastPathComponent ? nil : destination
    }

    @MainActor
    static func rename(_ track: Track, to baseName: String, in app: AppModel) async throws {
        guard let destination = try destination(for: track.url, baseName: baseName) else { return }
        // A case-only change names the same file on a case-insensitive volume.
        let isCaseOnly = destination.path.lowercased() == track.url.path.lowercased()
        if !isCaseOnly, FileManager.default.fileExists(atPath: destination.path) {
            throw RenameError.exists(destination.lastPathComponent)
        }
        try FileManager.default.moveItem(at: track.url, to: destination)
        try await app.database.moveTrack(track.id, to: destination)
        await app.artwork.invalidate(track.url)
        await app.library.reloadTracks()
    }
}
