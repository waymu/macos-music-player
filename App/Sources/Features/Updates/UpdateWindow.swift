import AppKit
import PlayerCore
import SwiftUI

/// The update window, like Sparkle's: what's new and Download / Skip This Version / Remind Me Later, or the answer to
/// a manual check (up to date, couldn't check).
struct UpdateView: View {
    enum State: Equatable {
        case checking
        case result(UpdatePolicy.Outcome)
    }

    let state: State
    let currentVersion: String
    let checker: UpdateChecker

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .checking:
            headline("Checking for Updates…")
            ProgressView().progressViewStyle(.linear)
            buttonRow { Button("Cancel") { checker.cancelManualCheck() }.accessibilityIdentifier("update.cancel") }
        case .result(.updateAvailable(let release)):
            headline("A new version of Simple Music Player is available.")
            message(Text("Simple Music Player \(release.version.description) is available — you have \(currentVersion)."))
            if !release.notes.isEmpty {
                ScrollView {
                    Text(UpdateNotes.attributed(release.notes))
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in UpdateNotes.opensLink(url) ? .systemAction : .discarded })
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(height: 180)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .accessibilityIdentifier("update.notes")
            }
            HStack {
                Button("Skip This Version") { checker.skip(release) }.accessibilityIdentifier("update.skip")
                Spacer()
                Button("Remind Me Later") { checker.closeWindow() }.accessibilityIdentifier("update.later")
                Button("Download") { checker.download(release) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("update.download")
            }
            .padding(.top, 4)
        case .result(.upToDate):
            headline("You’re up to date.")
            message(Text("Simple Music Player \(currentVersion) is the latest version."))
            okRow
        case .result(.failed(let error)):
            headline("Couldn’t check for updates.")
            message(Text(error.reason))
            okRow
        }
    }

    private func headline(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.headline).accessibilityIdentifier("update.title")
    }

    private func message(_ text: Text) -> some View {
        text.foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("update.message")
    }

    private var okRow: some View {
        buttonRow {
            Button("OK") { checker.closeWindow() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("update.ok")
        }
    }

    private func buttonRow(@ViewBuilder _ buttons: () -> some View) -> some View {
        HStack { Spacer(); buttons() }.padding(.top, 4)
    }
}

/// Release notes are Markdown: headings become bold lines and list items bullets; inline styles and links render.
enum UpdateNotes {
    /// Links in the notes open only on the web (no file:, app or custom schemes).
    static func opensLink(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    static func attributed(_ markdown: String) -> AttributedString {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? "" : "**\(title)**"
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return String(repeating: " ", count: line.count - trimmed.count) + "• " + trimmed.dropFirst(2)
            }
            return String(line)
        }
        let text = lines.joined(separator: "\n")
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(markdown)
    }
}

/// One update window, reused: AppKit owns it so the checker can show it from the menu or the automatic check.
@MainActor
final class UpdateWindowController {
    private let window: NSWindow
    private let host: NSHostingView<UpdateView>
    private unowned let checker: UpdateChecker

    init(checker: UpdateChecker) {
        self.checker = checker
        host = NSHostingView(rootView: UpdateView(state: .checking, currentVersion: checker.currentVersion, checker: checker))
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = String(localized: "Software Update")
        window.identifier = NSUserInterfaceItemIdentifier("softwareUpdate")
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
    }

    func show(_ state: UpdateView.State) {
        host.rootView = UpdateView(state: state, currentVersion: checker.currentVersion, checker: checker)
        window.setContentSize(host.fittingSize)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.close()
    }
}
