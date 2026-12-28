import PlayerCore
import SwiftUI

/// The track list (docs/design/v2-simple.md §1.3): every audio file under the selected folder, in Finder's order walked
/// depth-first, by name only. Double-click or Return plays a track, then the ones after it in this list, across
/// subfolders.
struct TrackListView: View {
    @Environment(AppModel.self) private var app
    @Environment(FolderBrowser.self) private var browser
    @Environment(PlayerController.self) private var player
    @State private var selection: Track.ID?
    /// The rows on screen (not observed: rows coming and going don't redraw the list), for remembering the top one.
    @State private var onScreen = RowsOnScreen()

    var body: some View {
        VStack(spacing: 0) {
            if browser.isReading {
                Text("Reading… ^[\(browser.tracks.count) file](inflect: true)")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 2)
                    .accessibilityIdentifier("tracks.reading")
            }
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(browser.tracks) { track in
                        TrackRow(
                            track: track, cantPlay: player.unplayable.contains(track.id),
                            isCurrent: player.currentTrack?.id == track.id, isSelected: selection == track.id
                        )
                            // No .tag or .id: the ForEach's ids select and scroll, and explicit ones make SwiftUI read
                            // every row of a long list on each change (650 ms for 10,000 rows, §8).
                            .onAppear { onScreen.appeared(track.id, in: browser) }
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
                .onChange(of: browser.isReading) { scroll(proxy) }
            }
            .accessibilityLabel(browser.selectedName ?? String(localized: "Files"))
            .accessibilityIdentifier("tracks.list")
        }
        .onChange(of: browser.selection) { selection = nil }
        // A file that's gone (moved or deleted): the list is read again (§3).
        .onChange(of: player.lastFailure) { _, failure in if failure?.isMissing == true { browser.refresh() } }
    }

    /// A reveal, or the saved place at launch, once its row is in the list. One whose file is gone is dropped once the
    /// list is read, so the list's place is remembered again.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let target = browser.scrollTarget else { return }
        if browser.tracks.contains(where: { $0.id == target }) {
            proxy.scrollTo(target, anchor: .top)
        } else if browser.isReading {
            return
        }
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

private struct TrackRow: View {
    let track: Track
    let cantPlay: Bool
    let isCurrent: Bool
    let isSelected: Bool

    /// The playing row is accent-coloured, except on the selection's accent background, where the speaker marks it.
    private var accented: Bool { isCurrent && !isSelected }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isCurrent ? "speaker.wave.2.fill" : "music.note")
                .foregroundStyle(accented ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 20)
            Text(track.name)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(accented ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .help(track.name)
            Spacer(minLength: 0)
            if cantPlay {
                Text("Can’t play this file").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .opacity(cantPlay ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(.isButton) // Return or a double-click plays it
        .accessibilityIdentifier("tracks.row")
    }

    /// "02 At the Station, playing" (§5).
    private var label: String {
        var parts = [track.name]
        if isCurrent { parts.append(String(localized: "playing")) }
        if cantPlay { parts.append(String(localized: "can’t play this file")) }
        return parts.joined(separator: ", ")
    }
}
