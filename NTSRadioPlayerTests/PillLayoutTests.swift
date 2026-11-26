import CoreGraphics
import Testing
@testable import NTSRadioPlayer

struct PillLayoutTests {
    // A 14" MacBook Pro: 185 pt notch, 32 pt tall.
    let notched = PillLayout(bandHeight: 32, gapWidth: 185, centerX: 864, topY: 1117)
    let plain = PillLayout(bandHeight: 24, gapWidth: 8, centerX: 960, topY: 1080)

    @Test func `collapsed pill leaves an ear on each side of the notch`() {
        let size = notched.collapsedSize
        let earRoom = (size.width - notched.gapWidth) / 2 - PillLayout.collapsedCorners.flare

        #expect(earRoom == PillLayout.earWidth)
        #expect(size.height == notched.bandHeight)
    }

    @Test func `expanded pill is wider and adds the controls row`() {
        for layout in [notched, plain] {
            #expect(layout.expandedSize.width > layout.collapsedSize.width)
            #expect(layout.expandedSize.width >= PillLayout.minimumExpandedWidth)
            #expect(layout.expandedSize.height == layout.bandHeight + PillLayout.controlsHeight)
        }
    }

    @Test(arguments: [false, true])
    func `window hangs from the top edge, centred on the pill`(expanded: Bool) {
        let frame = notched.windowFrame(expanded: expanded)

        #expect(frame.maxY == notched.topY)
        #expect(frame.midX == notched.centerX)
    }

    @Test func `collapsed window hugs the pill so the menu bar stays clickable`() {
        let frame = plain.windowFrame(expanded: false)

        #expect(frame.size == plain.collapsedSize)
    }
}

struct PillStatusTests {
    func state(
        station: Station?,
        playing: Bool,
        status: String,
        error: String? = nil
    ) -> PlayerState {
        PlayerState(
            currentStation: station,
            isPlaying: playing,
            statusText: status,
            lastError: error,
            updatedAt: .now,
            nts1NowTitle: "Morning Show",
            nts2NowTitle: nil
        )
    }

    @Test func `maps player state to phases`() {
        #expect(PillStatus(state: .idle()).phase == .idle)
        #expect(PillStatus(state: state(station: .nts1, playing: true, status: "Connecting NTS 1")).phase == .tuning)
        #expect(PillStatus(state: state(station: .nts1, playing: true, status: "Playing NTS 1")).phase == .live)
        #expect(PillStatus(state: state(station: .nts1, playing: false, status: "Paused")).phase == .paused)
        #expect(PillStatus(state: state(station: .nts1, playing: false, status: "Unavailable", error: "x")).phase == .unavailable)
    }

    @Test func `live copy shows the show title`() {
        let status = PillStatus(state: state(station: .nts1, playing: true, status: "Playing NTS 1"))

        #expect(status.copy(previewing: nil) == .init(caption: "Live · NTS 1", title: "Morning Show"))
    }

    @Test func `hovering the other station previews it`() {
        let status = PillStatus(state: state(station: .nts1, playing: true, status: "Playing NTS 1"))

        #expect(status.copy(previewing: .nts2) == .init(caption: "NTS 2", title: "Live now"))
        #expect(status.copy(previewing: .nts1) == status.copy(previewing: nil))
    }

    @Test func `nothing is selected before the first play`() {
        let status = PillStatus(state: .idle())

        #expect(status.activeStation == nil)
        #expect(status.copy(previewing: nil).title == "Pick a channel")
    }
}
