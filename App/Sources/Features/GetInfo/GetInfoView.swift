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
                    Form { TagFields(draft: $draft, placeholderTitle: track?.fileNameWithoutExtension ?? "", showsComment: true) }
                        .formStyle(.columns)
                        .padding(.horizontal, 20)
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
        guard !edit.isEmpty else { return dismiss() }
        guard canEdit else {
            saveError = String(localized: "This file format doesn’t support editing tags.")
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await TagWriter().write(edit, to: track.url)
            // Re-read the file and store its tags exactly (so cleared fields are cleared in the library too).
            try await LibraryEntryRefresh.refresh(track, in: app)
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
