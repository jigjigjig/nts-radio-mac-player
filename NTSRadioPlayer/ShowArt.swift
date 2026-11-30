import AppKit
import CoreImage
import Observation
import os

/// How the show's picture is drawn in the left ear. Picked from the pill's
/// right-click "Art Style" menu.
enum ArtTreatment: String, CaseIterable, Identifiable {
    case colour
    case mono
    case duotone
    /// Colour's look, filling the band from the pill's edge and fading out.
    case bleed
    /// Bleed, reaching under the camera notch: the notch cuts the picture.
    case behindNotch
    /// Bleed, fading out just as it meets the camera notch.
    case intoNotch

    static let defaultsKey = "ArtStyle"

    static var current: ArtTreatment {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(ArtTreatment.init(rawValue:)) ?? .colour
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .colour: "Colour"
        case .mono: "Mono"
        case .duotone: "Duotone"
        case .bleed: "Bleed"
        case .behindNotch: "Behind the Notch"
        case .intoNotch: "Into the Notch"
        }
    }

    var tone: ArtTone {
        switch self {
        case .colour, .bleed, .behindNotch, .intoNotch: .colour
        case .mono: .mono
        case .duotone: .duotone
        }
    }

    /// How a bleeding picture fills the band, from the pill's edge; nil for
    /// the tile styles.
    var bleed: ArtBleed? {
        switch self {
        case .colour, .mono, .duotone: nil
        case .bleed: ArtBleed(width: 34, solidFraction: 0.35)
        case .behindNotch: ArtBleed(width: 60, solidFraction: 0.4)
        case .intoNotch: ArtBleed(width: 27, solidFraction: 0.1)
        }
    }

    /// The notch styles leave the right ear free of the station number.
    var showsStationNumber: Bool {
        self != .behindNotch && self != .intoNotch
    }
}

/// A picture that fills the band from the pill's edge: solid for a fraction
/// of its width, then fading out to the right.
struct ArtBleed: Equatable {
    var width: CGFloat
    var solidFraction: CGFloat

    /// Never past the middle of the pill: on a screen without a notch there
    /// is nothing to hide the rest.
    func width(in layout: PillLayout) -> CGFloat {
        min(width, PillLayout.earWidth + layout.gapWidth / 2)
    }
}

/// The colour treatment applied to the picture, live and paused.
enum ArtTone: CaseIterable {
    case colour
    case mono
    case duotone

    func matrix(lit: Bool) -> ToneMatrix {
        switch (self, lit) {
        case (.colour, true):
            // The show's own picture, toned down a touch.
            .scale(0.85)
        case (.colour, false):
            .luminance(from: .zero, to: SIMD3(repeating: 1)).scaled(by: 0.85 * 0.5)
        case (.mono, true):
            // Whites capped at 72 %, so a white flyer never glares.
            .luminance(from: SIMD3(repeating: 0.03), to: SIMD3(repeating: 0.72))
        case (.mono, false):
            ArtTone.mono.matrix(lit: true).scaled(by: 0.5)
        case (.duotone, true):
            .luminance(from: SIMD3(0.03, 0.025, 0.02), to: NSColor.pillAccentComponents)
        case (.duotone, false):
            .luminance(from: SIMD3(repeating: 0.03), to: SIMD3(repeating: 0.8)).scaled(by: 0.5)
        }
    }
}

/// An affine colour transform on sRGB-encoded values: each output channel is
/// a weighted sum of red, green and blue, plus a bias. Matches the CSS and
/// SVG filters in the approved prototype.
struct ToneMatrix: Equatable {
    /// Rec. 709 weights, as CSS `grayscale()` uses.
    static let lumaWeights = SIMD3<Double>(0.2126, 0.7152, 0.0722)

    var red: SIMD3<Double>
    var green: SIMD3<Double>
    var blue: SIMD3<Double>
    var bias: SIMD3<Double>

    static func scale(_ k: Double) -> ToneMatrix {
        ToneMatrix(red: SIMD3(k, 0, 0), green: SIMD3(0, k, 0), blue: SIMD3(0, 0, k), bias: .zero)
    }

    /// Greyscale, then maps black to `dark` and white to `light`, linearly.
    static func luminance(from dark: SIMD3<Double>, to light: SIMD3<Double>) -> ToneMatrix {
        let range = light - dark
        return ToneMatrix(
            red: lumaWeights * range.x,
            green: lumaWeights * range.y,
            blue: lumaWeights * range.z,
            bias: dark
        )
    }

    func scaled(by k: Double) -> ToneMatrix {
        ToneMatrix(red: red * k, green: green * k, blue: blue * k, bias: bias * k)
    }

    func apply(to rgb: SIMD3<Double>) -> SIMD3<Double> {
        let out = SIMD3(
            (red * rgb).sum(),
            (green * rgb).sum(),
            (blue * rgb).sum()
        ) + bias
        return out.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
    }
}

extension NSColor {
    fileprivate static var pillAccentComponents: SIMD3<Double> {
        let color = NSColor.pillAccent
        return SIMD3(Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
    }
}

// MARK: - Artwork

/// One downloaded picture, toned for every treatment, live and paused.
struct ShowArtwork: Equatable {
    struct Pair {
        var lit: CGImage
        var paused: CGImage
    }

    let url: URL
    private let tones: [ArtTone: Pair]

    func image(_ tone: ArtTone, lit: Bool) -> CGImage? {
        tones[tone].map { lit ? $0.lit : $0.paused }
    }

    static func == (lhs: ShowArtwork, rhs: ShowArtwork) -> Bool {
        lhs.url == rhs.url
    }
}

extension ShowArtwork {
    // Colour management off: the maths runs on the sRGB-encoded values, as
    // the prototype's filters do.
    private static let context = CIContext(options: [
        .workingColorSpace: NSNull(),
        .cacheIntermediates: false
    ])

    /// Decodes and tones a picture. Slow-ish; call it off the main actor.
    init?(url: URL, data: Data) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            return nil
        }

        let input = CIImage(cgImage: picture)
        var tones: [ArtTone: Pair] = [:]
        for tone in ArtTone.allCases {
            guard let lit = Self.render(input, tone.matrix(lit: true), colorSpace: sRGB),
                  let paused = Self.render(input, tone.matrix(lit: false), colorSpace: sRGB)
            else {
                return nil
            }
            tones[tone] = Pair(lit: lit, paused: paused)
        }

        self.url = url
        self.tones = tones
    }

    private static func render(_ input: CIImage, _ matrix: ToneMatrix, colorSpace: CGColorSpace) -> CGImage? {
        let vector = { (v: SIMD3<Double>) in CIVector(x: v.x, y: v.y, z: v.z, w: 0) }
        let filter = CIFilter(name: "CIColorMatrix", parameters: [
            kCIInputImageKey: input,
            "inputRVector": vector(matrix.red),
            "inputGVector": vector(matrix.green),
            "inputBVector": vector(matrix.blue),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": vector(matrix.bias)
        ])
        guard let output = filter?.outputImage else {
            return nil
        }

        return context.createCGImage(output, from: input.extent, format: .RGBA8, colorSpace: colorSpace)
    }
}

// MARK: - Store

/// Downloads show pictures and keeps the last few in memory, toned.
@MainActor
@Observable
final class ShowArtStore {
    private(set) var artworks: [URL: ShowArtwork] = [:]

    @ObservationIgnored private var loads: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var recent: [URL] = []
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let logger = Logger(subsystem: AppConstants.logSubsystem, category: "ShowArtStore")

    /// Now and next on two channels, with room to spare.
    private static let capacity = 8
    private static let attempts = 3

    init(session: URLSession = .shared) {
        self.session = session
    }

    func artwork(for url: URL?) -> ShowArtwork? {
        url.flatMap { artworks[$0] }
    }

    /// Starts downloading any of `urls` not already cached or on the way.
    func load(_ urls: [URL]) {
        for url in urls where artworks[url] == nil && loads[url] == nil {
            loads[url] = Task { [weak self, session] in
                for attempt in 1...Self.attempts {
                    if let artwork = await Self.fetch(url, session: session) {
                        self?.store(artwork)
                        break
                    }
                    self?.logger.debug("art download failed attempt=\(attempt) url=\(url, privacy: .public)")
                    guard attempt < Self.attempts else { break }
                    try? await Task.sleep(for: .seconds(30))
                    if Task.isCancelled { break }
                }
                self?.loads[url] = nil
            }
        }
    }

    private nonisolated static func fetch(_ url: URL, session: URLSession) async -> ShowArtwork? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        guard let download = try? await session.data(for: request),
              let http = download.1 as? HTTPURLResponse, (200...299).contains(http.statusCode)
        else {
            return nil
        }

        return ShowArtwork(url: url, data: download.0)
    }

    private func store(_ artwork: ShowArtwork) {
        artworks[artwork.url] = artwork
        recent.removeAll { $0 == artwork.url }
        recent.append(artwork.url)
        while recent.count > Self.capacity {
            artworks[recent.removeFirst()] = nil
        }
    }
}
