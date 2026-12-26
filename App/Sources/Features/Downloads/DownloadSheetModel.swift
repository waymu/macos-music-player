import AppKit
import DownloadCore
import DownloadMetadata
import Observation
import PlayerCore

/// State of the Download from YouTube sheet (docs/design/youtube-download.md §3.2–3.4).
@MainActor
@Observable
final class DownloadSheetModel {
    enum Step: Equatable {
        case link
        case setup
        case installing(InstallProgress?)
        case fetching
        case review
        case playlist
    }

    var step: Step = .link
    var linkText: String
    /// Shown inline (Link step, Set Up step, or below the review form).
    var error: DownloadError?

    // Review (one song)
    private(set) var link: YouTubeLink?
    private(set) var info: VideoInfo?
    private(set) var infoJSON: Data?
    private(set) var infoFetchedAt: Date?
    var draft = TagDraft()
    var artwork: Data?
    private(set) var isLoadingArtwork = false
    /// The video's playlist, looked up in the background ("Download all N instead").
    private(set) var containingPlaylist: PlaylistSummary?

    // Review (playlist)
    private(set) var playlist: PlaylistSummary?
    var selectedItems: Set<String> = []

    // Save to
    var folder: SaveFolder?
    var addsFolderToLibrary = true

    let downloads: DownloadsModel
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Background work that belongs to the review step (artwork, the playlist lookup); cancelled when it changes.
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var playlistLookup: Task<Void, Never>?

    /// Cheap: SwiftUI may create it more than once while presenting; ``prepare()`` does the work once shown.
    init(downloads: DownloadsModel, prefill: String?) {
        self.downloads = downloads
        linkText = prefill ?? ""
    }

    /// Called when the sheet appears: preselects the folder and lets an update check run if one is due.
    func prepare() {
        if folder == nil { folder = downloads.defaultFolder }
        downloads.featureUsed()
    }

    var parsedLink: YouTubeLink? { YouTubeLink(linkText) }

    var isBusy: Bool {
        switch step {
        case .installing, .fetching: true
        default: false
        }
    }

    /// The original title, channel, duration, format and size, for the review step's source line.
    var sourceSummary: String {
        guard let info else { return "" }
        var parts: [String] = []
        if let channel = info.channel ?? info.uploader { parts.append(channel) }
        if let duration = info.duration { parts.append(Formatting.duration(duration)) }
        if let format = info.bestAACFormat {
            parts.append(format.abr.map { "AAC \(Int($0.rounded())) kbps" } ?? "AAC")
            if let size = format.filesize ?? format.filesizeApprox {
                parts.append("~" + ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            }
        }
        return parts.joined(separator: " · ")
    }

    /// A library song already downloaded from this video; looked up once when the review step opens (not per redraw).
    private(set) var existingTrack: Track?

    var isFolderInLibrary: Bool {
        folder.map { downloads.isInLibrary($0.url) } ?? true
    }

    var canDownload: Bool {
        guard folder != nil, !isBusy else { return false }
        return step == .playlist ? !selectedItems.isEmpty : step == .review
    }

    // MARK: Actions

    /// Continue on the Link step (also after Set Up).
    func continueFromLink() {
        error = nil
        guard let link = parsedLink else {
            error = DownloadError(.invalidLink)
            return
        }
        self.link = link
        work?.cancel()
        work = Task {
            if downloads.toolStatus == nil { await downloads.refreshStatus() }
            guard downloads.toolStatus?.isInstalled == true else {
                step = .setup
                return
            }
            await fetch(link)
        }
    }

    /// Set Up Again was asked for and hasn't succeeded yet: retries keep forcing the reinstall.
    @ObservationIgnored private var forcesReinstall = false

    /// Set Up (first use), or Set Up Again over damaged components with `force`.
    func setUp(force: Bool = false) {
        if force { forcesReinstall = true }
        let force = forcesReinstall
        error = nil
        step = .installing(nil)
        work?.cancel()
        work = Task {
            do throws(DownloadError) {
                try await downloads.setUp(force: force) { progress in
                    Task { @MainActor in self.showInstallProgress(progress) }
                }
                forcesReinstall = false
                guard !Task.isCancelled else { return }
                guard let link else { step = .link; return }
                await fetch(link)
            } catch {
                guard !Task.isCancelled else { return }
                if !error.isCancellation { self.error = error }
                step = .setup
            }
        }
    }

    private func showInstallProgress(_ progress: InstallProgress) {
        guard case .installing = step else { return }
        step = .installing(progress)
    }

    /// Download all songs of the playlist this video is in, instead of the one song.
    func switchToPlaylist() {
        guard let summary = containingPlaylist else { return }
        showPlaylist(summary)
    }

    func cancelWork() {
        work?.cancel()
        work = nil
        artworkTask?.cancel()
        playlistLookup?.cancel()
        switch step {
        case .installing: step = .setup
        case .fetching: step = .link
        default: break
        }
    }

    private func fetch(_ link: YouTubeLink) async {
        step = .fetching
        let playlistOnly = link.isPlaylistOnly
        guard let url = (playlistOnly ? link.playlistURL : link.videoURL)?.absoluteString else { return }
        do throws(DownloadError) {
            let data = try await downloads.fetchInfo(url: url, playlist: playlistOnly)
            guard !Task.isCancelled else { return }
            guard let info = try? VideoInfo.decode(data) else {
                throw DownloadError(.unknown, title: String(localized: "The Video Info Couldn’t Be Read"), details: .init(url: url))
            }
            if info.isPlaylist {
                let summary = PlaylistSummary(info)
                guard !summary.items.isEmpty else { throw DownloadError(.unavailable, detail: String(localized: "The playlist is empty."), details: .init(url: url)) }
                showPlaylist(summary)
            } else {
                if info.isLiveOrUpcoming { throw DownloadError(.liveOrUpcoming, details: .init(url: url)) }
                if info.lacksCompatibleFormat { throw DownloadError(.noCompatibleFormat, details: .init(url: url)) }
                showReview(info, json: data)
                if link.playlistID != nil { lookUpContainingPlaylist(link) }
            }
        } catch {
            guard !Task.isCancelled else { return } // the sheet moved on (Cancel resets the step)
            // A cancel from the service's side (components removed meanwhile) isn't shown as an error.
            if !error.isCancellation { self.error = error }
            step = .link
        }
    }

    private func showReview(_ info: VideoInfo, json: Data) {
        self.info = info
        infoJSON = json
        infoFetchedAt = .now
        let tags = MetadataInference.infer(from: info, music: link?.isMusic ?? false)
        var draft = TagDraft()
        draft.title = tags.title ?? ""
        draft.artist = tags.artist ?? ""
        draft.album = tags.album ?? ""
        draft.albumArtist = tags.albumArtist ?? ""
        draft.genres = tags.genres.joined(separator: ", ")
        draft.year = tags.year.map(String.init) ?? ""
        draft.trackNumber = tags.trackNumber.map(String.init) ?? ""
        draft.discNumber = tags.discNumber.map(String.init) ?? ""
        draft.comment = tags.comment ?? ""
        self.draft = draft
        existingTrack = link?.videoID.flatMap(downloads.existingTrack(videoID:))
        step = .review
        loadArtwork(tags.artworkURLs)
    }

    private func showPlaylist(_ summary: PlaylistSummary) {
        playlistLookup?.cancel()
        containingPlaylist = nil
        playlist = summary
        selectedItems = Set(summary.items.map(\.id))
        var draft = TagDraft()
        draft.album = summary.album ?? ""
        draft.albumArtist = summary.albumArtist ?? ""
        self.draft = draft
        artwork = nil
        step = .playlist
        loadArtwork(summary.artworkURLs)
    }

    /// Loads artwork for the current step; a load for an earlier step never lands (it's cancelled and checked).
    private func loadArtwork(_ urls: [URL]) {
        artworkTask?.cancel()
        isLoadingArtwork = !urls.isEmpty
        guard !urls.isEmpty else { return }
        let step = self.step
        artworkTask = Task {
            let data = await downloads.artwork(for: urls)
            guard !Task.isCancelled, self.step == step else { return }
            isLoadingArtwork = false
            if artwork == nil { artwork = data }
        }
    }

    private func lookUpContainingPlaylist(_ link: YouTubeLink) {
        guard let url = link.playlistURL?.absoluteString else { return }
        playlistLookup?.cancel()
        playlistLookup = Task {
            guard let data = try? await downloads.fetchInfo(url: url, playlist: true), !Task.isCancelled,
                  let info = try? VideoInfo.decode(data) else { return }
            let summary = PlaylistSummary(info)
            if summary.items.count > 1, step == .review { containingPlaylist = summary }
        }
    }

    // MARK: Download

    /// Queues the download(s). Returns `false` when it needs a confirmation first (more than 100 songs).
    func download(confirmedLarge: Bool = false) -> Bool {
        guard let folder, canDownload else { return false }
        if step == .playlist, selectedItems.count > 100, !confirmedLarge { return false }
        if !isFolderInLibrary, addsFolderToLibrary { downloads.addToLibrary(folder) }
        let music = link?.isMusic ?? false
        if step == .review, let link, let url = link.videoURL?.absoluteString {
            let tags = DownloadTags(
                title: TagDraft.text(draft.title), artist: TagDraft.text(draft.artist), album: TagDraft.text(draft.album),
                albumArtist: TagDraft.text(draft.albumArtist), year: Int(draft.year), trackNumber: Int(draft.trackNumber),
                discNumber: Int(draft.discNumber), genres: draft.genreList, comment: TagDraft.text(draft.comment)
            )
            let request = DownloadRequest(url: url, isMusicLink: music, infoJSON: infoJSON, infoFetchedAt: infoFetchedAt, tags: tags,
                                          artwork: artwork, destination: folder.destination)
            downloads.enqueue(request, title: tags.title ?? info?.title ?? url, artist: tags.artist, artwork: artwork, folder: folder)
        } else if step == .playlist, let playlist {
            let isAlbum = playlist.isAlbum
            for item in playlist.items where selectedItems.contains(item.id) {
                let tags = DownloadTags(
                    album: TagDraft.text(draft.album), albumArtist: TagDraft.text(draft.albumArtist), year: Int(draft.year),
                    trackNumber: isAlbum ? item.position : nil, genres: draft.genreList
                )
                let request = DownloadRequest(url: YouTubeLink.sourceURL(videoID: item.id, music: music), isMusicLink: music, tags: tags,
                                              infersItemTags: true, artwork: artwork, fetchesArtwork: artwork == nil, destination: folder.destination)
                downloads.enqueue(request, title: item.title ?? item.id, artist: nil, artwork: artwork, folder: folder)
            }
        }
        return true
    }
}
