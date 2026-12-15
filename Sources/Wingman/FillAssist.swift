import AppKit

/// "Fill the rest": after a snap leaves empty zones on a desktop, a board over the screen shows the layout
/// with the windows already in it, and offers this desktop's other windows as cards. Click a card to put
/// that window in the highlighted zone, drag cards into any zone, or drag placed windows between zones to
/// move or swap them. Windows move as you go; Esc or Done closes.
@MainActor
final class FillAssist {
    static let shared = FillAssist()

    enum Mode: String, CaseIterable {
        case firstSnap = "first", everySnap = "always", off
        var title: String {
            switch self {
            case .firstSnap: "After the first snap on a desktop"
            case .everySnap: "After every snap"
            case .off: "Never"
            }
        }
    }

    private var panel: KeyPanel?
    private var board: FillBoardView?
    private(set) var screen: NSScreen?
    private var layout: Layout?
    private var pending: DispatchWorkItem?

    private var appSwitch: NSObjectProtocol?
    var isOpen: Bool { panel != nil }

    /// Called after a snap you made. `first` says no other window on that desktop was in a zone before it.
    func offer(layout: Layout, screen: NSScreen, first: Bool) {
        let mode = Settings.shared.fillAssist
        guard mode != .off, mode == .everySnap || first, !isOpen else { return }
        pending?.cancel()
        // Let the window (and any window it swapped with) land first.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.open(on: screen, layout: layout, onlyIfUseful: true) }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Opens the board for the screen under the focused window (the shortcut and menu item).
    func openForFocusedScreen() {
        if isOpen { return close() }
        let screen = AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } ?? NSScreen.underMouse
        guard let screen else { return }
        open(on: screen, layout: Settings.shared.layout(for: screen), onlyIfUseful: false)
    }

    private func open(on screen: NSScreen, layout: Layout, onlyIfUseful: Bool) {
        let state = FillState.read(layout: layout, screen: screen)
        if onlyIfUseful, state.emptyZones.isEmpty || state.candidates.isEmpty { return }
        ZonePicker.shared.close()
        close(animated: false)
        self.screen = screen
        self.layout = layout

        let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.setFrame(screen.frame, display: false)
        panel.onKey = { [weak self] event in self?.board?.key(event) }
        // Switching away (⌘⇥, another screen) finishes, like clicking outside. The panel doesn't activate
        // Wingman, so another app coming forward doesn't take its key status: watch for that too.
        panel.onResign = { [weak self] in self?.close() }
        appSwitch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }

        let view = FillBoardView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.area = screen.axVisibleFrame.offsetBy(dx: -screen.axFrame.minX, dy: -screen.axFrame.minY)
        view.layout = layout
        view.gap = max(Settings.shared.gap, 10)
        view.assist = self
        view.apply(state)
        let host = FlippedView(frame: view.frame)
        view.install(in: host)
        panel.contentView = host
        view.installBar()

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        self.panel = panel
        board = view
        loadThumbnails(for: state)
        trace("fill board opened: \(state.emptyZones.count) empty zones, \(state.candidates.count) windows to offer")
    }

    func close(animated: Bool = true) {
        pending?.cancel()
        guard let panel else { return }
        self.panel = nil
        board = nil
        panel.onResign = nil
        if let appSwitch { NSWorkspace.shared.notificationCenter.removeObserver(appSwitch) }
        appSwitch = nil
        guard animated else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 },
                                             completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    /// Puts a window into zones (swapping with a window already there), then reads the desktop again.
    /// Placing an offered window that leaves nothing more to fill closes the board, like Snap Assist.
    func place(_ item: FillItem, into zones: Set<Int>, offered: Bool = false) {
        guard let layout, let screen, !zones.isEmpty else { return }
        Engine.snap(window: item.window, id: item.id, zones: zones, layout: layout, screen: screen)
        item.window.raise()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let state = self.refresh() else { return }
                if offered, state.emptyZones.isEmpty || state.candidates.isEmpty { self.close() }
            }
        }
    }

    /// A click on a window already in a zone: finish, with that window in front.
    func focus(_ item: FillItem) {
        close()
        item.window.raise()
        NSRunningApplication(processIdentifier: item.window.pid)?.activate()
    }

    func saveAsPreset() {
        close(animated: false)
        PresetUI.saveDesktop()
    }

    @discardableResult
    private func refresh() -> FillState? {
        guard let layout, let screen, let board else { return nil }
        let state = FillState.read(layout: layout, screen: screen)
        board.apply(state)
        loadThumbnails(for: state)
        return state
    }

    private func loadThumbnails(for state: FillState) {
        guard Settings.shared.fillAssistThumbnails, Thumbnails.isAllowed else { return }
        let missing = (state.candidates + state.placed.map(\.item)).map(\.id).filter { board?.thumbnails[$0] == nil }
        Thumbnails.capture(missing, maxSide: 520) { [weak self] id, image in
            self?.board?.thumbnails[id] = image
            self?.board?.needsDisplay = true
        }
    }
}

// MARK: - State

/// A window on the board.
struct FillItem {
    let window: AXWindow
    let id: CGWindowID
    let appName: String
    let title: String
    let icon: NSImage
    let frame: CGRect
}

/// The desktop as the board shows it: windows in zones, empty zones, and the other windows.
struct FillState {
    var placed: [(item: FillItem, zones: Set<Int>)] = []
    var candidates: [FillItem] = []
    var emptyZones: [Int] = []

    @MainActor
    static func read(layout: Layout, screen: NSScreen) -> FillState {
        var state = FillState()
        var taken = Set<Int>()
        for w in DesktopWindows.list(on: screen) {
            let icon = NSRunningApplication(processIdentifier: w.pid)?.icon ?? NSWorkspace.shared.icon(for: .application)
            let title = w.window.title
            let item = FillItem(window: w.window, id: w.id, appName: w.appName, title: title.isEmpty ? w.appName : title,
                                icon: icon, frame: w.frame)
            let t = Engine.Target(window: w.window, id: w.id, frame: w.frame, screen: screen, layout: layout)
            // A zone holds the frontmost window that fills it; windows behind are offered again.
            if let zones = Engine.currentZones(t), taken.isDisjoint(with: zones) {
                taken.formUnion(zones)
                state.placed.append((item, zones))
            } else {
                state.candidates.append(item)
            }
        }
        state.emptyZones = layout.zones.indices.filter { !taken.contains($0) }
        return state
    }
}

// MARK: - Board

final class FillBoardView: GlassDrawingView {
    weak var assist: FillAssist?
    var layout: Layout!
    var area: CGRect = .zero
    var gap: CGFloat = 10
    var thumbnails: [CGWindowID: CGImage] = [:]

    private var state = FillState()
    private var active: Int?            // the empty zone clicks fill
    private var selected = 0            // keyboard-selected candidate
    private var mouse: CGPoint?
    private var drag: Drag?
    private var bar: NSView?
    private var barStack: NSStackView?
    private var hint: NSTextField?
    private var saveButton: TextButton?

    private struct Drag {
        let item: FillItem
        let from: Set<Int>?             // zones it was in, for a placed window
        let grab: CGPoint               // pointer offset inside the card
        var size: CGSize
        var start: CGPoint
        var moved = false
    }

    /// A card drawn on the board, for hit testing.
    private struct Card {
        let item: FillItem
        let rect: CGRect
        let zones: Set<Int>?
    }
    private var cards: [Card] = []

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    func apply(_ new: FillState) {
        state = new
        if let a = active, !state.emptyZones.contains(a) { active = nil }
        active = active ?? state.emptyZones.first
        selected = min(selected, max(0, state.candidates.count - 1))
        updateBar()
        needsDisplay = true
    }

    // MARK: Bar

    func installBar() {
        let hint = NSTextField(labelWithString: "")
        hint.font = .systemFont(ofSize: 13, weight: .medium)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        hint.translatesAutoresizingMaskIntoConstraints = false
        hint.widthAnchor.constraint(lessThanOrEqualToConstant: 560).isActive = true
        let save = TextButton("Save as Preset…") { [weak self] in self?.assist?.saveAsPreset() }
        let stack = NSStackView(views: [hint, save])
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 8)
        stack.frame.size = stack.fittingSize
        self.hint = hint
        saveButton = save
        barStack = stack
        let glass = makeGlassContainer(content: stack, cornerRadius: stack.frame.height / 2)
        addSubview(glass)
        bar = glass
        updateBar()
    }

    private func updateBar() {
        guard let hint, let bar else { return }
        if let a = active, !state.candidates.isEmpty {
            hint.stringValue = "Click a window to put it in zone \(a + 1) · drag windows between zones · click outside to finish"
        } else if state.emptyZones.isEmpty {
            hint.stringValue = "Every zone is filled · drag windows between zones · click outside to finish"
        } else {
            hint.stringValue = "No other windows on this desktop · drag windows between zones · click outside to finish"
        }
        saveButton?.isEnabled = !state.placed.isEmpty
        guard let stack = barStack else { return }
        stack.layoutSubtreeIfNeeded()
        let size = stack.fittingSize
        bar.frame = CGRect(x: (area.midX - size.width / 2).rounded(), y: area.maxY - size.height - 20,
                           width: size.width, height: size.height)
    }

    // MARK: Geometry

    private func zoneRect(_ zones: Set<Int>) -> CGRect {
        Geometry.pixelRect(unit: layout.unitRect(zones), in: area, gap: gap)
    }

    private func zone(at p: CGPoint) -> Int? {
        layout.zones.indices.first { zoneRect([$0]).contains(p) }
    }

    /// The zones a drop at `p` fills: the whole span of a window already there, or the one zone.
    private func dropZones(at p: CGPoint) -> Set<Int>? {
        guard let z = zone(at: p) else { return nil }
        return state.placed.first { $0.zones.contains(z) }?.zones ?? [z]
    }

    /// Candidate cards laid out in a grid inside a zone, as large as fit.
    private func candidateRects(in zoneRect: CGRect, count: Int) -> [CGRect] {
        guard count > 0 else { return [] }
        let inner = zoneRect.insetBy(dx: 18, dy: 18)
        let content = CGRect(x: inner.minX, y: inner.minY + 48, width: inner.width, height: inner.height - 48)
        let spacing: CGFloat = 12
        var best: (cols: Int, w: CGFloat) = (1, 0)
        for cols in 1...count {
            let rows = Int(ceil(Double(count) / Double(cols)))
            let w = min((content.width - CGFloat(cols - 1) * spacing) / CGFloat(cols),
                        ((content.height - CGFloat(rows - 1) * spacing) / CGFloat(rows)) / 0.78, 260)
            if w > best.w { best = (cols, w) }
        }
        let w = max(best.w, 60).rounded(.down), h = (w * 0.78).rounded()
        let cols = best.cols, rows = Int(ceil(Double(count) / Double(cols)))
        let totalH = CGFloat(rows) * h + CGFloat(rows - 1) * spacing
        var rects: [CGRect] = []
        for i in 0..<count {
            let row = i / cols, col = i % cols
            let inRow = row == rows - 1 ? count - row * cols : cols
            let rowW = CGFloat(inRow) * w + CGFloat(inRow - 1) * spacing
            let x = content.midX - rowW / 2 + CGFloat(col) * (w + spacing)
            let y = content.minY + max(0, (content.height - totalH) / 2) + CGFloat(row) * (h + spacing)
            rects.append(CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h))
        }
        return rects
    }

    // MARK: Drawing

    /// The drop target under a dragged card.
    private var target: Set<Int>? {
        drag.flatMap { d in d.moved ? mouse.flatMap { dropZones(at: $0) } : nil }
    }

    /// Zone panes: empty ones, then those holding a window. The chosen empty zone is tinted, and the
    /// zone under a dragged card lights up.
    override var glassTiles: [GlassTile] {
        guard layout != nil else { return [] }
        let target = self.target
        var tiles: [GlassTile] = []
        for z in state.emptyZones {
            let tint = target == [z] ? Glass.litTint : (z == active ? Glass.softTint : nil)
            tiles.append(GlassTile(rect: zoneRect([z]), tint: tint))
        }
        for (_, zones) in state.placed {
            tiles.append(GlassTile(rect: zoneRect(zones), tint: target == zones ? Glass.litTint : nil))
        }
        for (rect, _) in headers { tiles.append(GlassTile(rect: rect, radius: rect.height / 2, regular: true)) }
        return tiles
    }

    /// A chip at the top of each empty zone, naming it.
    private var headers: [(CGRect, NSAttributedString)] {
        state.emptyZones.map { z in
            let r = zoneRect([z])
            let name = layout.zones[z].name.isEmpty ? "Zone \(z + 1)" : layout.zones[z].name
            let sub = z == active ? (state.candidates.isEmpty ? "Empty" : "Choose a window") : "Click to fill next"
            let text = Glass.chipText(number: "\(z + 1)", name, size: 14, lit: z == active)
            let full = NSMutableAttributedString(attributedString: text)
            full.append(NSAttributedString(string: "   " + sub, attributes: [
                .font: Glass.font(12, .medium), .foregroundColor: NSColor.secondaryLabelColor]))
            let chip = Glass.chipRect(for: full, center: CGPoint(x: r.midX, y: r.minY + 34), height: 36, within: r)
            return (chip, full)
        }
    }

    /// A light dim, so the glass and cards stand out from the windows behind.
    override var dimming: CGFloat { 0.22 }

    override func draw(_ dirtyRect: NSRect) {
        drawGlassIfOffscreen()
        cards = []

        for (rect, text) in headers { Glass.drawChipText(text, in: rect) }

        if let z = active, state.emptyZones.contains(z) {
            let visible = state.candidates.filter { $0.id != drag?.item.id }
            for (i, rect) in candidateRects(in: zoneRect([z]), count: visible.count).enumerated() {
                let item = visible[i]
                let hovered = drag == nil && (mouse.map { rect.contains($0) } ?? false)
                drawCard(item, in: rect, highlight: hovered || (drag == nil && i == selected && mouse == nil))
                cards.append(Card(item: item, rect: rect, zones: nil))
            }
        }

        for (item, zones) in state.placed where item.id != drag?.item.id {
            let r = zoneRect(zones)
            let card = fitted(CGSize(width: 280, height: 220), in: r.insetBy(dx: 24, dy: 24))
            let hovered = drag == nil && (mouse.map { card.contains($0) } ?? false)
            drawCard(item, in: card, highlight: hovered, badge: zones.map { "\($0 + 1)" }.sorted().joined(separator: "+"))
            cards.append(Card(item: item, rect: card, zones: zones))
        }

        // The card being dragged, lifted.
        if let drag, drag.moved, let mouse {
            let r = CGRect(origin: CGPoint(x: mouse.x - drag.grab.x, y: mouse.y - drag.grab.y), size: drag.size)
            drawCard(drag.item, in: r, highlight: true, lifted: true)
        }
    }

    private func fitted(_ size: CGSize, in r: CGRect) -> CGRect {
        let scale = min(1, r.width / size.width, r.height / size.height)
        let s = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        return CGRect(x: (r.midX - s.width / 2).rounded(), y: (r.midY - s.height / 2).rounded(), width: s.width, height: s.height)
    }

    /// A frosted card: the window's picture (or its shape and app icon), its title and app.
    private func drawCard(_ item: FillItem, in r: CGRect, highlight: Bool, badge: String? = nil, lifted: Bool = false) {
        let dark = Glass.isDark(self)
        let radius = Glass.cardRadius
        let path = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(lifted ? 0.4 : (dark ? 0.3 : 0.14))
        shadow.shadowOffset = CGSize(width: 0, height: lifted ? -14 : -4)
        shadow.shadowBlurRadius = lifted ? 30 : 12
        shadow.set()
        (dark ? NSColor(white: 0.2, alpha: 0.86) : NSColor(white: 0.99, alpha: 0.88)).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        if highlight {
            Glass.accent.setStroke()
            let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: radius - 1.5, yRadius: radius - 1.5)
            ring.lineWidth = 3
            ring.stroke()
        } else {
            NSColor.white.withAlphaComponent(dark ? 0.14 : 0.9).setStroke()
            let rim = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
            rim.lineWidth = 1
            rim.stroke()
        }

        let titleH: CGFloat = r.height > 110 ? 40 : 22
        let inset: CGFloat = 10
        let preview = CGRect(x: r.minX + inset, y: r.minY + inset, width: r.width - 2 * inset, height: r.height - 2 * inset - titleH)
        let innerRadius = radius - inset
        if let image = thumbnails[item.id] {
            let size = CGSize(width: image.width, height: image.height)
            let fit = fitted(size, in: preview)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: fit, xRadius: innerRadius, yRadius: innerRadius).addClip()
            NSImage(cgImage: image, size: size).draw(in: fit, from: .zero, operation: .sourceOver, fraction: 1,
                                                    respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            // The window's shape, with its app's icon.
            let shape = fitted(item.frame.size, in: preview.insetBy(dx: 6, dy: 4))
            let sp = NSBezierPath(roundedRect: shape, xRadius: innerRadius, yRadius: innerRadius)
            NSColor.labelColor.withAlphaComponent(dark ? 0.07 : 0.05).setFill()
            sp.fill()
            let side = min(64, shape.width * 0.6, shape.height * 0.7)
            let ir = CGRect(x: shape.midX - side / 2, y: shape.midY - side / 2, width: side, height: side)
            item.icon.draw(in: ir, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        let titleRect = CGRect(x: r.minX + 10, y: r.maxY - titleH - 4, width: r.width - 20, height: 18)
        NSAttributedString(string: item.title, attributes: [
            .font: Glass.font(12.5, .semibold), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ]).draw(in: titleRect)
        if titleH > 22 {
            NSAttributedString(string: item.appName, attributes: [
                .font: Glass.font(11, .medium), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
            ]).draw(in: titleRect.offsetBy(dx: 0, dy: 17))
        }
        if let badge {
            let b = NSAttributedString(string: badge, attributes: [
                .font: Glass.font(12, .bold, rounded: true), .foregroundColor: NSColor.white])
            let s = b.size()
            let br = CGRect(x: r.minX + 10, y: r.minY + 10, width: max(22, s.width + 14), height: 22)
            Glass.accent.setFill()
            NSBezierPath(roundedRect: br, xRadius: 11, yRadius: 11).fill()
            b.draw(at: CGPoint(x: br.midX - s.width / 2, y: br.midY - s.height / 2))
        }
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouse = p
        if let card = cards.last(where: { $0.rect.contains(p) }) {
            drag = Drag(item: card.item, from: card.zones, grab: CGPoint(x: p.x - card.rect.minX, y: p.y - card.rect.minY),
                        size: card.rect.size, start: p)
        } else if let z = zone(at: p), state.emptyZones.contains(z) {
            active = z
            updateBar()
        } else if !(bar?.frame.contains(p) ?? false) {
            // Anywhere else (a window's zone, outside the zones): done, like clicking away from FancyZones.
            assist?.close()
            return
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouse = p
        if var d = drag, !d.moved, p.distance(to: d.start) > 4 {
            d.moved = true
            // Dragged cards shrink to a handy size.
            let scale = min(1, 220 / d.size.width)
            d.size = CGSize(width: d.size.width * scale, height: d.size.height * scale)
            d = Drag(item: d.item, from: d.from, grab: CGPoint(x: d.grab.x * scale, y: d.grab.y * scale),
                     size: d.size, start: d.start, moved: true)
            drag = d
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer { drag = nil; needsDisplay = true }
        guard let d = drag else { return }
        if d.moved {
            guard let zones = dropZones(at: p), zones != d.from else { return }
            assist?.place(d.item, into: zones, offered: d.from == nil)
        } else if d.from == nil, let a = active {
            assist?.place(d.item, into: [a], offered: true) // a click on an offered window
        } else if d.from != nil {
            assist?.focus(d.item) // a click on a window already in a zone
        }
    }

    // MARK: Keys

    func key(_ event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: assist?.close()                                         // Esc
        case 36, 76:                                                     // ↩
            if let a = active, state.candidates.indices.contains(selected) {
                assist?.place(state.candidates[selected], into: [a], offered: true)
            } else {
                assist?.close()
            }
        case 123: selected = max(0, selected - 1); mouse = nil           // ←
        case 124: selected = min(max(0, state.candidates.count - 1), selected + 1); mouse = nil // →
        case 48:                                                         // ⇥ next empty zone
            guard !state.emptyZones.isEmpty else { break }
            let i = active.flatMap { state.emptyZones.firstIndex(of: $0) } ?? -1
            let step = event.modifierFlags.contains(.shift) ? -1 : 1
            active = state.emptyZones[(i + step + state.emptyZones.count) % state.emptyZones.count]
            updateBar()
        default:
            if let n = event.charactersIgnoringModifiers.flatMap(Int.init), state.emptyZones.contains(n - 1) {
                active = n - 1
                updateBar()
            } else {
                NSSound.beep()
            }
        }
        needsDisplay = true
    }
}

#if DEBUG
extension FillBoardView {
    /// For the README screenshots: shows a made-up desktop's state with the pointer at `mouse`.
    func demoApply(_ s: FillState, mouse: CGPoint?) {
        apply(s)
        self.mouse = mouse
    }
}

extension FillItem {
    static func demo(app path: String, name: String, title: String, size: CGSize) -> FillItem {
        FillItem(window: AXWindow(element: AXUIElementCreateApplication(0), pid: 0), id: CGWindowID(abs(title.hashValue) % 100_000),
                 appName: name, title: title, icon: NSWorkspace.shared.icon(forFile: path),
                 frame: CGRect(origin: .zero, size: size))
    }
}
#endif
