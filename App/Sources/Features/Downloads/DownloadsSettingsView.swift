import AppKit
import DownloadCore
import PlayerCore
import SwiftUI

/// Settings › Downloads (docs/design/youtube-download.md §3.6).
struct DownloadsSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var confirmsRemove = false

    var body: some View {
        let downloads = app.downloads
        @Bindable var bindable = downloads
        Form {
            Section("Save To") {
                LabeledContent("Default folder") {
                    HStack {
                        Text(downloads.defaultFolder.map { FolderAccess.displayPath($0.url) } ?? String(localized: "None"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…", action: chooseFolder)
                    }
                }
                Text("Songs are saved as AAC (.m4a) in the best quality YouTube offers, without re-encoding.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Downloader") {
                LabeledContent("Components") {
                    Text(componentsText(downloads.toolStatus)).foregroundStyle(.secondary).textSelection(.enabled)
                        .accessibilityIdentifier("downloads.settings.components")
                }
                LabeledContent("Last checked") {
                    HStack {
                        Text(downloads.lastUpdateCheck.map { $0.formatted(.relative(presentation: .named)) } ?? String(localized: "Never"))
                            .foregroundStyle(.secondary)
                        if downloads.isUpdating { ProgressView().controlSize(.small) }
                        Button("Check Now") { Task { await downloads.update(install: downloads.updatesAutomatically) } }
                            .disabled(downloads.isUpdating || downloads.toolStatus?.isInstalled != true)
                    }
                }
                if let message = downloads.updateMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                Picker("Update channel", selection: $bindable.channel) {
                    Text("Nightly (recommended)").tag(UpdateChannel.nightly)
                    Text("Stable").tag(UpdateChannel.stable)
                }
                Toggle("Update automatically", isOn: $bindable.updatesAutomatically)
                    .accessibilityIdentifier("downloads.settings.autoUpdate")
                Text("YouTube changes often, so the downloader updates itself (at most once a day, only when you use downloads). yt-dlp recommends nightly builds for regular users.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Remove Downloader Components (\(ByteCountFormatter.string(fromByteCount: downloads.toolStatus?.sizeBytes ?? 0, countStyle: .file)))…") {
                        confirmsRemove = true
                    }
                    .disabled(downloads.toolStatus?.isInstalled != true || downloads.activeCount > 0)
                }
            }

            Section("Acknowledgements") {
                AcknowledgementRow(name: "yt-dlp", license: "The Unlicense (the macOS build bundles GPLv3+ components)",
                                   url: "https://github.com/yt-dlp/yt-dlp")
                AcknowledgementRow(name: "yt-dlp-ejs", license: "The Unlicense", url: "https://github.com/yt-dlp/ejs")
                AcknowledgementRow(name: "QuickJS-NG", license: "MIT License", url: "https://github.com/quickjs-ng/quickjs")
                Text("Download only content you have the right to download, for personal use. Copy-protected (DRM) content isn’t supported.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true) // the window fits the pane (see SettingsView)
        .task { await downloads.refreshStatus() }
        .confirmationDialog(String(localized: "Remove the downloader components?"), isPresented: $confirmsRemove) {
            Button("Remove", role: .destructive) { Task { await downloads.removeComponents() } }
        } message: {
            Text("They’re downloaded again the next time you download from YouTube. Your songs aren’t affected.")
        }
    }

    private func componentsText(_ status: ToolStatus?) -> String {
        guard let status else { return String(localized: "Checking…") }
        guard status.isReachable else { return String(localized: "The downloader couldn’t be started") }
        guard status.isInstalled else { return String(localized: "Not set up (downloaded on first use)") }
        return "yt-dlp \(status.downloaderVersion ?? "?") · \(status.runtimeName) \(status.runtimeVersion ?? "?")"
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Choose")
        panel.directoryURL = app.downloads.defaultFolder?.url ?? FolderAccess.userMusicFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        app.downloads.remember(app.downloads.folder(fromPanel: url))
    }
}

private struct AcknowledgementRow: View {
    let name: String
    let license: String
    let url: String

    var body: some View {
        LabeledContent {
            if let link = URL(string: url) { Link("Source", destination: link) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(license).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
