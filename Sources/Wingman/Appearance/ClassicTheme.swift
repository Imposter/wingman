import AppKit

/// macOS 14 and 15 (or by choice in Settings): the design before Liquid Glass. Zones are tinted with the
/// highlight colour and edged with it, labels and bars sit on vibrant materials, corners are smaller and
/// controls rounded rectangles.
struct ClassicTheme: Theme {
    let zoneRadius: CGFloat = 12
    let plateRadius: CGFloat = 12
    let cardRadius: CGFloat = 10
    let panelRadius: CGFloat = 16
    func controlRadius(height: CGFloat) -> CGFloat { min(6, height / 2) }
    func barRadius(height: CGFloat) -> CGFloat { min(12, height / 2) }

    var labelText: NSColor { .labelColor }
    var labelSecondaryText: NSColor { .secondaryLabelColor }
    var labelEmphasisText: NSColor { Style.accent }

    func flatZone(_ state: Pane.State, small: Bool) -> FlatZone {
        let accent = Style.accent
        // Increase Contrast: solid, wider edges.
        let contrast = Style.increaseContrast
        let width: CGFloat = (small ? 1 : 2) + (contrast ? 1 : 0)
        switch state {
        case .normal: return FlatZone(fill: accent.withAlphaComponent(0.12), edge: accent.withAlphaComponent(contrast ? 1 : 0.6), edgeWidth: width)
        case .chosen: return FlatZone(fill: accent.withAlphaComponent(0.22), edge: accent.withAlphaComponent(contrast ? 1 : 0.85), edgeWidth: width)
        case .lit: return FlatZone(fill: accent.withAlphaComponent(small ? 0.6 : 0.36), edge: accent, edgeWidth: width + 1)
        }
    }

    // MARK: On screen

    func makePaneView() -> NSView { ClassicPaneView() }

    func update(_ view: NSView, for pane: Pane) {
        guard let view = view as? ClassicPaneView else { return }
        view.frame = pane.rect
        let radius = radius(of: pane)
        view.layer?.cornerRadius = radius
        view.material.layer?.cornerRadius = radius
        if pane.kind == .zone {
            view.material.isHidden = true
            if let layer = view.layer { flatZone(pane.state, small: false).apply(to: layer) }
        } else {
            view.material.isHidden = false
            view.layer?.backgroundColor = nil
            view.layer?.borderColor = (Style.increaseContrast ? NSColor.labelColor : NSColor.white.withAlphaComponent(0.18)).cgColor
            view.layer?.borderWidth = Style.increaseContrast ? 1 : 0.5
        }
    }

    func makeContainer(content: NSView, cornerRadius: CGFloat, behindWindow: Bool) -> NSView {
        let frame = CGRect(origin: .zero, size: content.frame.size)
        content.frame = frame
        content.autoresizingMask = [.width, .height]
        let host = NSView(frame: frame)
        host.wantsLayer = true
        host.layer?.shadowColor = NSColor.black.cgColor
        host.layer?.shadowOpacity = 0.28
        host.layer?.shadowRadius = 12
        host.layer?.shadowOffset = CGSize(width: 0, height: -3)
        let fx = NSVisualEffectView(frame: frame)
        fx.material = .popover
        fx.blendingMode = behindWindow ? .behindWindow : .withinWindow
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = cornerRadius
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        fx.layer?.borderWidth = 0.5
        fx.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        fx.autoresizingMask = [.width, .height]
        fx.addSubview(content)
        host.addSubview(fx)
        return host
    }

    // MARK: Offscreen stand-in

    func draw(_ pane: Pane, dark: Bool) {
        let r = pane.rect
        let radius = radius(of: pane)
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if pane.kind == .zone {
            let c = flatZone(pane.state, small: false)
            HandDrawn.fill(path, c.fill)
            HandDrawn.stroke(r, radius: radius, c.edge, width: c.edgeWidth)
            return
        }
        HandDrawn.shadow(path, blur: 14, offset: 4, alpha: dark ? 0.35 : 0.18)
        HandDrawn.blurredBackdrop(under: r, path: path, sigma: 20)
        HandDrawn.fill(path, dark ? NSColor(white: 0.12, alpha: 0.72) : NSColor(white: 0.97, alpha: 0.78))
        HandDrawn.stroke(r, radius: radius, NSColor.white.withAlphaComponent(dark ? 0.15 : 0.6), width: 0.5)
    }
}

/// A classic pane: a tinted, edged layer for zones, or a vibrant material for labels and plates.
final class ClassicPaneView: NSView {
    let material = NSVisualEffectView()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerCurve = .continuous
        material.layer?.masksToBounds = true
        material.autoresizingMask = [.width, .height]
        addSubview(material)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        material.frame = bounds
    }
}
