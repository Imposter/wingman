import AppKit
import Carbon.HIToolbox

/// ⌃⌥Space: a glass picker showing the desktop's layout with a letter on every zone.
/// Tap a letter to snap the front window there; tap a second one quickly to span both.
/// The panel takes keys without activating Wingman, so the front app keeps its window focused.
@MainActor
final class ZonePicker {
    static let shared = ZonePicker()
    static let letters = "ASDFGHJKLQWERTYUIOPZXCVBNM".map { String($0) }

    private var panel: KeyPanel?
    private var mapView: MiniMapView?
    private var titleLabel: NSTextField?
    private var screen: NSScreen?
    private var layout: Layout?
    private var firstZone: Int?
    private var closeWork: DispatchWorkItem?

    var isOpen: Bool { panel != nil }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        guard let target = Engine.focusedTarget() else { return }
        screen = target.screen
        layout = target.layout
        firstZone = nil

        let visible = target.screen.visibleFrame
        let (stack, map, title) = Self.makeContent(layout: target.layout, title: titleText(),
                                                   highlight: Engine.currentZones(target) ?? [], screenSize: visible.size)
        map.onClick = { [weak self] zone in
            guard let self, let layout = self.layout else { return }
            Engine.snapFocused(zones: [zone], layout: layout)
            self.close()
        }
        mapView = map
        titleLabel = title
        let container = makeGlassContainer(content: stack, cornerRadius: ZonePicker.radius, behindWindow: true)

        let size = container.frame.size
        let frame = CGRect(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded(),
                           width: size.width, height: size.height)
        let p = KeyPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .modalPanel
        p.isOpaque = false
        p.backgroundColor = .clear
        // The glass draws its own edge and depth. A window shadow on a key panel shows up as a dark ring.
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.contentView = container
        p.onKey = { [weak self] event in self?.handle(event) }
        p.onResign = { [weak self] in self?.close() }
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        panel = p

        // Take keys at once, but only appear after a beat: "⌃⌥Space, A" typed quickly works without a flash.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated {
                guard self.panel === p else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    p.animator().alphaValue = 1
                }
            }
        }
    }

    /// The panel's corner radius; the zones inside follow it, inset by the padding.
    static let radius: CGFloat = 30
    static let padding: CGFloat = 12

    /// The picker's content: title, zone map and hint (also used for the README screenshots).
    static func makeContent(layout: Layout, title: String, highlight: Set<Int>,
                            screenSize: CGSize) -> (NSStackView, MiniMapView, NSTextField) {
        let width: CGFloat = 640
        let height = min(max(width * screenSize.height / max(screenSize.width, 1), 120), 360)
        let map = MiniMapView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        map.layout = layout
        map.highlight = highlight

        let titleField = NSTextField(labelWithString: title)
        titleField.font = Glass.font(14, .semibold)
        let hint = NSTextField(labelWithString: "Letter snaps · two letters span · ← → ↑ ↓ move · ⇧ grows · ⇥ layout · 1–9 preset · ↩ fill · esc")
        hint.font = Glass.font(11, .medium)
        hint.textColor = .secondaryLabelColor

        map.translatesAutoresizingMaskIntoConstraints = false
        map.widthAnchor.constraint(equalToConstant: width).isActive = true
        map.heightAnchor.constraint(equalToConstant: height).isActive = true
        let stack = NSStackView(views: [titleField, map, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: padding, bottom: 13, right: padding)
        // A centred vertical stack sizes to its widest view, without the side insets: add them.
        let fit = stack.fittingSize
        stack.frame = CGRect(x: 0, y: 0, width: max(fit.width, width + 2 * padding), height: fit.height)
        return (stack, map, titleField)
    }

    func close() {
        closeWork?.cancel()
        closeWork = nil
        guard let p = panel else { return }
        panel = nil
        mapView = nil
        p.onResign = nil
        p.orderOut(nil)
    }

    private func titleText() -> String {
        guard let screen, let layout else { return "" }
        return [Spaces.current(on: screen).map { Settings.shared.name(of: $0) }, layout.name].compactMap { $0 }.joined(separator: "  ·  ")
    }

    private func handle(_ event: NSEvent) {
        let shift = event.modifierFlags.contains(.shift)
        switch Int(event.keyCode) {
        case kVK_Escape:
            close()
        case kVK_Tab:
            cycleLayout(backwards: shift)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            Engine.toggleMaximize()
            close()
        case kVK_LeftArrow: arrow(.left, shift)
        case kVK_RightArrow: arrow(.right, shift)
        case kVK_UpArrow: arrow(.up, shift)
        case kVK_DownArrow: arrow(.down, shift)
        default:
            // Digits apply presets.
            if let ch = event.charactersIgnoringModifiers, let n = Int(ch), (1...9).contains(n) {
                let screen = self.screen
                close()
                PresetUI.apply(number: n, on: screen)
                return
            }
            guard let ch = event.charactersIgnoringModifiers?.uppercased(),
                  let zone = Self.letters.firstIndex(of: ch), let layout, layout.zones.indices.contains(zone) else {
                NSSound.beep()
                return
            }
            pick(zone, in: layout)
        }
    }

    private func pick(_ zone: Int, in layout: Layout) {
        if let first = firstZone {
            let zones = Engine.zones(inside: layout.unitRect([first, zone]), of: layout)
            Engine.snapFocused(zones: zones, layout: layout)
            mapView?.highlight = zones
            close()
            return
        }
        firstZone = zone
        Engine.snapFocused(zones: [zone], layout: layout)
        mapView?.highlight = [zone]
        // Stay open briefly for a second letter.
        let work = DispatchWorkItem { MainActor.assumeIsolated { self.close() } }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    private func arrow(_ dir: Direction, _ shift: Bool) {
        if shift { Engine.grow(dir) } else { Engine.move(dir) }
        refreshHighlight()
    }

    private func cycleLayout(backwards: Bool) {
        guard let screen, let layout else { return }
        let all = Layout.all
        let i = all.firstIndex(of: layout) ?? 0
        let next = all[(i + (backwards ? all.count - 1 : 1)) % all.count]
        Settings.shared.setLayout(next, forSpaceKey: Spaces.storageKey(for: screen))
        self.layout = next
        firstZone = nil
        mapView?.layout = next
        titleLabel?.stringValue = titleText()
        refreshHighlight()
    }

    private func refreshHighlight() {
        guard let t = Engine.focusedTarget(beepIfMissing: false) else { return }
        mapView?.highlight = Engine.currentZones(t) ?? []
    }
}

final class KeyPanel: NSPanel {
    var onKey: ((NSEvent) -> Void)?
    var onResign: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) { onKey?(event) }
    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

/// The layout in miniature, with a keycap letter on each zone.
final class MiniMapView: NSView {
    var layout: Layout? { didSet { needsDisplay = true } }
    var highlight: Set<Int> = [] { didSet { needsDisplay = true } }
    var onClick: ((Int) -> Void)?
    private var hover: Int? { didSet { if oldValue != hover { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { hover = zone(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func mouseUp(with event: NSEvent) {
        if let z = zone(at: convert(event.locationInWindow, from: nil)) { onClick?(z) }
    }

    private func rect(for zone: Zone) -> CGRect { Geometry.pixelRect(unit: zone.rect, in: bounds.insetBy(dx: -8, dy: -8), gap: 8) }

    private func zone(at p: CGPoint) -> Int? {
        layout?.zones.indices.first { rect(for: layout!.zones[$0]).contains(p) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout else { return }
        let dark = Glass.isDark(self)
        // Concentric with the panel: its radius less the padding around the map.
        let radius = ZonePicker.radius - ZonePicker.padding
        for (i, zone) in layout.zones.enumerated() {
            let r = rect(for: zone)
            let on = highlight.contains(i)
            let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
            if on {
                let accent = Glass.accent
                NSGradient(starting: accent.blended(withFraction: 0.18, of: .white) ?? accent, ending: accent)?.draw(in: path, angle: -90)
                NSColor.white.withAlphaComponent(0.35).setStroke()
            } else {
                NSColor.labelColor.withAlphaComponent(hover == i ? (dark ? 0.16 : 0.12) : (dark ? 0.08 : 0.06)).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(dark ? 0.08 : 0.5).setStroke()
            }
            path.lineWidth = 1
            path.stroke()

            guard i < ZonePicker.letters.count else { continue }
            let cap = CGRect(x: (r.midX - 18).rounded(), y: (r.midY - 18).rounded(), width: 36, height: 36)
            let capPath = NSBezierPath(roundedRect: cap, xRadius: 11, yRadius: 11)
            if on {
                NSColor.white.withAlphaComponent(0.24).setFill()
            } else {
                (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.white.withAlphaComponent(0.8)).setFill()
            }
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(on || dark ? 0.12 : 0.08)
            shadow.shadowOffset = CGSize(width: 0, height: -1)
            shadow.shadowBlurRadius = 3
            shadow.set()
            capPath.fill()
            NSGraphicsContext.restoreGraphicsState()
            let letter = NSAttributedString(string: ZonePicker.letters[i], attributes: [
                .font: Glass.font(16, .bold, rounded: true),
                .foregroundColor: on ? NSColor.white : NSColor.labelColor,
            ])
            let ls = letter.size()
            letter.draw(at: CGPoint(x: cap.midX - ls.width / 2, y: cap.midY - ls.height / 2))
        }
    }
}
