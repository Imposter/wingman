import AppKit

/// Hold ⇧ while dragging a window: the screen's zones fade in, the one under the pointer lights up,
/// and letting go snaps the window into it. Add ⌥ to span from the zone you were in when you pressed
/// it to the one under the pointer. Releasing ⇧ before letting go cancels.
@MainActor
final class DragSnap {
    static let shared = DragSnap()

    private var downPoint: CGPoint?
    private var inMissionControl = false
    private var probed = false
    private var window: AXWindow?
    private var startFrame: CGRect?
    private var isWindowDrag = false
    private var lastPoint: CGPoint = .zero
    private var lastUpdate = Date.distantPast

    private var overlay: ZoneOverlay?
    private var spanAnchor: Int?

    func mouseDown(at point: CGPoint, missionControlOpen: Bool) {
        reset()
        downPoint = point
        lastPoint = point
        inMissionControl = missionControlOpen
    }

    func mouseDragged(to point: CGPoint, flags: CGEventFlags) {
        lastPoint = point
        guard downPoint != nil, !inMissionControl, Settings.shared.dragSnap else { return }
        guard flags.contains(.maskShift) else {
            if overlay != nil { cancel() }
            return
        }
        // ~30 updates a second is plenty; AX calls aren't free.
        let now = Date()
        guard now.timeIntervalSince(lastUpdate) > 1.0 / 30 else { return }
        lastUpdate = now
        guard confirmWindowDrag() else { return }
        update(at: point, spanning: flags.contains(.maskAlternate))
    }

    func flagsChanged(_ flags: CGEventFlags) {
        guard downPoint != nil, !inMissionControl else { return }
        if !flags.contains(.maskShift) {
            if overlay != nil { cancel() }
        } else if flags.contains(.maskAlternate) != (spanAnchor != nil) || overlay == nil {
            if !flags.contains(.maskAlternate) { spanAnchor = nil }
            guard confirmWindowDrag() else { return }
            update(at: lastPoint, spanning: flags.contains(.maskAlternate))
        }
    }

    func mouseUp(at point: CGPoint) {
        defer { reset() }
        guard let overlay, isWindowDrag, let window, let id = window.windowID, let layout = overlay.layout else {
            self.overlay?.hide()
            return
        }
        let zones = overlay.highlight
        let screen = overlay.screen
        let start = startFrame
        overlay.hide()
        guard !zones.isEmpty else { return }
        // Let the app finish its own drag before resizing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                _ = Engine.snap(window: window, id: id, zones: zones, layout: layout, screen: screen, from: start)
            }
        }
    }

    // MARK: Internals

    /// True once the window under the mouse-down point has actually moved (not a text selection or a resize).
    private func confirmWindowDrag() -> Bool {
        if isWindowDrag { return true }
        if !probed {
            probed = true
            window = downPoint.flatMap(Self.window(at:))
            startFrame = window?.frame
        }
        guard let window, let start = startFrame, let now = window.frame else { return false }
        let moved = hypot(now.minX - start.minX, now.minY - start.minY) > 2
        let resized = abs(now.width - start.width) > 2 || abs(now.height - start.height) > 2
        isWindowDrag = moved && !resized
        return isWindowDrag
    }

    private func update(at point: CGPoint, spanning: Bool) {
        guard let screen = NSScreen.best(for: CGRect(origin: point, size: CGSize(width: 1, height: 1))) else { return }
        if overlay?.screen !== screen {
            overlay?.hide()
            let layout = Settings.shared.layout(for: screen)
            let o = ZoneOverlay(screen: screen, layout: layout)
            o.show()
            overlay = o
            spanAnchor = nil
        }
        guard let overlay, let layout = overlay.layout else { return }
        let unit = Geometry.unitRect(of: CGRect(origin: point, size: .zero), in: screen.axVisibleFrame).origin
        guard let zone = layout.zones.indices.first(where: { layout.zones[$0].rect.contains(unit) }) else { return }
        if spanning {
            let anchor = spanAnchor ?? zone
            spanAnchor = anchor
            overlay.highlight = Engine.zones(inside: layout.unitRect([anchor, zone]), of: layout)
        } else {
            overlay.highlight = [zone]
        }
    }

    private func cancel() {
        overlay?.hide()
        overlay = nil
        spanAnchor = nil
    }

    private func reset() {
        downPoint = nil
        probed = false
        window = nil
        startFrame = nil
        isWindowDrag = false
        overlay = nil
        spanAnchor = nil
    }

    /// The window under a point, from any app but Wingman.
    private static func window(at point: CGPoint) -> AXWindow? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.3)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        guard pid != getpid() else { return nil }
        let role: String? = hit.value(kAXRoleAttribute)
        let element: AXUIElement? = role == (kAXWindowRole as String) ? hit : hit.value(kAXWindowAttribute)
        guard let element else { return nil }
        let window = AXWindow(element: element, pid: pid)
        return window.isManageable ? window : nil
    }
}
