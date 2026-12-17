import AppKit

enum Direction: CaseIterable {
    case left, right, up, down

    var isHorizontal: Bool { self == .left || self == .right }
    /// Right and down move towards larger coordinates.
    var isForward: Bool { self == .right || self == .down }
}

/// Zone navigation. Every zone boundary in a layout is an "edge"; moving shifts the window's span by
/// one edge, growing pushes one side out to the next edge, and shrinking pulls one side in. This works
/// the same for plain columns (Fourths), uneven ones (¼ ½ ¼) and stacked ones (Coding).
@MainActor
enum Engine {
    struct Target {
        let window: AXWindow
        let id: CGWindowID?
        let frame: CGRect
        let screen: NSScreen
        let layout: Layout
    }

    /// The zones Wingman last put each window in, and where it actually landed.
    private struct Snapped {
        let layoutID: String
        let zones: Set<Int>
        let displayID: CGDirectDisplayID
        let frame: CGRect
    }
    private static var snapped: [CGWindowID: Snapped] = [:]
    /// Each window's frame from before Wingman first moved it, and where Wingman last put it. A window
    /// you've moved or resized yourself since then starts over from its new frame.
    private static var originals: [CGWindowID: CGRect] = [:]
    private static var placed: [CGWindowID: CGRect] = [:]
    /// Windows Wingman moved in the last moment, so the arrival watcher doesn't react to its own moves.
    private(set) static var recentlyMoved: [CGWindowID: Date] = [:]
    private static let eps: CGFloat = 0.001

    // MARK: Actions

    static func move(_ dir: Direction) {
        guard let t = focusedTarget() else { return }
        guard let current = currentZones(t) else { return snapToNearestZone(t) }
        let span = t.layout.unitRect(current)
        let edges = edges(of: t.layout, across: span, horizontal: dir.isHorizontal)
        let (lo, hi) = bounds(span, dir.isHorizontal)
        let new: (CGFloat, CGFloat)

        if dir.isForward {
            if let nl = edges.first(where: { $0 > lo + eps }), let nh = edges.first(where: { $0 > hi + eps }) {
                new = (nl, nh)
            } else if let last = edges.last(where: { $0 < hi - eps }), last > lo + eps {
                new = (last, hi) // at the edge with a span of several cells: collapse to the last one
            } else {
                return moveToNeighbourScreen(t, dir, span: span)
            }
        } else {
            if let nl = edges.last(where: { $0 < lo - eps }), let nh = edges.last(where: { $0 < hi - eps }) {
                new = (nl, nh)
            } else if let first = edges.first(where: { $0 > lo + eps }), first < hi - eps {
                new = (lo, first)
            } else {
                return moveToNeighbourScreen(t, dir, span: span)
            }
        }
        snap(t, unit: replacing(span, dir.isHorizontal, new))
    }

    static func grow(_ dir: Direction) {
        guard let t = focusedTarget() else { return }
        guard let current = currentZones(t) else { return snapToNearestZone(t) }
        let span = t.layout.unitRect(current)
        let edges = edges(of: t.layout, across: span, horizontal: dir.isHorizontal)
        let (lo, hi) = bounds(span, dir.isHorizontal)
        if dir.isForward, let nh = edges.first(where: { $0 > hi + eps }) {
            snap(t, unit: replacing(span, dir.isHorizontal, (lo, nh)), swap: false)
        } else if !dir.isForward, let nl = edges.last(where: { $0 < lo - eps }) {
            snap(t, unit: replacing(span, dir.isHorizontal, (nl, hi)), swap: false)
        } else {
            NSSound.beep()
        }
    }

    /// Pulls in the side facing `dir`.
    static func shrink(_ dir: Direction) {
        guard let t = focusedTarget() else { return }
        guard let current = currentZones(t) else { return snapToNearestZone(t) }
        let span = t.layout.unitRect(current)
        let edges = edges(of: t.layout, across: span, horizontal: dir.isHorizontal)
        let (lo, hi) = bounds(span, dir.isHorizontal)
        if dir.isForward, let ph = edges.last(where: { $0 < hi - eps }), ph > lo + eps {
            snap(t, unit: replacing(span, dir.isHorizontal, (lo, ph)), swap: false)
        } else if !dir.isForward, let pl = edges.first(where: { $0 > lo + eps }), pl < hi - eps {
            snap(t, unit: replacing(span, dir.isHorizontal, (pl, hi)), swap: false)
        } else {
            NSSound.beep()
        }
    }

    /// Zone number `n` (1-based) of the current layout.
    static func snapToZone(_ n: Int) {
        guard let t = focusedTarget() else { return }
        guard t.layout.zones.indices.contains(n - 1) else { return NSSound.beep() }
        snap(t, zones: [n - 1], offerFill: true)
    }

    /// Fills the screen (inside the gaps); pressing again puts the window back.
    static func toggleMaximize() {
        guard let t = focusedTarget() else { return }
        let target = Geometry.pixelRect(unit: CGRect(x: 0, y: 0, width: 1, height: 1), in: t.screen.axVisibleFrame,
                                        gap: Settings.shared.gap)
        if t.frame.approximatelyEquals(target, tolerance: 4), let id = t.id, History.peek(for: id) != nil {
            return undo()
        }
        snap(t, zones: Set(t.layout.zones.indices), exact: target, swap: false)
    }

    /// A centred, comfortably narrow window: one wide window is hard to read on an ultrawide.
    static func centerStage() {
        guard let t = focusedTarget() else { return }
        let width: CGFloat = t.screen.aspect >= 3.2 ? 0.4 : (t.screen.aspect >= 2.2 ? 0.5 : 0.6)
        let unit = CGRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
        let target = Geometry.pixelRect(unit: unit, in: t.screen.axVisibleFrame, gap: Settings.shared.gap)
        apply(t, target, zones: nil)
    }

    /// Takes the focused window out of its zone, back to the size it had before Wingman moved it, centred
    /// where it is now. ⌃⌥Z puts it back.
    static func restore() {
        guard let t = focusedTarget(), let id = t.id else { return }
        guard let size = originalSize(of: id, frame: t.frame) else { return NSSound.beep() }
        let visible = t.screen.axVisibleFrame
        var target = CGRect(x: t.frame.midX - size.width / 2, y: t.frame.midY - size.height / 2,
                            width: min(size.width, visible.width), height: min(size.height, visible.height))
        target.origin.x = min(max(target.minX, visible.minX), visible.maxX - target.width)
        target.origin.y = min(max(target.minY, visible.minY), visible.maxY - target.height)
        release(t, to: target)
    }

    /// The size a window had before Wingman sized it, if it still has the size Wingman gave it (it may have
    /// been dragged since, which is fine; a resize of your own means there's nothing to restore).
    static func originalSize(of id: CGWindowID, frame: CGRect) -> CGSize? {
        guard let original = originals[id], let placed = placed[id] else { return nil }
        func same(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) <= 4 && abs(a.height - b.height) <= 4 }
        guard same(placed.size, frame.size), !same(original.size, frame.size) else { return nil }
        return original.size
    }

    /// Gives a window you're dragging out of its zone its original size back, keeping the same spot of
    /// the title bar under the pointer.
    static func restoreForDrag(window: AXWindow, id: CGWindowID, startFrame: CGRect, pointer: CGPoint) -> Bool {
        guard let size = originalSize(of: id, frame: startFrame), let now = window.frame,
              let screen = NSScreen.best(for: now) else { return false }
        let along = (pointer.x - now.minX) / max(now.width, 1)
        let visible = screen.axVisibleFrame
        let width = min(size.width, visible.width), height = min(size.height, visible.height)
        // Apps cut a window off at the bottom of the screen, so one dragged out of a low zone moves up
        // just enough for its full height (the drag carries on from there).
        let y = min(now.minY, visible.maxY - height)
        let target = CGRect(x: pointer.x - along * width, y: y, width: width, height: height)
        let layout = Settings.shared.layout(for: screen)
        release(Target(window: window, id: id, frame: startFrame, screen: screen, layout: layout), to: target)
        return true
    }

    private static func release(_ t: Target, to target: CGRect) {
        guard let id = t.id else { return }
        History.push(t.frame, for: id)
        recentlyMoved[id] = Date()
        Mover.move(t.window, to: target)
        snapped[id] = nil
        originals[id] = nil
        placed[id] = nil
    }

    static func undo() {
        guard let t = focusedTarget(), let id = t.id else { return }
        guard let previous = History.pop(for: id) else { return NSSound.beep() }
        recentlyMoved[id] = Date()
        Mover.move(t.window, to: previous)
        snapped[id] = nil
    }

    /// Switches the layout of the Space showing on the focused window's screen (or the screen under the mouse).
    static func cycleLayout() {
        let screen = AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } ?? NSScreen.underMouse
        guard let screen else { return }
        let current = Settings.shared.layout(for: screen)
        let all = Layout.all
        let next = all[((all.firstIndex(of: current) ?? -1) + 1) % all.count]
        setLayout(next, on: screen)
    }

    static func setLayout(_ layout: Layout, on screen: NSScreen) {
        Settings.shared.setLayout(layout, forSpaceKey: Spaces.storageKey(for: screen))
        ZoneFlash.show(layout, on: screen)
    }

    static func showLayout() {
        let screen = AXWindow.focused()?.frame.flatMap { NSScreen.best(for: $0) } ?? NSScreen.underMouse
        guard let screen else { return }
        var highlight: Set<Int> = []
        if let t = focusedTarget(beepIfMissing: false), let zones = currentZones(t) { highlight = zones }
        ZoneFlash.show(Settings.shared.layout(for: screen), on: screen, highlight: highlight)
    }

    /// Snaps any window (Shift-drag, Mission Control drops and windows arriving on a Space).
    /// `from` is where the window was before a drag moved it; `arriving` means it came from another desktop.
    /// Both decide where a window already in those zones goes when the two swap.
    @discardableResult
    static func snap(window: AXWindow, id: CGWindowID, zones: Set<Int>, layout: Layout, screen: NSScreen,
                     from origin: CGRect? = nil, arriving: Bool = false, swap: Bool = true,
                     offerFill: Bool = false) -> CGRect? {
        guard let frame = window.frame else { return nil }
        let t = Target(window: window, id: id, frame: frame, screen: screen, layout: layout)
        return snap(t, zones: zones, swap: swap, origin: arriving ? .elsewhere : origin.map { .frame($0) } ?? .current,
                    offerFill: offerFill)
    }

    /// Drops a window into one half of a zone you split while Shift-dragging. The split is kept: it becomes
    /// part of the desktop's layout (see `splitZone`). A window that filled the whole zone moves into the
    /// other half, so the two share it.
    static func placeInSplit(window: AXWindow, id: CGWindowID, zone: Int, sideBySide: Bool, half: Int,
                             layout: Layout, screen: NSScreen) {
        guard let frame = window.frame else { return }
        let before = Target(window: window, id: id, frame: frame, screen: screen, layout: layout)
        let resident = windowsInZones(for: before).first { $0.1 == [zone] }?.0
        guard let (split, halves) = splitZone(zone, sideBySide: sideBySide, of: layout, on: screen) else { return }
        let visible = screen.axVisibleFrame, gap = Settings.shared.gap
        let mine = halves[half], theirs = halves[1 - half]
        let t = Target(window: window, id: id, frame: frame, screen: screen, layout: split)
        apply(t, Geometry.pixelRect(unit: split.zones[mine].rect, in: visible, gap: gap), zones: [mine])
        if let r = resident {
            let other = Target(window: r.window, id: r.id, frame: r.frame, screen: screen, layout: split)
            apply(other, Geometry.pixelRect(unit: split.zones[theirs].rect, in: visible, gap: gap), zones: [theirs])
        }
    }

    /// Splits a zone in half and makes the result this desktop's layout. A built-in layout is first copied
    /// into one of your own ("Focus Custom 1"); your own layouts change in place, so further splits add up.
    /// Returns the layout and the indices of the two halves (left/top first).
    static func splitZone(_ zone: Int, sideBySide: Bool, of layout: Layout, on screen: NSScreen) -> (Layout, [Int])? {
        var model = EditorModel(zones: layout.zones)
        guard model.zones.indices.contains(zone) else { return nil }
        let r = model.zones[zone].rect
        let name = model.zones[zone].name
        guard model.split(zone: zone, at: sideBySide ? r.midX : r.midY, axis: sideBySide ? .vertical : .horizontal) else { return nil }
        let parts = sideBySide ? ["Left", "Right"] : ["Top", "Bottom"]
        model.zones[zone].name = name.isEmpty ? parts[0] : "\(name) \(parts[0])"
        model.zones[zone + 1].name = name.isEmpty ? parts[1] : "\(name) \(parts[1])"
        let first = model.zones[zone].rect, second = model.zones[zone + 1].rect
        model.normalize()
        let index = { (rect: CGRect) in model.zones.firstIndex { $0.rect == rect } }
        guard let a = index(first), let b = index(second) else { return nil }

        let result = commitLayoutEdit(layout, zones: model.zones, on: screen)
        trace("split zone \(zone + 1) of '\(layout.name)' into '\(result.name)'")
        return (result, [a, b])
    }

    /// Merges two neighbouring zones into one and makes the result this desktop's layout (copying a
    /// built-in layout first, like `splitZone`). Returns the layout and the merged zone's index.
    static func mergeZones(_ a: Int, _ b: Int, of layout: Layout, on screen: NSScreen) -> (Layout, Int)? {
        var model = EditorModel(zones: layout.zones)
        guard let divider = model.dividers().first(where: { Set($0.before + $0.after) == [a, b] && model.canMerge($0) }),
              model.merge(divider) else { return nil }
        let union = layout.zones[a].rect.union(layout.zones[b].rect)
        model.normalize()
        guard let index = model.zones.firstIndex(where: { $0.rect.approximatelyEquals(union, tolerance: 0.001) }) else { return nil }
        let result = commitLayoutEdit(layout, zones: model.zones, on: screen)
        trace("merged zones \(a + 1) and \(b + 1) of '\(layout.name)' into '\(result.name)'")
        return (result, index)
    }

    /// Drops a window into two zones merged while Shift-dragging, keeping the merge in the layout.
    static func placeInMerge(window: AXWindow, id: CGWindowID, zones a: Int, _ b: Int, layout: Layout, screen: NSScreen) {
        guard let frame = window.frame, let (merged, zone) = mergeZones(a, b, of: layout, on: screen) else { return }
        let t = Target(window: window, id: id, frame: frame, screen: screen, layout: merged)
        apply(t, Geometry.pixelRect(unit: merged.zones[zone].rect, in: screen.axVisibleFrame, gap: Settings.shared.gap), zones: [zone])
    }

    /// Saves changed zones: into the layout itself if it's yours, otherwise into a new custom copy
    /// ("Focus Custom 1") that later edits keep changing. The desktop switches to it.
    private static func commitLayoutEdit(_ layout: Layout, zones: [Zone], on screen: NSScreen) -> Layout {
        var result = layout
        result.zones = zones
        if !LayoutStore.shared.isCustom(layout) {
            let base = layout.name.components(separatedBy: "  ").first ?? layout.name
            result.id = Layout.newID()
            result.name = LayoutStore.shared.nextName(base: "\(base) Custom")
        }
        LayoutStore.shared.upsert(result)
        // Zone numbers shifted, so what Wingman remembers about windows in this layout no longer holds.
        snapped = snapped.filter { $0.value.layoutID != result.id }
        Settings.shared.setLayout(result, forSpaceKey: Spaces.storageKey(for: screen))
        return result
    }

    /// Snaps the focused window into some zones of a layout (used by the zone picker).
    static func snapFocused(zones: Set<Int>, layout: Layout) {
        guard let t = focusedTarget(), !zones.isEmpty else { return }
        snap(Target(window: t.window, id: t.id, frame: t.frame, screen: t.screen, layout: layout), zones: zones, offerFill: true)
    }

    // MARK: Internals

    static func focusedTarget(beepIfMissing: Bool = true) -> Target? {
        guard Accessibility.isTrusted else {
            if beepIfMissing { Accessibility.requestTrust() }
            return nil
        }
        guard let w = AXWindow.focused(), w.isManageable, let f = w.frame, let screen = NSScreen.best(for: f) else {
            if beepIfMissing { NSSound.beep() }
            return nil
        }
        return Target(window: w, id: w.windowID, frame: f, screen: screen, layout: Settings.shared.layout(for: screen))
    }

    /// The zones a window is in: remembered from Wingman's last move, or worked out from its frame.
    static func currentZones(_ t: Target) -> Set<Int>? {
        if let id = t.id, let s = snapped[id], s.layoutID == t.layout.id, s.displayID == t.screen.displayID,
           s.frame.approximatelyEquals(t.frame, tolerance: 4) {
            return s.zones
        }
        return inferZones(frame: t.frame, layout: t.layout, screen: t.screen)
    }

    /// Zones a frame covers, if the frame matches their union closely.
    static func inferZones(frame: CGRect, layout: Layout, screen: NSScreen) -> Set<Int>? {
        let gap = Settings.shared.gap
        let visible = screen.axVisibleFrame
        let covered = Set(layout.zones.indices.filter { i in
            let px = Geometry.pixelRect(unit: layout.zones[i].rect, in: visible, gap: gap)
            return px.intersection(frame).area >= 0.6 * px.area
        })
        guard !covered.isEmpty else { return nil }
        let union = Geometry.pixelRect(unit: layout.unitRect(covered), in: visible, gap: gap)
        return union.iou(frame) >= 0.85 ? covered : nil
    }

    private static func snapToNearestZone(_ t: Target) {
        let u = Geometry.unitRect(of: t.frame, in: t.screen.axVisibleFrame)
        let c = u.center
        let zones = t.layout.zones
        let index = zones.indices.first { zones[$0].rect.contains(c) }
            ?? zones.indices.min { zones[$0].rect.center.distance(to: c) < zones[$1].rect.center.distance(to: c) }
        guard let index else { return NSSound.beep() }
        snap(t, zones: [index])
    }

    private static func moveToNeighbourScreen(_ t: Target, _ dir: Direction, span: CGRect) {
        let here = t.screen.axFrame
        let candidates = NSScreen.screens.filter { s in
            guard s !== t.screen else { return false }
            let f = s.axFrame
            switch dir {
            case .right: return f.minX >= here.maxX - 1
            case .left: return f.maxX <= here.minX + 1
            case .down: return f.minY >= here.maxY - 1
            case .up: return f.maxY <= here.minY + 1
            }
        }
        guard let screen = candidates.min(by: { $0.axFrame.center.distance(to: here.center) < $1.axFrame.center.distance(to: here.center) }) else {
            return NSSound.beep()
        }
        let layout = Settings.shared.layout(for: screen)
        // Enter from the near side: the first column (or row) of the other screen's layout.
        let edges = edges(of: layout, across: span, horizontal: dir.isHorizontal)
        let band: (CGFloat, CGFloat)
        if dir.isForward {
            band = (0, edges.first(where: { $0 > eps }) ?? 1)
        } else {
            band = (edges.last(where: { $0 < 1 - eps }) ?? 0, 1)
        }
        let unit = replacing(span, dir.isHorizontal, band)
        let zones = zones(inside: unit, of: layout)
        guard !zones.isEmpty else { return NSSound.beep() }
        let moved = Target(window: t.window, id: t.id, frame: t.frame, screen: screen, layout: layout)
        snap(moved, zones: zones)
    }

    private static func snap(_ t: Target, unit: CGRect, swap: Bool = true) {
        let zones = zones(inside: unit, of: t.layout)
        guard !zones.isEmpty else { return NSSound.beep() }
        snap(t, zones: zones, swap: swap)
    }

    @discardableResult
    private static func snap(_ t: Target, zones: Set<Int>, exact: CGRect? = nil, swap: Bool = true,
                             origin: Origin = .current, offerFill: Bool = false) -> CGRect {
        // Whether this is the desktop's first snapped window decides if the fill board appears.
        let offer = offerFill && Settings.shared.fillAssist != .off && !FillAssist.shared.isOpen
        let first = offer && occupiedZones(for: t).isEmpty
        let target = exact ?? Geometry.pixelRect(unit: t.layout.unitRect(zones), in: t.screen.axVisibleFrame,
                                                 gap: Settings.shared.gap)
        // Work out the swap before moving, while the other window is still where it was.
        let trade = swap && Settings.shared.swapOnSnap ? swapPlan(for: t, into: zones, origin: origin) : nil
        let actual = apply(t, target, zones: zones)
        if let trade {
            let from = trade.occupant.zones.map { "\($0 + 1)" }.sorted().joined(separator: "+")
            switch trade.destination {
            case .zones(let to):
                trace("moved the window in zones \(from) to zones \(to.map { $0 + 1 }.sorted())")
                snap(trade.occupant.target, zones: to, swap: false)
            case .minimize:
                trace("minimized the window in zones \(from): no free zone for it")
                minimizeDisplaced(trade.occupant.target)
            }
        }
        if offer { FillAssist.shared.offer(layout: t.layout, screen: t.screen, first: first) }
        return actual
    }

    // MARK: Swapping

    /// Where a snapped window came from, which is where a window it displaces goes.
    enum Origin {
        case current            // its frame right now
        case frame(CGRect)      // where a drag started
        case elsewhere          // another desktop
    }

    private struct Occupant {
        let target: Target
        let zones: Set<Int>
    }

    /// Where a displaced window goes.
    private enum Destination {
        case zones(Set<Int>)
        /// Nowhere left on the desktop: out of the way, into the Dock.
        case minimize
    }

    /// When a window is snapped into zones another window already fills, that window takes the moving
    /// window's old zones, so the two trade places. If those are now covered (the moving window grew), or it
    /// wasn't in a zone or came from elsewhere, it takes a free zone; with none left it's minimized rather than
    /// left hidden underneath.
    private static func swapPlan(for t: Target, into zones: Set<Int>, origin: Origin) -> (occupant: Occupant, destination: Destination)? {
        guard let occupant = occupant(of: zones, for: t) else { return nil }
        var before: CGRect?
        switch origin {
        case .current: before = t.frame
        case .frame(let f): before = f
        case .elsewhere: before = nil
        }
        let sameScreen = before.map { NSScreen.best(for: $0) === t.screen } ?? false
        let old = before.flatMap { frame -> Set<Int>? in
            if case .current = origin { return currentZones(t) }
            return inferZones(frame: frame, layout: t.layout, screen: t.screen)
        }
        if sameScreen, let old {
            let freed = old.subtracting(zones)
            if !freed.isEmpty { return (occupant, .zones(freed)) }
        }
        let taken = occupiedZones(for: t).union(zones)
        guard let free = t.layout.zones.indices.first(where: { !taken.contains($0) }) else { return (occupant, .minimize) }
        return (occupant, .zones([free]))
    }

    private static func minimizeDisplaced(_ t: Target) {
        if let id = t.id {
            recentlyMoved[id] = Date()
            snapped[id] = nil
        }
        t.window.minimize()
    }

    /// The frontmost other window whose zones all lie inside `zones`, on the same desktop.
    private static func occupant(of zones: Set<Int>, for t: Target) -> Occupant? {
        for (target, covered) in windowsInZones(for: t) where covered.isSubset(of: zones) {
            return Occupant(target: target, zones: covered)
        }
        return nil
    }

    private static func occupiedZones(for t: Target) -> Set<Int> {
        windowsInZones(for: t).reduce(into: Set<Int>()) { $0.formUnion($1.1) }
    }

    /// Other snapped windows on the target screen and desktop, front to back, with the zones they fill.
    private static func windowsInZones(for t: Target) -> [(Target, Set<Int>)] {
        let space = t.id.flatMap { Spaces.space(ofWindow: $0) } ?? Spaces.current(on: t.screen)?.id
        let own = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var result: [(Target, Set<Int>)] = []
        var axCache: [pid_t: [AXWindow]] = [:]
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID, id != t.id,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict), frame.width >= 120, frame.height >= 80,
                  t.screen.axFrame.contains(frame.center),
                  space == nil || Spaces.space(ofWindow: id) == space,
                  let covered = inferZones(frame: frame, layout: t.layout, screen: t.screen) else { continue }
            if axCache[pid] == nil { axCache[pid] = AXWindow.windows(of: pid) }
            guard let window = axCache[pid]?.first(where: { $0.windowID == id }), window.isManageable else { continue }
            result.append((Target(window: window, id: id, frame: frame, screen: t.screen, layout: t.layout), covered))
        }
        return result
    }

    @discardableResult
    private static func apply(_ t: Target, _ target: CGRect, zones: Set<Int>?) -> CGRect {
        if let id = t.id {
            History.push(t.frame, for: id)
            recentlyMoved[id] = Date()
            // The first Wingman move, or the first since you arranged the window yourself.
            let resized = placed[id].map { abs($0.width - t.frame.width) > 4 || abs($0.height - t.frame.height) > 4 } ?? true
            if originals[id] == nil || resized {
                originals[id] = t.frame
            }
        }
        let actual = Mover.move(t.window, to: target)
        if let id = t.id {
            snapped[id] = zones.map { Snapped(layoutID: t.layout.id, zones: $0, displayID: t.screen.displayID, frame: actual) }
            placed[id] = actual
        }
        return actual
    }

    /// The zones that mostly lie inside a unit rect.
    static func zones(inside unit: CGRect, of layout: Layout) -> Set<Int> {
        let zones = layout.zones
        let inside = Set(zones.indices.filter { zones[$0].rect.intersection(unit).area >= 0.5 * zones[$0].rect.area })
        if !inside.isEmpty { return inside }
        let best = zones.indices.max { zones[$0].rect.intersection(unit).area < zones[$1].rect.intersection(unit).area }
        return best.map { zones[$0].rect.intersection(unit).area > 0 ? [$0] : [] } ?? []
    }

    /// Zone boundaries along one axis, counting only zones that overlap the span on the other axis.
    private static func edges(of layout: Layout, across span: CGRect, horizontal: Bool) -> [CGFloat] {
        var values: [CGFloat] = [0, 1]
        for z in layout.zones {
            let r = z.rect
            let overlaps = horizontal
                ? r.minY < span.maxY - eps && r.maxY > span.minY + eps
                : r.minX < span.maxX - eps && r.maxX > span.minX + eps
            guard overlaps else { continue }
            values += horizontal ? [r.minX, r.maxX] : [r.minY, r.maxY]
        }
        var merged: [CGFloat] = []
        for v in values.sorted() where merged.last.map({ v - $0 > eps }) ?? true { merged.append(v) }
        return merged
    }

    private static func bounds(_ r: CGRect, _ horizontal: Bool) -> (CGFloat, CGFloat) {
        horizontal ? (r.minX, r.maxX) : (r.minY, r.maxY)
    }

    private static func replacing(_ r: CGRect, _ horizontal: Bool, _ range: (CGFloat, CGFloat)) -> CGRect {
        horizontal
            ? CGRect(x: range.0, y: r.minY, width: range.1 - range.0, height: r.height)
            : CGRect(x: r.minX, y: range.0, width: r.width, height: range.1 - range.0)
    }

    static func forgetRecentMoves(olderThan seconds: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-seconds)
        recentlyMoved = recentlyMoved.filter { $0.value > cutoff }
    }
}
