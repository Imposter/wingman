import AppKit
import Carbon.HIToolbox

/// The full-screen layout editor: draw zones over the real screen, name them and save the layout.
@MainActor
final class LayoutEditor: NSObject {
    static let shared = LayoutEditor()

    private var panel: KeyPanel?
    private var editorView: EditorView?
    fileprivate var nameField: NSTextField?
    private var screen: NSScreen?
    /// The custom layout being edited, or nil for a new one.
    private var editingID: String?
    private var symbol = "rectangle.split.2x2"

    var isOpen: Bool { panel != nil }

    private static var targetScreen: NSScreen {
        AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } ?? NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Edits the desktop's layout: your own layouts are changed in place, built-in ones are copied.
    func editCurrent() {
        let screen = Self.targetScreen
        let layout = Settings.shared.layout(for: screen)
        if LayoutStore.shared.isCustom(layout) {
            open(zones: layout.zones, name: layout.name, editing: layout.id, symbol: layout.symbol, on: screen)
        } else {
            open(zones: layout.zones, name: LayoutStore.shared.nextName(base: Self.baseName(layout)), editing: nil, on: screen)
        }
    }

    /// Edits a given layout on the screen under the pointer (from Settings): yours in place, built-ins as a copy.
    func edit(_ layout: Layout) {
        let screen = Self.targetScreen
        if LayoutStore.shared.isCustom(layout) {
            open(zones: layout.zones, name: layout.name, editing: layout.id, symbol: layout.symbol, on: screen)
        } else {
            open(zones: layout.zones, name: LayoutStore.shared.nextName(base: Self.baseName(layout)), editing: nil, on: screen)
        }
    }

    /// A new layout, starting from the desktop's current one.
    func newLayout() {
        let screen = Self.targetScreen
        open(zones: Settings.shared.layout(for: screen).zones, name: LayoutStore.shared.nextName(), editing: nil, on: screen)
    }

    /// A new layout made from where the windows on this desktop are right now.
    func captureArrangement() {
        let screen = Self.targetScreen
        let zones = Self.capturedZones(on: screen)
        guard !zones.isEmpty else {
            Toast.show("No windows to capture", subtitle: "Arrange some windows on this desktop first.")
            return
        }
        open(zones: zones, name: LayoutStore.shared.nextName(base: "Arrangement"), editing: nil, on: screen)
    }

    /// "Focus  ¼ ½ ¼" → "Focus".
    private static func baseName(_ layout: Layout) -> String {
        layout.name.components(separatedBy: "  ").first ?? layout.name
    }

    // MARK: Window

    private func open(zones: [Zone], name: String, editing id: String?, symbol: String = "rectangle.split.2x2", on screen: NSScreen) {
        close(animated: false)
        ZonePicker.shared.close()
        self.screen = screen
        editingID = id
        self.symbol = symbol

        let panel = KeyPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.setFrame(screen.frame, display: false)

        let view = EditorView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.editor = self
        view.area = screen.axVisibleFrame.offsetBy(dx: -screen.axFrame.minX, dy: -screen.axFrame.minY)
        view.model = EditorModel(zones: zones)
        view.model.normalize()
        let host = FlippedView(frame: view.frame)
        view.install(in: host)
        panel.contentView = host

        let toolbar = makeToolbar(name: name, view: view)
        toolbar.frame.origin = CGPoint(x: (view.area.midX - toolbar.frame.width / 2).rounded(), y: view.area.minY + 18)
        view.addSubview(toolbar)
        view.toolbar = toolbar

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        self.panel = panel
        editorView = view
        trace("layout editor opened (\(zones.count) zones, \(id == nil ? "new" : "editing"))")
    }

    func close(animated: Bool = true) {
        guard let panel else { return }
        self.panel = nil
        editorView = nil
        nameField = nil
        if animated {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 },
                                                 completionHandler: { panel.orderOut(nil) })
        } else {
            panel.orderOut(nil)
        }
    }

    func save() {
        guard let view = editorView, let screen else { return }
        view.commitRename()
        view.model.normalize()
        let zones = view.model.zones
        guard !zones.isEmpty else { return NSSound.beep() }
        var name = nameField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if name.isEmpty { name = LayoutStore.shared.nextName() }
        let layout = Layout(id: editingID ?? Layout.newID(), name: name, zones: zones, symbol: symbol)
        LayoutStore.shared.upsert(layout)
        close()
        Engine.setLayout(layout, on: screen)
        trace("saved layout '\(name)' with \(zones.count) zones")
    }

    private func deleteLayout() {
        guard let id = editingID, let layout = Layout.byID(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete “\(layout.name)”?"
        alert.informativeText = "Desktops that use it go back to their default layout. This can’t be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.modalPanel.rawValue + 1)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            LayoutStore.shared.delete(layout)
            close()
            trace("deleted layout '\(layout.name)'")
        } else {
            panel?.makeKey()
        }
    }

    private func makeToolbar(name: String, view: EditorView) -> NSView {
        let content = makeToolbarContent(name: name, view: view)
        return makeGlassContainer(content: content, cornerRadius: content.frame.height / 2)
    }

    /// The toolbar's controls, without the glass (also used for the README screenshots).
    func makeToolbarContent(name: String, view: EditorView, deletable: Bool? = nil) -> NSStackView {
        let field = NSTextField(string: name)
        field.placeholderString = "Layout name"
        field.font = .systemFont(ofSize: 14, weight: .semibold)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.delegate = view
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 240).isActive = true
        nameField = field

        let start = NSPopUpButton(frame: .zero, pullsDown: true)
        start.addItem(withTitle: "Start From")
        start.menu?.addItem(ActionMenuItem("One Zone") { view.replaceZones([Zone(0, 0, 1, 1, "")]) })
        start.menu?.addItem(ActionMenuItem("Windows on This Desktop") { [weak self] in
            guard let screen = self?.screen else { return }
            let zones = Self.capturedZones(on: screen)
            zones.isEmpty ? NSSound.beep() : view.replaceZones(zones)
        })
        start.menu?.addItem(.separator())
        for layout in Layout.all {
            let item = ActionMenuItem(layout.name) { view.replaceZones(layout.zones) }
            item.image = NSImage(systemSymbolName: layout.symbol, accessibilityDescription: nil)
            start.menu?.addItem(item)
        }
        start.bezelStyle = .push
        start.isBordered = false

        var items: [NSView] = [field, start]
        if deletable ?? (editingID != nil) {
            items.append(TextButton("Delete Layout") { [weak self] in self?.deleteLayout() })
        }
        items.append(TextButton("Cancel") { [weak self] in self?.close() })
        items.append(TextButton("Save", primary: true) { [weak self] in self?.save() })

        let stack = NSStackView(views: items)
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 8)
        stack.setCustomSpacing(4, after: field)
        stack.layoutSubtreeIfNeeded()
        stack.frame = CGRect(origin: .zero, size: stack.fittingSize)
        return stack
    }

    // MARK: Capturing windows

    /// Zones from the windows visible on a screen. Windows mostly hidden behind another are skipped.
    static func capturedZones(on screen: NSScreen) -> [Zone] {
        let visible = screen.axVisibleFrame
        let own = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var inFront: [CGRect] = []
        var windows: [(rect: CGRect, name: String)] = []
        for w in info { // front to back
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != own,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict),
                  r.width >= 200, r.height >= 150,
                  visible.intersection(r).area > r.area * 0.6 else { continue }
            defer { inFront.append(r) }
            if inFront.contains(where: { $0.intersection(r).area > r.area * 0.7 }) { continue }
            windows.append((Geometry.unitRect(of: r, in: visible), w[kCGWindowOwnerName as String] as? String ?? ""))
        }
        return EditorModel.zones(fromWindows: windows)
    }
}

// MARK: - Editor view

@MainActor
final class EditorView: GlassDrawingView, NSTextFieldDelegate {
    weak var editor: LayoutEditor?
    weak var toolbar: NSView?
    /// The screen's visible frame, in this view's (flipped) coordinates.
    var area: CGRect = .zero
    var model = EditorModel(zones: [])

    private var undoStack: [[Zone]] = []
    fileprivate(set) var mouse: CGPoint?
    private var rows = false     // ⇧: split into rows
    private var freeform = false // ⌘: no snapping
    private var drag: (divider: Divider, moved: Bool, start: [Zone])?
    private var downPoint: CGPoint?
    private var renameField: NSTextField?
    private var renaming: Int?
    private let gap: CGFloat = 10

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    // MARK: Geometry

    private func unit(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - area.minX) / area.width, y: (p.y - area.minY) / area.height)
    }

    private func rect(_ u: CGRect) -> CGRect { Geometry.pixelRect(unit: u, in: area, gap: gap) }

    private func length(_ axis: Divider.Axis) -> CGFloat { axis == .vertical ? area.width : area.height }

    private func divider(at p: CGPoint) -> Divider? {
        let u = unit(p)
        return model.dividers().filter { d in
            if d.axis == .vertical {
                return abs(p.x - (area.minX + d.position * area.width)) <= 9 && d.range.contains(u.y)
            }
            return abs(p.y - (area.minY + d.position * area.height)) <= 9 && d.range.contains(u.x)
        }.min { a, b in
            let da = a.axis == .vertical ? abs(u.x - a.position) * area.width : abs(u.y - a.position) * area.height
            let db = b.axis == .vertical ? abs(u.x - b.position) * area.width : abs(u.y - b.position) * area.height
            return da < db
        }
    }

    /// Snaps to a familiar screen fraction or one of `extras` within 10 pt; otherwise to a whole point.
    private func snapped(_ v: CGFloat, axis: Divider.Axis, extras: [CGFloat]) -> CGFloat {
        let len = length(axis)
        let whole = (v * len).rounded() / len
        if freeform { return whole }
        var best: (value: CGFloat, distance: CGFloat)?
        let fraction = EditorModel.snap(v, length: len)
        if EditorModel.fractionLabel(fraction) != nil { best = (fraction, abs(fraction - v) * len) }
        for e in extras {
            let d = abs(e - v) * len
            if d <= 10, d < (best?.distance ?? .infinity) { best = (e, d) }
        }
        return best?.value ?? whole
    }

    private func splitPreview(at p: CGPoint) -> (zone: Int, axis: Divider.Axis, position: CGFloat)? {
        let u = unit(p)
        guard let i = model.zone(at: u) else { return nil }
        let r = model.zones[i].rect
        let axis: Divider.Axis = rows ? .horizontal : .vertical
        let (lo, hi) = axis == .vertical ? (r.minX, r.maxX) : (r.minY, r.maxY)
        // Halves, thirds and quarters of the zone itself, and lines that continue other zones' edges.
        var extras: [CGFloat] = []
        for n in [2, 3, 4] { for k in 1..<n { extras.append(lo + (hi - lo) * CGFloat(k) / CGFloat(n)) } }
        extras += model.zones.flatMap { axis == .vertical ? [$0.rect.minX, $0.rect.maxX] : [$0.rect.minY, $0.rect.maxY] }
        let pos = snapped(axis == .vertical ? u.x : u.y, axis: axis, extras: extras)
        guard pos > lo + EditorModel.minSize, pos < hi - EditorModel.minSize else { return nil }
        return (i, axis, pos)
    }

    private static func label(_ v: CGFloat) -> String {
        EditorModel.fractionLabel(v) ?? String(format: "%.1f%%", v * 100)
    }

    // MARK: Editing

    private func pushUndo() {
        undoStack.append(model.zones)
        if undoStack.count > 60 { undoStack.removeFirst() }
    }

    func replaceZones(_ zones: [Zone]) {
        commitRename()
        pushUndo()
        model.zones = zones
        model.normalize()
        needsDisplay = true
    }

    private func undo() {
        commitRename()
        guard let last = undoStack.popLast() else { return NSSound.beep() }
        model.zones = last
        needsDisplay = true
    }

    private func zoneUnderMouse() -> Int? {
        mouse.flatMap { model.zone(at: unit($0)) }
    }

    private func deleteZone(_ i: Int) {
        guard model.zones.count > 1 else { return NSSound.beep() }
        pushUndo()
        model.delete(zone: i)
        needsDisplay = true
    }

    private func beginRename(_ i: Int) {
        commitRename()
        guard model.zones.indices.contains(i) else { return }
        let r = rect(model.zones[i].rect)
        let field = NSTextField(string: model.zones[i].name)
        field.placeholderString = "Zone name"
        field.alignment = .center
        field.font = .systemFont(ofSize: 17, weight: .medium)
        field.bezelStyle = .roundedBezel
        field.focusRingType = .none
        field.delegate = self
        let width = min(240, r.width - 20)
        field.frame = CGRect(x: r.midX - width / 2, y: r.midY + 10, width: width, height: 28)
        addSubview(field)
        window?.makeFirstResponder(field)
        renameField = field
        renaming = i
        needsDisplay = true
    }

    func commitRename() {
        guard let field = renameField, let i = renaming else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.zones.indices.contains(i), name != model.zones[i].name {
            pushUndo()
            model.zones[i].name = name
        }
        endRename()
    }

    private func endRename() {
        let field = renameField
        renameField = nil
        renaming = nil
        field?.removeFromSuperview()
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if control === renameField {
            if selector == #selector(insertNewline(_:)) { commitRename(); return true }
            if selector == #selector(cancelOperation(_:)) { endRename(); return true }
        } else if control === editor?.nameField {
            if selector == #selector(insertNewline(_:)) { editor?.save(); return true }
            if selector == #selector(cancelOperation(_:)) { window?.makeFirstResponder(self); return true }
        }
        return false
    }

    func controlTextDidEndEditing(_ note: Notification) {
        if (note.object as? NSTextField) === renameField { commitRename() }
    }

    // MARK: Mouse

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        updateCursor()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mouse = nil
        needsDisplay = true
    }

    private func updateCursor() {
        guard let mouse, drag == nil else { return }
        if let toolbar, toolbar.frame.contains(mouse) { return NSCursor.arrow.set() }
        if let d = divider(at: mouse) {
            (d.axis == .vertical ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        commitRename()
        downPoint = p
        guard let d = divider(at: p) else { return }
        if event.clickCount == 2 {
            drag = nil
            if model.canMerge(d) {
                pushUndo()
                model.merge(d)
                model.normalize()
            } else {
                NSSound.beep()
            }
            needsDisplay = true
            return
        }
        drag = (d, false, model.zones)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        mouse = p
        guard var g = drag else { return }
        let u = unit(p)
        let axis = g.divider.axis
        let current = g.divider.position
        let extras = model.zones.flatMap { axis == .vertical ? [$0.rect.minX, $0.rect.maxX] : [$0.rect.minY, $0.rect.maxY] }
            .filter { abs($0 - current) > EditorModel.eps }
        g.divider.position = model.move(g.divider, to: snapped(axis == .vertical ? u.x : u.y, axis: axis, extras: extras))
        g.moved = true
        drag = g
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer { downPoint = nil }
        if let g = drag {
            drag = nil
            if g.moved {
                undoStack.append(g.start)
                model.normalize()
            }
            updateCursor()
            needsDisplay = true
            return
        }
        guard let down = downPoint, down.distance(to: p) < 4, event.clickCount == 1, area.contains(p) else { return }
        if let s = splitPreview(at: p) {
            pushUndo()
            model.split(zone: s.zone, at: s.position, axis: s.axis)
            model.normalize()
        } else if model.zone(at: unit(p)) == nil {
            pushUndo()
            if !model.fillEmpty(at: unit(p)) { _ = undoStack.popLast() }
            model.normalize()
        }
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        commitRename()
        let menu = NSMenu()
        if let i = model.zone(at: unit(p)) {
            menu.addItem(ActionMenuItem("Rename…") { [weak self] in self?.beginRename(i) })
            menu.addItem(.separator())
            for n in 2...4 {
                menu.addItem(ActionMenuItem("Split into \(n) Columns") { [weak self] in self?.splitEvenly(i, n, .vertical) })
            }
            for n in 2...3 {
                menu.addItem(ActionMenuItem("Split into \(n) Rows") { [weak self] in self?.splitEvenly(i, n, .horizontal) })
            }
            menu.addItem(.separator())
            let delete = ActionMenuItem("Delete Zone") { [weak self] in self?.deleteZone(i) }
            delete.isEnabled = model.zones.count > 1
            menu.addItem(delete)
        } else if area.contains(p) {
            let u = unit(p)
            menu.addItem(ActionMenuItem("Fill Empty Space") { [weak self] in
                guard let self else { return }
                self.pushUndo()
                self.model.fillEmpty(at: u)
                self.model.normalize()
                self.needsDisplay = true
            })
        }
        guard !menu.items.isEmpty else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    private func splitEvenly(_ i: Int, _ n: Int, _ axis: Divider.Axis) {
        pushUndo()
        model.splitEvenly(zone: i, into: n, axis: axis)
        model.normalize()
        needsDisplay = true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch Int(event.keyCode) {
        case kVK_Escape: editor?.close()
        case kVK_Return, kVK_ANSI_KeypadEnter: editor?.save()
        case kVK_Delete, kVK_ForwardDelete: if let i = zoneUnderMouse() { deleteZone(i) }
        default:
            if event.modifierFlags.contains(.command), key == "z" { undo() }
            else if event.modifierFlags.contains(.command), key == "s" { editor?.save() }
            else if key == "r", let i = zoneUnderMouse() { beginRename(i) }
            else { super.keyDown(with: event) }
        }
    }

    override func cancelOperation(_ sender: Any?) { editor?.close() }

    override func flagsChanged(with event: NSEvent) {
        rows = event.modifierFlags.contains(.shift)
        freeform = event.modifierFlags.contains(.command)
        needsDisplay = true
    }

    // MARK: Drawing

    /// What the pointer is doing, for drawing.
    private struct Pointer {
        var overToolbar = false
        var divider: Divider?
        var preview: (zone: Int, axis: Divider.Axis, position: CGFloat)?
        var hovered: Int?
    }

    private var pointer: Pointer {
        var p = Pointer()
        p.overToolbar = mouse.map { toolbar?.frame.insetBy(dx: -6, dy: -6).contains($0) ?? false } ?? false
        p.divider = drag?.divider ?? (p.overToolbar ? nil : mouse.flatMap { divider(at: $0) })
        p.preview = drag == nil && p.divider == nil && renaming == nil && !p.overToolbar ? mouse.flatMap { splitPreview(at: $0) } : nil
        p.hovered = p.overToolbar ? nil : zoneUnderMouse()
        return p
    }

    private static let hintText = "Click to split  ·  ⇧ splits into rows  ·  ⌘ turns off snapping  ·  Drag a line to resize  ·  "
        + "Double-click a line to merge  ·  R renames, ⌫ deletes the zone under the pointer  ·  Right-click for more  ·  "
        + "⌘Z undo  ·  ↩ save  ·  Esc cancel"

    /// Capsules of text: the hint at the bottom, and the measurement following the pointer.
    private func pills(_ p: Pointer) -> [(CGRect, NSAttributedString)] {
        var result: [(CGRect, NSAttributedString)] = []
        let hint = pillText(Self.hintText, size: 13)
        result.append((Glass.chipRect(for: hint, center: CGPoint(x: area.midX, y: area.maxY - 36), height: 36), hint))
        var follow: String?
        if let preview = p.preview {
            let zone = model.zones[preview.zone].rect
            let (lo, hi) = preview.axis == .vertical ? (zone.minX, zone.maxX) : (zone.minY, zone.maxY)
            follow = "\(Self.label(preview.position - lo))  |  \(Self.label(hi - preview.position))"
        } else if let d = p.divider, drag != nil {
            let points = Int((d.position * length(d.axis)).rounded())
            follow = "\(Self.label(d.position))  ·  \(points) pt"
        }
        if let follow, let mouse {
            let t = pillText(follow, size: 13)
            let w = t.size().width + 30
            result.append((CGRect(x: mouse.x + 16, y: mouse.y + 18, width: w, height: 30).integral, t))
        }
        return result
    }

    /// A frosted plate under each zone's labels.
    private func plates(_ p: Pointer) -> [(CGRect, [NSAttributedString])] {
        model.zones.enumerated().compactMap { i, zone in
            let r = rect(zone.rect)
            let lines = labelLines(zone, number: i + 1, in: r, hovered: i == p.hovered)
            guard !lines.isEmpty else { return nil }
            let w = lines.map { $0.size().width }.max()! + 44
            let h = lines.reduce(0) { $0 + $1.size().height } + CGFloat(lines.count - 1) * 2 + 28
            guard w < r.width - 12, h < r.height - 12 else { return nil }
            return (CGRect(x: (r.midX - w / 2).rounded(), y: (r.midY - h / 2).rounded(), width: w.rounded(), height: h.rounded()), lines)
        }
    }

    override var glassTiles: [GlassTile] {
        let p = pointer
        var tiles = model.zones.enumerated().map { i, zone in
            GlassTile(rect: rect(zone.rect), tint: i == p.hovered ? Glass.softTint : nil)
        }
        tiles += plates(p).map { GlassTile(rect: $0.0, radius: 22, regular: true) }
        tiles += pills(p).map { GlassTile(rect: $0.0, radius: $0.0.height / 2, regular: true) }
        return tiles
    }

    override var dimming: CGFloat { 0.25 }

    override func draw(_ dirtyRect: NSRect) {
        drawGlassIfOffscreen()
        let p = pointer

        for (box, lines) in plates(p) {
            var y = box.minY + 14
            for line in lines {
                let s = line.size()
                line.draw(at: CGPoint(x: box.midX - s.width / 2, y: y))
                y += s.height + 2
            }
        }

        if let preview = p.preview {
            let r = rect(model.zones[preview.zone].rect)
            let line = NSBezierPath()
            if preview.axis == .vertical {
                let x = (area.minX + preview.position * area.width).rounded() + 0.5
                line.move(to: CGPoint(x: x, y: r.minY + 10))
                line.line(to: CGPoint(x: x, y: r.maxY - 10))
            } else {
                let y = (area.minY + preview.position * area.height).rounded() + 0.5
                line.move(to: CGPoint(x: r.minX + 10, y: y))
                line.line(to: CGPoint(x: r.maxX - 10, y: y))
            }
            line.lineWidth = 2
            line.lineCapStyle = .round
            line.setLineDash([8, 6], count: 2, phase: 0)
            Self.glowing { NSColor.white.setStroke(); line.stroke() }
        }

        if let d = p.divider {
            let path = NSBezierPath()
            if d.axis == .vertical {
                let x = area.minX + d.position * area.width
                path.move(to: CGPoint(x: x, y: area.minY + d.range.lowerBound * area.height + gap + 6))
                path.line(to: CGPoint(x: x, y: area.minY + d.range.upperBound * area.height - gap - 6))
            } else {
                let y = area.minY + d.position * area.height
                path.move(to: CGPoint(x: area.minX + d.range.lowerBound * area.width + gap + 6, y: y))
                path.line(to: CGPoint(x: area.minX + d.range.upperBound * area.width - gap - 6, y: y))
            }
            path.lineWidth = 6
            path.lineCapStyle = .round
            Self.glowing { Glass.accent.setStroke(); path.stroke() }
        }

        for (box, text) in pills(p) { Glass.drawChipText(text, in: box) }
    }

    /// Lines over glass get a soft shadow, so they read over light and dark windows alike.
    private static func glowing(_ body: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 4
        shadow.set()
        body()
        NSGraphicsContext.restoreGraphicsState()
    }

    private func labelLines(_ zone: Zone, number: Int, in r: CGRect, hovered: Bool) -> [NSAttributedString] {
        let scale = max(0.6, min(1, r.width / 300, r.height / 240))
        let number = NSAttributedString(string: "\(number)", attributes: [
            .font: Glass.font(40 * scale, .bold, rounded: true),
            .foregroundColor: hovered ? Glass.accent : NSColor.labelColor,
        ])
        let name = NSAttributedString(string: zone.name.isEmpty ? (hovered ? "Press R to name" : "") : zone.name, attributes: [
            .font: Glass.font(16 * scale, .semibold),
            .foregroundColor: zone.name.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ])
        let w = zone.rect.width, h = zone.rect.height
        let size = "\(Self.label(w)) × \(h > 1 - EditorModel.eps ? "full height" : Self.label(h))  ·  "
            + "\(Int((w * area.width).rounded())) × \(Int((h * area.height).rounded())) pt"
        let sizeText = NSAttributedString(string: size, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12 * max(scale, 0.85), weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        return [number, name, sizeText].filter { $0.length > 0 }
    }

    private func pillText(_ text: String, size: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: Glass.font(size, .medium), .foregroundColor: NSColor.labelColor,
        ])
    }
}

#if DEBUG
extension EditorView {
    /// Puts the pointer somewhere for the README screenshots.
    func demoSetMouse(_ p: CGPoint?) { mouse = p }
}
#endif
