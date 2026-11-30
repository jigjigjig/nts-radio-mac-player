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
    private var scheduledRefresh: Task<Void, Never>?
    /// When the next fetch runs on its own; nil when none is scheduled.
    private(set) var nextRefreshDate: Date?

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

    deinit {
        scheduledRefresh?.cancel()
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
                self.scheduleRefresh(at: Self.nextRefresh(after: nowPlaying))
            case .failure(let error):
                self.logger.debug("metadata fetch skipped error=\(error.localizedDescription, privacy: .public)")
                self.scheduleRefresh(at: .now.addingTimeInterval(60))
            }
        }
    }

    /// When to fetch again so the pill follows the schedule: a few seconds
    /// after the first show to end. If the API still lists a show that has
    /// already ended, wait a little rather than asking again straight away.
    nonisolated static func nextRefresh(
        after nowPlaying: NTSNowPlaying,
        now: Date = .now,
        settle: TimeInterval = 5,
        minimumDelay: TimeInterval = 30
    ) -> Date? {
        guard let change = nowPlaying.nextChange else {
            return nil
        }

        return max(change.addingTimeInterval(settle), now.addingTimeInterval(minimumDelay))
    }

    private func scheduleRefresh(at date: Date?) {
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
        nextRefreshDate = date
        guard let date else {
            return
        }

        logger.debug("next metadata refresh at=\(date, privacy: .public)")
        let delay = max(0, date.timeIntervalSinceNow)
        scheduledRefresh = Task { [weak self] in
            // Task.sleep runs on the continuous clock, so a Mac that slept
            // past the deadline refreshes as soon as it wakes.
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else {
                return
            }

            self.scheduledRefresh = nil
            self.refreshNowPlaying(maxAge: 0)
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
        var lhs = lhs
        lhs.updatedAt = rhs.updatedAt
        if (lhs.lastError ?? "") == (rhs.lastError ?? "") {
            lhs.lastError = rhs.lastError
        }
        return lhs == rhs
    }

    private func applyWithMetadata(
        currentStation: Station?,
        isPlaying: Bool,
        statusText: String,
        lastError: String?
    ) {
        var newState = state
        newState.currentStation = currentStation
        newState.isPlaying = isPlaying
        newState.statusText = statusText
        newState.lastError = lastError
        newState.updatedAt = .now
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
