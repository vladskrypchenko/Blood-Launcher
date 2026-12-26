// Draws the app's icon: a white drop that has just bounced, over red. Usage: swift art/icon.swift OUT.icns
import AppKit

let space = CGColorSpace(name: CGColorSpace.displayP3)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func gradient(_ colors: [CGColor], _ at: [CGFloat] = [0, 1]) -> CGGradient { CGGradient(colorsSpace: space, colors: colors as CFArray, locations: at)! }

/// The outline of macOS icons: 824 points of 1024, with corners that bend smoothly.
func plate() -> CGPath {
    let half: CGFloat = 412, power: CGFloat = 5
    let path = CGMutablePath()
    for step in 0...720 {
        let angle = CGFloat(step) / 720 * 2 * .pi, c = cos(angle), s = sin(angle)
        let point = CGPoint(x: 512 + half * copysign(pow(abs(c), 2 / power), c), y: 512 + half * copysign(pow(abs(s), 2 / power), s))
        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}

/// A drop around `middle`, `r` its round part's radius, its tip `tall` above the middle.
func drop(_ middle: CGPoint, _ r: CGFloat, _ tall: CGFloat) -> CGPath {
    let path = CGMutablePath(), x = middle.x, y = middle.y
    path.move(to: CGPoint(x: x, y: y + tall))
    path.addCurve(to: CGPoint(x: x + r, y: y), control1: CGPoint(x: x + r * 0.22, y: y + tall * 0.72), control2: CGPoint(x: x + r, y: y + r * 0.95))
    path.addArc(center: middle, radius: r, startAngle: 0, endAngle: .pi, clockwise: true)
    path.addCurve(to: CGPoint(x: x, y: y + tall), control1: CGPoint(x: x - r, y: y + r * 0.95), control2: CGPoint(x: x - r * 0.22, y: y + tall * 0.72))
    path.closeSubpath()
    return path
}

func draw(_ side: Int) -> CGImage {
    let g = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(side) / 1024
    g.scaleBy(x: k, y: k)
    // Shadows ignore the scale.
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: color(0, 0, 0, 0.32))
    g.addPath(plate()); g.setFillColor(color(0.7, 0.05, 0.12)); g.fillPath()
    g.restoreGState()

    g.saveGState()
    g.addPath(plate()); g.clip()
    g.drawLinearGradient(gradient([color(1, 0.36, 0.32), color(0.90, 0.09, 0.20), color(0.56, 0.02, 0.15)], [0, 0.55, 1]), start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    g.drawRadialGradient(gradient([color(1, 0.62, 0.52, 0.5), color(1, 0.5, 0.4, 0)]), startCenter: CGPoint(x: 400, y: 900), startRadius: 0, endCenter: CGPoint(x: 400, y: 900), endRadius: 560, options: [])

    // Where it bounced: rings going out on the surface.
    for (wide, alpha) in [(CGFloat(180), CGFloat(0.85)), (300, 0.42), (420, 0.18)] {
        g.setStrokeColor(color(1, 1, 1, alpha)); g.setLineWidth(side < 64 ? 34 : 24)
        if side < 64 && wide > 300 { continue }
        g.strokeEllipse(in: CGRect(x: 512 - wide / 2 * 1.25, y: 262 - wide * 0.17, width: wide * 1.25, height: wide * 0.34))
    }
    // The drop, high above them.
    let shape = drop(CGPoint(x: 512, y: 508), 142, 318)
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -14 * k), blur: 40 * k, color: color(0.35, 0, 0.06, 0.55))
    g.addPath(shape); g.setFillColor(color(1, 1, 1)); g.fillPath()
    g.restoreGState()
    g.saveGState()
    g.addPath(shape); g.clip()
    g.drawLinearGradient(gradient([color(1, 1, 1), color(1, 0.86, 0.86)]), start: CGPoint(x: 460, y: 760), end: CGPoint(x: 590, y: 370), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    g.restoreGState()
    // Light on the edge of the plate.
    g.addPath(plate()); g.setStrokeColor(color(1, 1, 1, 0.22)); g.setLineWidth(6); g.strokePath()
    g.restoreGState()
    return g.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appendingPathComponent("blouncher-\(getpid()).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let png = NSBitmapImageRep(cgImage: draw(size * scale)).representation(using: .png, properties: [:])!
        try! png.write(to: set.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", out.path]
try! tool.run(); tool.waitUntilExit()
try! FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
