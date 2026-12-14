import AppKit

/// Hold ⇧ while dragging a window: the screen's zones fade in, the one under the pointer lights up,
/// and letting go snaps the window into it. Add ⌥ to span from the zone you were in when you pressed
/// it to the one under the pointer. Releasing ⇧ before letting go cancels. Holding the pointer still over a
/// zone for a moment splits it in half, so you can drop into either half; holding it on the line between
/// two zones merges them. Either change is kept in the desktop's layout (a built-in one is copied first).
@MainActor
final class DragSnap {
    static let shared = DragSnap()

    private var downPoint: CGPoint?
    private var inMissionControl = false
    private var probed = false
    private var window: AXWindow?
    private var startFrame: CGRect?
    private var isWindowDrag = false
    private var restoredSize = false
    private var lastPoint: CGPoint = .zero
    private var lastUpdate = Date.distantPast

    private var overlay: ZoneOverlay?
    private var spanAnchor: Int?

    /// Where the pointer came to rest, and the pending split if it stays there.
    private var dwell: (target: DwellTarget, point: CGPoint)?
    private var dwellWork: DispatchWorkItem?
    private var split: ZoneSplit?
    private var merging: [Int]?
    /// How close (in points) to the line between two zones counts as being on it.
    private static let edgeRadius: CGFloat = 28

    private enum DwellTarget: Equatable {
        case split(Int)
        case merge(Int, Int)
    }
    private static let dwellTime: TimeInterval = 0.6
    private static let dwellRadius: CGFloat = 24

    func mouseDown(at point: CGPoint, missionControlOpen: Bool) {
        reset()
        downPoint = point
        lastPoint = point
        inMissionControl = missionControlOpen
    }

    func mouseDragged(to point: CGPoint, flags: CGEventFlags) {
        lastPoint = point
        guard downPoint != nil, !inMissionControl, Settings.shared.dragSnap else { return }
        // Find the window while the pointer is still on it, so pressing ⇧ later in the drag works too.
        probe()
        if !flags.contains(.maskShift) { restoreSizeIfDraggedOut(to: point) }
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
        guard downPoint != nil, !inMissionControl, Settings.shared.dragSnap else { return }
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
        let split = self.split
        let merging = self.merging
        overlay.hide()
        if let merging, merging.count == 2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                MainActor.assumeIsolated {
                    Engine.placeInMerge(window: window, id: id, zones: merging[0], merging[1], layout: layout, screen: screen)
                }
            }
            return
        }
        if let split, layout.zones.indices.contains(split.zone) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                MainActor.assumeIsolated {
                    Engine.placeInSplit(window: window, id: id, zone: split.zone, sideBySide: split.sideBySide,
                                        half: split.active, layout: layout, screen: screen)
                }
            }
            return
        }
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
        probe()
        guard let window, let start = startFrame, let now = window.frame else { return false }
        let moved = hypot(now.minX - start.minX, now.minY - start.minY) > 2
        let resized = abs(now.width - start.width) > 2 || abs(now.height - start.height) > 2
        isWindowDrag = moved && !resized
        return isWindowDrag
    }

    /// A window snapped into a zone gets its original size back once you start dragging it away (without ⇧).
    private func restoreSizeIfDraggedOut(to point: CGPoint) {
        guard !restoredSize, Settings.shared.restoreOnDragOut, let window, let id = window.windowID,
              let start = startFrame, let now = window.frame else { return }
        let moved = hypot(now.minX - start.minX, now.minY - start.minY) > 6
        let resized = abs(now.width - start.width) > 2 || abs(now.height - start.height) > 2
        guard moved || resized else { return }
        restoredSize = true // decided for this drag, either way
        guard moved, !resized else { return }
        _ = Engine.restoreForDrag(window: window, id: id, startFrame: start, pointer: point)
    }

    /// Looks up the window under the mouse-down point, once per drag.
    private func probe() {
        guard !probed else { return }
        probed = true
        window = downPoint.flatMap(Self.window(at:))
        startFrame = window?.frame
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
            endDwell()
            split = nil
            merging = nil
            overlay.split = nil
            overlay.merge = nil
            let anchor = spanAnchor ?? zone
            spanAnchor = anchor
            overlay.highlight = Engine.zones(inside: layout.unitRect([anchor, zone]), of: layout)
            return
        }
        // A merge holds while the pointer stays inside the two zones.
        if let m = merging {
            if m.contains(zone) {
                overlay.highlight = []
                overlay.merge = m
                return
            }
            merging = nil
            overlay.merge = nil
        }
        // Leaving a split zone joins it again.
        if let s = split, s.zone != zone { split = nil }
        if var s = split {
            let r = layout.zones[zone].rect
            s.active = s.sideBySide ? (unit.x < r.midX ? 0 : 1) : (unit.y < r.midY ? 0 : 1)
            split = s
            overlay.highlight = []
            overlay.split = s
            return
        }
        overlay.split = nil
        overlay.highlight = [zone]
        let target: DwellTarget = Self.mergeablePair(near: unit, in: layout, screen: screen).map { .merge($0.0, $0.1) } ?? .split(zone)
        if dwell?.target != target || (dwell?.point.distance(to: point) ?? .infinity) > Self.dwellRadius {
            startDwell(target, at: point, layout: layout, screen: screen)
        }
    }

    /// The two zones on either side of a line the pointer is on, if they can merge into one rectangle.
    private static func mergeablePair(near unit: CGPoint, in layout: Layout, screen: NSScreen) -> (Int, Int)? {
        let model = EditorModel(zones: layout.zones)
        let size = screen.axVisibleFrame.size
        for d in model.dividers() where model.canMerge(d) {
            let (across, along, length) = d.axis == .vertical ? (unit.x, unit.y, size.width) : (unit.y, unit.x, size.height)
            if abs(across - d.position) * length <= edgeRadius, d.range.contains(along) {
                return (d.before[0], d.after[0])
            }
        }
        return nil
    }

    /// Splits the zone, or merges the pair, if the pointer stays near `point` for a moment.
    private func startDwell(_ target: DwellTarget, at point: CGPoint, layout: Layout, screen: NSScreen) {
        dwellWork?.cancel()
        dwell = (target, point)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.overlay != nil, self.spanAnchor == nil, self.split == nil, self.merging == nil,
                      let d = self.dwell, d.target == target, self.lastPoint.distance(to: d.point) <= Self.dwellRadius else { return }
                switch target {
                case .split(let zone):
                    let px = Geometry.pixelRect(unit: layout.zones[zone].rect, in: screen.axVisibleFrame, gap: 0)
                    self.split = ZoneSplit(zone: zone, sideBySide: px.width > px.height * 1.15, active: 0)
                case .merge(let a, let b):
                    self.merging = [a, b]
                }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                self.update(at: self.lastPoint, spanning: false)
            }
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dwellTime, execute: work)
    }

    private func endDwell() {
        dwellWork?.cancel()
        dwellWork = nil
        dwell = nil
    }

    private func cancel() {
        overlay?.hide()
        overlay = nil
        spanAnchor = nil
        endDwell()
        split = nil
        merging = nil
    }

    private func reset() {
        downPoint = nil
        probed = false
        restoredSize = false
        window = nil
        startFrame = nil
        isWindowDrag = false
        overlay = nil
        spanAnchor = nil
        endDwell()
        split = nil
        merging = nil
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
