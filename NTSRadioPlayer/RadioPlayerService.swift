import Foundation
import os

@MainActor
final class RadioPlayerService: ObservableObject {
    static let shared = RadioPlayerService()

    @Published private(set) var state: PlayerState

    private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "RadioPlayerService")
    private let engine: RadioPlaybackEngine
    private let stateStore: PlayerStateStoring
    private let metadataService: NTSLiveMetadataFetching
    private var pendingStation: Station?
    private var metadataTask: Task<Void, Never>?
    private var lastMetadataFetch: Date?

    init(
        engine: RadioPlaybackEngine = AVPlayerEngine(),
        stateStore: PlayerStateStoring = UserDefaultsPlayerStateStore(),
        metadataService: NTSLiveMetadataFetching = NTSLiveMetadataService(),
        initialState: PlayerState? = nil
    ) {
        self.engine = engine
        self.stateStore = stateStore
        self.metadataService = metadataService
        self.state = RadioPlayerService.launchState(
            initialState: initialState,
            stateStore: stateStore,
            engine: engine
        )

        self.engine.onStateChange = { [weak self] engineState in
            guard let self else {
                return
            }

            Task { @MainActor in
                self.handleEngineState(engineState)
            }
        }
    }

    /// A relaunch must never start audio on its own, so a persisted
    /// "playing" state comes back as paused.
    private static func launchState(
        initialState: PlayerState?,
        stateStore: PlayerStateStoring,
        engine: RadioPlaybackEngine
    ) -> PlayerState {
        if let initialState {
            return initialState
        }

        let persistedState = stateStore.load()
        guard persistedState.isPlaying else {
            return persistedState
        }

        engine.pause()
        var pausedState = persistedState
        pausedState.isPlaying = false
        pausedState.statusText = "Paused"
        pausedState.lastError = nil
        pausedState.updatedAt = .now
        stateStore.save(pausedState)
        return pausedState
    }

    @discardableResult
    func play(station: Station) async throws -> PlayerState {
        logger.log("play requested station=\(station.rawValue, privacy: .public)")
        pendingStation = station

        // Show "Connecting" straight away; the engine's own `.connecting`
        // callback dedupes against it.
        applyWithMetadata(
            currentStation: station,
            isPlaying: true,
            statusText: "Connecting \(station.displayName)",
            lastError: nil
        )

        do {
            try engine.load(url: station.streamURL)
            try engine.play()
        } catch {
            return transitionToError(error)
        }

        return state
    }

    @discardableResult
    func togglePlayback() async throws -> PlayerState {
        logger.log("togglePlayback requested wasPlaying=\(self.state.isPlaying, privacy: .public)")

        if state.isPlaying {
            engine.pause()

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil
            )
            return state
        }

        let station = state.currentStation ?? .nts1
        return try await play(station: station)
    }

    func currentState() -> PlayerState {
        state
    }

    /// Fetches what's on air on both channels, unless a fetch is already
    /// running or the last one is younger than `maxAge`.
    func refreshNowPlaying(maxAge: TimeInterval = 120) {
        guard metadataTask == nil else {
            return
        }

        if let lastMetadataFetch, Date.now.timeIntervalSince(lastMetadataFetch) < maxAge {
            return
        }

        metadataTask = Task { [weak self, metadataService] in
            let result: Result<NTSNowPlaying, Error>
            do {
                result = .success(try await metadataService.fetchNowPlaying())
            } catch {
                result = .failure(error)
            }

            guard let self else {
                return
            }

            self.metadataTask = nil
            switch result {
            case .success(let nowPlaying):
                self.lastMetadataFetch = .now
                self.mergeMetadata(nowPlaying)
            case .failure(let error):
                self.logger.debug("metadata fetch skipped error=\(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func handleEngineState(_ engineState: RadioEngineState) {
        logger.log("engine state=\(String(describing: engineState), privacy: .public)")

        switch engineState {
        case .idle:
            return
        case .connecting:
            let station = pendingStation ?? state.currentStation
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Connecting \($0.displayName)" } ?? "Connecting",
                lastError: nil
            )
        case .playing:
            let station = pendingStation ?? state.currentStation
            applyWithMetadata(
                currentStation: station,
                isPlaying: true,
                statusText: station.map { "Playing \($0.displayName)" } ?? "Playing",
                lastError: nil
            )
            refreshNowPlaying(maxAge: 60)
        case .paused:
            if !state.isPlaying, (state.lastError ?? "").isEmpty == false {
                return
            }

            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Paused",
                lastError: nil
            )
        case .failed(let message):
            applyWithMetadata(
                currentStation: state.currentStation,
                isPlaying: false,
                statusText: "Unavailable",
                lastError: message
            )
        }
    }

    private func transitionToError(_ error: Error) -> PlayerState {
        logger.error("transitionToError message=\(error.localizedDescription, privacy: .public)")

        applyWithMetadata(
            currentStation: state.currentStation,
            isPlaying: false,
            statusText: "Unavailable",
            lastError: error.localizedDescription
        )
        return state
    }

    /// Publishes and persists a new state, skipping changes that differ only
    /// by timestamp.
    private func apply(_ newState: PlayerState) {
        if isEquivalent(state, newState) {
            return
        }

        state = newState
        stateStore.save(newState)
    }

    private func isEquivalent(_ lhs: PlayerState, _ rhs: PlayerState) -> Bool {
        lhs.currentStation == rhs.currentStation
            && lhs.isPlaying == rhs.isPlaying
            && lhs.statusText == rhs.statusText
            && (lhs.lastError ?? "") == (rhs.lastError ?? "")
            && lhs.nts1NowTitle == rhs.nts1NowTitle
            && lhs.nts2NowTitle == rhs.nts2NowTitle
            && lhs.metadataUpdatedAt == rhs.metadataUpdatedAt
    }

    private func applyWithMetadata(
        currentStation: Station?,
        isPlaying: Bool,
        statusText: String,
        lastError: String?
    ) {
        let newState = PlayerState(
            currentStation: currentStation,
            isPlaying: isPlaying,
            statusText: statusText,
            lastError: lastError,
            updatedAt: .now,
            nts1NowTitle: state.nts1NowTitle,
            nts2NowTitle: state.nts2NowTitle,
            metadataUpdatedAt: state.metadataUpdatedAt
        )
        apply(newState)
    }

    private func mergeMetadata(_ nowPlaying: NTSNowPlaying) {
        let updated = state.merged(with: nowPlaying)
        guard updated != state else {
            return
        }

        apply(updated)
    }
}
