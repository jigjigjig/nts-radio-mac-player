import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import NTSRadioPlayer

struct ArtToneTests {
    let grey = SIMD3<Double>(repeating: 128.0 / 255)

    func bytes(_ rgb: SIMD3<Double>) -> [Int] {
        [rgb.x, rgb.y, rgb.z].map { Int(($0 * 255).rounded()) }
    }

    @Test func `colour is toned down live and grey when paused`() {
        #expect(bytes(ArtTone.colour.matrix(lit: true).apply(to: grey)) == [109, 109, 109])
        #expect(bytes(ArtTone.colour.matrix(lit: false).apply(to: grey)) == [54, 54, 54])

        let red = SIMD3<Double>(1, 0, 0)
        #expect(bytes(ArtTone.colour.matrix(lit: false).apply(to: red)) == [23, 23, 23])
    }

    @Test func `mono caps whites at 72 percent`() {
        let mono = ArtTone.mono.matrix(lit: true)

        #expect(bytes(mono.apply(to: SIMD3(repeating: 1))) == [184, 184, 184])
        #expect(bytes(mono.apply(to: .zero)) == [8, 8, 8])
        #expect(bytes(mono.apply(to: grey)) == [96, 96, 96])
        #expect(bytes(ArtTone.mono.matrix(lit: false).apply(to: grey)) == [48, 48, 48])
    }

    @Test func `duotone maps black to near-black and white to the accent`() {
        let duotone = ArtTone.duotone.matrix(lit: true)

        #expect(bytes(duotone.apply(to: SIMD3(repeating: 1))) == [255, 154, 77])
        #expect(bytes(duotone.apply(to: .zero)) == [8, 6, 5])
        #expect(bytes(duotone.apply(to: grey)) == [132, 80, 41])
        #expect(bytes(ArtTone.duotone.matrix(lit: false).apply(to: SIMD3(repeating: 1))) == [102, 102, 102])
    }

    @Test func `the bleeding styles use colour's look`() {
        #expect(ArtTreatment.bleed.tone == .colour)
        #expect(ArtTreatment.behindNotch.tone == .colour)
        #expect(ArtTreatment.intoNotch.tone == .colour)
    }

    @Test func `saved styles keep their names`() {
        // Raw values are stored in UserDefaults; renaming one resets a choice.
        #expect(ArtTreatment.allCases.map(\.rawValue) == ["colour", "mono", "duotone", "bleed", "behindNotch", "intoNotch"])
    }

    @Test func `only the notch styles hide the station number`() {
        let hiding = ArtTreatment.allCases.filter { !$0.showsStationNumber }
        #expect(hiding == [.behindNotch, .intoNotch])
    }

    @Test func `behind the notch reaches under it, into the notch stops at its edge`() throws {
        let notched = PillLayout(bandHeight: 32, gapWidth: 185, centerX: 864, topY: 1117)
        let behind = try #require(ArtTreatment.behindNotch.bleed)
        let into = try #require(ArtTreatment.intoNotch.bleed)

        // The notch starts one ear in from the band's edge.
        #expect(behind.width(in: notched) > PillLayout.earWidth)
        #expect(behind.width(in: notched) * behind.solidFraction >= PillLayout.earWidth)
        #expect(into.width(in: notched) - PillLayout.earWidth <= 3)
        #expect(ArtTreatment.colour.bleed == nil)
    }

    @Test func `a bleed never passes the middle of a pill without a notch`() throws {
        let plain = PillLayout(bandHeight: 24, gapWidth: 8, centerX: 960, topY: 1080)
        let behind = try #require(ArtTreatment.behindNotch.bleed)

        #expect(behind.width(in: plain) == PillLayout.earWidth + 4)
    }

    @Test func `Thumbnail toning matches the maths on encoded values`() throws {
        let png = try solidPNG(red: 128, green: 128, blue: 128)
        let artwork = try #require(ShowArtwork(url: URL(string: "https://media.example/grey.png")!, data: png))

        // Within one step of 8-bit rounding.
        let close = { (a: [Int], b: [Int]) in zip(a, b).allSatisfy { abs($0 - $1) <= 1 } }
        #expect(close(try pixel(artwork.image(.colour, lit: true)), [109, 109, 109]))
        #expect(close(try pixel(artwork.image(.colour, lit: false)), [54, 54, 54]))
        #expect(close(try pixel(artwork.image(.mono, lit: true)), [96, 96, 96]))
        #expect(close(try pixel(artwork.image(.mono, lit: false)), [48, 48, 48]))
        #expect(close(try pixel(artwork.image(.duotone, lit: true)), [132, 80, 41]))
        #expect(close(try pixel(artwork.image(.duotone, lit: false)), [53, 53, 53]))
    }

    @Test func `oversized pictures keep their aspect ratio within the thumbnail budget`() throws {
        let png = try solidPNG(width: 2048, height: 1024, red: 255, green: 0, blue: 0)
        let art = try #require(ShowArtwork(url: URL(fileURLWithPath: "/large.png"), data: png))

        for tone in ArtTone.allCases {
            for lit in [true, false] {
                let image = try #require(art.image(tone, lit: lit))
                #expect(image.width == 128)
                #expect(image.height == 64)
            }
        }
        #expect(try pixel(art.image(.colour, lit: true)) == [217, 0, 0])
        #expect(try pixel(art.image(.colour, lit: false)) == [23, 23, 23])
    }

    @Test func `duotone applies the colour bias in proportion to alpha`() throws {
        let png = try solidPNG(red: 0, green: 0, blue: 0, alpha: 0.5)
        let art = try #require(ShowArtwork(url: URL(fileURLWithPath: "/transparent.png"), data: png))
        let image = try #require(art.image(.duotone, lit: true))
        let context = try #require(sRGBContext())
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        #expect(bytes[0] == 4)
        #expect(bytes[3] == 128)
    }

    @MainActor
    @Test func `only the current station pictures survive a schedule change`() async throws {
        let png = try solidPNG(red: 255, green: 0, blue: 0)
        let store = ShowArtStore { url in ShowArtwork(url: url, data: png) }
        let urls = (0..<12).map { URL(fileURLWithPath: "/\($0).png") }
        for (one, two) in zip(urls, urls.dropFirst()) {
            await store.load([one, two])
            #expect(Set(store.artworks.keys) == [one, two])
        }
        await store.load([])
        #expect(store.artworks.isEmpty)
    }

    @MainActor
    @Test func `a cancelled download cannot restore an old show's picture`() async throws {
        let png = try solidPNG(red: 255, green: 0, blue: 0)
        let started = AsyncStream<Void>.makeStream()
        let store = ShowArtStore { url in
            started.continuation.yield()
            try? await Task.sleep(for: .seconds(30))
            return ShowArtwork(url: url, data: png)
        }
        let load = Task { await store.load([URL(fileURLWithPath: "/old.png")]) }
        for await _ in started.stream { break }
        load.cancel()
        await load.value
        #expect(store.artworks.isEmpty)
    }

    // MARK: Helpers

    func solidPNG(
        width: Int = 1, height: Int = 1, red: UInt8, green: UInt8, blue: UInt8, alpha: CGFloat = 1
    ) throws -> Data {
        let context = try #require(sRGBContext(width: width, height: height))
        context.setFillColor(CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: alpha))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())

        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func pixel(_ image: CGImage?) throws -> [Int] {
        let image = try #require(image)
        let context = try #require(sRGBContext())
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return [Int(bytes[0]), Int(bytes[1]), Int(bytes[2])]
    }

    func sRGBContext(width: Int = 1, height: Int = 1) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 4 * width,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }
}

struct ArtFlickerTests {
    @Test func `flickers on in hard steps and rests lit`() {
        let timeline = KeyframeTimeline(initialValue: 1.0) { ArtFlicker.keyframes }
        let expected: [(time: TimeInterval, value: Double)] = [
            (0.02, 1), (0.05, 0.15), (0.10, 0.15), (0.13, 1), (0.16, 0.35), (0.20, 0.35), (0.25, 1), (1, 1)
        ]

        for (time, value) in expected {
            #expect(abs(timeline.value(time: time) - value) < 0.0001, "at \(time)s")
        }
        #expect(abs(timeline.duration - 0.22) < 0.0001)
    }
}

struct ArtPlanTests {
    let one = URL(string: "https://media.example/one.jpeg")!
    let two = URL(string: "https://media.example/two.jpeg")!

    func input(_ phase: PillStatus.Phase, _ station: Station? = .nts1, _ wanted: URL? = nil) -> ArtPlan.Input {
        ArtPlan.Input(phase: phase, station: station, wanted: wanted)
    }

    func plan(_ old: ArtPlan.Input?, _ new: ArtPlan.Input, shown: URL?, reduce: Bool = false) -> ArtPlan? {
        ArtPlan.make(from: old, to: new, shown: shown, reduceMotion: reduce)
    }

    @Test func `idle shows the empty placeholder`() throws {
        let idle = try #require(plan(nil, input(.idle, nil), shown: nil))

        #expect(idle.placeholderOpacity == 1)
        #expect(idle.artOpacity == 0)
        #expect(idle.shown == nil)
    }

    @Test func `tuning keeps the picture up in its paused look`() throws {
        let tuning = try #require(plan(input(.live, .nts1, one), input(.tuning, .nts2, two), shown: one))

        #expect(tuning.reveal == nil)
        #expect(tuning.lit == .fade(to: 0, duration: 0.2))
        #expect(tuning.placeholderOpacity == 0)
        #expect(tuning.shown == one)
    }

    @Test func `tuning with no picture yet shows the placeholder`() throws {
        let tuning = try #require(plan(input(.paused, .nts1), input(.tuning, .nts1), shown: nil))

        #expect(tuning.placeholderOpacity == 1)
    }

    @Test func `locking in on the same station flickers the picture on`() throws {
        let live = try #require(plan(input(.tuning, .nts1, one), input(.live, .nts1, one), shown: one))

        #expect(live.reveal == nil)
        #expect(live.flickersFront)
        #expect(live.lit == .jump(1))
    }

    @Test func `locking in on a new station swaps pictures as it flickers`() throws {
        let live = try #require(plan(input(.tuning, .nts2, two), input(.live, .nts2, two), shown: one))

        #expect(live.reveal == .init(url: two, motion: .flicker))
        #expect(live.lit == .jump(1))
        #expect(live.shown == two)
    }

    @Test func `resuming without tuning fades to lit`() throws {
        let live = try #require(plan(input(.paused, .nts1, one), input(.live, .nts1, one), shown: one))

        #expect(live.reveal == nil)
        #expect(!live.flickersFront)
        #expect(live.lit == .fade(to: 1, duration: 0.3))
    }

    @Test func `pausing fades to the paused look`() throws {
        let paused = try #require(plan(input(.live, .nts1, one), input(.paused, .nts1, one), shown: one))

        #expect(paused.lit == .fade(to: 0, duration: 0.3))
        #expect(paused.artOpacity == 1)
    }

    @Test func `unavailable dims the paused look to half`() throws {
        let unavailable = try #require(plan(input(.tuning, .nts1, one), input(.unavailable, .nts1, one), shown: one))

        #expect(unavailable.lit == .fade(to: 0, duration: 0.3))
        #expect(unavailable.artOpacity == 0.5)
    }

    @Test(arguments: [PillStatus.Phase.live, .paused])
    func `a new show crossfades`(phase: PillStatus.Phase) throws {
        let changed = try #require(plan(input(phase, .nts1, one), input(phase, .nts1, two), shown: one))

        #expect(changed.reveal == .init(url: two, motion: .crossfade(0.6)))
        #expect(changed.lit == nil)
        #expect(changed.shown == two)
    }

    @Test func `a new show waits while tuning`() {
        #expect(plan(input(.tuning, .nts1, one), input(.tuning, .nts1, two), shown: one) == nil)
    }

    @Test func `the old picture stays up while the new one downloads`() {
        #expect(plan(input(.live, .nts1, one), input(.live, .nts1, nil), shown: one) == nil)
    }

    @Test func `a picture that arrives after the lock flickers on`() throws {
        let arrived = try #require(plan(input(.live, .nts1, nil), input(.live, .nts1, one), shown: nil))

        #expect(arrived.reveal == .init(url: one, motion: .flicker))
        #expect(arrived.placeholderOpacity == 0)
    }

    @Test func `reduce motion fades everything in 0.2 s and never flickers`() throws {
        let sameStation = try #require(plan(input(.tuning, .nts1, one), input(.live, .nts1, one), shown: one, reduce: true))
        #expect(!sameStation.flickersFront)
        #expect(sameStation.lit == .fade(to: 1, duration: 0.2))

        let newStation = try #require(plan(input(.tuning, .nts2, two), input(.live, .nts2, two), shown: one, reduce: true))
        #expect(newStation.reveal == .init(url: two, motion: .fade(0.2)))

        let newShow = try #require(plan(input(.live, .nts1, one), input(.live, .nts1, two), shown: one, reduce: true))
        #expect(newShow.reveal == .init(url: two, motion: .fade(0.2)))

        let paused = try #require(plan(input(.live, .nts1, one), input(.paused, .nts1, one), shown: one, reduce: true))
        #expect(paused.lit == .fade(to: 0, duration: 0.2))
    }
}
