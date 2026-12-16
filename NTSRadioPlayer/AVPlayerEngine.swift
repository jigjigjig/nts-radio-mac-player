import AVFoundation
import Foundation
import os

enum RadioEngineState: Equatable {
    case idle
    case connecting
    case playing
    case paused
    case failed(String)
}

protocol RadioPlaybackEngine: AnyObject {
    var onStateChange: ((RadioEngineState) -> Void)? { get set }
    func load(url: URL) throws
    func play() throws
    func pause()
}

final class AVPlayerEngine: NSObject, RadioPlaybackEngine {
    var onStateChange: ((RadioEngineState) -> Void)?

    private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "AVPlayerEngine")
    private let player: AVPlayer
    private var currentItem: AVPlayerItem?
    private var timeControlObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var intendsToPlay = false
    private var lastPublishedState: RadioEngineState = .idle

    init(player: AVPlayer = AVPlayer()) {
        self.player = player
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        attachPlayerObservers()
    }

    deinit {
        timeControlObservation?.invalidate()
        rateObservation?.invalidate()
        detachItemObservers()
    }

    func load(url: URL) throws {
        logger.log("load url=\(url.absoluteString, privacy: .public)")

        // Pause the old item before swapping so `timeControlStatus` resets to
        // `.paused` and a freshly-replaced item can't leak a transient
        // `.playing` status that triggers a false "Playing" publish before the
        // new stream is actually buffered.
        detachItemObservers()
        player.pause()

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        currentItem = item
        attachItemObservers(for: item)
        player.replaceCurrentItem(with: item)
        // Any transient playback state from the old item is now irrelevant.
        // Force connecting and wait for the new item to signal readiness.
        publish(.connecting)
    }

    func play() throws {
        logger.log("play intendsToPlay=true")
        intendsToPlay = true
        player.play()
        // Do NOT evaluateState() here - `timeControlStatus` is not reliable
        // the same runloop tick we called play(). Let KVO fire for the real
        // transition.
    }

    func pause() {
        logger.log("pause intendsToPlay=false")
        intendsToPlay = false
        // A paused live MP3 keeps buffering. Resume always loads a fresh
        // stream, so drop the item and its observers as soon as we stop.
        detachItemObservers()
        player.pause()
        currentItem = nil
        player.replaceCurrentItem(with: nil)
        publish(.paused)
    }

    private func attachPlayerObservers() {
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            self?.evaluateState()
        }

        rateObservation = player.observe(\.rate, options: [.new]) { [weak self] _, _ in
            self?.evaluateState()
        }
    }

    private func detachItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        for observer in itemObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        itemObservers.removeAll()
    }

    private func attachItemObservers(for item: AVPlayerItem) {
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
            guard let self, self.currentItem === observedItem else {
                return
            }

            switch observedItem.status {
            case .readyToPlay:
                self.logger.log("item ready to play")
                self.evaluateState()
            case .failed:
                let message = observedItem.error?.localizedDescription ?? "Stream failed to load."
                self.logger.error("item failed message=\(message, privacy: .public)")
                self.publish(.failed(message))
            case .unknown:
                self.evaluateState()
            @unknown default:
                self.evaluateState()
            }
        }

        let failed = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak item] notification in
            guard let self, let item, self.currentItem === item else {
                return
            }

            let itemError = (notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?
                .localizedDescription
            let fallbackError = item.error?.localizedDescription
            let message = itemError ?? fallbackError ?? "Stream unavailable."
            self.logger.error("item failed to play to end message=\(message, privacy: .public)")
            self.publish(.failed(message))
        }

        let stalled = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            guard let self, let item, self.currentItem === item else { return }
            self.logger.log("item stalled")
            self.publish(.connecting)
        }

        let errorLog = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.newErrorLogEntryNotification,
            object: item,
            queue: .main
        ) { [weak self, weak item] _ in
            guard let self, let item, self.currentItem === item else {
                return
            }

            if let entries = item.errorLog()?.events, let last = entries.last {
                self.logger.error("item error log code=\(last.errorStatusCode, privacy: .public) domain=\(last.errorDomain, privacy: .public) comment=\(last.errorComment ?? "", privacy: .public)")
            }
        }
        itemObservers = [failed, stalled, errorLog]
    }

    private func evaluateState() {
        if case .failed = lastPublishedState {
            return
        }

        if !intendsToPlay {
            publish(.paused)
            return
        }

        // If the current item hasn't signalled readyToPlay yet, we must be
        // connecting regardless of what the player's `timeControlStatus`
        // reports. `timeControlStatus` can momentarily be `.playing` for a
        // freshly-replaced item before it has actually started to buffer.
        if let status = currentItem?.status, status != .readyToPlay {
            publish(.connecting)
            return
        }

        switch player.timeControlStatus {
        case .playing:
            publish(.playing)
        case .waitingToPlayAtSpecifiedRate:
            publish(.connecting)
        case .paused:
            publish(.connecting)
        @unknown default:
            publish(.connecting)
        }
    }

    private func publish(_ state: RadioEngineState) {
        guard state != lastPublishedState else {
            return
        }

        lastPublishedState = state
        logger.log("state=\(String(describing: state), privacy: .public)")
        onStateChange?(state)
    }
}
