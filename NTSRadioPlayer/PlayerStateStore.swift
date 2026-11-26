import Foundation
import os

protocol PlayerStateStoring {
    func load() -> PlayerState
    func save(_ state: PlayerState)
}

/// Remembers the last station between launches.
final class UserDefaultsPlayerStateStore: PlayerStateStoring {
    private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "PlayerStateStore")
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = AppConstants.playerStateKey) {
        self.defaults = defaults
        self.key = key
    }

    func load() -> PlayerState {
        guard let data = defaults.data(forKey: key) else {
            return .idle()
        }

        do {
            return try JSONDecoder().decode(PlayerState.self, from: data)
        } catch {
            logger.error("load decode failed error=\(error.localizedDescription, privacy: .public)")
            return .idle()
        }
    }

    func save(_ state: PlayerState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: key)
        } catch {
            logger.error("save encode failed error=\(error.localizedDescription, privacy: .public)")
        }
    }
}
