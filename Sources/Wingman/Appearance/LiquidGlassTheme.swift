import AppKit

// NSGlassEffectView ships in the macOS 26 SDK (Swift 6.2); older SDKs build with the classic theme only.
#if compiler(>=6.2)

/// macOS 26 and later: the system's Liquid Glass, following Apple's "Adopting Liquid Glass" guidance:
/// - Zones are clear glass (or regular, "frosted", in Settings), rendered together in a glass container.
/// - Labels never get glass of their own (no glass on glass). They sit on a dark dimming layer, which Apple
///   recommends for text over clear glass, so they read over any window.
/// - Colour is used sparingly: only the lit zone takes the highlight colour.
/// - Corners are large, and controls are capsules.
/// Reduce Transparency is handled by the system for the glass, and here for the labels; Increase Contrast
/// adds edges.
@available(macOS 26.0, *)
struct LiquidGlassTheme: Theme {
    let zoneRadius: CGFloat = 26
    let plateRadius: CGFloat = 22
    let cardRadius: CGFloat = 18
    let panelRadius: CGFloat = 30
    func controlRadius(height: CGFloat) -> CGFloat { height / 2 }
    func barRadius(height: CGFloat) -> CGFloat { height / 2 }

    var labelText: NSColor { .white }
    var labelSecondaryText: NSColor { NSColor.white.withAlphaComponent(Style.increaseContrast ? 0.9 : 0.78) }
    // Apple: emphasise with colour on the background (the lit zone), not on text.
    var labelEmphasisText: NSColor { .white }

    private var frostedZones: Bool { Settings.shared.zoneGlass == .frosted }

    private func tint(_ state: Pane.State) -> NSColor? {
        switch state {
        case .normal: return nil
        // Chosen stays neutral, so at most one zone is coloured at a time.
        case .chosen: return NSColor.white.withAlphaComponent(0.18)
        case .lit: return Style.hasHue ? Style.accent.withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.38)
        }
    }

    /// The dimming under a label: a little over the 35% Apple suggests for bright content behind clear
    /// glass, since labels sit over any window, and more with the accessibility settings.
    private var scrim: NSColor {
        NSColor.black.withAlphaComponent(Style.reduceTransparency ? 0.8 : Style.increaseContrast ? 0.6 : 0.42)
    }

    /// The edge Increase Contrast adds around zones and labels.
    private var contrastEdge: NSColor { NSColor.white.withAlphaComponent(0.75) }

    // MARK: On screen

    func makePaneView() -> NSView { GlassPaneView() }

    func update(_ view: NSView, for pane: Pane) {
        guard let view = view as? GlassPaneView else { return }
        view.frame = pane.rect
        let radius = radius(of: pane)
        let layer = view.layer
        layer?.cornerRadius = radius
        layer?.borderWidth = Style.increaseContrast ? (pane.state == .lit ? 2 : 1) : 0
        layer?.borderColor = contrastEdge.cgColor
        if pane.kind.isLabel {
            view.glass.isHidden = true
            layer?.backgroundColor = scrim.cgColor
        } else {
            view.glass.isHidden = false
            layer?.backgroundColor = nil
            view.glass.cornerRadius = radius
            // Clear glass shows the windows behind bending at its edges; regular glass is frosted.
            view.glass.style = pane.kind == .zone && !frostedZones ? .clear : .regular
            view.glass.tintColor = tint(pane.state)
        }
    }

    func makePaneContainer(holding holder: NSView, frame: CGRect) -> NSView {
        // Renders the zones together, in fewer passes. Zones are 8 pt apart, so spacing 0 keeps them separate.
        let container = NSGlassEffectContainerView(frame: frame)
        container.spacing = 0
        container.contentView = holder
        return container
    }

    func makeContainer(content: NSView, cornerRadius: CGFloat, behindWindow: Bool) -> NSView {
        let frame = CGRect(origin: .zero, size: content.frame.size)
        content.frame = frame
        content.autoresizingMask = [.width, .height]
        let glass = NSGlassEffectView(frame: frame)
        glass.cornerRadius = cornerRadius
        glass.contentView = content
        return glass
    }

    func flatZone(_ state: Pane.State, small: Bool) -> FlatZone {
        // Frosted panes with a bright rim; a lit one takes the highlight colour.
        let accent = Style.hasHue ? Style.accent : NSColor.white
        let edge: CGFloat = Style.increaseContrast ? 0.9 : 0.42
        let width: CGFloat = Style.increaseContrast ? 2 : 1
        switch state {
        case .normal: return FlatZone(fill: .white.withAlphaComponent(small ? 0.12 : 0.1), edge: .white.withAlphaComponent(edge), edgeWidth: width)
        case .chosen: return FlatZone(fill: .white.withAlphaComponent(0.22), edge: .white.withAlphaComponent(max(edge, 0.6)), edgeWidth: width)
        case .lit: return FlatZone(fill: accent.withAlphaComponent(small ? 0.6 : 0.4), edge: .white.withAlphaComponent(0.9), edgeWidth: width + 1)
        }
    }

    // MARK: Offscreen stand-in

    func draw(_ pane: Pane, dark: Bool) {
        let r = pane.rect
        let radius = radius(of: pane)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if pane.kind.isLabel {
            HandDrawn.fill(path, scrim)
            if Style.increaseContrast { HandDrawn.stroke(r, radius: radius, contrastEdge, width: 1) }
            return
        }
        let frosted = pane.kind != .zone || frostedZones
        let amount = Style.glassTintAmount

        HandDrawn.shadow(path, blur: frosted ? 24 : 16, offset: frosted ? 8 : 4, alpha: dark ? 0.35 : 0.16)
        HandDrawn.blurredBackdrop(under: r, path: path, sigma: frosted ? 6 + 10 * amount : 1.5,
                                  saturation: frosted ? 1.7 : 1.15, brightness: dark ? 0 : 0.04)
        let wash: NSColor = frosted
            ? (dark ? NSColor(white: 0.16, alpha: 0.3 + 0.35 * amount) : NSColor(white: 1, alpha: 0.35 + 0.35 * amount))
            : (dark ? NSColor(white: 1, alpha: 0.04) : NSColor(white: 1, alpha: 0.14))
        HandDrawn.fill(path, wash)
        if let tint = tint(pane.state) { HandDrawn.fill(path, tint) }

        // Light catching the top edge, and a bright rim.
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            let sheen = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [NSColor.white.withAlphaComponent(dark ? 0.10 : 0.28).cgColor,
                                            NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
            let top = ctx.ctm.d < 0 ? r.minY : r.maxY
            let bottom = ctx.ctm.d < 0 ? min(r.maxY, r.minY + 60) : max(r.minY, r.maxY - 60)
            ctx.drawLinearGradient(sheen, start: CGPoint(x: r.midX, y: top), end: CGPoint(x: r.midX, y: bottom), options: [])
            ctx.restoreGState()
        }
        HandDrawn.stroke(r, radius: radius, NSColor.white.withAlphaComponent(dark ? 0.22 : 0.75), width: 1)
    }
}

/// One pane on screen: a glass view for zones, or a plain dimming layer for labels.
@available(macOS 26.0, *)
final class GlassPaneView: NSView {
    let glass = NSGlassEffectView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        glass.frame = bounds
    }
}
#endif
