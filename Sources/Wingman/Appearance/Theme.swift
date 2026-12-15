import AppKit
import CoreImage

/// One shape a surface wants drawn: a zone, a label capsule, or a plate behind a few lines of text.
/// Surfaces say what a pane is and what state it's in; the theme decides its look. Labels (chips and
/// plates) always sit above zones, in a layer of their own.
struct Pane: Equatable {
    enum Kind: Equatable {
        /// A zone of a layout.
        case zone
        /// A capsule behind a short label.
        case chip
        /// A rounded plate behind a few lines of text.
        case plate
        /// The background of a panel or bar of controls (used for README pictures).
        case bar

        /// Whether this backs a label, drawn above the zones.
        var isLabel: Bool { self == .chip || self == .plate }
    }

    enum State: Equatable {
        case normal
        /// Chosen, but not under the pointer (the zone the fill board fills next).
        case chosen
        /// Lit: under the pointer, or where a drop lands.
        case lit
    }

    var rect: CGRect
    var kind: Kind
    var state: State = .normal
    /// Overrides the theme's corner radius for this kind.
    var radius: CGFloat? = nil

    init(_ rect: CGRect, _ kind: Kind, _ state: State = .normal, radius: CGFloat? = nil) {
        self.rect = rect
        self.kind = kind
        self.state = state
        self.radius = radius
    }
}

/// A design: how panes, containers and controls look. `LiquidGlassTheme` (macOS 26+) and `ClassicTheme`.
@MainActor
protocol Theme {
    var zoneRadius: CGFloat { get }
    var plateRadius: CGFloat { get }
    var cardRadius: CGFloat { get }
    /// The zone picker's panel.
    var panelRadius: CGFloat { get }
    /// Buttons and similar controls of a given height.
    func controlRadius(height: CGFloat) -> CGFloat
    /// A bar of controls (toolbars, toasts) of a given height.
    func barRadius(height: CGFloat) -> CGFloat

    /// Text on chips and plates.
    var labelText: NSColor { get }
    var labelSecondaryText: NSColor { get }
    /// A label's number when its zone is lit or hovered.
    var labelEmphasisText: NSColor { get }

    /// A view showing one pane on screen, set up by `update`. Views are reused for other panes.
    func makePaneView() -> NSView
    func update(_ view: NSView, for pane: Pane)
    /// The view the zone views go in: lets the theme group them (Liquid Glass renders them together).
    /// Labels go in a plain layer above it.
    func makePaneContainer(holding holder: NSView, frame: CGRect) -> NSView

    /// A container for controls, in the theme's material.
    func makeContainer(content: NSView, cornerRadius: CGFloat, behindWindow: Bool) -> NSView

    /// Draws a pane by hand, for offscreen README pictures.
    func draw(_ pane: Pane, dark: Bool)

    /// A flat zone, for places that can't host materials (Mission Control's grids move with its
    /// thumbnails). `small` is for the zones drawn on a thumbnail.
    func flatZone(_ state: Pane.State, small: Bool) -> FlatZone
}

/// The colours of a flat zone.
struct FlatZone {
    var fill: NSColor
    var edge: NSColor
    var edgeWidth: CGFloat

    @MainActor
    func apply(to layer: CALayer) {
        layer.backgroundColor = fill.cgColor
        layer.borderColor = edge.cgColor
        layer.borderWidth = edgeWidth
    }
}

extension Theme {
    func radius(of pane: Pane) -> CGFloat {
        let r: CGFloat
        if let given = pane.radius {
            r = given
        } else {
            switch pane.kind {
            case .zone: r = zoneRadius
            case .plate: r = plateRadius
            case .chip: r = controlRadius(height: pane.rect.height)
            case .bar: r = panelRadius
            }
        }
        return min(r, pane.rect.height / 2, pane.rect.width / 2)
    }

    func makePaneContainer(holding holder: NSView, frame: CGRect) -> NSView { holder }
}

// MARK: - Hand drawing, shared by the themes' offscreen stand-ins

@MainActor
enum HandDrawn {
    /// Draws what's already in the bitmap under `rect`, blurred, clipped to `path`. Needs a bitmap context to
    /// read from; elsewhere it does nothing.
    static func blurredBackdrop(under rect: CGRect, path: CGPath, sigma: CGFloat, saturation: CGFloat = 1.6,
                                brightness: CGFloat = 0) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let backdrop = ctx.makeImage() else { return }
        // Bitmap contexts number device rows from the top, like the image.
        let dev = ctx.convertToDeviceSpace(rect).standardized
        let k = dev.width / max(rect.width, 1)
        let full = CGRect(x: 0, y: 0, width: backdrop.width, height: backdrop.height)
        let area = dev.insetBy(dx: -40 * k, dy: -40 * k).intersection(full).integral
        guard let crop = backdrop.cropping(to: area) else { return }
        let image = CIImage(cgImage: crop).clampedToExtent()
            .applyingGaussianBlur(sigma: Double(sigma * k))
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: saturation, kCIInputBrightnessKey: brightness])
            .cropped(to: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        guard let blurred = context.createCGImage(image, from: image.extent) else { return }
        let user = ctx.convertToUserSpace(area).standardized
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

    static func shadow(_ path: CGPath, blur: CGFloat, offset: CGFloat, alpha: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: offset), blur: blur, color: NSColor.black.withAlphaComponent(alpha).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.08).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    static func fill(_ path: CGPath, _ color: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.addPath(path)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    static func stroke(_ rect: CGRect, radius: CGFloat, _ color: NSColor, width: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inset = width / 2
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerWidth: max(0, radius - inset),
                           cornerHeight: max(0, radius - inset), transform: nil))
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }
}
