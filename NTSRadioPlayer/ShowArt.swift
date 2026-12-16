import Accelerate
import AppKit
import ImageIO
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

/// Keep one small source so a style change never needs another download.
struct ShowArtwork: Equatable {
    let url: URL
    private let picture: CGImage

    /// The widest art style is 60 points on a 2x display. Downsample before
    /// decoding so even an unexpectedly large original stays inexpensive.
    init?(url: URL, data: Data) {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }

        self.url = url
        self.picture = picture
    }

    static func == (lhs: ShowArtwork, rhs: ShowArtwork) -> Bool {
        lhs.url == rhs.url
    }

    /// The view only needs the selected tone, once per picture or style change.
    func image(_ tone: ArtTone, lit: Bool) -> CGImage? {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let format = vImage_CGImageFormat(
                bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: sRGB,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
              ),
              var pixels = try? vImage_Buffer(cgImage: picture, format: format)
        else { return nil }
        defer { pixels.free() }

        // vImage multiplies row vectors. Applying the bias through the alpha
        // channel keeps transparent pixels transparent in premultiplied RGBA.
        let m = tone.matrix(lit: lit)
        let divisor: Int32 = 16384
        let matrix = [
            m.red.x, m.green.x, m.blue.x, 0,
            m.red.y, m.green.y, m.blue.y, 0,
            m.red.z, m.green.z, m.blue.z, 0,
            m.bias.x, m.bias.y, m.bias.z, 1
        ].map { Int16(($0 * Double(divisor)).rounded()) }

        var output = pixels
        guard vImageMatrixMultiply_ARGB8888(&pixels, &output, matrix, divisor, nil, nil, 0) == kvImageNoError
        else { return nil }
        return try? output.createCGImage(format: format)
    }
}

// MARK: - Store

/// Retains just the pictures currently on air, one per station.
@MainActor
@Observable
final class ShowArtStore {
    private(set) var artworks: [URL: ShowArtwork] = [:]

    private let fetch: @Sendable (URL) async -> ShowArtwork?
    private nonisolated static let logger = Logger(subsystem: AppConstants.logSubsystem, category: "ShowArtStore")

    init(fetch: @escaping @Sendable (URL) async -> ShowArtwork? = { await ShowArtStore.download($0) }) {
        self.fetch = fetch
    }

    func artwork(for url: URL?) -> ShowArtwork? {
        url.flatMap { artworks[$0] }
    }

    /// The pill's .task cancels the group (including retries) at a show change.
    func load(_ urls: [URL]) async {
        guard !Task.isCancelled else { return }
        let wanted = Set(urls)
        for url in artworks.keys where !wanted.contains(url) {
            artworks[url] = nil
        }

        await withTaskGroup(of: ShowArtwork?.self) { group in
            for url in wanted where artworks[url] == nil {
                group.addTask { [fetch] in await fetch(url) }
            }
            for await artwork in group {
                guard !Task.isCancelled else { return }
                if let artwork {
                    artworks[artwork.url] = artwork
                }
            }
        }
    }

    private nonisolated static func download(_ url: URL) async -> ShowArtwork? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15

        for attempt in 1...3 {
            if attempt > 1 {
                do { try await Task.sleep(for: .seconds(30)) } catch { return nil }
            }
            guard !Task.isCancelled else { return nil }
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
               !Task.isCancelled, let artwork = ShowArtwork(url: url, data: data) {
                return artwork
            }
            logger.debug("art download failed attempt=\(attempt) url=\(url, privacy: .public)")
        }
        return nil
    }
}
