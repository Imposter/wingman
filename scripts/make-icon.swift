// Renders the Wingman app icon into an .iconset folder. Usage: swift make-icon.swift <out.iconset>
// An ultrawide display split into ¼ ½ ¼ zones, with the focus zone lit, on a teal-to-violet gradient.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let space = CGColorSpaceCreateDeviceRGB()

    // macOS icon grid: 824/1024 body with ~22.5% corner radius
    let inset = s * 100 / 1024
    let body = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = body.width * 0.225
    let shape = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: color(0, 0, 0, 0.35))
    ctx.addPath(shape)
    ctx.setFillColor(color(0, 0, 0))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [
        color(0.07, 0.82, 0.74), color(0.16, 0.50, 0.98), color(0.48, 0.30, 0.96),
    ] as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
    let sheen = CGGradient(colorsSpace: space, colors: [color(1, 1, 1, 0.24), color(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
    ctx.restoreGState()

    // The ultrawide display: a white bezel with a short stand.
    let screenW = body.width * 0.74, screenH = screenW * 0.36
    let screen = CGRect(x: body.midX - screenW / 2, y: body.midY - screenH / 2 + body.height * 0.05, width: screenW, height: screenH)
    let bezel = s * 0.022
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0.05, 0.05, 0.25, 0.35))
    ctx.addPath(CGPath(roundedRect: screen, cornerWidth: s * 0.04, cornerHeight: s * 0.04, transform: nil))
    ctx.setFillColor(color(1, 1, 1))
    ctx.fillPath()
    // stand
    let neck = CGRect(x: screen.midX - s * 0.035, y: screen.minY - s * 0.085, width: s * 0.07, height: s * 0.09)
    ctx.fill(neck)
    ctx.addPath(CGPath(roundedRect: CGRect(x: screen.midX - s * 0.13, y: neck.minY - s * 0.03, width: s * 0.26, height: s * 0.04),
                       cornerWidth: s * 0.02, cornerHeight: s * 0.02, transform: nil))
    ctx.fillPath()
    ctx.restoreGState()

    // Zones ¼ ½ ¼ inside the bezel.
    let inner = screen.insetBy(dx: bezel, dy: bezel)
    let gap = s * 0.014
    let fractions: [CGFloat] = [0.25, 0.5, 0.25]
    var x = inner.minX
    let zoneColors = [color(1.0, 0.40, 0.52), color(1.0, 0.72, 0.18), color(0.55, 0.38, 0.98)]
    for (i, f) in fractions.enumerated() {
        let w = inner.width * f
        let r = CGRect(x: x + (i == 0 ? 0 : gap / 2), y: inner.minY, width: w - (i == 0 || i == 2 ? gap / 2 : gap), height: inner.height)
        let path = CGPath(roundedRect: r, cornerWidth: s * 0.022, cornerHeight: s * 0.022, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let c = zoneColors[i].components!
        let g = CGGradient(colorsSpace: space, colors: [
            color(min(c[0] + 0.12, 1), min(c[1] + 0.12, 1), min(c[2] + 0.12, 1)), zoneColors[i],
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: r.maxY), end: CGPoint(x: 0, y: r.minY), options: [])
        ctx.restoreGState()
        x += w
    }

    // A window being dropped into the focus zone: a small title bar with traffic lights.
    let focus = CGRect(x: inner.minX + inner.width * 0.25 + gap / 2, y: inner.minY, width: inner.width * 0.5 - gap, height: inner.height)
    let bar = CGRect(x: focus.minX + s * 0.03, y: focus.maxY - s * 0.06, width: focus.width - s * 0.06, height: s * 0.032)
    ctx.addPath(CGPath(roundedRect: bar, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2, transform: nil))
    ctx.setFillColor(color(1, 1, 1, 0.85))
    ctx.fillPath()
    for (i, c) in [color(1, 0.37, 0.34), color(1, 0.74, 0.18), color(0.16, 0.79, 0.26)].enumerated() {
        let d = bar.height * 0.5
        ctx.setFillColor(c)
        ctx.fillEllipse(in: CGRect(x: bar.minX + bar.height * 0.4 + CGFloat(i) * d * 1.5, y: bar.midY - d / 2, width: d, height: d))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
