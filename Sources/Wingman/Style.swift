import AppKit
import CoreImage

/// Wingman's look: zones, cards and labels in Liquid Glass. On screen the glass is the system's own
/// (`NSGlassEffectView` on macOS 26+, a vibrant material before that), laid out by `GlassTileLayer` under
/// the views that draw text. Only the window server can composite real glass, so the README pictures,
/// rendered offscreen, draw a stand-in by hand (`Glass.drawn`).
@MainActor
enum Glass {
    /// Set while rendering README pictures: views draw their glass themselves.
    static var drawn = false

    nonisolated static let zoneRadius: CGFloat = 26
    nonisolated static let cardRadius: CGFloat = 18
    nonisolated static let chipHeight: CGFloat = 40

    /// Whether you picked an accent colour in System Settings → Appearance. With Multicolor (the default)
    /// macOS hands apps plain blue; Wingman stays neutral then instead.
    static var hasAccent: Bool { UserDefaults.standard.object(forKey: "AppleAccentColor") != nil }

    /// Your accent colour, or a neutral grey with Multicolor.
    static var accent: NSColor { hasAccent ? .controlAccentColor : .systemGray }

    /// The tint of a lit zone: your accent colour, or with Multicolor, brighter glass.
    static var litTint: NSColor {
        hasAccent ? NSColor.controlAccentColor.withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.38)
    }
    /// A softer tint, for a zone that's chosen but not under the pointer.
    static var softTint: NSColor {
        hasAccent ? NSColor.controlAccentColor.withAlphaComponent(0.24) : NSColor.white.withAlphaComponent(0.18)
    }

    /// How tinted (frosted) you set Liquid Glass to be in System Settings → Appearance, from 0 (clear) to 1.
    static var tintAmount: CGFloat {
        let v = UserDefaults.standard.object(forKey: "NSGlassTintAmount") as? Double ?? 0
        return CGFloat(min(max(v, 0), 1))
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular, rounded: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard rounded, let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: d, size: size) ?? base
    }

    static func isDark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: Chips: a capsule of glass behind a short label

    /// A label for a capsule: an optional number in the accent colour, then the text.
    static func chipText(number: String?, _ text: String, size: CGFloat = 15, lit: Bool = false) -> NSAttributedString {
        let s = NSMutableAttributedString()
        if let number {
            s.append(NSAttributedString(string: number, attributes: [
                .font: font(size + 2, .bold, rounded: true),
                .foregroundColor: lit ? accent : NSColor.secondaryLabelColor,
            ]))
            if !text.isEmpty { s.append(NSAttributedString(string: "   ")) }
        }
        s.append(NSAttributedString(string: text, attributes: [
            .font: font(size, .semibold), .foregroundColor: NSColor.labelColor,
        ]))
        return s
    }

    /// Where a chip goes, centred on `center`, sized to its text and kept inside `limit`.
    static func chipRect(for text: NSAttributedString, center: CGPoint, height: CGFloat = chipHeight, within limit: CGRect? = nil) -> CGRect {
        let size = text.size()
        var w = (size.width + height * 0.9).rounded()
        if let limit { w = min(w, max(height, limit.width - 16)) }
        return CGRect(x: (center.x - w / 2).rounded(), y: (center.y - height / 2).rounded(), width: w, height: height)
    }

    static func drawChipText(_ text: NSAttributedString, in r: CGRect) {
        let size = text.size()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let t = NSMutableAttributedString(attributedString: text)
        t.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: t.length))
        t.draw(in: CGRect(x: r.minX + r.height * 0.4, y: r.midY - size.height / 2, width: r.width - r.height * 0.8, height: size.height))
    }

    // MARK: Hand-drawn stand-in, for offscreen renders

    /// Draws a pane of glass: the backdrop blurred and brightened, a light wash, an optional tint and a
    /// bright rim. Needs a bitmap context to read the backdrop from; elsewhere it draws the wash alone.
    static func drawTile(_ tile: GlassTile, dark: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = tile.rect
        let radius = min(tile.radius, r.height / 2, r.width / 2)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: tile.regular ? 8 : 4), blur: tile.regular ? 24 : 16,
                      color: NSColor.black.withAlphaComponent(dark ? 0.35 : 0.16).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.08).cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        if let backdrop = ctx.makeImage() {
            let dev = ctx.convertToDeviceSpace(r).standardized
            let k = dev.width / max(r.width, 1)
            let full = CGRect(x: 0, y: 0, width: backdrop.width, height: backdrop.height)
            // Bitmap contexts number device rows from the top, like the image.
            let imageRect = dev
                .insetBy(dx: -40 * k, dy: -40 * k).intersection(full).integral
            if let crop = backdrop.cropping(to: imageRect) {
                let ci = CIImage(cgImage: crop).clampedToExtent()
                    .applyingGaussianBlur(sigma: Double((tile.regular ? 14 : 2 + 10 * tintAmount) * k))
                    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: tile.regular ? 1.7 : 1.15, kCIInputBrightnessKey: dark ? 0.0 : 0.04])
                    .cropped(to: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
                let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
                if let blurred = context.createCGImage(ci, from: ci.extent) {
                    let user = ctx.convertToUserSpace(imageRect).standardized
                    ctx.saveGState()
                    ctx.addPath(path)
                    ctx.clip()
                    if ctx.ctm.d < 0 { // flipped: draw the image right side up
                        ctx.translateBy(x: user.minX, y: user.maxY)
                        ctx.scaleBy(x: 1, y: -1)
                        ctx.draw(blurred, in: CGRect(origin: .zero, size: user.size))
                    } else {
                        ctx.draw(blurred, in: user)
                    }
                    ctx.restoreGState()
                }
            }
        }

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let wash: NSColor = tile.regular
            ? (dark ? NSColor(white: 0.16, alpha: 0.62) : NSColor(white: 1, alpha: 0.66))
            : (dark ? NSColor(white: 0.16, alpha: 0.05 + 0.5 * tintAmount) : NSColor(white: 1, alpha: 0.14 + 0.5 * tintAmount))
        ctx.setFillColor(wash.cgColor)
        ctx.fill(r)
        if let tint = tile.tint {
            ctx.setFillColor(tint.cgColor)
            ctx.fill(r)
        }
        // Light catching the top edge.
        let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                               colors: [NSColor.white.withAlphaComponent(dark ? 0.10 : 0.28).cgColor,
                                        NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        let top = ctx.ctm.d < 0 ? r.minY : r.maxY
        let bottom = ctx.ctm.d < 0 ? min(r.maxY, r.minY + 60) : max(r.minY, r.maxY - 60)
        ctx.drawLinearGradient(sheen, start: CGPoint(x: r.midX, y: top), end: CGPoint(x: r.midX, y: bottom), options: [])
        ctx.restoreGState()

        let rim = CGPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil)
        ctx.addPath(rim)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(dark ? 0.22 : 0.75).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }
}

/// One pane of glass. On screen every pane is the system's standard glass, which follows your Clear / Tinted
/// setting. `regular` marks chips and bars, which the hand-drawn stand-in frosts more than zones.
struct GlassTile: Equatable {
    var rect: CGRect
    var radius: CGFloat = Glass.zoneRadius
    var tint: NSColor? = nil
    var regular = false
}

/// Real glass panes under a view that draws its own text and cards. Sync it with the tiles to show.
@MainActor
final class GlassTileLayer: NSView {
    private var panes: [NSView] = []
    private var shown: [GlassTile] = []
    private let holder: NSView

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        holder = FlippedView(frame: CGRect(origin: .zero, size: frame.size))
        holder.autoresizingMask = [.width, .height]
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            // A container lets the system draw the panes together, and blend ones that touch.
            let container = NSGlassEffectContainerView(frame: bounds)
            container.spacing = 0
            container.autoresizingMask = [.width, .height]
            container.contentView = holder
            addSubview(container)
            return
        }
        #endif
        addSubview(holder)
    }
    required init?(coder: NSCoder) { fatalError() }

    func sync(_ tiles: [GlassTile]) {
        guard tiles != shown else { return }
        shown = tiles
        while panes.count < tiles.count {
            let pane = Self.makePane()
            holder.addSubview(pane)
            panes.append(pane)
        }
        while panes.count > tiles.count { panes.removeLast().removeFromSuperview() }
        for (pane, tile) in zip(panes, tiles) { Self.configure(pane, tile) }
    }

    private static func makePane() -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { return NSGlassEffectView(frame: .zero) }
        #endif
        let fx = NSVisualEffectView(frame: .zero)
        fx.blendingMode = .behindWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        fx.layer?.borderWidth = 1
        let tint = NSView(frame: .zero)
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        fx.addSubview(tint)
        return fx
    }

    private static func configure(_ pane: NSView, _ tile: GlassTile) {
        pane.frame = tile.rect
        let radius = min(tile.radius, tile.rect.height / 2, tile.rect.width / 2)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = pane as? NSGlassEffectView {
            glass.cornerRadius = radius
            // The standard style follows your Clear / Tinted choice in System Settings.
            glass.style = .regular
            glass.tintColor = tile.tint
            return
        }
        #endif
        guard let fx = pane as? NSVisualEffectView else { return }
        fx.material = tile.regular ? .hudWindow : .fullScreenUI
        fx.alphaValue = tile.regular ? 1 : 0.85
        fx.layer?.cornerRadius = radius
        fx.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        if let tint = fx.subviews.first {
            tint.frame = fx.bounds
            tint.layer?.backgroundColor = tile.tint?.cgColor
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A view that draws text and cards over glass panes: it lists its panes in `glassTiles`, and they're drawn
/// by hand offscreen, or put in the `GlassTileLayer` under it on screen.
@MainActor
class GlassDrawingView: NSView {
    weak var tileLayer: GlassTileLayer?

    var glassTiles: [GlassTile] { [] }

    /// How much to darken what's behind, under the glass (0 for none). Darkening drawn by this view would
    /// sit on top of the glass and hide it, so on screen it's the host's background instead.
    var dimming: CGFloat { 0 }

    override var isFlipped: Bool { true }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !Glass.drawn { tileLayer?.sync(glassTiles) }
    }

    /// Call first in `draw(_:)`.
    func drawGlassIfOffscreen() {
        guard Glass.drawn else { return }
        if dimming > 0 {
            NSColor.black.withAlphaComponent(dimming).setFill()
            bounds.fill()
        }
        let dark = Glass.isDark(self)
        for tile in glassTiles { Glass.drawTile(tile, dark: dark) }
    }

    /// Puts a tile layer under this view, filling `host`, and this view over it.
    func install(in host: NSView) {
        if dimming > 0 {
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.black.withAlphaComponent(dimming).cgColor
        }
        let layer = GlassTileLayer(frame: host.bounds)
        host.addSubview(layer)
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        tileLayer = layer
    }
}
