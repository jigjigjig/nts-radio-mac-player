import Foundation

struct PlayerState: Codable, Equatable, Sendable {
    var currentStation: Station?
    var isPlaying: Bool
    var statusText: String
    var lastError: String?
    var updatedAt: Date
    var nts1NowTitle: String? = nil
    var nts2NowTitle: String? = nil
    var metadataUpdatedAt: Date? = nil
    // Added in 1.1. Optional, so state saved by earlier versions still decodes.
    var nts1PictureURL: URL? = nil
    var nts2PictureURL: URL? = nil
    var nts1EpisodeURL: URL? = nil
    var nts2EpisodeURL: URL? = nil

    static func idle(updatedAt: Date = .now) -> PlayerState {
        PlayerState(
            currentStation: nil,
            isPlaying: false,
            statusText: "Paused",
            lastError: nil,
            updatedAt: updatedAt
        )
    }

    func merged(with nowPlaying: NTSNowPlaying, refreshedAt: Date = .now) -> PlayerState {
        var updated = self
        updated.nts1NowTitle = nowPlaying.nts1?.title?.trimmedNonEmpty
        updated.nts2NowTitle = nowPlaying.nts2?.title?.trimmedNonEmpty
        updated.nts1PictureURL = nowPlaying.nts1?.pictureURL
        updated.nts2PictureURL = nowPlaying.nts2?.pictureURL
        updated.nts1EpisodeURL = nowPlaying.nts1?.episodeURL
        updated.nts2EpisodeURL = nowPlaying.nts2?.episodeURL

        // Keep a useful timestamp without forcing a reload on every poll when
        // nothing changed. Only metadata differs from `self` at this point.
        if updated != self || updated.metadataUpdatedAt == nil {
            updated.metadataUpdatedAt = refreshedAt
        }

        return updated
    }

    func nowTitle(for station: Station) -> String? {
        switch station {
        case .nts1:
            return nts1NowTitle
        case .nts2:
            return nts2NowTitle
        }
    }

    func pictureURL(for station: Station) -> URL? {
        switch station {
        case .nts1:
            return nts1PictureURL
        case .nts2:
            return nts2PictureURL
        }
    }

    func episodeURL(for station: Station) -> URL? {
        switch station {
        case .nts1:
            return nts1EpisodeURL
        case .nts2:
            return nts2EpisodeURL
        }
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
