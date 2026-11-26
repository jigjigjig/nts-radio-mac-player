import Foundation
@testable import NTSRadioPlayer

enum DummyPlaybackError: Error, LocalizedError {
    case streamUnavailable

    var errorDescription: String? {
        switch self {
        case .streamUnavailable:
            return "Stream unavailable"
        }
    }
}

final class MockRadioPlaybackEngine: RadioPlaybackEngine {
    private(set) var loadedURLs: [URL] = []
    private(set) var playCallCount = 0
    private(set) var pauseCallCount = 0

    var loadError: Error?
    var playError: Error?
    var onStateChange: ((RadioEngineState) -> Void)?

    func load(url: URL) throws {
        if let loadError {
            throw loadError
        }
        loadedURLs.append(url)
    }

    func play() throws {
        if let playError {
            throw playError
        }
        playCallCount += 1
    }

    func pause() {
        pauseCallCount += 1
    }

    func simulateEngineState(_ state: RadioEngineState) {
        onStateChange?(state)
    }
}

final class InMemoryPlayerStateStore: PlayerStateStoring {
    private(set) var savedStates: [PlayerState] = []
    private var currentState: PlayerState

    init(initialState: PlayerState = .idle()) {
        currentState = initialState
    }

    func load() -> PlayerState {
        currentState
    }

    func save(_ state: PlayerState) {
        currentState = state
        savedStates.append(state)
    }
}

struct StubMetadataService: NTSLiveMetadataFetching {
    var nowPlaying = NTSNowPlaying(nts1Title: "Morning Show", nts2Title: "Late Session")

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        nowPlaying
    }
}
