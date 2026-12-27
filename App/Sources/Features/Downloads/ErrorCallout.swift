import AppKit
import DownloadCore
import SwiftUI

/// An error with a short title, a plain message, recovery buttons and a Show Details disclosure (brief §6).
/// Used inline in the download sheet and in Downloads rows. Takes plain values and closures (no environment reads).
struct ErrorCallout: View {
    let error: DownloadError
    var compact = false
    var perform: (DownloadError.Recovery) -> Void = { _ in }
    @State private var showsDetails = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(error.title)
                    .font(compact ? .callout.weight(.semibold) : .headline)
                Text(error.message)
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(error.recoveries, id: \.self) { recovery in
                        Button(recovery.title) { perform(recovery) }
                            .controlSize(compact ? .small : .regular)
                    }
                    Button(showsDetails ? "Hide Details" : "Show Details") { showsDetails.toggle() }
                        .buttonStyle(.link)
                        .controlSize(.small)
                        .accessibilityIdentifier("download.error.details")
                }
                if showsDetails {
                    ErrorDetails(text: error.details.text)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(compact ? 8 : 10)
        .background(.yellow.opacity(0.08), in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.yellow.opacity(0.35)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(error.title). \(error.message)"))
        .accessibilityIdentifier("download.error")
    }
}

/// Monospaced, selectable details with Copy Details.
private struct ErrorDetails: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                Text(text)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
            .frame(maxHeight: 140)
            .background(.background, in: .rect(cornerRadius: 4))
            Button("Copy Details") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            .controlSize(.small)
            .accessibilityIdentifier("download.error.copy")
        }
    }
}

extension DownloadError.Recovery {
    var title: LocalizedStringKey {
        switch self {
        case .retry: "Try Again"
        case .openOnYouTube: "Open on YouTube"
        case .updateDownloader: "Update Downloader"
        case .chooseFolder: "Choose Folder…"
        case .showInFinder: "Show in Finder"
        case .reinstallComponents: "Set Up Again"
        }
    }
}
