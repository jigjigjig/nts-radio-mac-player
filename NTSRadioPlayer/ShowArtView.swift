import SwiftUI

/// The picture of the show on now, in the left ear. It dims when paused,
/// flickers on like a sign when a station locks in, and crossfades when the
/// show changes.
struct ShowArtView: View {
    var phase: PillStatus.Phase
    var station: Station?
    /// The current station's picture, once downloaded.
    var artwork: ShowArtwork?
    var treatment: ArtTreatment
    var size: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Two layers, so one picture can give way to the next.
    @State private var slots = [Slot(), Slot()]
    @State private var front = 0
    /// How far the lit picture shows over the paused look.
    @State private var lit = 0.0
    @State private var placeholderOpacity = 1.0
    @State private var artOpacity = 0.0
    @State private var shown: URL?

    private struct Slot {
        var artwork: ShowArtwork?
        var paused: CGImage?
        var lit: CGImage?
        var opacity = 0.0
        /// Bumped to play the flicker.
        var flicker = 0

        mutating func set(_ picture: ShowArtwork?, tone: ArtTone) {
            artwork = picture
            paused = picture?.image(tone, lit: false)
            lit = picture?.image(tone, lit: true)
        }
    }

    private var input: ArtPlan.Input {
        ArtPlan.Input(phase: phase, station: station, wanted: artwork?.url)
    }

    var body: some View {
        let tone = treatment.tone

        ZStack {
            if treatment.bleed == nil {
                RoundedRectangle(cornerRadius: PillLayout.artCornerRadius)
                    .fill(.white.opacity(0.08))
                    .opacity(placeholderOpacity)
            }

            slot(0)
            slot(1)
        }
        .frame(width: size.width, height: size.height)
        .modifier(ArtShape(bleed: treatment.bleed))
        .onChange(of: tone) { _, tone in
            for index in slots.indices {
                let picture = slots[index].artwork
                slots[index].set(picture, tone: tone)
            }
        }
        .onAppear {
            if let plan = ArtPlan.make(from: nil, to: input, shown: nil, reduceMotion: reduceMotion) {
                apply(plan, animated: false)
            }
        }
        .onChange(of: input) { old, new in
            if let plan = ArtPlan.make(from: old, to: new, shown: shown, reduceMotion: reduceMotion) {
                apply(plan, animated: true)
            }
        }
    }

    private func slot(_ index: Int) -> some View {
        let slot = slots[index]

        // The paused look sits underneath, so the flicker runs between dim
        // and lit rather than through black.
        return ZStack {
            picture(slot.paused)
            picture(slot.lit)
                .keyframeAnimator(initialValue: 1.0, trigger: slot.flicker) { content, multiplier in
                    content.opacity(multiplier)
                } keyframes: { _ in
                    ArtFlicker.keyframes
                }
                .opacity(lit)
        }
        .opacity(slot.opacity)
        .opacity(artOpacity)
    }

    @ViewBuilder
    private func picture(_ image: CGImage?) -> some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            Color.clear
                .frame(width: size.width, height: size.height)
        }
    }

    // MARK: Running a plan

    private func apply(_ plan: ArtPlan, animated: Bool) {
        if let reveal = plan.reveal {
            let picture = reveal.url != nil && reveal.url == artwork?.url ? artwork : nil
            put(picture, motion: animated ? reveal.motion : .cut)
        }

        if plan.flickersFront && animated {
            slots[front].flicker += 1
        }

        switch plan.lit {
        case .jump(let value)?:
            withoutAnimation { lit = value }
        case .fade(let value, let duration)?:
            animate(.easeOut(duration: duration), animated) { lit = value }
        case nil:
            break
        }

        let fade = reduceMotion ? 0.2 : 0.25
        animate(.easeOut(duration: 0.2), animated) { placeholderOpacity = plan.placeholderOpacity }
        animate(.easeOut(duration: fade), animated) { artOpacity = plan.artOpacity }
        shown = plan.shown
    }

    private func put(_ picture: ShowArtwork?, motion: ArtPlan.Motion) {
        let back = 1 - front

        switch motion {
        case .cut:
            withoutAnimation {
                slots[front].set(picture, tone: treatment.tone)
                slots[front].opacity = 1
                slots[back].set(nil, tone: treatment.tone)
                slots[back].opacity = 0
            }
        case .flicker:
            // The new picture swaps in at the start of the flicker.
            withoutAnimation {
                slots[back].set(picture, tone: treatment.tone)
                slots[back].opacity = 1
                slots[front].set(nil, tone: treatment.tone)
                slots[front].opacity = 0
            }
            slots[back].flicker += 1
            front = back
        case .fade(let duration):
            fade(to: picture, in: back, .easeOut(duration: duration))
        case .crossfade(let duration):
            fade(to: picture, in: back, .easeInOut(duration: duration))
        }
    }

    private func fade(to picture: ShowArtwork?, in back: Int, _ curve: Animation) {
        withoutAnimation {
            slots[back].set(picture, tone: treatment.tone)
            slots[back].opacity = 0
        }
        withAnimation(curve, completionCriteria: .removed) {
            slots[back].opacity = 1
            slots[1 - back].opacity = 0
        } completion: {
            // A rapid station switch may already have reused the old slot.
            if slots[1 - back].opacity == 0 {
                slots[1 - back].set(nil, tone: treatment.tone)
            }
        }
        front = back
    }

    private func animate(_ animation: Animation, _ animated: Bool, _ body: () -> Void) {
        if animated {
            withAnimation(animation, body)
        } else {
            withoutAnimation(body)
        }
    }

    private func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }
}

/// Tile: a rounded square. Bleed: fades out to the right, and the pill's own
/// clip shape rounds its outer corner.
private struct ArtShape: ViewModifier {
    var bleed: ArtBleed?

    func body(content: Content) -> some View {
        if let bleed {
            content.mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: bleed.solidFraction),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
        } else {
            content.clipShape(RoundedRectangle(cornerRadius: PillLayout.artCornerRadius))
        }
    }
}

// MARK: - Flicker

enum ArtFlicker {
    /// Multiplies the lit picture's opacity as it comes on: hard steps with
    /// no easing, about 0.2 s, then rests at 1.
    static var keyframes: some Keyframes<Double> {
        KeyframeTrack {
            MoveKeyframe(1.0)
            LinearKeyframe(1.0, duration: 0.04)
            MoveKeyframe(0.15)
            LinearKeyframe(0.15, duration: 0.07)
            MoveKeyframe(1.0)
            LinearKeyframe(1.0, duration: 0.04)
            MoveKeyframe(0.35)
            LinearKeyframe(0.35, duration: 0.06)
            MoveKeyframe(1.0)
            LinearKeyframe(1.0, duration: 0.01)
        }
    }
}

// MARK: - Plan

/// What the art does when the phase, the station or the picture changes. A
/// port of the approved prototype's `enter`, `reveal` and `showChanged`,
/// kept apart from the view so tests can check it.
struct ArtPlan: Equatable {
    struct Input: Equatable {
        var phase: PillStatus.Phase
        var station: Station?
        /// The current station's picture, once downloaded.
        var wanted: URL?
    }

    enum Motion: Equatable {
        /// Swaps in place.
        case cut
        /// Flickers on like a sign.
        case flicker
        /// Ease-out.
        case fade(TimeInterval)
        /// Ease-in-out.
        case crossfade(TimeInterval)
    }

    struct Reveal: Equatable {
        /// nil takes the picture down.
        var url: URL?
        var motion: Motion
    }

    enum Lit: Equatable {
        case jump(Double)
        case fade(to: Double, duration: TimeInterval)
    }

    /// A picture to put up; nil keeps the one that's up.
    var reveal: Reveal?
    var lit: Lit?
    /// Replays the flicker on the picture already up.
    var flickersFront = false
    var placeholderOpacity: Double
    var artOpacity: Double
    /// The picture up once the plan has run.
    var shown: URL?

    /// Returns nil when nothing needs to change.
    static func make(from old: Input?, to new: Input, shown: URL?, reduceMotion: Bool) -> ArtPlan? {
        guard let old, old.phase == new.phase, old.station == new.station else {
            return enter(new, from: old?.phase, shown: shown, reduceMotion: reduceMotion)
        }

        guard old.wanted != new.wanted else {
            return nil
        }

        return showChanged(new, shown: shown, reduceMotion: reduceMotion)
    }

    private static func showsArt(_ phase: PillStatus.Phase) -> Bool {
        phase == .live || phase == .paused || phase == .unavailable
    }

    private static func artOpacity(_ phase: PillStatus.Phase) -> Double {
        switch phase {
        case .idle: 0
        case .unavailable: 0.5
        case .tuning, .live, .paused: 1
        }
    }

    private static func enter(
        _ input: Input,
        from previous: PillStatus.Phase?,
        shown: URL?,
        reduceMotion reduce: Bool
    ) -> ArtPlan {
        let phase = input.phase
        let wanted = showsArt(phase) ? input.wanted : nil
        var reveal: Reveal?
        var lit: Lit
        var flickersFront = false

        if phase == .live {
            if wanted != shown {
                // Locked in on a new station: swap to its picture as the
                // sign flickers on.
                reveal = Reveal(url: wanted, motion: reduce || wanted == nil ? .fade(0.2) : .flicker)
                lit = .jump(1)
            } else if previous == .tuning && !reduce {
                lit = .jump(1)
                flickersFront = true
            } else {
                lit = .fade(to: 1, duration: reduce ? 0.2 : 0.3)
            }
        } else {
            // While tuning, the last picture stays up in its paused look.
            if showsArt(phase) && wanted != shown {
                reveal = Reveal(url: wanted, motion: .cut)
            }
            lit = .fade(to: 0, duration: phase == .tuning || reduce ? 0.2 : 0.3)
        }

        var after = shown
        if let reveal {
            after = reveal.url
        }
        if phase == .idle {
            after = nil
        }

        return ArtPlan(
            reveal: reveal,
            lit: lit,
            flickersFront: flickersFront,
            placeholderOpacity: phase == .idle || after == nil ? 1 : 0,
            artOpacity: artOpacity(phase),
            shown: after
        )
    }

    private static func showChanged(_ input: Input, shown: URL?, reduceMotion reduce: Bool) -> ArtPlan? {
        // A picture that arrives while tuning waits for the lock. When the
        // new picture is still downloading, the old one stays up.
        guard showsArt(input.phase), let wanted = input.wanted, wanted != shown else {
            return nil
        }

        let motion: Motion = if reduce {
            .fade(0.2)
        } else if input.phase == .live && shown == nil {
            // Nothing was up yet, so this is the lock arriving late.
            .flicker
        } else {
            .crossfade(0.6)
        }

        return ArtPlan(
            reveal: Reveal(url: wanted, motion: motion),
            lit: nil,
            placeholderOpacity: 0,
            artOpacity: artOpacity(input.phase),
            shown: wanted
        )
    }
}

// MARK: - Button

/// Hover brightens the picture; a press nudges it in.
struct ShowArtButtonStyle: ButtonStyle {
    var isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // SwiftUI multiplies sRGB-encoded values, like CSS brightness().
            .colorMultiply(Color(.sRGB, white: isHovered ? 1.15 : 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}
