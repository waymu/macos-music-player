import AppKit
import MediaPlayer
import PlayerCore

/// Publishes the current song to Control Center / the Lock Screen and handles media keys, AirPods and
/// headset buttons through `MPRemoteCommandCenter` (docs/research/android-ui.md B17).
///
/// Info is refreshed on song, play/pause, seek and rate changes — never per tick; the system
/// extrapolates the elapsed time from the playback rate.
@MainActor
final class NowPlayingService {
    private let player: PlayerController
    private let artwork: ArtworkProvider
    private let center = MPNowPlayingInfoCenter.default()
    private var artworkTask: Task<Void, Never>?
    private var artworkTrackID: Track.ID?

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
        if artworkTrackID == track.id, let existing = center.nowPlayingInfo?[MPMediaItemPropertyArtwork] {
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

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        artworkTrackID = track.id
        guard track.metadata.hasArtwork else { return }
        artworkTask = Task { [weak self, artwork] in
            guard let image = await artwork.image(for: track.url, maxPixelSize: 600), !Task.isCancelled,
                  let self, self.player.currentTrack?.id == track.id else { return }
            let size = CGSize(width: image.width, height: image.height)
            let item = MPMediaItemArtwork(boundsSize: size) { _ in NSImage(cgImage: image, size: size) }
            var info = self.center.nowPlayingInfo ?? [:]
            info[MPMediaItemPropertyArtwork] = item
            self.center.nowPlayingInfo = info
        }
    }

    // MARK: Commands

    private func registerCommands() {
        let commands = MPRemoteCommandCenter.shared()
        handle(commands.playCommand) { $0.player.resume() }
        handle(commands.pauseCommand) { $0.player.pause() }
        handle(commands.togglePlayPauseCommand) { $0.player.togglePlayPause() }
        handle(commands.nextTrackCommand) { $0.player.next() }
        handle(commands.previousTrackCommand) { $0.player.previous() }

        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.player.seek(to: event.positionTime) }
            return .success
        }
        commands.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            let mode: RepeatMode = switch event.repeatType {
            case .one: .one
            case .all: .all
            default: .off
            }
            MainActor.assumeIsolated { self?.player.setRepeatMode(mode) }
            return .success
        }
        commands.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.player.setShuffled(event.shuffleType != .off) }
            return .success
        }
        commands.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2]
        commands.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            MainActor.assumeIsolated { self?.player.setRate(event.playbackRate) }
            return .success
        }
        // Without these disabled, macOS shows ±15 s buttons instead of next/previous.
        commands.skipForwardCommand.isEnabled = false
        commands.skipBackwardCommand.isEnabled = false
    }

    private func handle(_ command: MPRemoteCommand, _ action: @escaping @MainActor (NowPlayingService) -> Void) {
        command.isEnabled = true
        command.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            MainActor.assumeIsolated { action(self) }
            return .success
        }
    }
}
