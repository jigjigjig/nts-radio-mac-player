import AVFoundation
import XCTest
@testable import NTSRadioPlayer

@MainActor
final class AVPlayerEngineTests: XCTestCase {
    func testPauseDetachesStreamAndIgnoresLateNotifications() throws {
        let player = AVPlayer()
        let engine = AVPlayerEngine(player: player)
        var states: [RadioEngineState] = []
        engine.onStateChange = { states.append($0) }
        try engine.load(url: URL(fileURLWithPath: "/test-stream.mp3"))
        let stream = try XCTUnwrap(player.currentItem)

        engine.pause()
        XCTAssertNil(player.currentItem)
        XCTAssertEqual(states.last, .paused)

        let pausedStates = states
        NotificationCenter.default.post(name: AVPlayerItem.playbackStalledNotification, object: stream)
        NotificationCenter.default.post(name: .AVPlayerItemFailedToPlayToEndTime, object: stream)
        XCTAssertEqual(states, pausedStates)
    }

    func testReloadAfterPauseUsesFreshStream() throws {
        let player = AVPlayer()
        let engine = AVPlayerEngine(player: player)
        let url = URL(fileURLWithPath: "/test-stream.mp3")
        try engine.load(url: url)
        let first = try XCTUnwrap(player.currentItem)
        engine.pause()

        try engine.load(url: url)
        let second = try XCTUnwrap(player.currentItem)
        XCTAssertFalse(first === second)
        XCTAssertEqual((second.asset as? AVURLAsset)?.url, url)
        engine.pause()
        XCTAssertNil(player.currentItem)
    }
}

@MainActor
final class RadioPlayerServiceTests: XCTestCase {
    private func makeService(
        engine: MockRadioPlaybackEngine = MockRadioPlaybackEngine(),
        store: InMemoryPlayerStateStore = InMemoryPlayerStateStore(),
        metadata: StubMetadataService = StubMetadataService(),
        initialState: PlayerState? = .idle()
    ) -> RadioPlayerService {
        RadioPlayerService(
            engine: engine,
            stateStore: store,
            metadataService: metadata,
            initialState: initialState
        )
    }

    /// Engine callbacks hop to the main actor in a new task; let it run.
    private func settle() async {
        for _ in 0..<5 {
            await Task.yield()
        }
    }

    func testPlayShowsConnectingThenPlaying() async throws {
        let engine = MockRadioPlaybackEngine()
        let sut = makeService(engine: engine)

        let connecting = try await sut.play(station: .nts1)

        XCTAssertEqual(connecting.currentStation, .nts1)
        XCTAssertTrue(connecting.isPlaying)
        XCTAssertEqual(connecting.statusText, "Connecting NTS 1")
        XCTAssertEqual(engine.loadedURLs.last, Station.nts1.streamURL)
        XCTAssertEqual(engine.playCallCount, 1)

        engine.simulateEngineState(.playing)
        await settle()

        XCTAssertEqual(sut.state.statusText, "Playing NTS 1")
    }

    func testSwitchFromNTS1ToNTS2() async throws {
        let engine = MockRadioPlaybackEngine()
        let sut = makeService(engine: engine)

        try await sut.play(station: .nts1)
        let state = try await sut.play(station: .nts2)

        XCTAssertEqual(state.currentStation, .nts2)
        XCTAssertTrue(state.isPlaying)
        XCTAssertEqual(engine.loadedURLs, [Station.nts1.streamURL, Station.nts2.streamURL])
    }

    func testPlayingToPaused() async throws {
        let engine = MockRadioPlaybackEngine()
        let sut = makeService(engine: engine)

        try await sut.play(station: .nts1)
        let paused = try await sut.togglePlayback()

        XCTAssertFalse(paused.isPlaying)
        XCTAssertEqual(paused.statusText, "Paused")
        XCTAssertEqual(paused.currentStation, .nts1)
        XCTAssertEqual(engine.pauseCallCount, 1)
    }

    func testPausedToResumedKeepsStation() async throws {
        let engine = MockRadioPlaybackEngine()
        let sut = makeService(engine: engine)

        try await sut.play(station: .nts2)
        try await sut.togglePlayback()
        let resumed = try await sut.togglePlayback()

        XCTAssertTrue(resumed.isPlaying)
        XCTAssertEqual(resumed.currentStation, .nts2)
        XCTAssertEqual(engine.playCallCount, 2)
    }

    func testLaunchDoesNotAutoplayPersistedPlayingState() {
        let persisted = PlayerState(
            currentStation: .nts1,
            isPlaying: true,
            statusText: "Playing NTS 1",
            lastError: nil,
            updatedAt: .now
        )
        let engine = MockRadioPlaybackEngine()
        let store = InMemoryPlayerStateStore(initialState: persisted)
        let sut = makeService(engine: engine, store: store, initialState: nil)

        XCTAssertEqual(engine.playCallCount, 0)
        XCTAssertFalse(sut.state.isPlaying)
        XCTAssertEqual(sut.state.currentStation, .nts1)
        XCTAssertEqual(sut.state.statusText, "Paused")
        XCTAssertFalse(store.load().isPlaying)
    }

    func testLoadFailureShowsUnavailableAndKeepsStation() async throws {
        let engine = MockRadioPlaybackEngine()
        engine.loadError = DummyPlaybackError.streamUnavailable
        let sut = makeService(engine: engine)

        let failed = try await sut.play(station: .nts1)

        XCTAssertEqual(failed.currentStation, .nts1)
        XCTAssertFalse(failed.isPlaying)
        XCTAssertEqual(failed.statusText, "Unavailable")
        XCTAssertEqual(failed.lastError, "Stream unavailable")
    }

    func testRefreshNowPlayingMergesBothTitles() async {
        let sut = makeService()

        sut.refreshNowPlaying()
        await settle()

        XCTAssertEqual(sut.state.nts1NowTitle, "Morning Show")
        XCTAssertEqual(sut.state.nts2NowTitle, "Late Session")
    }

    func testShowLinksSurvivePlayAndPause() async throws {
        let engine = MockRadioPlaybackEngine()
        let sut = makeService(engine: engine)

        sut.refreshNowPlaying()
        await settle()
        try await sut.play(station: .nts1)
        engine.simulateEngineState(.playing)
        await settle()
        try await sut.togglePlayback()

        XCTAssertEqual(sut.state.nts1PictureURL, URL(string: "https://media.example/morning.jpg"))
        XCTAssertEqual(sut.state.nts1EpisodeURL, URL(string: "https://www.nts.live/shows/morning/episodes/morning-1"))
        XCTAssertEqual(sut.state.nowTitle(for: .nts1), "Morning Show")
    }

    func testRefreshSchedulesNextFetchAfterTheFirstShowEnds() async {
        let soon = Date.now.addingTimeInterval(600)
        var metadata = StubMetadataService()
        metadata.nowPlaying.nts1?.endsAt = soon.addingTimeInterval(1800)
        metadata.nowPlaying.nts2?.endsAt = soon
        let sut = makeService(metadata: metadata)

        sut.refreshNowPlaying()
        await settle()

        XCTAssertEqual(sut.nextRefreshDate, soon.addingTimeInterval(5))
    }

    func testRefreshWithoutEndTimesSchedulesNothing() async {
        let sut = makeService()

        sut.refreshNowPlaying()
        await settle()

        XCTAssertNil(sut.nextRefreshDate)
    }

    func testUserDefaultsStoreRoundTrips() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RadioPlayerServiceTests"))
        defaults.removePersistentDomain(forName: "RadioPlayerServiceTests")
        let store = UserDefaultsPlayerStateStore(defaults: defaults)

        XCTAssertEqual(store.load().currentStation, nil)

        var state = PlayerState.idle()
        state.currentStation = .nts2
        store.save(state)

        XCTAssertEqual(store.load().currentStation, .nts2)
        defaults.removePersistentDomain(forName: "RadioPlayerServiceTests")
    }
}
