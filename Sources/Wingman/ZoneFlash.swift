import AppKit

/// A click-through overlay that draws a layout's zones over a screen. Used for the brief flash when you
/// switch layouts (⌃⌥/), and kept on screen while you Shift-drag a window.
@MainActor
final class ZoneOverlay {
    private let panel: NSPanel
    private let view: ZoneView
    let screen: NSScreen

    init(screen: NSScreen, layout: Layout, title: String? = nil) {
        self.screen = screen
        let frame = screen.visibleFrame
        view = ZoneView(frame: CGRect(origin: .zero, size: frame.size))
        view.layout = layout
        view.gap = Settings.shared.gap
        view.title = title

        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.contentView = view
        panel.alphaValue = 0
    }

    var layout: Layout? { view.layout }

    var highlight: Set<Int> {
        get { view.highlight }
        set { if view.highlight != newValue { view.highlight = newValue; view.needsDisplay = true } }
    }

    /// A zone shown as two halves, with one of them lit.
    var split: ZoneSplit? {
        get { view.split }
        set { if view.split != newValue { view.split = newValue; view.needsDisplay = true } }
    }

    /// Two zones shown joined into one, lit.
    var merge: [Int]? {
        get { view.merge }
        set { if view.merge != newValue { view.merge = newValue; view.needsDisplay = true } }
    }

    func show() {
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    func hide(after delay: TimeInterval = 0, duration: TimeInterval = 0.2) {
        let p = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = duration
                    p.animator().alphaValue = 0
                }, completionHandler: {
                    MainActor.assumeIsolated { p.orderOut(nil) }
                })
            }
        }
    }
}

/// The brief flash after switching layouts.
@MainActor
enum ZoneFlash {
    private static var current: ZoneOverlay?

    static func show(_ layout: Layout, on screen: NSScreen, highlight: Set<Int> = []) {
        current?.hide()
        let title = [Spaces.current(on: screen).map { Settings.shared.name(of: $0) }, layout.name].compactMap { $0 }.joined(separator: "  ·  ")
        let overlay = ZoneOverlay(screen: screen, layout: layout, title: title)
        overlay.highlight = highlight
        overlay.show()
        overlay.hide(after: 1.1, duration: 0.3)
        current = overlay
    }
}

/// Draws zones with their numbers and names, in a flipped (top-left origin) coordinate space.
/// A zone split in two while you hover over it: side by side, or stacked. `active` is the lit half (0 or 1).
struct ZoneSplit: Equatable {
    var zone: Int
    var sideBySide: Bool
    var active: Int

    /// The two halves of a unit rect.
    func halves(of r: CGRect) -> [CGRect] {
        sideBySide
            ? [CGRect(x: r.minX, y: r.minY, width: r.width / 2, height: r.height),
               CGRect(x: r.midX, y: r.minY, width: r.width / 2, height: r.height)]
            : [CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2),
               CGRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)]
    }

    var names: [String] { sideBySide ? ["Left half", "Right half"] : ["Top half", "Bottom half"] }
}

final class ZoneView: NSView {
    var layout: Layout?
    var highlight: Set<Int> = []
    var split: ZoneSplit?
    var merge: [Int]?
    var gap: CGFloat = 8
    var title: String?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout else { return }
        let accent = NSColor.controlAccentColor
        for (i, zone) in layout.zones.enumerated() {
            if let split, split.zone == i {
                drawSplit(split, of: zone, number: i + 1, accent: accent)
                continue
            }
            if merge?.contains(i) == true { continue }
            let r = Geometry.pixelRect(unit: zone.rect, in: bounds, gap: max(gap, 6))
            let on = highlight.contains(i)
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            accent.withAlphaComponent(on ? 0.36 : 0.12).setFill()
            path.fill()
            accent.withAlphaComponent(on ? 1 : 0.7).setStroke()
            path.lineWidth = on ? 3 : 2
            path.stroke()

            let number = NSAttributedString(string: "\(i + 1)", attributes: [
                .font: NSFont.systemFont(ofSize: min(72, r.height / 4), weight: .bold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92),
            ])
            let name = NSAttributedString(string: zone.name, attributes: [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(0.8),
            ])
            let ns = number.size(), nm = name.size()
            let top = r.midY - (ns.height + nm.height) / 2
            Self.shadowed { number.draw(at: CGPoint(x: r.midX - ns.width / 2, y: top)) }
            Self.shadowed { name.draw(at: CGPoint(x: r.midX - nm.width / 2, y: top + ns.height)) }
        }
        if let merge { drawMerge(merge, of: layout, accent: accent) }

        if let title, !title.isEmpty {
            let label = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white,
            ])
            let size = label.size()
            let pill = CGRect(x: bounds.midX - size.width / 2 - 16, y: 18, width: size.width + 32, height: size.height + 14)
            NSColor.black.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            label.draw(at: CGPoint(x: pill.minX + 16, y: pill.minY + 7))
        }
    }

    private func drawMerge(_ zones: [Int], of layout: Layout, accent: NSColor) {
        let unit = zones.map { layout.zones[$0].rect }.reduce(CGRect.null) { $0.union($1) }
        let r = Geometry.pixelRect(unit: unit, in: bounds, gap: max(gap, 6))
        let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
        accent.withAlphaComponent(0.36).setFill()
        path.fill()
        accent.setStroke()
        path.lineWidth = 3
        path.stroke()
        let label = NSAttributedString(string: "Merge " + zones.map { "\($0 + 1)" }.joined(separator: " + "), attributes: [
            .font: NSFont.systemFont(ofSize: min(22, max(13, r.height / 12)), weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95),
        ])
        let s = label.size()
        Self.shadowed { label.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2)) }
    }

    private func drawSplit(_ split: ZoneSplit, of zone: Zone, number: Int, accent: NSColor) {
        for (h, unit) in split.halves(of: zone.rect).enumerated() {
            let r = Geometry.pixelRect(unit: unit, in: bounds, gap: max(gap, 6))
            let on = h == split.active
            let path = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
            accent.withAlphaComponent(on ? 0.36 : 0.08).setFill()
            path.fill()
            accent.withAlphaComponent(on ? 1 : 0.55).setStroke()
            path.lineWidth = on ? 3 : 2
            path.stroke()
            let label = NSAttributedString(string: "\(number)  ·  \(split.names[h])", attributes: [
                .font: NSFont.systemFont(ofSize: min(22, max(13, r.height / 12)), weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(on ? 0.95 : 0.6),
            ])
            let s = label.size()
            Self.shadowed { label.draw(at: CGPoint(x: r.midX - s.width / 2, y: r.midY - s.height / 2)) }
        }
    }

    static func shadowed(_ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 6
        shadow.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }
}
