import PlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// Get Info: edit a song's tags (written to the file) and see file details (docs/research/android-ui.md B13).
struct GetInfoView: View {
    let trackID: Track.ID

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var tab: InfoTab = .details
    @State private var original: TagDraft?
    @State private var draft = TagDraft()
    @State private var isSaving = false
    @State private var saveError: String?

    enum InfoTab: Hashable { case details, artwork, lyrics, file }

    private var track: Track? { app.track(trackID) }
    private var canEdit: Bool { track.map { TagWriter.canEdit($0.url) } ?? false }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Section", selection: $tab) {
                Text("Details").tag(InfoTab.details)
                Text("Artwork").tag(InfoTab.artwork)
                Text("Lyrics").tag(InfoTab.lyrics)
                Text("File").tag(InfoTab.file)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Group {
                switch tab {
                case .details: DetailsTab(draft: $draft, placeholderTitle: track?.fileNameWithoutExtension ?? "")
                case .artwork: ArtworkTab(draft: $draft)
                case .lyrics: LyricsTab(lyrics: $draft.lyrics)
                case .file: if let track { FileTab(track: track) }
                }
            }
            .disabled(isSaving || (!canEdit && tab != .file))
            .frame(height: 330)

            if !canEdit, tab != .file {
                Text("This file format doesn’t support editing tags.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            footer
        }
        .frame(width: 540)
        .task { await load() }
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
        guard !edit.isEmpty else { return dismiss() }
        guard canEdit else {
            saveError = String(localized: "This file format doesn’t support editing tags.")
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await TagWriter().write(edit, to: track.url)
            try await refreshLibraryEntry(for: track)
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Re-reads the edited file and stores its tags exactly (so cleared fields are cleared in the library too).
    private func refreshLibraryEntry(for track: Track) async throws {
        let metadata = try await MetadataReader().read(track.url)
        let values = try track.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileIdentifierKey])
        let stamp = FileStamp(size: Int64(values.fileSize ?? 0), modifiedAt: values.contentModificationDate ?? .now)
        let file = ScannedFile(url: track.url, stamp: stamp, metadata: metadata, fileID: values.fileIdentifier)
        try await app.database.replaceMetadata(of: track.id, with: file)
        await app.artwork.invalidate(track.url)
        await app.library.reloadTracks()
    }
}

/// Editable copy of a song's tags.
struct TagDraft: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var albumArtist = ""
    /// Comma-separated genres ("Rock, Indie").
    var genres = ""
    var trackNumber = ""
    var discNumber = ""
    var comment = ""
    var lyrics = ""
    var artwork: Data?

    init() {}

    init(track: Track, lyrics: String?, artwork: Data?) {
        let m = track.metadata
        title = m.title ?? ""
        artist = m.artist ?? ""
        album = m.album ?? ""
        albumArtist = m.albumArtist ?? ""
        genres = m.genres.joined(separator: ", ")
        trackNumber = m.trackNumber.map(String.init) ?? ""
        discNumber = m.discNumber.map(String.init) ?? ""
        comment = m.comment ?? ""
        self.lyrics = lyrics ?? ""
        self.artwork = artwork
    }

    /// The changes from `original`, field by field; empty text removes a field.
    func edit(comparedTo original: TagDraft) -> TagEdit {
        var edit = TagEdit()
        func text(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if title != original.title { edit.title = .some(text(title)) }
        if artist != original.artist { edit.artist = .some(text(artist)) }
        if album != original.album { edit.album = .some(text(album)) }
        if albumArtist != original.albumArtist { edit.albumArtist = .some(text(albumArtist)) }
        if genres != original.genres {
            edit.genres = genres.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if trackNumber != original.trackNumber { edit.trackNumber = .some(Int(trackNumber)) }
        if discNumber != original.discNumber { edit.discNumber = .some(Int(discNumber)) }
        if comment != original.comment { edit.comment = .some(text(comment)) }
        if lyrics != original.lyrics { edit.lyrics = .some(lyrics.isEmpty ? nil : lyrics) }
        if artwork != original.artwork { edit.artwork = artwork.map { .replace($0) } ?? .remove }
        return edit
    }
}

private struct DetailsTab: View {
    @Binding var draft: TagDraft
    let placeholderTitle: String

    var body: some View {
        Form {
            TextField("Title", text: $draft.title, prompt: Text(placeholderTitle))
            TextField("Artist", text: $draft.artist)
            TextField("Album", text: $draft.album)
            TextField("Album Artist", text: $draft.albumArtist)
            TextField("Genre", text: $draft.genres, prompt: Text("Rock, Indie"))
            LabeledContent("Track") {
                HStack {
                    TextField("Track", text: digits($draft.trackNumber)).labelsHidden().frame(width: 56)
                    Text("Disc").foregroundStyle(.secondary)
                    TextField("Disc", text: digits($draft.discNumber)).labelsHidden().frame(width: 56)
                    Spacer()
                }
            }
            LabeledContent("Comment") {
                TextEditor(text: $draft.comment)
                    .font(.body)
                    .frame(height: 54)
                    .scrollContentBackground(.hidden)
                    .background(.background, in: .rect(cornerRadius: 4))
            }
        }
        .formStyle(.columns)
        .padding(.horizontal, 20)
    }

    private func digits(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { binding.wrappedValue = String($0.filter(\.isNumber).prefix(4)) })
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
            .dropDestination(for: Data.self) { items, _ in
                guard let data = items.first, NSImage(data: data) != nil else { return false }
                draft.artwork = data
                return true
            }
            .onPasteCommand(of: [.image]) { providers in
                _ = providers.first?.loadDataRepresentation(for: .image) { @Sendable data, _ in
                    guard let data, NSImage(data: data) != nil else { return }
                    Task { @MainActor in draft.artwork = data }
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
        panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              let image = NSImage(data: data) else { return }
        // Store as JPEG or PNG, which every tag format supports.
        if url.pathExtension.lowercased() == "png" || url.pathExtension.lowercased().hasPrefix("jp") {
            draft.artwork = data
        } else if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) {
            draft.artwork = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
        }
    }
}

private struct LyricsTab: View {
    @Binding var lyrics: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $lyrics)
                .font(.body)
                .frame(height: 280)
                .overlay(alignment: .topLeading) {
                    if lyrics.isEmpty {
                        Text("Lyrics").foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false)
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
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            LabeledContent("File Name", value: track.fileName)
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
