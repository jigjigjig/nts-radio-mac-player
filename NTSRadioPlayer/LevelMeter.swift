import AppKit
import SwiftUI

/// Three short bars that breathe slowly while a station is live: enough to
/// say "on air" without pulling your eye. The motion runs as Core Animation
/// on the render server, so the always-on pill costs the app nothing per frame.
struct LevelMeter: NSViewRepresentable {
    enum Mode: Equatable {
        case off
        case resting
        case tuning
        case live
    }

    var mode: Mode
    var reduceMotion: Bool

    func makeNSView(context: Context) -> LevelMeterView {
        LevelMeterView()
    }

    func updateNSView(_ view: LevelMeterView, context: Context) {
        view.configure(mode: mode, reduceMotion: reduceMotion)
    }
}

final class LevelMeterView: NSView {
    private static let barWidth: CGFloat = 2
    private static let barSpacing: CGFloat = 2
    private static let animationKey = "level"

    /// Each bar drifts between two heights, slowly and out of step, so the
    /// glyph never looks like it's dancing.
    private static let breaths: [(low: CGFloat, high: CGFloat, halfPeriod: CFTimeInterval, delay: CFTimeInterval)] = [
        (0.45, 0.65, 1.7, 0.0),
        (0.7, 0.95, 2.1, 0.6),
        (0.5, 0.7, 1.9, 1.1)
    ]

    private let bars: [CALayer] = (0..<3).map { _ in CALayer() }
    private var mode: LevelMeter.Mode = .off
    private var reduceMotion = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        for bar in bars {
            layer?.addSublayer(bar)
        }
        applyMode()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: CGFloat(bars.count) * Self.barWidth + CGFloat(bars.count - 1) * Self.barSpacing,
            height: 10
        )
    }

    override func layout() {
        super.layout()
        let total = intrinsicContentSize.width
        var x = (bounds.width - total) / 2

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for bar in bars {
            bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: bounds.height)
            bar.position = CGPoint(x: x + Self.barWidth / 2, y: bounds.midY)
            bar.cornerRadius = Self.barWidth / 2
            x += Self.barWidth + Self.barSpacing
        }
        CATransaction.commit()
    }

    // Layer animations are dropped when a view leaves its window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyMode()
    }

    func configure(mode: LevelMeter.Mode, reduceMotion: Bool) {
        guard mode != self.mode || reduceMotion != self.reduceMotion else { return }
        self.mode = mode
        self.reduceMotion = reduceMotion
        applyMode()
    }

    private func applyMode() {
        let color = barColor.cgColor
        let scales = restingScales

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.3)
        for (index, bar) in bars.enumerated() {
            bar.removeAnimation(forKey: Self.animationKey)
            bar.backgroundColor = color
            bar.opacity = 1
            bar.transform = CATransform3DMakeScale(1, scales[index], 1)
        }
        CATransaction.commit()

        guard window != nil, !reduceMotion else { return }

        let now = CACurrentMediaTime()
        switch mode {
        case .live:
            for (bar, breath) in zip(bars, Self.breaths) {
                let animation = CABasicAnimation(keyPath: "transform.scale.y")
                animation.fromValue = breath.low
                animation.toValue = breath.high
                animation.duration = breath.halfPeriod
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                animation.beginTime = bar.convertTime(now, from: nil) + breath.delay
                animation.fillMode = .backwards
                bar.add(animation, forKey: Self.animationKey)
            }
        case .tuning:
            // A soft, shared pulse while the stream buffers.
            for bar in bars {
                let animation = CABasicAnimation(keyPath: "opacity")
                animation.fromValue = 1
                animation.toValue = 0.35
                animation.duration = 0.7
                animation.autoreverses = true
                animation.repeatCount = .infinity
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                bar.add(animation, forKey: Self.animationKey)
            }
        case .off, .resting:
            break
        }
    }

    private var barColor: NSColor {
        switch mode {
        case .live: .pillAccent
        case .tuning: .white.withAlphaComponent(0.6)
        case .resting: .white.withAlphaComponent(0.4)
        case .off: .white.withAlphaComponent(0.28)
        }
    }

    private var restingScales: [CGFloat] {
        switch mode {
        case .live: [0.55, 0.85, 0.6]
        case .tuning, .resting: [0.45, 0.75, 0.55]
        case .off: [0.3, 0.3, 0.3]
        }
    }
}

extension NSColor {
    static let pillAccent = NSColor(srgbRed: 1, green: 0.604, blue: 0.302, alpha: 1)
}

extension Color {
    static let pillAccent = Color(nsColor: .pillAccent)
}
