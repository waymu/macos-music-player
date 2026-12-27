import PlayerCore
import SwiftUI

/// Songs whose files can't be found (docs/research/android-ui.md B14).
struct MissingFilesView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingRemoval = false

    private var missing: [Track] {
        library.tracksByID.values.filter(\.isMissing).sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Missing Files").font(.headline)
            Text("These songs are in your library, but their files can’t be found. They may have been moved, renamed, or be on a disconnected drive.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Table(missing) {
                TableColumn("Title", value: \.displayTitle)
                TableColumn("Location") { track in
                    Text(FolderAccess.displayPath(track.folderURL))
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Remove from Library…", role: .destructive) { isConfirmingRemoval = true }
                    .disabled(missing.isEmpty)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 420)
        .confirmationDialog(
            String(localized: "Remove \(Formatting.songCount(missing.count)) from your library?"),
            isPresented: $isConfirmingRemoval
        ) {
            Button("Remove", role: .destructive) {
                Task {
                    await library.removeMissingTracks()
                    dismiss()
                }
            }
        } message: {
            Text("This can’t be undone.")
        }
    }
}
