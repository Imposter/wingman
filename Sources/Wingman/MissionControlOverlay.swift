import AppKit
import QuartzCore

/// Draws each desktop's zones on its Mission Control thumbnail (⌃↑) and lights up the zone under the
/// pointer while you drag a window. The drawing ignores the mouse, so the drop still goes to Mission
/// Control, which moves the window natively. Wingman notes the zone you let go on, and the arrival
/// watcher snaps the window into it as soon as it lands.
///
/// Measured on macOS 27: Mission Control puts up a full-screen WindowManager window at layer 19; when
/// the Spaces bar expands, each desktop thumbnail is its own WindowManager window at layer 15. The
/// window server reports those frames as they animate, so the overlay reads them on every display
/// refresh and moves Core Animation layers (no redrawing) to stay on top of them.
@MainActor
final class MissionControlOverlay: NSObject {
    static let shared = MissionControlOverlay()

    struct Thumbnail {
        /// The thumbnail window, in AX coordinates.
        let frame: CGRect
        /// The desktop picture inside it.
        let image: CGRect
        let space: SpaceInfo
        let screen: NSScreen
        let layout: Layout
    }

    private var watchTimer: Timer?
    private var displayLink: CADisplayLink?
    private var hosts: [CGDirectDisplayID: OverlayHost] = [:]
    private(set) var thumbnails: [Thumbnail] = []
    /// The Spaces bar along the top (a WindowManager window at layer 14), per screen.
    private var bars: [CGRect] = []

    private var downPoint: CGPoint?
    private var downOnThumbnail = false
    private var dragDistance: CGFloat = 0
    private var pointer: CGPoint?
    /// The real window behind the Mission Control thumbnail you're dragging.
    private var dragged: AXWindow?
    private var lastDrop: (space: UInt64, zone: Int, window: CGWindowID?, time: Date)?

    /// Set by a click that probably closes Mission Control; nothing is drawn while it's set. If Mission
    /// Control is still open a moment later (the click removed a desktop, say), drawing resumes.
    private var closing = false
    private var closingSince = Date.distantPast
    private var previousY: [UInt64: CGFloat] = [:]
    /// The grids appear only once the Spaces bar has fully expanded and its thumbnails have stopped moving.
    private var revealed = false
    private var thumbnailsSince: Date?
    private var settledSince: Date?
    private var lastFrames = ""

    private var debug = false
    private var debugSignature = ""
    private var debugStart = Date()

    func start() {
        guard watchTimer == nil, SkyLight.isAvailable else { return }
        watchTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                let overlay = MissionControlOverlay.shared
                if overlay.displayLink == nil, Settings.shared.missionControlZones, MissionControl.isOpen { overlay.begin() }
            }
        }
    }

    // MARK: Mouse (from EventTap)

    func mouseDown(at point: CGPoint, missionControlOpen: Bool) {
        dragged = nil
        guard missionControlOpen else {
            downPoint = nil
            return
        }
        downPoint = point
        pointer = point
        dragDistance = 0
        // Pressing on a desktop thumbnail is a click to switch desktops (or reorder them), not a window drag.
        downOnThumbnail = thumbnails.contains { $0.frame.contains(point) } || bars.contains { $0.contains(point) }
        if !downOnThumbnail {
            dragged = Self.window(inMissionControlAt: point)
            if debug { trace("MC press at \(point): \(dragged.map { "\($0.pid) '\($0.title)'" } ?? "no window")") }
        }
    }

    func mouseDragged(to point: CGPoint) {
        guard let downPoint else { return }
        pointer = point
        dragDistance = max(dragDistance, point.distance(to: downPoint))
    }

    func mouseUp(at point: CGPoint) {
        let window = dragged
        defer {
            downPoint = nil
            pointer = nil
            dragged = nil
        }
        guard isDraggingWindow else {
            // A click on a window, a desktop thumbnail or the background closes Mission Control; clicks
            // elsewhere in the Spaces bar ("+", empty space) don't.
            let inBar = bars.contains { $0.contains(point) }
            let onThumbnail = thumbnails.contains { $0.frame.contains(point) }
            // The × that removes a desktop sits on the thumbnail's top-left corner.
            let onRemoveButton = thumbnails.contains {
                CGRect(x: $0.frame.minX - 4, y: $0.frame.minY - 4, width: 40, height: 40).contains(point)
            }
            if downPoint != nil && (!inBar || onThumbnail) && !onRemoveButton {
                closing = true
                closingSince = Date()
                for host in hosts.values { host.hide() }
            }
            return
        }

        if let (thumb, zone) = hit(point) {
            if thumb.space.isCurrent {
                // Same desktop: Mission Control won't move it, so Wingman places it directly.
                guard let window else { return trace("dropped on the current desktop, but the window wasn't identified") }
                trace("dropped '\(window.title)' on \(thumb.space.displayName) (current), zone \(zone + 1) of \(thumb.layout.name)")
                snapSoon(window, zones: [zone], layout: thumb.layout, screen: thumb.screen)
            } else {
                lastDrop = (thumb.space.id, zone, window?.windowID, Date())
                trace("dropped \(window.map { "'\($0.title)'" } ?? "a window") on \(thumb.space.displayName), zone \(zone + 1) of \(thumb.layout.name)")
                // Look for the window's arrival right away instead of waiting for the next regular check.
                ArrivalWatcher.shared.watchClosely()
            }
        } else if let window, let (screen, layout, zone) = mainAreaZone(at: point) {
            trace("dropped '\(window.title)' in Mission Control's window area, zone \(zone + 1) of \(layout.name)")
            snapSoon(window, zones: [zone], layout: layout, screen: screen)
        }
    }

    /// Whether a window was just dropped on a zone of this Space (by this window, if Wingman knows it).
    func hasDrop(for space: UInt64, window: CGWindowID? = nil) -> Bool {
        guard let d = lastDrop, d.space == space, Date().timeIntervalSince(d.time) < 30 else { return false }
        guard let window, let dropped = d.window else { return true }
        return window == dropped
    }

    /// The zone a window was dropped on, consumed by the window that gets snapped into it.
    func takeDropZone(for space: UInt64, window: CGWindowID) -> Int? {
        guard hasDrop(for: space, window: window), let d = lastDrop else { return nil }
        lastDrop = nil
        return d.zone
    }

    private var isDraggingWindow: Bool { downPoint != nil && !downOnThumbnail && dragDistance > 12 }

    private func snapSoon(_ window: AXWindow, zones: Set<Int>, layout: Layout, screen: NSScreen) {
        guard let id = window.windowID else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            MainActor.assumeIsolated {
                _ = Engine.snap(window: window, id: id, zones: zones, layout: layout, screen: screen, offerFill: true)
            }
        }
    }

    /// The zone of the current desktop under a point in Mission Control's big window area (below the Spaces bar).
    private func mainAreaZone(at point: CGPoint) -> (NSScreen, Layout, Int)? {
        guard !bars.contains(where: { $0.contains(point) }),
              let screen = NSScreen.best(for: CGRect(origin: point, size: CGSize(width: 1, height: 1))) else { return nil }
        let layout = Settings.shared.layout(for: screen)
        let gap = Settings.shared.gap
        let rects = Self.screenZoneRects(layout, screen: screen, below: topLimit(on: screen))
        guard point.y >= topLimit(on: screen),
              let zone = rects.indices.first(where: { rects[$0].insetBy(dx: -gap, dy: -gap).contains(point) }) else { return nil }
        return (screen, layout, zone)
    }

    /// The bottom of the Spaces bar (and its thumbnails and labels) on a screen, in AX coordinates.
    private func topLimit(on screen: NSScreen) -> CGFloat {
        let frame = screen.axFrame
        let barBottom = bars.filter { $0.intersects(frame) }.map(\.maxY).max() ?? frame.minY
        let thumbBottom = thumbnails.filter { $0.screen === screen }.map { $0.frame.maxY + 26 }.max() ?? frame.minY
        return max(barBottom, thumbBottom, screen.axVisibleFrame.minY) + 8
    }

    /// The current desktop's zones at full size, cut off below the Spaces bar.
    static func screenZoneRects(_ layout: Layout, screen: NSScreen, below top: CGFloat) -> [CGRect] {
        let gap = max(Settings.shared.gap, 6)
        return layout.zones.map { zone in
            var r = Geometry.pixelRect(unit: zone.rect, in: screen.axVisibleFrame, gap: gap)
            if r.minY < top { r = CGRect(x: r.minX, y: top, width: r.width, height: max(r.maxY - top, 0)) }
            return r
        }
    }

    // MARK: Waiting for the bar to expand

    private func resetReveal() {
        revealed = false
        thumbnailsSince = nil
        settledSince = nil
        lastFrames = ""
    }

    /// Hovering the top of the screen slides the Spaces bar open over about a third of a second. Showing
    /// the grids during that slide looks jumpy, so they wait until the bar is fully open (202 pt tall on
    /// macOS 27, against 96 collapsed), the thumbnails are fully on screen and haven't moved for a
    /// moment, then fade in. Once shown they follow the thumbnails, for example when a desktop is removed.
    private func updateReveal(retracting: Bool) {
        let expanded = bars.contains { $0.height >= 150 }
        let onScreen = !thumbnails.isEmpty && thumbnails.allSatisfy { $0.frame.minY >= 0 }
        guard expanded, onScreen, !retracting else { return resetReveal() }
        guard !revealed else { return }
        let now = Date()
        if thumbnailsSince == nil { thumbnailsSince = now }
        let frames = thumbnails.map { "\($0.frame)" }.joined(separator: "|")
        if frames != lastFrames {
            lastFrames = frames
            settledSince = now
        }
        let d = UserDefaults.standard
        let minimum = d.object(forKey: "mcRevealDelay") == nil ? 0.3 : d.double(forKey: "mcRevealDelay")
        if let settledSince, now.timeIntervalSince(settledSince) >= 0.08,
           let thumbnailsSince, now.timeIntervalSince(thumbnailsSince) >= minimum {
            revealed = true
            if debug { trace("MC +\(Int(now.timeIntervalSince(debugStart) * 1000)) ms: grids shown") }
        }
    }

    // MARK: Live updates while Mission Control is open

    private func begin() {
        guard displayLink == nil, let screen = NSScreen.screens.first else { return }
        closing = false
        previousY = [:]
        resetReveal()
        debug = UserDefaults.standard.bool(forKey: "debugMissionControl")
        debugStart = Date()
        debugSignature = ""
        let link = screen.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        displayLink = link
        tick()
    }

    private func end() {
        displayLink?.invalidate()
        displayLink = nil
        thumbnails = []
        bars = []
        for host in hosts.values { host.hide() }
        if debug { trace("MC +\(Int(Date().timeIntervalSince(debugStart) * 1000)) ms: closed") }
    }

    @objc private func tick() {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let open = info.contains { ($0[kCGWindowOwnerName as String] as? String) == "WindowManager" && ($0[kCGWindowLayer as String] as? Int) == 19 }
        guard open, Settings.shared.missionControlZones else { return end() }
        thumbnails = Self.readThumbnails(info)
        bars = Self.windowManagerFrames(info, layer: 14)
        if debug { logGeometry(info) }
        if closing {
            // Mission Control's closing animation is over well within half a second.
            guard Date().timeIntervalSince(closingSince) > 0.6 else { return }
            closing = false
        }

        // Thumbnails sliding up means the bar is collapsing or Mission Control is closing: hide the
        // grids straight away rather than trailing the animation out.
        let ys = Dictionary(thumbnails.map { ($0.space.id, $0.frame.minY) }, uniquingKeysWith: { a, _ in a })
        let retracting = !thumbnails.isEmpty && thumbnails.allSatisfy { t in previousY[t.space.id].map { t.frame.minY < $0 - 0.5 } ?? false }
        previousY = ys
        updateReveal(retracting: retracting)

        let draggingWindow = isDraggingWindow && dragged != nil
        let hovered = isDraggingWindow ? pointer.flatMap { hit($0) } : nil
        let mainArea = draggingWindow && hovered == nil ? pointer.flatMap { mainAreaZone(at: $0) } : nil
        for screen in NSScreen.screens {
            let thumbs = revealed ? thumbnails.filter { $0.screen === screen } : []
            let id = screen.displayID
            // While a window is dragged, the current desktop's zones show over the big window area too.
            let screenZones: (Layout, Int?)? = draggingWindow && pointer.flatMap({ NSScreen.best(for: CGRect(origin: $0, size: CGSize(width: 1, height: 1))) }) === screen
                ? (Settings.shared.layout(for: screen), mainArea?.0 === screen ? mainArea?.2 : nil) : nil
            if thumbs.isEmpty && screenZones == nil {
                hosts[id]?.hide()
                continue
            }
            let host = hosts[id] ?? OverlayHost(screen: screen)
            hosts[id] = host
            host.update(screen: screen, thumbnails: thumbs,
                        hovered: hovered.map { (space: $0.0.space.id, zone: $0.1) }, screenZones: screenZones,
                        top: topLimit(on: screen))
        }
    }

    /// With `defaults write app.wingman.Wingman debugMissionControl -bool true`, logs every change in
    /// Mission Control's window geometry, to measure the thumbnails.
    private func logGeometry(_ info: [[String: Any]]) {
        let rows: [String] = info.compactMap { w in
            guard (w[kCGWindowOwnerName as String] as? String) == "WindowManager",
                  let layer = w[kCGWindowLayer as String] as? Int, (13...17).contains(layer),
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict) else { return nil }
            return "L\(layer)#\(w[kCGWindowNumber as String] ?? 0)@\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height))"
        }.sorted()
        let signature = rows.joined(separator: " ")
        guard signature != debugSignature else { return }
        debugSignature = signature
        trace("MC +\(Int(Date().timeIntervalSince(debugStart) * 1000)) ms: \(signature) | mapped \(thumbnails.count)")
    }

    // MARK: Geometry

    private func hit(_ point: CGPoint) -> (Thumbnail, Int)? {
        guard let thumb = thumbnails.first(where: { $0.image.insetBy(dx: -6, dy: -6).contains(point) }) else { return nil }
        let rects = Self.zoneRects(thumb)
        guard let zone = rects.indices.first(where: { rects[$0].insetBy(dx: -2, dy: -2).contains(point) })
            ?? rects.indices.min(by: { rects[$0].center.distance(to: point) < rects[$1].center.distance(to: point) })
        else { return nil }
        return (thumb, zone)
    }

    private static func windowManagerFrames(_ info: [[String: Any]], layer: Int) -> [CGRect] {
        info.compactMap { w in
            guard (w[kCGWindowOwnerName as String] as? String) == "WindowManager",
                  (w[kCGWindowLayer as String] as? Int) == layer,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: dict)
        }
    }

    /// The real window behind a window thumbnail in Mission Control. On macOS 27 each thumbnail is an
    /// AXButton in `com.apple.WindowManager`'s "mc.display" group, with the identifier `<bundle id>.space.<n>`,
    /// the window's title (shortened with "…" in the middle when long) and the thumbnail's frame.
    static func window(inMissionControlAt point: CGPoint) -> AXWindow? {
        guard let wm = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first else { return nil }
        let app = AXUIElement.application(wm.processIdentifier)
        let groups: [AXUIElement] = app.value(kAXChildrenAttribute) ?? []
        var buttons: [(id: String, title: String, frame: CGRect)] = []
        for group in groups where (group.value(kAXIdentifierAttribute) as String?) == "mc.display" {
            for child in (group.value(kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
                guard let id: String = child.value(kAXIdentifierAttribute), id.contains(".space."),
                      let p = child.point(kAXPositionAttribute), let s = child.size(kAXSizeAttribute) else { continue }
                buttons.append((id, child.value(kAXTitleAttribute) ?? "", CGRect(origin: p, size: s)))
            }
        }
        // The smallest thumbnail under the point (they can overlap while Mission Control rearranges).
        guard let button = buttons.filter({ $0.frame.contains(point) }).min(by: { $0.frame.area < $1.frame.area }),
              let range = button.id.range(of: ".space.") else {
            trace("MC: no window thumbnail under \(point) (\(buttons.count) thumbnails)")
            return nil
        }
        let bundleID = String(button.id[..<range.lowerBound])
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .flatMap { AXWindow.windows(of: $0.processIdentifier) }
            .filter(\.isManageable)
        guard !candidates.isEmpty else {
            trace("MC: thumbnail of \(bundleID) has no manageable windows on this desktop")
            return nil
        }
        if candidates.count == 1 { return candidates[0] }

        // Score by title, then by shape: Mission Control keeps each window's aspect ratio.
        let parts = button.title.components(separatedBy: "…")
        let thumbAspect = button.frame.width / max(button.frame.height, 1)
        func score(_ w: AXWindow) -> Double {
            let title = w.title
            var s = 0.0
            if title == button.title { s += 100 }
            else if parts.count == 2, title.hasPrefix(parts[0]), title.hasSuffix(parts[1]) { s += 80 }
            else if !parts[0].isEmpty, title.hasPrefix(parts[0]) { s += 40 }
            if let f = w.frame, f.height > 0 {
                s -= abs(log(Double(f.width / f.height) / Double(thumbAspect))) * 50
            }
            return s
        }
        return candidates.max { score($0) < score($1) }
    }

    /// Zone rects drawn on a thumbnail, in AX coordinates. The picture shows the whole display, menu
    /// bar and Dock included, so zones (which live in the visible frame) are mapped through the full frame.
    static func zoneRects(_ t: Thumbnail) -> [CGRect] {
        let screenFrame = t.screen.axFrame
        let scale = t.image.width / max(screenFrame.width, 1)
        let gap = max(Settings.shared.gap, 4)
        return t.layout.zones.map { zone in
            let px = Geometry.pixelRect(unit: zone.rect, in: t.screen.axVisibleFrame, gap: gap)
            return CGRect(x: t.image.minX + (px.minX - screenFrame.minX) * scale,
                          y: t.image.minY + (px.minY - screenFrame.minY) * scale,
                          width: px.width * scale, height: px.height * scale)
        }
    }

    /// Thumbnails are WindowManager windows at layer 15, left to right in desktop order.
    private static func readThumbnails(_ info: [[String: Any]]) -> [Thumbnail] {
        // A thumbnail is raised to layer 16 while you hover or drag near it, so take both layers and keep
        // the ones the size of a thumbnail (the dragged window's ghost is a different size).
        let candidates: [(layer: Int, frame: CGRect)] = info.compactMap { w in
            guard (w[kCGWindowOwnerName as String] as? String) == "WindowManager",
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 15 || layer == 16,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict), r.width >= 80, r.height >= 40 else { return nil }
            return (layer, r)
        }
        guard let reference = (candidates.first { $0.layer == 15 } ?? candidates.first)?.frame.size else { return [] }
        let frames = candidates.map(\.frame).filter {
            abs($0.width - reference.width) < 3 && abs($0.height - reference.height) < 3
        }
        guard !frames.isEmpty else { return [] }
        let spaces = Spaces.all()
        var result: [Thumbnail] = []
        for screen in NSScreen.screens {
            let onScreen = frames.filter { NSScreen.best(for: $0) === screen }.sorted { $0.minX < $1.minX }
            guard !onScreen.isEmpty, let id = Spaces.identifier(for: screen, in: spaces),
                  let list = spaces[id], list.count == onScreen.count else { continue }
            for (frame, space) in zip(onScreen, list) {
                let layout = Settings.shared.layout(forSpaceKey: space.storageKey, screen: screen)
                result.append(Thumbnail(frame: frame, image: imageRect(in: frame, aspect: screen.aspect),
                                        space: space, screen: screen, layout: layout))
            }
        }
        return result
    }

    /// Where the desktop picture sits inside a thumbnail window, in points. On a 5120×1440 display the
    /// windows are 350×129. Tunable while calibrating:
    /// `defaults write app.wingman.Wingman mcThumbInsetX -float 0` (and `mcThumbInsetTop`, `mcThumbLabel`).
    static func imageRect(in frame: CGRect, aspect: CGFloat) -> CGRect {
        let d = UserDefaults.standard
        let insetX = d.object(forKey: "mcThumbInsetX") == nil ? 0 : CGFloat(d.double(forKey: "mcThumbInsetX"))
        let label = d.object(forKey: "mcThumbLabel") == nil ? 0 : CGFloat(d.double(forKey: "mcThumbLabel"))
        var w = frame.width - 2 * insetX
        var h = w / aspect
        let maxH = frame.height - label
        if h > maxH {
            h = maxH
            w = h * aspect
        }
        let top = d.object(forKey: "mcThumbInsetTop") == nil ? (maxH - h) / 2 : CGFloat(d.double(forKey: "mcThumbInsetTop"))
        return CGRect(x: frame.midX - w / 2, y: frame.minY + top, width: w, height: h)
    }
}

/// One click-through panel per display, hosting a layer tree in top-left coordinates.
@MainActor
private final class OverlayHost {
    private let panel: NSPanel
    private let root = CALayer()
    /// AppKit manages the root layer's flipping, so the drawing lives in a child flipped to top-left.
    private let content = CALayer()
    private var thumbLayers: [UInt64: ThumbLayers] = [:]
    private var lastSignature = ""

    init(screen: NSScreen) {
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above Mission Control (layer 19). `.stationary` is what keeps it visible there.
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false

        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.layer = root
        view.wantsLayer = true
        content.isGeometryFlipped = true
        content.frame = CGRect(origin: .zero, size: screen.frame.size)
        root.addSublayer(content)
        panel.contentView = view
    }

    private var screenZoneLayers: [CALayer] = []

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        lastSignature = ""
    }

    /// The current desktop's zones at full size, shown while you drag a window over Mission Control's window area.
    private func updateScreenZones(_ zones: (Layout, Int?)?, screen: NSScreen, origin: CGPoint, top: CGFloat) {
        guard let (layout, hovered) = zones else {
            screenZoneLayers.forEach { $0.removeFromSuperlayer() }
            screenZoneLayers = []
            return
        }
        let rects = MissionControlOverlay.screenZoneRects(layout, screen: screen, below: top)
        if screenZoneLayers.count != rects.count {
            screenZoneLayers.forEach { $0.removeFromSuperlayer() }
            screenZoneLayers = rects.map { _ in
                let l = CALayer()
                l.cornerRadius = Glass.zoneRadius
                l.cornerCurve = .continuous
                content.insertSublayer(l, at: 0)
                return l
            }
        }
        let accent = Glass.accent
        for (i, r) in rects.enumerated() {
            let l = screenZoneLayers[i]
            l.frame = r.offsetBy(dx: -origin.x, dy: -origin.y)
            let on = hovered == i
            // Frosted panes with a bright rim; the one under the pointer takes the accent colour.
            l.backgroundColor = (on ? accent.withAlphaComponent(0.4) : NSColor.white.withAlphaComponent(0.1)).cgColor
            l.borderColor = NSColor.white.withAlphaComponent(on ? 0.85 : 0.4).cgColor
            l.borderWidth = on ? 2 : 1
        }
    }

    func update(screen: NSScreen, thumbnails: [MissionControlOverlay.Thumbnail], hovered: (space: UInt64, zone: Int)?,
                screenZones: (Layout, Int?)?, top: CGFloat) {
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        let origin = screen.axFrame.origin
        // Skip the work when nothing moved.
        let signature = thumbnails.map { "\($0.space.id):\($0.frame):\($0.layout.id)" }.joined(separator: "|")
            + "#\(hovered.map { "\($0.space).\($0.zone)" } ?? "-")"
            + "#\(screenZones.map { "\($0.0.id).\($0.1 ?? -1)" } ?? "-")#\(Int(top))"
        if signature != lastSignature {
            lastSignature = signature
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.frame = CGRect(origin: .zero, size: screen.frame.size)
            let scale = screen.backingScaleFactor
            var seen = Set<UInt64>()
            for t in thumbnails {
                seen.insert(t.space.id)
                let layers = thumbLayers[t.space.id] ?? ThumbLayers(parent: content)
                thumbLayers[t.space.id] = layers
                layers.update(t, origin: origin, hoveredZone: hovered?.space == t.space.id ? hovered?.zone : nil,
                              anyHover: hovered != nil, scale: scale)
            }
            let appearing = thumbLayers.isEmpty && !thumbnails.isEmpty
            for (id, layers) in thumbLayers where !seen.contains(id) {
                layers.remove()
                thumbLayers[id] = nil
            }
            if appearing {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.18
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                for layers in thumbLayers.values { layers.fadeIn(fade) }
            }
            updateScreenZones(screenZones, screen: screen, origin: origin, top: top)
            CATransaction.commit()
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
}

@MainActor
private final class ThumbLayers {
    private let container = CALayer()
    private var zones: [CALayer] = []

    /// "Coding", or "Work  ·  Coding" for a desktop you've named.
    static func label(_ t: MissionControlOverlay.Thumbnail) -> String {
        [Settings.shared.customName(of: t.space), t.layout.name].compactMap { $0 }.joined(separator: "  ·  ")
    }

    func fadeIn(_ animation: CAAnimation) {
        container.add(animation, forKey: "fade")
    }
    private let pill = CALayer()
    private let text = CATextLayer()
    private var layoutID = ""

    init(parent: CALayer) {
        parent.addSublayer(container)
        pill.cornerRadius = 10
        pill.cornerCurve = .continuous
        pill.borderWidth = 0.5
        pill.borderColor = NSColor.white.withAlphaComponent(0.3).cgColor
        text.fontSize = 11
        text.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        text.foregroundColor = NSColor.white.cgColor
        text.alignmentMode = .center
        pill.addSublayer(text)
        container.addSublayer(pill)
    }

    func remove() { container.removeFromSuperlayer() }

    func update(_ t: MissionControlOverlay.Thumbnail, origin: CGPoint, hoveredZone: Int?, anyHover: Bool, scale: CGFloat) {
        let rects = MissionControlOverlay.zoneRects(t)
        let key = t.layout.id + "|" + Self.label(t)
        if layoutID != key || zones.count != rects.count {
            zones.forEach { $0.removeFromSuperlayer() }
            zones = rects.map { _ in
                let l = CALayer()
                l.cornerRadius = 5
                l.cornerCurve = .continuous
                l.borderWidth = 1
                container.insertSublayer(l, below: pill)
                return l
            }
            layoutID = key
            text.string = Self.label(t)
        }
        let accent = Glass.accent
        let thumbHovered = hoveredZone != nil
        for (i, r) in rects.enumerated() {
            let l = zones[i]
            l.frame = r.offsetBy(dx: -origin.x, dy: -origin.y)
            let on = hoveredZone == i
            l.backgroundColor = (on ? accent.withAlphaComponent(0.6)
                : NSColor.white.withAlphaComponent(thumbHovered ? 0.22 : 0.12)).cgColor
            l.borderColor = NSColor.white.withAlphaComponent(on ? 0.95 : 0.45).cgColor
            l.borderWidth = on ? 2 : 1
        }

        // Layout name under the thumbnail.
        text.contentsScale = scale
        let label = NSAttributedString(string: Self.label(t), attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)])
        let size = label.size()
        let frame = t.frame.offsetBy(dx: -origin.x, dy: -origin.y)
        pill.frame = CGRect(x: (frame.midX - size.width / 2 - 10).rounded(), y: frame.maxY + 5,
                            width: (size.width + 20).rounded(), height: 20)
        text.frame = CGRect(x: 0, y: (20 - size.height) / 2, width: pill.frame.width, height: size.height + 1)
        pill.backgroundColor = (thumbHovered ? accent.withAlphaComponent(0.9) : NSColor.white.withAlphaComponent(0.16)).cgColor
        pill.opacity = anyHover && !thumbHovered ? 0.6 : 1
    }
}
