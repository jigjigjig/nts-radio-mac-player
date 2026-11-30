import AppKit

/// Size and position of the pill on one screen. The pill hangs from the top
/// edge and, on a MacBook, wraps around the camera notch so its two "ears"
/// sit either side of it.
struct PillLayout: Equatable {
    struct Corners: Equatable {
        /// Width of the concave curves where the pill meets the top edge.
        var flare: CGFloat
        /// Radius of the two bottom corners.
        var radius: CGFloat
    }

    /// Height of the strip the pill hangs from: the notch, or the menu bar.
    var bandHeight: CGFloat
    /// Width kept clear in the middle of the band: the notch, or a small gap.
    var gapWidth: CGFloat
    /// Horizontal centre of the pill, in global screen coordinates.
    var centerX: CGFloat
    /// Top edge of the screen, in global screen coordinates.
    var topY: CGFloat

    static let earWidth: CGFloat = 24
    static let controlsHeight: CGFloat = 48
    static let minimumExpandedWidth: CGFloat = 300
    static let collapsedCorners = Corners(flare: 6, radius: 10)
    static let expandedCorners = Corners(flare: 10, radius: 18)
    /// Ears slide this far inward when expanded, to sit over the controls.
    static let expandedEarInset: CGFloat = 13
    static let controlsInset: CGFloat = 12
    /// The show's picture, centred in the left ear.
    static let artSize: CGFloat = 18
    static let artCornerRadius: CGFloat = 4.5
    /// Transparent room around the expanded pill for its shadow.
    static let shadowMargin = NSEdgeInsets(top: 0, left: 28, bottom: 32, right: 28)

    var collapsedSize: CGSize {
        CGSize(
            width: gapWidth + 2 * Self.earWidth + 2 * Self.collapsedCorners.flare,
            height: bandHeight
        )
    }

    var expandedSize: CGSize {
        CGSize(
            width: max(collapsedSize.width + 60, Self.minimumExpandedWidth),
            height: bandHeight + Self.controlsHeight
        )
    }

    func pillSize(expanded: Bool) -> CGSize {
        expanded ? expandedSize : collapsedSize
    }

    /// The panel's frame. Collapsed, it hugs the pill so the rest of the menu
    /// bar stays clickable; expanded, it adds room for the shadow.
    func windowFrame(expanded: Bool) -> CGRect {
        let pill = pillSize(expanded: expanded)
        let margin = expanded ? Self.shadowMargin : NSEdgeInsets()
        let width = pill.width + margin.left + margin.right
        let height = pill.height + margin.bottom
        return CGRect(x: centerX - width / 2, y: topY - height, width: width, height: height)
    }
}

extension PillLayout {
    init(screen: NSScreen) {
        let frame = screen.frame

        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea?.width,
           let right = screen.auxiliaryTopRightArea?.width {
            let notchWidth = frame.width - left - right
            self.init(
                bandHeight: screen.safeAreaInsets.top,
                gapWidth: notchWidth,
                centerX: frame.minX + left + notchWidth / 2,
                topY: frame.maxY
            )
            return
        }

        // With an auto-hiding menu bar the visible frame reaches the top.
        let menuBarHeight = frame.maxY - screen.visibleFrame.maxY
        self.init(
            bandHeight: menuBarHeight > 0 ? menuBarHeight : NSStatusBar.system.thickness,
            gapWidth: 8,
            centerX: frame.midX,
            topY: frame.maxY
        )
    }
}
