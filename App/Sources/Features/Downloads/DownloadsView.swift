import AppKit
import DownloadCore
import PlayerCore
import SwiftUI

/// The Downloads list in the content column (docs/design/youtube-download.md §3.5). Session only.
struct DownloadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Read once here; rows and menus get plain values and closures (TEAM.md stability rule 1).
        let app = self.app
        let downloads = app.downloads
        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Songs you download from YouTube appear here."))
            } else {
                List {
                    ForEach(downloads.items) { item in
                        // Rows get plain values and closures, never environment objects (TEAM.md stability rule 1).
                        DownloadRow(item: item, perform: { action in Self.perform(action, on: item, app: app) })
                            .contextMenu {
                                // A folder check (cheap), not a library lookup: this runs whenever a row is drawn.
                                let inLibrary = item.savedURL.map { downloads.isInLibrary($0.deletingLastPathComponent()) } ?? false
                                Self.menu(for: item, inLibrary: inLibrary) { Self.perform($0, on: item, app: app) }
                            }
                    }
                }
                .listStyle(.inset)
                .accessibilityIdentifier("downloads.list")
            }
        }
        .navigationTitle("Downloads")
        .toolbar {
            ToolbarItem {
                Button("Clear Finished", systemImage: "xmark.circle") { downloads.clearFinished() }
                    .help("Clear Finished")
                    .disabled(!downloads.items.contains { $0.phase.isFinished })
            }
        }
    }

    @ViewBuilder
    private static func menu(for item: DownloadItem, inLibrary: Bool, perform: @escaping (DownloadRow.Action) -> Void) -> some View {
        if !item.phase.isFinished { Button("Cancel") { perform(.cancel) } }
        if case .failed = item.phase { Button("Try Again") { perform(.retry) } }
        if case .cancelled = item.phase { Button("Try Again") { perform(.retry) } }
        if item.savedURL != nil {
            // Songs saved outside the library (or shorter than the minimum duration) aren't in it.
            Button("Show in Library") { perform(.showInLibrary) }.disabled(!inLibrary)
            Button("Show in Finder") { perform(.showInFinder) }
            Button("Get Info") { perform(.getInfo) }.disabled(!inLibrary).accessibilityIdentifier("downloads.menu.getInfo")
        }
    }

    private static func perform(_ action: DownloadRow.Action, on item: DownloadItem, app: AppModel) {
        let downloads = app.downloads
        switch action {
        case .cancel: downloads.cancel(item.id)
        case .retry: downloads.retry(item.id)
        case .showInFinder:
            if let url = item.savedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        case .showInLibrary:
            if let id = track(for: item, in: app)?.id {
                app.navigator.show(.songs)
                app.navigator.reveal(id)
            }
        case .getInfo:
            if let id = track(for: item, in: app)?.id { app.getInfo(id) }
        case .recovery(let recovery):
            switch recovery {
            case .retry: downloads.retry(item.id)
            case .updateDownloader: downloads.updateAndRetry(item.id)
            case .openOnYouTube: if let url = URL(string: item.request.url) { NSWorkspace.shared.open(url) }
            case .showInFinder:
                NSWorkspace.shared.activateFileViewerSelecting([item.folderURL])
            case .chooseFolder, .reinstallComponents:
                app.navigator.downloadSheetRequest = DownloadSheetRequest(prefill: item.request.url)
            }
        }
    }

    private static func track(for item: DownloadItem, in app: AppModel) -> Track? {
        guard let url = item.savedURL else { return nil }
        let path = url.libraryPath
        return app.library.tracksByID.values.first { $0.url.libraryPath == path }
    }
}

/// One download: artwork, title — artist, and its status (progress, done, error callout, cancelled).
struct DownloadRow: View {
    enum Action {
        case cancel, retry, showInLibrary, showInFinder, getInfo
        case recovery(DownloadError.Recovery)
    }

    let item: DownloadItem
    let perform: (Action) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            artwork
            VStack(alignment: .leading, spacing: 4) {
                Text([item.title, item.artist].compactMap(\.self).joined(separator: " — "))
                    .lineLimit(1)
                status
            }
            Spacer(minLength: 0)
            buttons
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads.row")
    }

    private var artwork: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4).fill(.quaternary)
            if let data = item.artwork, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").foregroundStyle(.secondary)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var status: some View {
        switch item.phase {
        case .queued: statusText("Waiting")
        case .preparing: statusText("Getting info…")
        case .downloading(let progress):
            VStack(alignment: .leading, spacing: 2) {
                ProgressView(value: progress?.fraction ?? 0).progressViewStyle(.linear).frame(maxWidth: 260)
                    .accessibilityLabel("Download progress")
                Text(Self.progressText(progress)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        case .processing: statusText("Processing…")
        case .saving: statusText("Saving…")
        case .done:
            Label(String(localized: "Saved to \(item.folderName)"), systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("downloads.row.done")
        case .failed(let error):
            ErrorCallout(error: error, compact: true) { perform(.recovery($0)) }
        case .cancelled: statusText("Cancelled")
        }
    }

    private func statusText(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var buttons: some View {
        if !item.phase.isFinished {
            Button { perform(.cancel) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Cancel")
                .accessibilityLabel("Cancel Download")
        } else if case .cancelled = item.phase {
            Button { perform(.retry) } label: { Image(systemName: "arrow.clockwise.circle") }
                .buttonStyle(.borderless)
                .help("Try Again")
                .accessibilityLabel("Try Again")
        } else if item.savedURL != nil {
            Button { perform(.showInFinder) } label: { Image(systemName: "magnifyingglass.circle") }
                .buttonStyle(.borderless)
                .help("Show in Finder")
                .accessibilityLabel("Show in Finder")
        }
    }

    /// "2.1 of 3.6 MB · 5 s left".
    static func progressText(_ progress: DownloadProgress?) -> String {
        guard let progress else { return String(localized: "Starting…") }
        let done = ByteCountFormatter.string(fromByteCount: progress.downloadedBytes, countStyle: .file)
        var text = done
        if let total = progress.totalBytes {
            text = String(localized: "\(done) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))")
        }
        if let eta = progress.eta, eta > 0 {
            text += " · " + String(localized: "\(Duration.seconds(eta).formatted(.units(allowed: [.minutes, .seconds], width: .narrow))) left")
        }
        return text
    }
}
