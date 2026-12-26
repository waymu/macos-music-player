import AppKit
import DownloadCore
import PlayerCore
import SwiftUI

/// Download from YouTube… (docs/design/youtube-download.md §3.2–3.4). Presented by the main window with its
/// models passed in explicitly (sheets don't get the window's environment reliably, TEAM.md rule 1).
struct DownloadSheet: View {
    @State var model: DownloadSheetModel
    let dismiss: () -> Void
    @State private var confirmsLarge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Download from YouTube").font(.headline)
            content
            if let error = model.error, model.step != .setup {
                ErrorCallout(error: error, perform: recover)
            }
            footer
        }
        .padding(20)
        .frame(width: model.step == .review || model.step == .playlist ? 600 : 480)
        .onAppear { model.prepare() }
        .onDisappear { model.cancelWork() }
        .confirmationDialog(
            String(localized: "Download \(model.selectedItems.count) songs?"),
            isPresented: $confirmsLarge
        ) {
            Button("Download") { if model.download(confirmedLarge: true) { dismiss() } }
        } message: {
            Text("They download one at a time. You can keep using the app meanwhile.")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.step {
        case .link: LinkStep(model: model, submit: model.continueFromLink)
        case .setup, .installing: SetupStep(model: model)
        case .fetching:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Getting info…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .accessibilityIdentifier("download.fetching")
        case .review: ReviewStep(model: model)
        case .playlist: PlaylistStep(model: model)
        }
    }

    private var footer: some View {
        HStack {
            Spacer()
            Button("Cancel") {
                if model.isBusy { model.cancelWork() } else { dismiss() }
            }
            .keyboardShortcut(.cancelAction)
            switch model.step {
            case .link, .fetching:
                Button("Continue") { model.continueFromLink() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.linkText.trimmingCharacters(in: .whitespaces).isEmpty || model.isBusy)
                    .accessibilityIdentifier("download.continue")
            case .setup, .installing:
                Button("Set Up") { model.setUp() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("download.setup")
            case .review, .playlist:
                Button(model.existingTrack == nil ? "Download" : "Download Again") {
                    if model.download() { dismiss() } else if model.step == .playlist, model.selectedItems.count > 100 { confirmsLarge = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canDownload)
                .accessibilityIdentifier("download.start")
            }
        }
    }

    private func recover(_ recovery: DownloadError.Recovery) {
        switch recovery {
        case .retry: model.continueFromLink()
        case .openOnYouTube:
            if let url = model.parsedLink?.canonicalURL { NSWorkspace.shared.open(url) }
        case .updateDownloader:
            Task {
                await model.downloads.update(install: true)
                model.continueFromLink()
            }
        case .reinstallComponents: model.setUp(force: true)
        case .chooseFolder, .showInFinder: break
        }
    }
}

private struct LinkStep: View {
    @Bindable var model: DownloadSheetModel
    let submit: () -> Void
    @State private var canPaste = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Link", text: $model.linkText, prompt: Text("Paste a YouTube or YouTube Music link"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel("YouTube link")
                .accessibilityIdentifier("download.link")
            if canPaste, model.linkText.isEmpty {
                Button("Paste Link", systemImage: "doc.on.clipboard") {
                    // Read only on this explicit action (pasteboard privacy).
                    if let text = NSPasteboard.general.string(forType: .string) { model.linkText = text.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .controlSize(.small)
                .accessibilityIdentifier("download.pasteLink")
            }
        }
        .onAppear { focused = true }
        .task {
            // Detects whether there's a web link without reading the pasteboard's contents.
            let patterns = try? await NSPasteboard.general.detectedPatterns(for: [\.probableWebURL])
            canPaste = patterns?.contains(\.probableWebURL) == true
        }
    }
}

private struct SetupStep: View {
    let model: DownloadSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Set Up YouTube Downloads", systemImage: "arrow.down.circle").font(.title3.weight(.semibold))
            Text("Downloads need two free components, yt-dlp and QuickJS (about 40 MB). They’re downloaded once from their official GitHub pages and checked before use.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .installing(let progress) = model.step {
                ProgressView(value: progress?.fraction ?? 0) {
                    Text(progressText(progress)).font(.callout).monospacedDigit()
                }
                .accessibilityIdentifier("download.setup.progress")
            }
            if let error = model.error {
                ErrorCallout(error: error) { recovery in
                    if recovery == .retry { model.setUp() }
                }
            }
        }
    }

    private func progressText(_ progress: InstallProgress?) -> String {
        guard let progress, progress.totalBytes > 0 else { return String(localized: "Connecting…") }
        let done = ByteCountFormatter.string(fromByteCount: progress.completedBytes, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: progress.totalBytes, countStyle: .file)
        return String(localized: "\(done) of \(total)")
    }
}

private struct ReviewStep: View {
    @Bindable var model: DownloadSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                ArtworkPicker(artwork: $model.artwork, isLoading: model.isLoadingArtwork)
                Form { TagFields(draft: $model.draft) }
                    .formStyle(.columns)
            }
            SourceLine(title: model.info?.title ?? "", summary: model.sourceSummary, link: model.parsedLink?.canonicalURL)
            if let playlist = model.containingPlaylist {
                HStack(spacing: 6) {
                    Image(systemName: "music.note.list").foregroundStyle(.secondary)
                    Text("This link is in a playlist (\(playlist.items.count) songs).")
                    Button("Download All \(playlist.items.count) Instead") { model.switchToPlaylist() }
                        .buttonStyle(.link)
                }
                .font(.callout)
            }
            if let track = model.existingTrack {
                Label("You already downloaded this (“\(track.fileName)”).", systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("download.duplicate")
            }
            SaveToPicker(model: model)
        }
    }
}

private struct PlaylistStep: View {
    @Bindable var model: DownloadSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                ArtworkPicker(artwork: $model.artwork, isLoading: model.isLoadingArtwork)
                Form {
                    TextField("Album", text: $model.draft.album).accessibilityIdentifier("tag.album")
                    TextField("Album Artist", text: $model.draft.albumArtist).accessibilityIdentifier("tag.albumArtist")
                    TextField("Genre", text: $model.draft.genres, prompt: Text("Rock, Indie"))
                    LabeledContent("Year") {
                        HStack {
                            TextField("Year", text: Binding(get: { model.draft.year }, set: { model.draft.year = String($0.filter(\.isNumber).prefix(4)) }))
                                .labelsHidden().frame(width: 56)
                            Spacer()
                        }
                    }
                }
                .formStyle(.columns)
            }
            if let playlist = model.playlist {
                HStack {
                    Text(playlist.title ?? String(localized: "Playlist")).font(.callout.weight(.semibold))
                    Text("\(model.selectedItems.count) of \(playlist.items.count) selected").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Select All") { model.selectedItems = Set(playlist.items.map(\.id)) }.controlSize(.small)
                    Button("Select None") { model.selectedItems = [] }.controlSize(.small)
                }
                List(playlist.items) { item in
                    Toggle(isOn: Binding(
                        get: { model.selectedItems.contains(item.id) },
                        set: { if $0 { model.selectedItems.insert(item.id) } else { model.selectedItems.remove(item.id) } }
                    )) {
                        HStack {
                            Text("\(item.position)").monospacedDigit().foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
                            Text(item.title ?? item.id).lineLimit(1)
                            Spacer()
                            if let duration = item.duration { Text(Formatting.duration(duration)).monospacedDigit().foregroundStyle(.secondary) }
                        }
                    }
                    .accessibilityIdentifier("download.playlist.item")
                }
                .frame(height: 180)
                .listStyle(.bordered)
                Text("Each song’s title and artist are filled in from YouTube when it downloads. Fix them later with Get Info.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SaveToPicker(model: model)
        }
    }
}
