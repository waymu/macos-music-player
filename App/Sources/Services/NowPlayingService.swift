import AppKit
import MediaPlayer
import PlayerCore

/// Publishes the current song to Control Center / the Lock Screen and handles media keys, AirPods and
/// headset buttons through `MPRemoteCommandCenter` (docs/research/android-ui.md B17).
///
/// Info is refreshed on song, play/pause, seek and rate changes — never per tick; the system
/// extrapolates the elapsed time from the playback rate. A-B loops jump back inside the engine without a
/// seek, so while they play the elapsed time is resynced once a second (parity M-3).
@MainActor
final class NowPlayingService {
    private let player: PlayerController
    private let artwork: ArtworkProvider
    private let center = MPNowPlayingInfoCenter.default()
    private var artworkTask: Task<Void, Never>?
    /// The file whose artwork is shown: artwork belongs to the file, and files from Finder have ids of their own
    /// only within one open (each open numbers them -1, -2, …).
    private var artworkURL: URL?
    private var loopResync: Task<Void, Never>?

    init(player: PlayerController, artwork: ArtworkProvider) {
        self.player = player
        self.artwork = artwork
        registerCommands()
        observe()
    }

    // MARK: Info

    private func observe() {
        withObservationTracking {
            update()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    private func update() {
        // Reading these registers the observation dependencies.
        let track = player.currentTrack
        let isPlaying = player.isPlaying
        let rate = player.rate
        _ = player.seekRevision
        _ = player.repeatMode
        _ = player.isShuffled
        resyncWhileLooping(isPlaying && player.loopState != .inactive)

        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.displayTitle,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let artist = track.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if artworkURL == track.url, let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] {
            info[MPMediaItemPropertyArtwork] = existing
        } else {
            loadArtwork(for: track)
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused

        let commands = MPRemoteCommandCenter.shared()
        commands.changeRepeatModeCommand.currentRepeatType = switch player.repeatMode {
        case .off, .stopAfterCurrent: .off
        case .all: .all
        case .one: .one
        }
        commands.changeShuffleModeCommand.currentShuffleType = player.isShuffled ? .items : .off
    }

    private func resyncWhileLooping(_ isLooping: Bool) {
        guard isLooping else {
            loopResync?.cancel()
            loopResync = nil
            return
        }
        guard loopResync == nil else { return }
        loopResync = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                guard var info = self.center.nowPlayingInfo else { continue }
                info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = self.player.currentTime
                self.center.nowPlayingInfo = info
            }
        }
    }

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        artworkURL = track.url
        guard track.metadata.hasArtwork else { return }
        artworkTask = Task { [weak self, artwork] in
            guard let image = await artwork.image(for: track.url, maxPixelSize: 600), !Task.isCancelled,
                  let self, self.player.currentTrack?.url == track.url else { return }
            let item = Self.makeArtwork(image)
            var info = self.center.nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = item
            self.center.nowPlayingInfo = info
        }
    }

    /// MediaPlayer calls the artwork handler on its own queue, so it must not be MainActor-isolated.
    nonisolated private static func makeArtwork(_ image: CGImage) -> MPMediaItemArtwork {
        let size = CGSize(width: image.width, height: image.height)
        return MPMediaItemArtwork(boundsSize: size) { @Sendable _ in NSImage(cgImage: image, size: size) }
    }

    // MARK: Commands

    private func registerCommands() {
        let commands = MPRemoteCommandCenter.shared()
        handle(commands.playCommand) { $0.player.resume() }
        handle(commands.pauseCommand) { $0.player.pause() }
        handle(commands.togglePlayPauseCommand) { $0.player.togglePlayPause() }
        handle(commands.nextTrackCommand) { $0.player.next() }
        handle(commands.previousTrackCommand) { $0.player.previous() }

        Self.addTarget(commands.changePlaybackPositionCommand, service: self,
                       extract: { ($0 as? MPChangePlaybackPositionCommandEvent)?.positionTime }) { service, position in
            service.player.seek(to: position)
        }
        Self.addTarget(commands.changeRepeatModeCommand, service: self, extract: { event -> RepeatMode? in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return nil }
            return switch event.repeatType {
            case .one: .one
            case .all: .all
            default: .off
            }
        }) { service, mode in
            service.player.setRepeatMode(mode)
        }
        Self.addTarget(commands.changeShuffleModeCommand, service: self,
                       extract: { ($0 as? MPChangeShuffleModeCommandEvent).map { $0.shuffleType != .off } }) { service, shuffled in
            service.player.setShuffled(shuffled)
        }
        commands.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2]
        Self.addTarget(commands.changePlaybackRateCommand, service: self,
                       extract: { ($0 as? MPChangePlaybackRateCommandEvent)?.playbackRate }) { service, rate in
            service.player.setRate(rate)
        }
        // Without these disabled, macOS shows ±15 s buttons instead of next/previous.
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (NowPlayingService) -> Void) {
        Self.addTarget(command, service: self, extract: { _ in () }) { service, _ in action(service) }
    }

    /// Registers a handler that may be called on any thread: `extract` pulls the Sendable values out of the
    /// event right away, then `action` runs on the main actor.
    nonisolated private static func addTarget<Payload: Sendable>(
        _ command: MPRemoteCommand, service: NowPlayingService,
        extract: @escaping @Sendable (MPRemoteCommandEvent) -> Payload?,
        _ action: @escaping @MainActor (NowPlayingService, Payload) -> Void
    ) {
        command.isEnabled = true
        command.addTarget { @Sendable [weak service] event in
            guard let payload = extract(event) else { return .commandFailed }
            Task { @MainActor in
                if let service { action(service, payload) }
            }
            return .success
        }
    }
}
