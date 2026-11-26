// Draws the disk image window background at 1x and 2x.
// Usage: swift scripts/dmg/render-background.swift <output-dir>
//
// Icon positions live in settings.py; keep appX, appsX and iconY in sync with it.
//
// The window stays light on purpose: Finder draws icon labels in dark text on a
// background picture, even in Dark Mode, so a dark window hides the names.

import AppKit

let width: CGFloat = 560
let height: CGFloat = 380
let appX: CGFloat = 140
let appsX: CGFloat = 420
let iconY: CGFloat = 154

let paper = NSColor(srgbRed: 0.965, green: 0.957, blue: 0.941, alpha: 1)
let paperShade = NSColor(srgbRed: 0.925, green: 0.914, blue: 0.894, alpha: 1)
let ink = NSColor(srgbRed: 0.043, green: 0.043, blue: 0.043, alpha: 1)
let muted = NSColor(srgbRed: 0.42, green: 0.41, blue: 0.40, alpha: 1)
let accent = NSColor(srgbRed: 1, green: 0.604, blue: 0.302, alpha: 1)

func drawBackground() {
    NSGradient(starting: paper, ending: paperShade)!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: 90)
}

/// The app itself: a black pill hanging from the top edge, with the play
/// button and a quiet level meter.
func drawPill() {
    let pillWidth: CGFloat = 116
    let pillHeight: CGFloat = 30
    let rect = NSRect(x: (width - pillWidth) / 2, y: -pillHeight, width: pillWidth, height: pillHeight * 2)
    ink.setFill()
    NSBezierPath(roundedRect: rect, xRadius: pillHeight / 2, yRadius: pillHeight / 2).fill()

    let midY = pillHeight / 2
    let playCenter = CGPoint(x: rect.minX + 19, y: midY)
    accent.setFill()
    NSBezierPath(ovalIn: NSRect(x: playCenter.x - 9, y: playCenter.y - 9, width: 18, height: 18)).fill()

    let triangle = NSBezierPath()
    triangle.move(to: CGPoint(x: playCenter.x - 2.6, y: playCenter.y - 4.2))
    triangle.line(to: CGPoint(x: playCenter.x + 4.4, y: playCenter.y))
    triangle.line(to: CGPoint(x: playCenter.x - 2.6, y: playCenter.y + 4.2))
    triangle.close()
    ink.setFill()
    triangle.fill()

    let bars: [CGFloat] = [6, 11, 8, 13, 7, 10, 5]
    let barWidth: CGFloat = 2.5
    let gap: CGFloat = 3
    var x = rect.maxX - 17 - CGFloat(bars.count) * (barWidth + gap) + gap
    NSColor.white.withAlphaComponent(0.85).setFill()
    for barHeight in bars {
        NSBezierPath(
            roundedRect: NSRect(x: x, y: midY - barHeight / 2, width: barWidth, height: barHeight),
            xRadius: barWidth / 2, yRadius: barWidth / 2
        ).fill()
        x += barWidth + gap
    }
}

/// A soft hand-drawn arc from the app to Applications.
func drawArrow() {
    let start = CGPoint(x: appX + 68, y: iconY + 4)
    let end = CGPoint(x: appsX - 74, y: iconY + 4)
    let control = CGPoint(x: (start.x + end.x) / 2, y: iconY - 22)

    let path = NSBezierPath()
    path.move(to: start)
    path.curve(to: end,
               controlPoint1: CGPoint(x: start.x + (control.x - start.x) * 2 / 3, y: start.y + (control.y - start.y) * 2 / 3),
               controlPoint2: CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3))

    let angle = atan2(end.y - control.y, end.x - control.x)
    let headLength: CGFloat = 13
    let spread: CGFloat = .pi / 4.6
    for side in [-1.0, 1.0] {
        let a = angle + .pi + spread * side
        path.move(to: end)
        path.line(to: CGPoint(x: end.x + cos(a) * headLength, y: end.y + sin(a) * headLength))
    }

    path.lineWidth = 2.75
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    ink.setStroke()
    path.stroke()
}

func drawCentered(_ text: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let attributed = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: paragraph,
        .kern: size * 0.005,
    ])
    attributed.draw(in: NSRect(x: 0, y: y, width: width, height: size * 1.6))
}

func drawFooter() {
    let lineY = height - 74
    paperShade.blended(withFraction: 0.35, of: muted)!.withAlphaComponent(0.35).setFill()
    NSRect(x: 48, y: lineY, width: width - 96, height: 0.5).fill()

    drawCentered("Opening it for the first time?", y: lineY + 16, size: 11.5, weight: .semibold, color: ink)
    drawCentered("If macOS blocks it, go to System Settings → Privacy & Security and click Open Anyway.",
                 y: lineY + 34, size: 11, weight: .regular, color: muted)
}

func render(scale: CGFloat, to url: URL) throws {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: width, height: height)

    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    // Finder positions icons from the top-left, so draw in the same space.
    let flip = NSAffineTransform()
    flip.translateX(by: 0, yBy: height)
    flip.scaleX(by: 1, yBy: -1)
    flip.concat()
    let flipped = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    NSGraphicsContext.current = flipped

    drawBackground()
    drawPill()
    drawArrow()
    drawFooter()

    NSGraphicsContext.restoreGraphicsState()
    let png = rep.representation(using: .png, properties: [:])!
    try png.write(to: url)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
try render(scale: 1, to: outDir.appendingPathComponent("background.png"))
try render(scale: 2, to: outDir.appendingPathComponent("background@2x.png"))
print("Wrote background.png and background@2x.png to \(outDir.path)")
