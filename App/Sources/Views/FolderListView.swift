import PlayerCore
import SwiftUI

/// The folder list, which is the queue (docs/design/v2-simple.md §1.2): subfolders first, then the audio files.
/// Double-click or Return opens a folder or plays a file and the files after it.
struct FolderListView: View {
    enum Item: Hashable {
        case folder(URL)
        case file(Track)
    }

    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @Environment(PlayerController.self) private var player
    @State private var selection: Item?

    var body: some View {
        List(selection: $selection) {
            ForEach(browser.contents.folders, id: \.self) { folder in
                FolderRow(folder: folder, fileCount: browser.fileCounts[folder]).tag(Item.folder(folder))
            }
            ForEach(browser.contents.files) { file in
                FileRow(
                    file: file, length: browser.durations[file.id],
                    cantPlay: browser.unreadable.contains(file.id) || player.unplayable.contains(file.id),
                    isCurrent: player.currentTrack?.id == file.id
                )
                .tag(Item.file(file))
                .onAppear { browser.wantsLength(of: file) }
            }
        }
        .environment(\.defaultMinListRowHeight, 32)
        .contextMenu(forSelectionType: Item.self) { _ in
        } primaryAction: { items in
            guard let item = items.first else { return }
            switch item {
            case .folder(let folder): browser.show(folder)
            case .file(let file): app.play(file)
            }
        }
        .accessibilityLabel(browser.folder?.lastPathComponent ?? String(localized: "Files"))
        .accessibilityIdentifier("folder.list")
        .onChange(of: browser.folder) { selection = nil }
        // A file that's gone (moved or deleted): the list is read again (§3).
        .onChange(of: player.lastFailure) { _, failure in if failure?.isMissing == true { browser.refresh() } }
    }
}

private struct FolderRow: View {
    let folder: URL
    let fileCount: Int?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 20)
            Text(folder.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let fileCount { Text(Formatting.fileCount(fileCount)).foregroundStyle(.secondary).monospacedDigit() }
            Image(systemName: "chevron.forward").foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text([folder.lastPathComponent, String(localized: "folder"), fileCount.map(Formatting.fileCount)].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isButton) // Return or a double-click opens it
    }
}

private struct FileRow: View {
    let file: Track
    let length: TimeInterval?
    let cantPlay: Bool
    let isCurrent: Bool
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player

    /// The current file's loops change as they're edited (observed here, so only its row follows the edits); the
    /// others' only change while they're current.
    private var loopCount: Int {
        (isCurrent ? player.currentLoops : app.store.loops(for: file))?.sections.count ?? 0
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 20)
            Text(file.name)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .help(file.name)
            Spacer()
            if loopCount > 0 {
                Text(Formatting.loopCount(loopCount))
                    .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.quaternary, in: .capsule)
            }
            if cantPlay {
                Text("Can’t play this file").foregroundStyle(.secondary)
            } else if let length {
                Text(Formatting.duration(length)).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .opacity(cantPlay ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isButton) // Return or a double-click plays it
    }

    /// "02 At the Station, 2 minutes 10 seconds, 3 loops, playing" (§5).
    private var label: String {
        var parts = [file.name]
        if let length, !cantPlay {
            parts.append(Duration.seconds(length.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
        }
        if loopCount > 0 { parts.append(Formatting.loopCount(loopCount)) }
        if isCurrent { parts.append(String(localized: "playing")) }
        if cantPlay { parts.append(String(localized: "can’t play this file")) }
        return parts.joined(separator: ", ")
    }
}
