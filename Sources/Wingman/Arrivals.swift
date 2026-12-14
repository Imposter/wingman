import AppKit

/// Watches which Space every window is on. When you move a window to another desktop natively
/// (Mission Control, a screen-edge drag, ⌃← / ⌃→ while holding the title bar, the Dock's "Assign To"),
/// it snaps the window into the first free zone of that desktop's layout.
@MainActor
final class ArrivalWatcher {
    static let shared = ArrivalWatcher()

    private struct Tracked {
        var space: UInt64
        var pid: pid_t
        var bounds: CGRect
    }

    private var tracked: [CGWindowID: Tracked] = [:]
    /// AX elements seen while their Space was showing. AX doesn't list windows on other Spaces,
    /// but an element obtained earlier may still accept a new frame.
    private var axCache: [CGWindowID: AXUIElement] = [:]
    /// Windows that arrived on a Space and still need a zone, with the Space they arrived on.
    private var pending: [CGWindowID: UInt64] = [:]
    /// Windows that couldn't be moved while their Space was hidden; retried when it shows.
    private var waitingForSpace: Set<CGWindowID> = []
    private var lastCacheRefresh = Date.distantPast
    private var timer: Timer?
    private var closeTimer: Timer?
    private var sawArrivalSinceDrop = false
    /// After the first poll, a window that isn't tracked yet is a new window.
    private var initialized = false

    func start() {
        guard timer == nil else { return }
        guard SkyLight.isAvailable else {
            trace("SkyLight Space APIs unavailable: snap-on-arrival disabled")
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated { ArrivalWatcher.shared.poll() }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let watcher = ArrivalWatcher.shared
                watcher.refreshAXCache()
                watcher.waitingForSpace.removeAll()
                watcher.applyPending()
            }
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    ArrivalWatcher.shared.refreshAXCache(pids: [app.processIdentifier])
                }
            }
        }
        poll()
        refreshAXCache()
    }

    /// Checks 20 times a second for the next couple of seconds: a window was just dropped in Mission Control.
    func watchClosely() {
        closeTimer?.invalidate()
        sawArrivalSinceDrop = false
        let until = Date().addingTimeInterval(2.5)
        closeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                let watcher = ArrivalWatcher.shared
                watcher.poll()
                if Date() > until {
                    if !watcher.sawArrivalSinceDrop { trace("no window arrived on another desktop after the drop") }
                    timer.invalidate()
                    if watcher.closeTimer === timer { watcher.closeTimer = nil }
                }
            }
        }
    }

    // MARK: Polling

    private func poll() {
        guard Accessibility.isTrusted else { return }
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var seen = Set<CGWindowID>()
        var arrivals: [(CGWindowID, from: UInt64, to: UInt64)] = []
        var fresh: [(CGWindowID, pid_t)] = []

        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width >= 120, bounds.height >= 80,
                  let space = Spaces.space(ofWindow: id) else { continue }
            seen.insert(id)
            if let old = tracked[id], old.space != space { arrivals.append((id, old.space, space)) }
            if tracked[id] == nil, initialized { fresh.append((id, pid)) }
            tracked[id] = Tracked(space: space, pid: pid, bounds: bounds)
        }

        for id in tracked.keys where !seen.contains(id) {
            tracked[id] = nil
            axCache[id] = nil
            pending[id] = nil
            waitingForSpace.remove(id)
        }

        initialized = true
        for (id, pid) in fresh { NewWindows.appeared(id, pid: pid) }

        if Date().timeIntervalSince(lastCacheRefresh) > 5 { refreshAXCache() }
        Engine.forgetRecentMoves(olderThan: 2)

        guard Settings.shared.snapOnArrival, !arrivals.isEmpty else {
            if !pending.isEmpty { applyPending() }
            return
        }
        let spaces = Spaces.all().values.joined()
        for (id, from, to) in arrivals {
            // Wingman's own moves to another display change a window's Space too.
            if Engine.recentlyMoved[id] != nil { continue }
            // Only desktop-to-desktop moves on the same display count; dragging a window to another
            // monitor is left alone.
            guard let a = spaces.first(where: { $0.id == from }), let b = spaces.first(where: { $0.id == to }),
                  a.displayIdentifier == b.displayIdentifier, b.isDesktop else { continue }
            trace("window \(id) moved from \(a.displayName) to \(b.displayName)")
            sawArrivalSinceDrop = true
            pending[id] = to
        }
        applyPending()
    }

    // MARK: Snapping

    private func applyPending() {
        guard !pending.isEmpty else { return }
        // Don't fight a drag in progress; the next poll retries.
        if NSEvent.pressedMouseButtons != 0 { return }
        // Under Mission Control, only windows dropped on a zone are placed straight away, so they're
        // already there when you open that desktop. Others wait until Mission Control closes.
        let missionControlOpen = MissionControl.isOpen

        for (id, spaceID) in pending where !waitingForSpace.contains(id) {
            if missionControlOpen && !MissionControlOverlay.shared.hasDrop(for: spaceID, window: id) { continue }
            guard let space = Spaces.info(for: spaceID), space.isDesktop, let screen = Spaces.screen(for: space),
                  let pid = tracked[id]?.pid else {
                pending[id] = nil
                continue
            }
            guard let element = axElement(for: id, pid: pid) else {
                if space.isCurrent { pending[id] = nil } else { waitingForSpace.insert(id) }
                continue
            }
            let window = AXWindow(element: element, pid: pid)
            guard window.isManageable else {
                pending[id] = nil
                continue
            }
            let layout = Settings.shared.layout(forSpaceKey: space.storageKey, screen: screen)
            let dropped = MissionControlOverlay.shared.takeDropZone(for: spaceID, window: id).flatMap { layout.zones.indices.contains($0) ? $0 : nil }
            // The zone you dropped it on, else its app's rule, else the first free zone.
            let ruled = tracked[id].flatMap { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier }
                .flatMap { AppRules.shared.zones(for: $0, in: layout) }
            let ruleZones = dropped == nil ? ruled : nil
            guard let zone = dropped ?? ruleZones?.min() ?? firstFreeZone(in: layout, on: screen, space: spaceID, excluding: id) else {
                pending[id] = nil
                continue
            }
            guard let target = Engine.snap(window: window, id: id, zones: ruleZones ?? [zone], layout: layout, screen: screen,
                                           arriving: true) else {
                pending[id] = nil
                continue
            }
            pending[id] = nil
            trace("snapped window \(id) into \(layout.name) zone \(zone + 1) on \(space.displayName)")

            if !space.isCurrent {
                // Check with the window server whether the move took effect on a hidden Space.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated {
                        let watcher = ArrivalWatcher.shared
                        guard let bounds = watcher.windowServerBounds(id) else { return }
                        if bounds.approximatelyEquals(target, tolerance: 6) {
                            trace("moved window \(id) while its Space was hidden")
                        } else {
                            trace("window \(id) didn't move while hidden; retrying when \(space.displayName) shows")
                            watcher.pending[id] = spaceID
                            watcher.waitingForSpace.insert(id)
                        }
                    }
                }
            }
        }
    }

    /// The first zone no other window on that Space already fills.
    private func firstFreeZone(in layout: Layout, on screen: NSScreen, space: UInt64, excluding id: CGWindowID) -> Int? {
        let others = tracked.filter { $0.key != id && $0.value.space == space }.map(\.value.bounds)
        let visible = screen.axVisibleFrame
        let gap = Settings.shared.gap
        return layout.zones.indices.first { i in
            let zone = Geometry.pixelRect(unit: layout.zones[i].rect, in: visible, gap: gap)
            return !others.contains { $0.intersection(zone).area >= 0.6 * zone.area }
        }
    }

    // MARK: AX element cache

    private func axElement(for id: CGWindowID, pid: pid_t) -> AXUIElement? {
        if let cached = axCache[id], cached.windowID == id { return cached }
        refreshAXCache(pids: [pid])
        return axCache[id]
    }

    func refreshAXCache(pids: Set<pid_t>? = nil) {
        guard Accessibility.isTrusted else { return }
        if pids == nil { lastCacheRefresh = Date() }
        let targets = pids ?? Set(tracked.values.map(\.pid))
        for pid in targets {
            for window in AXWindow.windows(of: pid) {
                if let id = window.windowID { axCache[id] = window.element }
            }
        }
    }

    private func windowServerBounds(_ id: CGWindowID) -> CGRect? {
        let info = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []
        guard let dict = info.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dict)
    }
}
