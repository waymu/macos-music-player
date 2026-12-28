import PlayerCore
import SwiftUI

/// The track list (docs/design/v2-simple.md §1.3): every audio file under the selected folder, in Finder's order walked
/// depth-first. Double-click or Return plays a track, then the ones after it in this list, across subfolders.
struct TrackListView: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @Environment(PlayerController.self) private var player
    @State private var selection: Track.ID?
    /// The rows on screen (not observed: rows coming and going don't redraw the list), for remembering the top one.
    @State private var onScreen = RowsOnScreen()

    var body: some View {
        VStack(spacing: 0) {
            ColumnTitles()
            if browser.isReading {
                Text("Reading… \(browser.tracks.count) files")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 2)
                    .accessibilityIdentifier("tracks.reading")
            }
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(browser.tracks) { track in
                        TrackRow(
                            track: track, folder: browser.folderColumn(of: track), length: browser.durations[track.id],
                            cantPlay: browser.unreadable.contains(track.id) || player.unplayable.contains(track.id),
                            isCurrent: player.currentTrack?.id == track.id
                        )
                        .tag(track.id)
                        .id(track.id)
                        .onAppear {
                            browser.wantsLength(of: track)
                            onScreen.appeared(track.id, in: browser)
                        }
                        .onDisappear { onScreen.disappeared(track.id, in: browser) }
                    }
                }
                .environment(\.defaultMinListRowHeight, 32)
                .contextMenu(forSelectionType: Track.ID.self) { _ in
                } primaryAction: { ids in
                    guard let id = ids.first, let track = browser.tracks.first(where: { $0.id == id }) else { return }
                    let barGrows = player.currentTrack == nil
                    app.play(track)
                    // The practice bar grows from one line for the first file (§3): the row stays in sight, once the
                    // list has its new height.
                    if barGrows { Task { proxy.scrollTo(id) } }
                }
                .onChange(of: browser.scrollTarget, initial: true) { scroll(proxy) }
                .onChange(of: browser.tracks) { scroll(proxy) }
            }
            .accessibilityLabel(browser.selectedName ?? String(localized: "Files"))
            .accessibilityIdentifier("tracks.list")
        }
        .onChange(of: browser.selection) { selection = nil }
        // A file that's gone (moved or deleted): the list is read again (§3).
        .onChange(of: player.lastFailure) { _, failure in if failure?.isMissing == true { browser.refresh() } }
    }

    /// A reveal, or the saved place at launch, once its row is in the list.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let target = browser.scrollTarget, browser.tracks.contains(where: { $0.id == target }) else { return }
        proxy.scrollTo(target, anchor: .top)
        browser.scrollTarget = nil
    }
}

/// The rows on screen; a second after scrolling stops, the top one is remembered (§6).
@MainActor
private final class RowsOnScreen {
    private var ids: Set<Track.ID> = []
    private var saving: Task<Void, Never>?

    func appeared(_ id: Track.ID, in browser: FolderBrowser) {
        ids.insert(id)
        saveSoon(browser)
    }

    func disappeared(_ id: Track.ID, in browser: FolderBrowser) {
        ids.remove(id)
        saveSoon(browser)
    }

    private func saveSoon(_ browser: FolderBrowser) {
        saving?.cancel()
        saving = Task { [weak browser] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let browser, browser.scrollTarget == nil,
                  let top = browser.tracks.first(where: { ids.contains($0.id) })
            else { return }
            browser.listScrolled(top: top.id)
        }
    }
}

/// Fixed columns: they can't be sorted or moved, the order is the course's.
private enum Column {
    static let spacing: CGFloat = 12
    static let folder: CGFloat = 200
    static let loops: CGFloat = 70
    static let length: CGFloat = 110
}

private struct ColumnTitles: View {
    var body: some View {
        HStack(spacing: Column.spacing) {
            Text("Name").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 28)
            Text("Folder").frame(width: Column.folder, alignment: .leading)
            Text("Loops").frame(width: Column.loops, alignment: .leading)
            Text("Length").frame(width: Column.length, alignment: .trailing)
        }
        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 2)
        .accessibilityHidden(true)
    }
}

private struct TrackRow: View {
    let track: Track
    let folder: String
    let length: TimeInterval?
    let cantPlay: Bool
    let isCurrent: Bool
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player

    /// The current track's loops change as they're edited (observed here, so only its row follows the edits); the
    /// others' only change while they're current.
    private var loopCount: Int {
        (isCurrent ? player.currentLoops : app.store.loops(for: track))?.sections.count ?? 0
    }

    var body: some View {
        HStack(spacing: Column.spacing) {
            HStack(spacing: 8) {
                Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .frame(width: 20)
                Text(track.name)
                    .lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .help(track.name)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(folder).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                .frame(width: Column.folder, alignment: .leading)
            Group {
                if loopCount > 0 {
                    Text(Formatting.loopCount(loopCount))
                        .font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary, in: .capsule)
                }
            }
            .frame(width: Column.loops, alignment: .leading)
            Group {
                if cantPlay {
                    Text("Can’t play this file")
                } else if let length {
                    Text(Formatting.duration(length)).monospacedDigit()
                }
            }
            .foregroundStyle(.secondary).lineLimit(1)
            .frame(width: Column.length, alignment: .trailing)
        }
        .opacity(cantPlay ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isButton) // Return or a double-click plays it
        .accessibilityIdentifier("tracks.row")
    }

    /// "02 At the Station, Lesson 1, 2 minutes 10 seconds, 3 loops, playing" (§5).
    private var label: String {
        var parts = [track.name]
        if !folder.isEmpty { parts.append(folder) }
        if let length, !cantPlay {
            parts.append(Duration.seconds(length.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
        }
        if loopCount > 0 { parts.append(Formatting.loopCount(loopCount)) }
        if isCurrent { parts.append(String(localized: "playing")) }
        if cantPlay { parts.append(String(localized: "can’t play this file")) }
        return parts.joined(separator: ", ")
    }
}
