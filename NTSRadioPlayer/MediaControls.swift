import Combine
import MediaPlayer
import os

/// Wires the keyboard media keys and Control Center's Now Playing tile to
/// the player. Next/previous switch between NTS 1 and NTS 2.
@MainActor
final class MediaControls {
    private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "MediaControls")
    private let service: RadioPlayerService
    private let commandCenter = MPRemoteCommandCenter.shared()
    private var targets: [(MPRemoteCommand, Any)] = []
    private var stateObservation: AnyCancellable?

    init(service: RadioPlayerService) {
        self.service = service
        configureCommands()
        stateObservation = service.$state.sink { [weak self] state in
            self?.updateNowPlayingInfo(with: state)
        }
    }

    deinit {
        for (command, target) in targets {
            command.removeTarget(target)
        }
    }

    private func configureCommands() {
        register(commandCenter.togglePlayPauseCommand) { service in
            _ = try? await service.togglePlayback()
        }
        register(commandCenter.playCommand) { service in
            guard !service.state.isPlaying else { return }
            _ = try? await service.togglePlayback()
        }
        register(commandCenter.pauseCommand) { service in
            guard service.state.isPlaying else { return }
            _ = try? await service.togglePlayback()
        }
        register(commandCenter.nextTrackCommand) { service in
            _ = try? await service.play(station: (service.state.currentStation ?? .nts2).other)
        }
        register(commandCenter.previousTrackCommand) { service in
            _ = try? await service.play(station: (service.state.currentStation ?? .nts2).other)
        }
    }

    private func register(
        _ command: MPRemoteCommand,
        action: @escaping @MainActor (RadioPlayerService) async -> Void
    ) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            guard let self else {
                return .commandFailed
            }

            let service = self.service
            Task { @MainActor in
                await action(service)
            }
            return .success
        }
        targets.append((command, target))
    }

    private func updateNowPlayingInfo(with state: PlayerState) {
        let title = state.currentStation.flatMap(state.nowTitle(for:)) ?? "Live Radio"

        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyArtist: "NTS Radio",
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyAlbumTitle: state.currentStation?.displayName ?? "NTS",
            MPNowPlayingInfoPropertyIsLiveStream: true
        ]
        MPNowPlayingInfoCenter.default().playbackState = state.isPlaying ? .playing : .paused
    }
}
