import AppKit
import PlayerCore
import SwiftUI

/// Lyrics of the current song in the inspector (docs/research/android-ui.md B8.2).
///
/// Synced (LRC) lyrics highlight and follow the current line and seek on click; plain lyrics are
/// selectable text. LRC metadata tags (`[ar:]`, `[ti:]`, …) are hidden.
struct LyricsView: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        if let track = player.currentTrack {
            LyricsContent(track: track)
                .id(track.id) // fresh state (and scroll position) per song
        } else {
            ContentUnavailableView("Not Playing", systemImage: "quote.bubble")
                .accessibilityIdentifier("lyrics.view")
        }
    }
}

private struct LyricsContent: View {
    let track: Track
    @Environment(AppModel.self) private var app
    @State private var state = LoadState.loading
    @State private var showsSpinner = false

    enum LoadState {
        case loading
        case none
        case loaded(DisplayLyrics)
        case failed(String)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityIdentifier("lyrics.view")
        .task(id: track) { await load() }
    }

    private var header: some View {
        InspectorHeader(title: track.displayTitle, subtitle: Formatting.artistName(track.artist)) {
            Menu {
                Button("Edit Lyrics…", systemImage: "pencil") { app.getInfo(track.id, tab: .lyrics) }
                Button("Copy Lyrics", systemImage: "doc.on.doc") {
                    if case .loaded(let lyrics) = state { LyricsPasteboard.copy(lyrics.text) }
                }
                .disabled(!isLoaded)
            } label: {
                InspectorIcon(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Lyrics Actions")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            if showsSpinner { ProgressView() }
        case .none:
            ContentUnavailableView {
                Label("No Lyrics", systemImage: "quote.bubble")
            } description: {
                Text("This song doesn’t have lyrics.")
            } actions: {
                Button("Add Lyrics…") { app.getInfo(track.id, tab: .lyrics) }
            }
        case .loaded(let lyrics) where lyrics.isSynced:
            SyncedLyricsView(lyrics: lyrics)
        case .loaded(let lyrics):
            ScrollView {
                Text(lyrics.text)
                    .font(.title3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn’t Load Lyrics", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { Task { await load() } }
            }
        }
    }

    private var isLoaded: Bool {
        if case .loaded = state { true } else { false }
    }

    private func load() async {
        state = .loading
        showsSpinner = false
        let spinner = Task {
            try? await Task.sleep(for: .milliseconds(750))
            if !Task.isCancelled { showsSpinner = true }
        }
        defer { spinner.cancel() }
        do {
            let text = try await app.database.lyrics(for: track.id)
            guard !Task.isCancelled else { return }
            if let text, let lyrics = LyricsParser.parse(text).flatMap(DisplayLyrics.init) {
                state = .loaded(lyrics)
            } else {
                state = .none
            }
        } catch {
            guard !Task.isCancelled else { return }
            state = .failed(error.localizedDescription)
        }
    }
}

/// Parsed lyrics without the LRC metadata lines the parser keeps as text.
private struct DisplayLyrics {
    let lyrics: Lyrics
    /// Indices into `lyrics.lines` that are shown.
    let visibleLines: [Int]
    /// The shown text, one line per line.
    let text: String

    var isSynced: Bool { lyrics.isSynced }

    /// `nil` when nothing but metadata or blank lines remains.
    init?(_ lyrics: Lyrics) {
        let visible = lyrics.lines.indices.filter { !Self.isMetadata(lyrics.lines[$0]) }
        guard visible.contains(where: { !lyrics.lines[$0].isBlank }) else { return nil }
        self.lyrics = lyrics
        visibleLines = visible
        text = visible.map { lyrics.lines[$0].text }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// LRC ID tags such as `[ar: Artist]`, `[ti:Title]`, `[length: 3:25]`, `[offset:+120]`.
    static func isMetadata(_ line: LyricsLine) -> Bool {
        guard !line.isSynced else { return false }
        return line.text.wholeMatch(of: metadataPattern) != nil
    }

    private static let metadataPattern =
        /\s*\[(?i:ar|ti|al|au|by|length|offset|re|ve|tool|la|id|#)\s*:[^\]]*\]\s{0,}/
}

/// Synced lyrics: the current line is highlighted and kept ~40% from the top; click a line to seek.
private struct SyncedLyricsView: View {
    let lyrics: DisplayLyrics
    @Environment(PlayerController.self) private var player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var focus: LyricsFocus?
    @State private var hoveredLine: Int?
    /// When the user last scrolled; auto-follow waits 3 s after that.
    @State private var lastUserScroll = Date.distantPast

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(lyrics.visibleLines, id: \.self) { index in
                        row(index)
                    }
                }
                // Lines (8 pt inside their highlight) start at the header's inset.
                .padding(.horizontal, Metrics.inspectorPadding - 8)
                .padding(.vertical, 16)
            }
            .background { LyricsClock(lyrics: lyrics.lyrics, focus: $focus) }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating || phase == .tracking { lastUserScroll = .now }
            }
            .onChange(of: focus?.lineIndex) { _, line in follow(line, proxy: proxy, animated: true) }
            .onAppear { follow(focus?.lineIndex, proxy: proxy, animated: false) }
        }
    }

    private func row(_ index: Int) -> some View {
        let line = lyrics.lyrics.lines[index]
        let isCurrent = focus?.lineIndex == index && focus?.isFocused == true
        let isSeekable = line.startTime != nil
        return Text(line.isBlank ? " " : line.text)
            .font(.title2.weight(.semibold))
            .foregroundStyle(isCurrent ? .primary : .secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isCurrent ? Color.accentColor.opacity(0.15) : Color.primary.opacity(hoveredLine == index && isSeekable ? 0.05 : 0))
            }
            .contentShape(.rect)
            .onTapGesture {
                guard let start = line.startTime else { return }
                player.seek(to: start)
            }
            .onHover { inside in
                if inside { hoveredLine = index } else if hoveredLine == index { hoveredLine = nil }
            }
            .pointerStyle(isSeekable ? .link : nil)
            .contextMenu {
                Button("Copy Line") { LyricsPasteboard.copy(line.text) }
                Button("Copy Lyrics") { LyricsPasteboard.copy(lyrics.text) }
            }
            .accessibilityAddTraits(isSeekable ? .isButton : [])
            .accessibilityValue(isCurrent ? Text("Current line") : Text(""))
            .accessibilityHint(isSeekable ? Text("Plays from this line") : Text(""))
            .accessibilityAction {
                if let start = line.startTime { player.seek(to: start) }
            }
            .id(index)
    }

    private func follow(_ line: Int?, proxy: ScrollViewProxy, animated: Bool) {
        guard let line, Date.now.timeIntervalSince(lastUserScroll) > 3 else { return }
        let anchor = UnitPoint(x: 0, y: 0.4)
        if animated, !reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(line, anchor: anchor) }
        } else {
            proxy.scrollTo(line, anchor: anchor)
        }
    }
}

/// Watches the playback clock and publishes the lyrics focus only when it changes, so the lines
/// re-render once per line rather than on every tick (B20).
private struct LyricsClock: View {
    let lyrics: Lyrics
    @Binding var focus: LyricsFocus?
    @Environment(PlayerController.self) private var player

    var body: some View {
        let _ = player.seekRevision
        TimelineView(.playback(every: 0.25, paused: !player.isPlaying)) { _ in
            let current = lyrics.focus(at: player.currentTime, duration: player.duration)
            Color.clear
                .onChange(of: current, initial: true) { _, new in focus = new }
        }
        .accessibilityHidden(true)
    }
}

private enum LyricsPasteboard {
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}
