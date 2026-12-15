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
        let host = FlippedView(frame: CGRect(origin: .zero, size: frame.size))
        view.install(in: host)
        panel.contentView = host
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

final class ZoneView: GlassDrawingView {
    var layout: Layout?
    var highlight: Set<Int> = []
    var split: ZoneSplit?
    var merge: [Int]?
    var gap: CGFloat = 8
    var title: String?

    /// A pane of glass and the label on it.
    private struct Pane {
        var tile: GlassTile
        var label: NSAttributedString?
    }

    private func zoneRect(_ unit: CGRect) -> CGRect {
        Geometry.pixelRect(unit: unit, in: bounds, gap: max(gap, 8))
    }

    private var panes: [Pane] {
        guard let layout else { return [] }
        var result: [Pane] = []
        for (i, zone) in layout.zones.enumerated() {
            if let split, split.zone == i {
                for (h, unit) in split.halves(of: zone.rect).enumerated() {
                    let on = h == split.active
                    result.append(Pane(tile: GlassTile(rect: zoneRect(unit), tint: on ? Glass.litTint : nil),
                                       label: Glass.chipText(number: "\(i + 1)", split.names[h], lit: on)))
                }
                continue
            }
            if merge?.contains(i) == true { continue }
            let on = highlight.contains(i)
            result.append(Pane(tile: GlassTile(rect: zoneRect(zone.rect), tint: on ? Glass.litTint : nil),
                               label: Glass.chipText(number: "\(i + 1)", zone.name, lit: on)))
        }
        if let merge {
            let unit = merge.map { layout.zones[$0].rect }.reduce(CGRect.null) { $0.union($1) }
            result.append(Pane(tile: GlassTile(rect: zoneRect(unit), tint: Glass.litTint),
                               label: Glass.chipText(number: nil, "Merge " + merge.map { "\($0 + 1)" }.joined(separator: " + "))))
        }
        return result
    }

    /// Chips for the labels, and the title's at the top.
    private var chips: [(GlassTile, NSAttributedString)] {
        var result: [(GlassTile, NSAttributedString)] = []
        for pane in panes {
            guard let label = pane.label else { continue }
            let r = pane.tile.rect
            result.append((GlassTile(rect: Glass.chipRect(for: label, center: CGPoint(x: r.midX, y: r.midY), within: r),
                                     radius: Glass.chipHeight / 2, regular: true), label))
        }
        if let title, !title.isEmpty {
            let label = Glass.chipText(number: nil, title, size: 14)
            result.append((GlassTile(rect: Glass.chipRect(for: label, center: CGPoint(x: bounds.midX, y: 44), height: 36),
                                     radius: 18, regular: true), label))
        }
        return result
    }

    override var glassTiles: [GlassTile] { panes.map(\.tile) + chips.map(\.0) }

    override func draw(_ dirtyRect: NSRect) {
        drawGlassIfOffscreen()
        for (tile, label) in chips { Glass.drawChipText(label, in: tile.rect) }
    }
}
