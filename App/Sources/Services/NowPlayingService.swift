import AppKit
import MediaPlayer
import PlayerCore

/// Publishes the current file (its name and folder) to Control Center and handles media keys, AirPods and headset
/// buttons through `MPRemoteCommandCenter` (docs/design/v2-simple.md §4).
///
/// Info is refreshed on file, play/pause, seek and rate changes, never per tick: the system extrapolates the elapsed
/// time from the playback rate. Loops jump back inside the engine without a seek, so while they play the elapsed time
/// is resynced once a second.
@MainActor
final class NowPlayingService {
    private let player: PlayerController
    private let center = MPNowPlayingInfoCenter.default()
    private var loopResync: Task<Void, Never>?

    init(player: PlayerController) {
        self.player = player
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
        _ = player.clock.seekRevision
        resyncWhileLooping(isPlaying && player.loopState != .inactive)

        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyAlbumTitle: track.folderURL.lastPathComponent,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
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
        commands.changePlaybackRateCommand.supportedPlaybackRates = PlayerController.speeds.map { NSNumber(value: $0) }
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
