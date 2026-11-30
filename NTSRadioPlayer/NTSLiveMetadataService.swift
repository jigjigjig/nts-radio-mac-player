import Foundation

/// What one channel is broadcasting now.
struct NTSShow: Sendable, Equatable {
    var title: String?
    /// The show's picture: about 200 px wide, not always square.
    var pictureURL: URL?
    /// This episode's page on nts.live.
    var episodeURL: URL?
    var endsAt: Date?
}

struct NTSNowPlaying: Sendable, Equatable {
    var nts1: NTSShow?
    var nts2: NTSShow?

    static let empty = NTSNowPlaying()

    func show(on station: Station) -> NTSShow? {
        switch station {
        case .nts1:
            return nts1
        case .nts2:
            return nts2
        }
    }

    /// When the line-up next changes: the earliest end across both channels.
    var nextChange: Date? {
        [nts1?.endsAt, nts2?.endsAt].compactMap { $0 }.min()
    }
}

protocol NTSLiveMetadataFetching: Sendable {
    func fetchNowPlaying() async throws -> NTSNowPlaying
}

struct NTSLiveMetadataService: NTSLiveMetadataFetching {
    private let url: URL
    private let session: URLSession

    init(
        url: URL = AppConstants.ntsLiveAPIURL,
        session: URLSession = .shared
    ) {
        self.url = url
        self.session = session
    }

    func fetchNowPlaying() async throws -> NTSNowPlaying {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        // The API allows caching for 15 minutes; a refresh timed to a show
        // change must not be answered from the local cache.
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse, (200...299).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        return try NTSNowPlaying.parse(data)
    }
}

// MARK: - Parsing

extension NTSNowPlaying {
    /// Reads the body of https://www.nts.live/api/v2/live.
    static func parse(_ data: Data) throws -> NTSNowPlaying {
        let decoded = try JSONDecoder().decode(LiveResponse.self, from: data)

        var result = NTSNowPlaying.empty
        for channel in decoded.results {
            let show = channel.now.map(NTSShow.init(live:))

            switch channel.channel_name {
            case "1":
                result.nts1 = show
            case "2":
                result.nts2 = show
            default:
                continue
            }
        }

        return result
    }
}

extension NTSShow {
    fileprivate init(live: LiveShow) {
        let details = live.embeds?.details
        self.init(
            title: (live.broadcast_title ?? details?.name)?.decodingHTMLEntities,
            pictureURL: Self.pictureURL(small: details?.media?.picture_small, thumb: details?.media?.picture_thumb),
            episodeURL: Self.episodeURL(showAlias: details?.show_alias, episodeAlias: details?.episode_alias),
            endsAt: Self.date(from: live.end_timestamp)
        )
    }

    static func pictureURL(small: String?, thumb: String?) -> URL? {
        [small, thumb].lazy.compactMap { $0?.nonEmpty.flatMap(URL.init(string:)) }.first
    }

    /// The episode page, else the show page, else the NTS home page.
    static func episodeURL(showAlias: String?, episodeAlias: String?) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.nts.live"

        switch (showAlias?.nonEmpty, episodeAlias?.nonEmpty) {
        case let (show?, episode?):
            components.path = "/shows/\(show)/episodes/\(episode)"
        case let (show?, nil):
            components.path = "/shows/\(show)"
        default:
            components.path = "/"
        }

        return components.url ?? URL(string: "https://www.nts.live/")!
    }

    static func date(from timestamp: String?) -> Date? {
        guard let timestamp else {
            return nil
        }

        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: timestamp) {
            return date
        }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: timestamp)
    }
}

extension String {
    /// Decodes the HTML character references NTS leaves in titles, such as
    /// `&amp;` and `&#39;`. One pass, so `&amp;lt;` reads as `&lt;`.
    var decodingHTMLEntities: String {
        guard contains("&") else {
            return self
        }

        var result = ""
        var index = startIndex
        while index < endIndex {
            if self[index] == "&",
               let end = self[index...].prefix(12).firstIndex(of: ";"),
               let decoded = Self.characterReference(self[self.index(after: index)..<end]) {
                result.append(decoded)
                index = self.index(after: end)
            } else {
                result.append(self[index])
                index = self.index(after: index)
            }
        }
        return result
    }

    private static let namedReferences: [Substring: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "ndash": "–", "mdash": "—", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…"
    ]

    private static func characterReference(_ name: Substring) -> Character? {
        if let named = namedReferences[name] {
            return named
        }

        guard name.first == "#" else {
            return nil
        }

        let digits = name.dropFirst()
        let code: UInt32? = if digits.first == "x" || digits.first == "X" {
            UInt32(digits.dropFirst(), radix: 16)
        } else {
            UInt32(digits, radix: 10)
        }
        return code.flatMap { Unicode.Scalar($0) }.map(Character.init)
    }

    fileprivate var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - DTOs

private struct LiveResponse: Decodable {
    let results: [Channel]
}

private struct Channel: Decodable {
    let channel_name: String
    let now: LiveShow?
}

private struct LiveShow: Decodable {
    let broadcast_title: String?
    let end_timestamp: String?
    let embeds: Embeds?
}

private struct Embeds: Decodable {
    let details: Details?
}

private struct Details: Decodable {
    let name: String?
    let show_alias: String?
    let episode_alias: String?
    let media: Media?
}

private struct Media: Decodable {
    let picture_small: String?
    let picture_thumb: String?
}
