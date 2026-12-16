import AppKit
import SwiftUI

/// The black pill hanging from the top of the screen. At rest it shows the
/// picture of the show on now and the station; on hover it opens to the
/// 1 / 2 / play row.
struct PillView: View {
    @ObservedObject var player: RadioPlayerService
    let model: PillModel
    let artStore: ShowArtStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var targetFrames: [HoverTarget: CGRect] = [:]
    // Set from the right-click "Art Style" menu.
    @AppStorage(ArtTreatment.defaultsKey) private var artTreatment: ArtTreatment = .colour

    fileprivate static let space = "pill"

    var body: some View {
        let layout = model.layout
        let expanded = model.isExpanded
        let corners = expanded ? PillLayout.expandedCorners : PillLayout.collapsedCorners
        let size = layout.pillSize(expanded: expanded)
        let status = PillStatus(state: player.state)
        let pictures = status.phase == .idle ? [] : status.pictureURLsByStation
        let shape = PillShape(flare: corners.flare, radius: corners.radius)

        VStack(spacing: 0) {
            VStack(spacing: 0) {
                ears(status: status, expanded: expanded)
                    .frame(height: layout.bandHeight)

                if expanded {
                    controls(status: status)
                        .frame(height: PillLayout.controlsHeight)
                        .transition(controlsTransition)
                }
            }
            .padding(.horizontal, corners.flare)
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(shape.fill(.black))
            .clipShape(shape)
            .shadow(color: .black.opacity(expanded ? 0.35 : 0), radius: 12, y: 6)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(HoverFramesKey.self) { targetFrames = $0 }
        .task(id: pictures) {
            // Both channels, so switching station has its picture ready.
            await artStore.load(pictures)
        }
        .animation(morphAnimation(expanded: expanded), value: expanded)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    // MARK: Ears

    private func ears(status: PillStatus, expanded: Bool) -> some View {
        let band = model.layout.bandHeight
        let bleedWidth = artTreatment.bleed?.width(in: model.layout)

        return ZStack(alignment: .leading) {
            // A bleeding picture hangs off the pill's edge, so it stays put
            // when the ears slide in.
            if let bleedWidth {
                showArt(
                    status: status,
                    size: CGSize(width: bleedWidth, height: band),
                    hitSize: CGSize(width: bleedWidth, height: band)
                )
            }

            HStack(spacing: 0) {
                if bleedWidth != nil {
                    Color.clear
                        .frame(width: PillLayout.earWidth)
                        .allowsHitTesting(false)
                } else {
                    showArt(
                        status: status,
                        size: CGSize(width: PillLayout.artSize, height: PillLayout.artSize),
                        hitSize: CGSize(width: PillLayout.earWidth, height: band)
                    )
                }

                Spacer(minLength: 0)

                stationMark(status: status)
                    .frame(width: PillLayout.earWidth)
            }
            .padding(.horizontal, expanded ? PillLayout.expandedEarInset : 0)
        }
    }

    /// The show's picture; clicking it opens the episode on nts.live.
    private func showArt(status: PillStatus, size: CGSize, hitSize: CGSize) -> some View {
        let link = status.episodeURL
        let title = status.station.map { status.titles[$0] ?? $0.displayName }

        return Button {
            if let link {
                NSWorkspace.shared.open(link)
            }
        } label: {
            ShowArtView(
                phase: status.phase,
                station: status.station,
                artwork: artStore.artwork(for: status.pictureURL),
                treatment: artTreatment,
                size: size
            )
            .frame(width: hitSize.width, height: hitSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShowArtButtonStyle(isHovered: link != nil && hoveredTarget == .art))
        .allowsHitTesting(link != nil)
        .reportFrame(as: .art)
        .accessibilityLabel(title.map { "Open \($0) on nts.live" } ?? "Show picture")
        .accessibilityHidden(link == nil)
    }

    @ViewBuilder
    private func stationMark(status: PillStatus) -> some View {
        if status.phase == .unavailable {
            Image(systemName: "exclamationmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.pillAccent)
                .accessibilityLabel("Stream unavailable")
        } else if let station = status.station {
            if artTreatment.showsStationNumber {
                stationNumber(station, status: status)
            }
        } else {
            Text("NTS")
                .font(.system(size: 8.5, weight: .heavy))
                .tracking(0.6)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func stationNumber(_ station: Station, status: PillStatus) -> some View {
        Text(station.badgeLabel)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(status.isOnAir ? 0.95 : 0.5))
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: station)
                .accessibilityLabel(station.displayName)
    }

    // MARK: Controls

    private func controls(status: PillStatus) -> some View {
        let hovered = hoveredTarget
        let previewed: Station? = if case .station(let station) = hovered { station } else { nil }
        let copy = status.copy(previewing: previewed)

        return HStack(spacing: 6) {
            ForEach(Station.allCases) { station in
                Button {
                    select(station, status: status)
                } label: {
                    Text(station.badgeLabel)
                }
                .buttonStyle(StationButtonStyle(
                    isActive: status.activeStation == station,
                    isHovered: hovered == .station(station)
                ))
                .reportFrame(as: .station(station))
                .accessibilityLabel(station.displayName)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(copy.caption)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .textCase(.uppercase)
                    .foregroundStyle(.white.opacity(0.45))
                Text(copy.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .contentTransition(.opacity)
            .animation(.easeOut(duration: 0.15), value: copy)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Task { try? await player.togglePlayback() }
            } label: {
                Image(systemName: status.showsPause ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PlayButtonStyle(isHovered: hovered == .play))
            .reportFrame(as: .play)
            .accessibilityLabel(status.showsPause ? "Pause" : "Play")
        }
        .padding(.horizontal, PillLayout.controlsInset)
        .padding(.bottom, 4)
    }

    private var hoveredTarget: HoverTarget? {
        guard let pointer = model.pointer else { return nil }
        return targetFrames.first { $0.value.insetBy(dx: -3, dy: -3).contains(pointer) }?.key
    }

    private func select(_ station: Station, status: PillStatus) {
        // Clicking the station that's already on air leaves it playing.
        guard !(status.activeStation == station && status.showsPause) else { return }
        Task { try? await player.play(station: station) }
    }

    // MARK: Motion

    private func morphAnimation(expanded: Bool) -> Animation {
        if reduceMotion {
            return .easeInOut(duration: 0.16)
        }

        // Opening gets a touch of bounce; closing settles faster and flat.
        return expanded ? .spring(duration: 0.42, bounce: 0.2) : .spring(duration: 0.3, bounce: 0)
    }

    private var controlsTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }

        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.94, anchor: .top))
                .combined(with: .modifier(active: BlurModifier(radius: 6), identity: BlurModifier(radius: 0)))
                .animation(.easeOut(duration: 0.24).delay(0.05)),
            removal: .opacity.animation(.easeOut(duration: 0.1))
        )
    }
}

// MARK: - Status

/// The player state, reduced to what the pill shows.
struct PillStatus: Equatable {
    enum Phase: Equatable {
        case idle
        case tuning
        case live
        case paused
        case unavailable
    }

    struct Copy: Equatable {
        var caption: String
        var title: String
    }

    var phase: Phase
    var station: Station?
    var titles: [Station: String]
    var pictureURLs: [Station: URL]
    var episodeURLs: [Station: URL]

    init(state: PlayerState) {
        station = state.currentStation
        titles = Self.byStation(state.nowTitle(for:))
        pictureURLs = Self.byStation(state.pictureURL(for:))
        episodeURLs = Self.byStation(state.episodeURL(for:))

        if !(state.lastError ?? "").isEmpty || state.statusText == "Unavailable" {
            phase = .unavailable
        } else if state.isPlaying {
            phase = state.statusText.hasPrefix("Connecting") ? .tuning : .live
        } else if state.currentStation != nil {
            phase = .paused
        } else {
            phase = .idle
        }
    }

    /// The station whose button reads as selected.
    var activeStation: Station? {
        phase == .idle ? nil : station
    }

    var isOnAir: Bool {
        phase == .live || phase == .tuning
    }

    var showsPause: Bool {
        isOnAir
    }

    /// The picture of the show on the current station.
    var pictureURL: URL? {
        station.flatMap { pictureURLs[$0] }
    }

    /// Where clicking the picture goes; nothing before a station is picked.
    var episodeURL: URL? {
        phase == .idle ? nil : station.flatMap { episodeURLs[$0] }
    }

    /// Every channel's picture, in station order.
    var pictureURLsByStation: [URL] {
        Station.allCases.compactMap { pictureURLs[$0] }
    }

    private static func byStation<Value>(_ value: (Station) -> Value?) -> [Station: Value] {
        Dictionary(uniqueKeysWithValues: Station.allCases.compactMap { station in
            value(station).map { (station, $0) }
        })
    }

    /// Caption and title for the controls row. Hovering a station that isn't
    /// on air previews what it's playing.
    func copy(previewing previewed: Station?) -> Copy {
        if let previewed, !(previewed == station && isOnAir) {
            return Copy(caption: previewed.displayName, title: titles[previewed] ?? "Live now")
        }

        guard let station else {
            return Copy(caption: "NTS Radio", title: "Pick a channel")
        }

        let title = titles[station] ?? station.displayName
        return switch phase {
        case .live: Copy(caption: "Live · \(station.displayName)", title: title)
        case .tuning: Copy(caption: "Tuning in · \(station.displayName)", title: title)
        case .paused: Copy(caption: "Paused · \(station.displayName)", title: title)
        case .unavailable: Copy(caption: "Can't reach \(station.displayName)", title: "Press play to retry")
        case .idle: Copy(caption: "NTS Radio", title: "Pick a channel")
        }
    }
}

// MARK: - Shape

/// A notch-style pill: flush with the top edge, flaring into it with two
/// concave curves, rounded at the bottom.
struct PillShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set {
            flare = newValue.first
            radius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let flare = min(flare, rect.width / 4)
        let radius = max(0, min(radius, rect.height - flare, (rect.width - 2 * flare) / 2))

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + flare, y: rect.minY + flare),
            control: CGPoint(x: rect.minX + flare, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + flare, y: rect.maxY - radius))
        path.addArc(
            tangent1End: CGPoint(x: rect.minX + flare, y: rect.maxY),
            tangent2End: CGPoint(x: rect.minX + flare + radius, y: rect.maxY),
            radius: radius
        )
        path.addLine(to: CGPoint(x: rect.maxX - flare - radius, y: rect.maxY))
        path.addArc(
            tangent1End: CGPoint(x: rect.maxX - flare, y: rect.maxY),
            tangent2End: CGPoint(x: rect.maxX - flare, y: rect.maxY - radius),
            radius: radius
        )
        path.addLine(to: CGPoint(x: rect.maxX - flare, y: rect.minY + flare))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - flare, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Buttons

private struct StationButtonStyle: ButtonStyle {
    var isActive: Bool
    var isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(isActive ? Color.black : Color.white.opacity(isHovered ? 1 : 0.7))
            .frame(width: 26, height: 26)
            .background(Circle().fill(isActive ? Color.white : Color.white.opacity(isHovered ? 0.18 : 0.09)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .animation(.easeOut(duration: 0.2), value: isActive)
    }
}

private struct PlayButtonStyle: ButtonStyle {
    var isHovered: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 28, height: 28)
            .background(Circle().fill(Color.pillAccent))
            .overlay(Circle().fill(.white.opacity(isHovered ? 0.14 : 0)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}

// MARK: - Hover hit-testing

/// The panel never becomes key, so hover comes from the panel's own pointer
/// tracking, hit-tested against frames the buttons report here.
enum HoverTarget: Hashable {
    case station(Station)
    case play
    case art
}

private struct HoverFramesKey: PreferenceKey {
    static var defaultValue: [HoverTarget: CGRect] { [:] }

    static func reduce(value: inout [HoverTarget: CGRect], nextValue: () -> [HoverTarget: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func reportFrame(as target: HoverTarget) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: HoverFramesKey.self,
                    value: [target: proxy.frame(in: .named(PillView.space))]
                )
            }
        }
    }
}

private struct BlurModifier: ViewModifier {
    var radius: CGFloat

    func body(content: Content) -> some View {
        content.blur(radius: radius)
    }
}

// MARK: - Colour

extension NSColor {
    static let pillAccent = NSColor(srgbRed: 1, green: 0.604, blue: 0.302, alpha: 1)
}

extension Color {
    static let pillAccent = Color(nsColor: .pillAccent)
}
