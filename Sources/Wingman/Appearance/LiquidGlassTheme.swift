import AppKit

/// macOS 26 and later: the system's Liquid Glass. Zones are clear glass (or frosted, in Settings), labels
/// and bars standard glass that follows the Clear / Tinted choice in System Settings, controls capsules,
/// and corners large and concentric.
@available(macOS 26.0, *)
struct LiquidGlassTheme: Theme {
    let zoneRadius: CGFloat = 26
    let plateRadius: CGFloat = 22
    let cardRadius: CGFloat = 18
    let panelRadius: CGFloat = 30
    func controlRadius(height: CGFloat) -> CGFloat { height / 2 }
    func barRadius(height: CGFloat) -> CGFloat { height / 2 }

    private var frostedZones: Bool { Settings.shared.zoneGlass == .frosted }

    private func tint(_ state: Pane.State) -> NSColor? {
        let neutral = !Style.hasHue
        switch state {
        case .normal: return nil
        case .chosen: return neutral ? NSColor.white.withAlphaComponent(0.18) : Style.accent.withAlphaComponent(0.24)
        case .lit: return neutral ? NSColor.white.withAlphaComponent(0.38) : Style.accent.withAlphaComponent(0.42)
        }
    }

    // MARK: On screen

    func makePaneView() -> NSView { NSGlassEffectView(frame: .zero) }

    func update(_ view: NSView, for pane: Pane) {
        guard let glass = view as? NSGlassEffectView else { return }
        glass.frame = pane.rect
        glass.cornerRadius = radius(of: pane)
        // Clear glass shows the windows behind bending at its edges; standard glass is frosted.
        glass.style = pane.kind == .zone && !frostedZones ? .clear : .regular
        glass.tintColor = tint(pane.state)
    }

    func makePaneContainer(holding holder: NSView, frame: CGRect) -> NSView {
        // The system draws grouped panes together, and blends ones that touch.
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
        let accent = Style.accent
        switch state {
        case .normal: return FlatZone(fill: .white.withAlphaComponent(small ? 0.12 : 0.1), edge: .white.withAlphaComponent(0.42), edgeWidth: 1)
        case .chosen: return FlatZone(fill: .white.withAlphaComponent(0.22), edge: .white.withAlphaComponent(0.6), edgeWidth: 1)
        case .lit: return FlatZone(fill: accent.withAlphaComponent(small ? 0.6 : 0.4), edge: .white.withAlphaComponent(0.9), edgeWidth: 2)
        }
    }

    // MARK: Offscreen stand-in

    func draw(_ pane: Pane, dark: Bool) {
        let r = pane.rect
        let radius = radius(of: pane)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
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
