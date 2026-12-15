import AppKit

/// A surface that draws text and cards over panes: zones, the fill board, the layout editor.
/// Subclasses list their panes in `panes` and draw everything else in `draw(_:)`, after calling
/// `drawPanesIfOffscreen()`. On screen, the panes are real views in a `PaneLayer` under this one, so the
/// theme's materials (Liquid Glass, vibrancy) show; offscreen the theme draws them by hand.
@MainActor
class PaneView: NSView {
    private(set) weak var paneLayer: PaneLayer?

    /// The panes to show, in back-to-front order.
    var panes: [Pane] { [] }

    /// Whether to darken the screen behind (by the amount set in Settings).
    var dimsBackground: Bool { false }

    override var isFlipped: Bool { true }

    // Panes are laid out from the bounds, so lay them out again at a new size.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !Style.offscreen { paneLayer?.show(panes) }
    }

    /// Call first in `draw(_:)`: offscreen, draws the dimming and panes by hand.
    func drawPanesIfOffscreen() {
        guard Style.offscreen else { return }
        if dimsBackground, Style.dimming > 0 {
            NSColor.black.withAlphaComponent(Style.dimming).setFill()
            bounds.fill()
        }
        let theme = Style.theme
        let dark = Style.isDark(self)
        let all = panes
        for pane in all.filter({ !$0.kind.isLabel }) + all.filter(\.kind.isLabel) { theme.draw(pane, dark: dark) }
    }

    /// Fills `host` with the dimming, a pane layer, and this view on top. Dimming drawn by this view would
    /// cover the panes' materials, so it's the host's background instead.
    func install(in host: NSView) {
        if dimsBackground, Style.dimming > 0 {
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor.black.withAlphaComponent(Style.dimming).cgColor
        }
        let layer = PaneLayer(frame: host.bounds, theme: Style.theme)
        host.addSubview(layer)
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        paneLayer = layer
    }
}

/// The on-screen panes under a `PaneView`, one theme view per pane, reused as the panes change. Zones go
/// in the theme's container; labels go in a plain layer above, so they never sit inside the zones' material.
@MainActor
final class PaneLayer: NSView {
    private let theme: Theme
    private let zones: Pool
    private let labels: Pool
    private var shown: [Pane] = []

    override var isFlipped: Bool { true }
    // Clicks go to the view on top.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(frame: NSRect, theme: Theme) {
        self.theme = theme
        zones = Pool(size: frame.size)
        labels = Pool(size: frame.size)
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        let container = theme.makePaneContainer(holding: zones.holder, frame: bounds)
        container.autoresizingMask = [.width, .height]
        addSubview(container)
        addSubview(labels.holder)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ panes: [Pane]) {
        guard panes != shown else { return }
        shown = panes
        zones.show(panes.filter { !$0.kind.isLabel }, theme: theme)
        labels.show(panes.filter(\.kind.isLabel), theme: theme)
    }

    /// Views for one layer of panes.
    @MainActor private final class Pool {
        let holder: FlippedView
        private var views: [NSView] = []

        init(size: CGSize) {
            holder = FlippedView(frame: CGRect(origin: .zero, size: size))
            holder.autoresizingMask = [.width, .height]
        }

        func show(_ panes: [Pane], theme: Theme) {
            while views.count < panes.count {
                let view = theme.makePaneView()
                holder.addSubview(view)
                views.append(view)
            }
            while views.count > panes.count { views.removeLast().removeFromSuperview() }
            for (view, pane) in zip(views, panes) { theme.update(view, for: pane) }
        }
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
