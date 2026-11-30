import Foundation
import Testing
@testable import NTSRadioPlayer

struct NowPlayingParsingTests {
    /// Trimmed from a real https://www.nts.live/api/v2/live response.
    let live = Data("""
    {
      "results": [
        {
          "channel_name": "1",
          "now": {
            "broadcast_title": "THE NTS BREAKFAST SHOW W/ FLO - Yasuaki &amp; Mieko Shimizu [LIVE]",
            "start_timestamp": "2026-11-26T09:00:00Z",
            "end_timestamp": "2026-11-26T11:00:00Z",
            "embeds": {
              "details": {
                "name": "The NTS Breakfast Show w/ Flo",
                "show_alias": "the-breakfast-show-flo",
                "episode_alias": "the-breakfast-show-flo-26th-november-2026",
                "media": {
                  "picture_small": "https://media3.ntslive.co.uk/resize/200x200/flo.jpeg",
                  "picture_thumb": "https://media3.ntslive.co.uk/resize/100x100/flo.jpeg"
                }
              }
            }
          }
        },
        {
          "channel_name": "2",
          "now": {
            "broadcast_title": null,
            "end_timestamp": "2026-11-26T10:30:00.000Z",
            "embeds": {
              "details": {
                "name": "Recurring Dream",
                "show_alias": "recurring-dream",
                "media": { "picture_thumb": "https://media3.ntslive.co.uk/resize/100x100/dream.jpeg" }
              }
            }
          }
        }
      ]
    }
    """.utf8)

    @Test func `reads both channels`() throws {
        let nowPlaying = try NTSNowPlaying.parse(live)

        let nts1 = try #require(nowPlaying.nts1)
        #expect(nts1.title == "THE NTS BREAKFAST SHOW W/ FLO - Yasuaki & Mieko Shimizu [LIVE]")
        #expect(nts1.pictureURL == URL(string: "https://media3.ntslive.co.uk/resize/200x200/flo.jpeg"))
        #expect(nts1.episodeURL == URL(string: "https://www.nts.live/shows/the-breakfast-show-flo/episodes/the-breakfast-show-flo-26th-november-2026"))
        #expect(nts1.endsAt == Date(timeIntervalSince1970: 1_795_690_800))

        let nts2 = try #require(nowPlaying.nts2)
        #expect(nts2.title == "Recurring Dream")
        #expect(nts2.pictureURL == URL(string: "https://media3.ntslive.co.uk/resize/100x100/dream.jpeg"))
        #expect(nts2.episodeURL == URL(string: "https://www.nts.live/shows/recurring-dream"))
        #expect(nts2.endsAt == Date(timeIntervalSince1970: 1_795_689_000))
    }

    @Test func `episode link falls back to the show, then to the home page`() {
        #expect(NTSShow.episodeURL(showAlias: "a", episodeAlias: "b").absoluteString == "https://www.nts.live/shows/a/episodes/b")
        #expect(NTSShow.episodeURL(showAlias: "a", episodeAlias: nil).absoluteString == "https://www.nts.live/shows/a")
        #expect(NTSShow.episodeURL(showAlias: "a", episodeAlias: " ").absoluteString == "https://www.nts.live/shows/a")
        #expect(NTSShow.episodeURL(showAlias: nil, episodeAlias: "b").absoluteString == "https://www.nts.live/")
        #expect(NTSShow.episodeURL(showAlias: "", episodeAlias: nil).absoluteString == "https://www.nts.live/")
    }

    @Test func `picture prefers the small size, then the thumbnail`() {
        let small = "https://media.example/200.jpeg"
        let thumb = "https://media.example/100.jpeg"

        #expect(NTSShow.pictureURL(small: small, thumb: thumb) == URL(string: small))
        #expect(NTSShow.pictureURL(small: nil, thumb: thumb) == URL(string: thumb))
        #expect(NTSShow.pictureURL(small: "", thumb: thumb) == URL(string: thumb))
        #expect(NTSShow.pictureURL(small: nil, thumb: nil) == nil)
    }

    @Test func `a channel with nothing on has no show`() throws {
        let data = Data(#"{"results":[{"channel_name":"1","now":null}]}"#.utf8)

        #expect(try NTSNowPlaying.parse(data) == .empty)
    }

    @Test(arguments: [
        ("Yasuaki &amp; Mieko", "Yasuaki & Mieko"),
        ("Jim O&#39;Rourke", "Jim O'Rourke"),
        ("Jim O&#x27;Rourke", "Jim O'Rourke"),
        ("&quot;Live&quot; &lt;3 &gt;", "\"Live\" <3 >"),
        ("Rock &amp;lt; Roll", "Rock &lt; Roll"),
        ("Tom &amp Jerry", "Tom &amp Jerry"),
        ("R&B &unknown; set", "R&B &unknown; set"),
        ("No entities", "No entities")
    ])
    func `decodes HTML entities in titles`(raw: String, decoded: String) {
        #expect(raw.decodingHTMLEntities == decoded)
    }
}

struct RefreshScheduleTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    func nowPlaying(ends1: TimeInterval?, ends2: TimeInterval?) -> NTSNowPlaying {
        NTSNowPlaying(
            nts1: NTSShow(endsAt: ends1.map(now.addingTimeInterval)),
            nts2: NTSShow(endsAt: ends2.map(now.addingTimeInterval))
        )
    }

    @Test func `refreshes a few seconds after the first show ends`() {
        let next = RadioPlayerService.nextRefresh(after: nowPlaying(ends1: 3600, ends2: 1200), now: now)

        #expect(next == now.addingTimeInterval(1205))
    }

    @Test func `uses whichever channel reports an end`() {
        let next = RadioPlayerService.nextRefresh(after: nowPlaying(ends1: nil, ends2: 600), now: now)

        #expect(next == now.addingTimeInterval(605))
    }

    @Test func `schedules nothing without end times`() {
        #expect(RadioPlayerService.nextRefresh(after: nowPlaying(ends1: nil, ends2: nil), now: now) == nil)
        #expect(RadioPlayerService.nextRefresh(after: .empty, now: now) == nil)
    }

    @Test func `waits a little when the API still lists a show that has ended`() {
        let next = RadioPlayerService.nextRefresh(after: nowPlaying(ends1: -10, ends2: 900), now: now)

        #expect(next == now.addingTimeInterval(30))
    }
}

struct PlayerStateCompatibilityTests {
    /// Saved by 1.0.1 on the owner's Mac, before pictures and links existed.
    let savedBy101 = Data("""
    {"statusText":"Paused","nts2NowTitle":"RECURRING DREAM (R)","currentStation":"nts2","nts1NowTitle":"THE NTS BREAKFAST SHOW W\\/ FLO - Yasuaki &amp; Mieko Shimizu [LIVE]","metadataUpdatedAt":817380976.605454,"isPlaying":false,"updatedAt":817383090.931073}
    """.utf8)

    @Test func `decodes state saved before pictures and links`() throws {
        let state = try JSONDecoder().decode(PlayerState.self, from: savedBy101)

        #expect(state.currentStation == .nts2)
        #expect(state.isPlaying == false)
        #expect(state.nowTitle(for: .nts2) == "RECURRING DREAM (R)")
        #expect(state.metadataUpdatedAt == Date(timeIntervalSinceReferenceDate: 817380976.605454))
        for station in Station.allCases {
            #expect(state.pictureURL(for: station) == nil)
            #expect(state.episodeURL(for: station) == nil)
        }
    }

    @Test func `round-trips pictures and links`() throws {
        var state = PlayerState.idle()
        state.nts1PictureURL = URL(string: "https://media.example/1.jpeg")
        state.nts2EpisodeURL = URL(string: "https://www.nts.live/shows/x/episodes/y")

        let decoded = try JSONDecoder().decode(PlayerState.self, from: JSONEncoder().encode(state))

        #expect(decoded == state)
    }

    @Test func `merging metadata stores titles, pictures and links per station`() {
        let nowPlaying = NTSNowPlaying(
            nts1: NTSShow(
                title: " Morning ",
                pictureURL: URL(string: "https://media.example/1.jpeg"),
                episodeURL: URL(string: "https://www.nts.live/shows/morning")
            ),
            nts2: nil
        )
        let refreshed = Date(timeIntervalSince1970: 42)

        let merged = PlayerState.idle().merged(with: nowPlaying, refreshedAt: refreshed)

        #expect(merged.nowTitle(for: .nts1) == "Morning")
        #expect(merged.pictureURL(for: .nts1) == URL(string: "https://media.example/1.jpeg"))
        #expect(merged.episodeURL(for: .nts1) == URL(string: "https://www.nts.live/shows/morning"))
        #expect(merged.pictureURL(for: .nts2) == nil)
        #expect(merged.metadataUpdatedAt == refreshed)
        #expect(merged.merged(with: nowPlaying, refreshedAt: .now).metadataUpdatedAt == refreshed)
    }
}
