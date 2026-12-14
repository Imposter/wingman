import AppKit

// MARK: - Models

/// One app's place in a preset: the Nth window of that app goes into these zones.
struct PresetSlot: Codable, Hashable {
    var bundleID: String
    var appName: String
    var zones: [Int]
}

/// A desktop's whole arrangement: its layout plus which app goes in which zone.
struct Preset: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    /// A copy of the layout, so the preset still works if the layout is deleted.
    var layout: Layout
    var slots: [PresetSlot]
    /// Open apps that aren't running, and place their first window when it appears.
    var launchMissing: Bool
    /// Minimize the desktop's other windows.
    var minimizeOthers: Bool
    /// The display arrangement it was saved with (sorted display UUIDs), and the display it was saved on.
    var displays: [String]
    var screenUUID: String?
    /// Apply by itself when that display arrangement connects (a "profile").
    var autoApply: Bool
}

/// "Always put this app here": new windows of the app, and windows of it arriving from another desktop,
/// go into these zones.
struct AppRule: Codable, Hashable {
    var bundleID: String
    var appName: String
    var layoutID: String
    var zones: [Int]
    /// The same zones as a rect of the screen, so the rule still means something under another layout.
    var unit: CGRect
}

// MARK: - Storage

/// A JSON array in ~/Library/Application Support/Wingman.
@MainActor
final class JSONStore<T: Codable> {
    private(set) var items: [T] = []
    private let url: URL

    init(file: String) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Wingman", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent(file)
        if let data = try? Data(contentsOf: url) {
            do { items = try JSONDecoder().decode([T].self, from: data) } catch { trace("couldn't read \(url.path): \(error)") }
        }
    }

    func replace(_ items: [T]) {
        self.items = items
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do { try encoder.encode(items).write(to: url, options: .atomic) } catch { trace("couldn't save \(url.path): \(error)") }
    }
}

// MARK: - Windows on a desktop

/// A manageable window on the desktop currently showing on a screen.
struct DesktopWindow {
    let window: AXWindow
    let id: CGWindowID
    let pid: pid_t
    let bundleID: String
    let appName: String
    let frame: CGRect
}

@MainActor
enum DesktopWindows {
    /// Front to back.
    static func list(on screen: NSScreen) -> [DesktopWindow] {
        let own = ProcessInfo.processInfo.processIdentifier
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var ax: [pid_t: [AXWindow]] = [:]
        var result: [DesktopWindow] = []
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != own,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: dict), frame.width >= 120, frame.height >= 80,
                  NSScreen.best(for: frame) === screen,
                  let app = NSRunningApplication(processIdentifier: pid), let bundleID = app.bundleIdentifier else { continue }
            if ax[pid] == nil { ax[pid] = AXWindow.windows(of: pid) }
            guard let window = ax[pid]?.first(where: { $0.windowID == id }), window.isManageable else { continue }
            result.append(DesktopWindow(window: window, id: id, pid: pid, bundleID: bundleID,
                                        appName: app.localizedName ?? bundleID, frame: frame))
        }
        return result
    }

    /// Sorted UUIDs of the connected displays.
    static var displaySignature: [String] { NSScreen.screens.map(\.uuidString).sorted() }
}

// MARK: - Presets

@MainActor
final class Presets {
    static let shared = Presets()
    private let store = JSONStore<Preset>(file: "presets.json")

    /// Apps a preset launched, waiting for their first window.
    private struct Pending {
        let bundleID: String
        let zones: Set<Int>
        let layout: Layout
        let screen: NSScreen
        let until: Date
    }
    private var pending: [Pending] = []

    var all: [Preset] { store.items }

    func named(_ name: String) -> Preset? {
        all.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Adds a preset, replacing one with the same id or name.
    func upsert(_ preset: Preset) {
        var items = all
        if let i = items.firstIndex(where: { $0.id == preset.id || $0.name == preset.name }) {
            items[i] = preset
        } else {
            items.append(preset)
        }
        store.replace(items)
    }

    func delete(_ preset: Preset) {
        store.replace(all.filter { $0.id != preset.id })
    }

    // MARK: Saving

    /// The desktop showing on a screen as a preset: its layout, and every window that sits in zones.
    func capture(name: String, on screen: NSScreen, launchMissing: Bool, minimizeOthers: Bool, autoApply: Bool) -> Preset? {
        let layout = Settings.shared.layout(for: screen)
        var slots: [PresetSlot] = []
        var covered = Set<Int>()
        // Back to front, so a window in front wins a zone two windows share.
        for w in DesktopWindows.list(on: screen).reversed() {
            let unit = Geometry.unitRect(of: w.frame, in: screen.axVisibleFrame)
            guard let zones = Engine.inferZones(frame: w.frame, layout: layout, screen: screen)
                ?? Optional(Engine.zones(inside: unit, of: layout)), !zones.isEmpty else { continue }
            slots.removeAll { Set($0.zones).isSubset(of: zones) }
            slots.append(PresetSlot(bundleID: w.bundleID, appName: w.appName, zones: zones.sorted()))
            covered.formUnion(zones)
        }
        guard !slots.isEmpty else { return nil }
        let id = named(name)?.id ?? "preset-" + UUID().uuidString.prefix(8).lowercased()
        return Preset(id: id, name: name, layout: layout, slots: slots.sorted { ($0.zones.first ?? 0) < ($1.zones.first ?? 0) },
                      launchMissing: launchMissing, minimizeOthers: minimizeOthers,
                      displays: DesktopWindows.displaySignature, screenUUID: screen.uuidString, autoApply: autoApply)
    }

    // MARK: Applying

    /// Sets the desktop's layout and puts each app's windows into their zones. Windows of apps the preset
    /// doesn't mention are left alone (or minimized). Wingman never moves windows between desktops, so
    /// only windows already on this desktop are placed; apps that aren't running can be launched here.
    func apply(_ preset: Preset, on target: NSScreen? = nil) {
        guard Accessibility.isTrusted else {
            Accessibility.requestTrust()
            return
        }
        let saved = preset.screenUUID.flatMap { uuid in NSScreen.screens.first { $0.uuidString == uuid } }
        guard let screen = target ?? saved ?? Engine.focusedTarget(beepIfMissing: false)?.screen ?? NSScreen.underMouse else { return }

        let layout: Layout
        if let existing = Layout.byID(preset.layout.id) {
            layout = existing
        } else {
            LayoutStore.shared.upsert(preset.layout)
            layout = preset.layout
        }
        Settings.shared.setLayout(layout, forSpaceKey: Spaces.storageKey(for: screen))

        let windows = DesktopWindows.list(on: screen)
        var used = Set<CGWindowID>()
        var placed = 0
        var missing: [(PresetSlot, Set<Int>)] = []
        for slot in preset.slots {
            let zones = Set(slot.zones.filter { layout.zones.indices.contains($0) })
            guard !zones.isEmpty else { continue }
            if let w = windows.first(where: { $0.bundleID == slot.bundleID && !used.contains($0.id) }) {
                used.insert(w.id)
                Engine.snap(window: w.window, id: w.id, zones: zones, layout: layout, screen: screen, swap: false)
                placed += 1
            } else {
                missing.append((slot, zones))
            }
        }
        var minimized = 0
        if preset.minimizeOthers {
            for w in windows where !used.contains(w.id) {
                w.window.minimize()
                minimized += 1
            }
        }

        var launching: [String] = []
        var launched = Set<String>()
        if preset.launchMissing {
            pending.removeAll { $0.until < Date() }
            for (slot, zones) in missing {
                pending.append(Pending(bundleID: slot.bundleID, zones: zones, layout: layout, screen: screen,
                                       until: Date().addingTimeInterval(30)))
                // An app that's already running keeps its windows on their own desktops; only apps that
                // aren't running are launched, so their first window opens here.
                guard NSRunningApplication.runningApplications(withBundleIdentifier: slot.bundleID).isEmpty,
                      !launched.contains(slot.bundleID),
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: slot.bundleID) else { continue }
                launched.insert(slot.bundleID)
                launching.append(slot.appName)
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                    if let error { trace("couldn't open \(slot.appName): \(error.localizedDescription)") }
                }
            }
        }

        var parts = ["\(placed) window\(placed == 1 ? "" : "s") placed"]
        if minimized > 0 { parts.append("\(minimized) minimized") }
        if !launching.isEmpty { parts.append("opening \(launching.joined(separator: ", "))") }
        let unplaced = missing.filter { !launched.contains($0.0.bundleID) }.count
        if unplaced > 0 { parts.append("\(unplaced) app\(unplaced == 1 ? "" : "s") not on this desktop") }
        Toast.show(preset.name, subtitle: parts.joined(separator: " · "))
        trace("applied preset '\(preset.name)': \(parts.joined(separator: ", "))")
    }

    /// Places a new window of an app a preset launched or was waiting for. Returns true if it did.
    func placeNewWindow(_ w: DesktopWindow, on screen: NSScreen) -> Bool {
        pending.removeAll { $0.until < Date() }
        guard let i = pending.firstIndex(where: { $0.bundleID == w.bundleID && $0.screen === screen }) else { return false }
        let p = pending.remove(at: i)
        Engine.snap(window: w.window, id: w.id, zones: p.zones, layout: p.layout, screen: screen, swap: false)
        trace("placed a new \(w.appName) window for a preset")
        return true
    }

    // MARK: Profiles

    /// Applies the presets saved for the display arrangement that just connected.
    func displaysChanged() {
        let signature = DesktopWindows.displaySignature
        let matching = all.filter { $0.autoApply && $0.displays == signature }
        guard !matching.isEmpty else { return }
        trace("display arrangement changed: applying \(matching.map(\.name).joined(separator: ", "))")
        for preset in matching { apply(preset) }
    }
}

// MARK: - App rules

@MainActor
final class AppRules {
    static let shared = AppRules()
    private let store = JSONStore<AppRule>(file: "rules.json")

    var all: [AppRule] { store.items }

    func rule(for bundleID: String) -> AppRule? { all.first { $0.bundleID == bundleID } }

    func set(_ rule: AppRule) {
        store.replace(all.filter { $0.bundleID != rule.bundleID } + [rule])
    }

    func remove(_ rule: AppRule) {
        store.replace(all.filter { $0.bundleID != rule.bundleID })
    }

    /// The zones an app's rule names in a layout: the same zones for the rule's own layout, otherwise the
    /// zones that cover the same part of the screen.
    func zones(for bundleID: String, in layout: Layout) -> Set<Int>? {
        guard let rule = rule(for: bundleID) else { return nil }
        if rule.layoutID == layout.id {
            let zones = Set(rule.zones.filter { layout.zones.indices.contains($0) })
            if !zones.isEmpty { return zones }
        }
        let zones = Engine.zones(inside: rule.unit, of: layout)
        return zones.isEmpty ? nil : zones
    }

    /// "Always put this app here", from the front window's current zones.
    func addForFocusedWindow() {
        guard let t = Engine.focusedTarget() else { return }
        guard let app = NSRunningApplication(processIdentifier: t.window.pid), let bundleID = app.bundleIdentifier else { return }
        guard let zones = Engine.currentZones(t) else {
            Toast.show("Snap the window into a zone first", subtitle: "Then Wingman remembers that zone for \(app.localizedName ?? "this app").")
            return
        }
        let name = app.localizedName ?? bundleID
        set(AppRule(bundleID: bundleID, appName: name, layoutID: t.layout.id, zones: zones.sorted(), unit: t.layout.unitRect(zones)))
        Toast.show("\(name) → \(Self.describe(zones: zones, in: t.layout))", subtitle: "New \(name) windows open in this zone.")
        trace("added a rule for \(name)")
    }

    /// Places a new window by its app's rule. Returns true if it did.
    func placeNewWindow(_ w: DesktopWindow, on screen: NSScreen) -> Bool {
        let layout = Settings.shared.layout(for: screen)
        guard let zones = zones(for: w.bundleID, in: layout) else { return false }
        Engine.snap(window: w.window, id: w.id, zones: zones, layout: layout, screen: screen, swap: false)
        trace("placed a new \(w.appName) window by its rule")
        return true
    }

    static func describe(zones: Set<Int>, in layout: Layout) -> String {
        let sorted = zones.sorted()
        let names = sorted.map { layout.zones[$0].name }.filter { !$0.isEmpty }
        let numbers = sorted.count == 1 ? "zone \(sorted[0] + 1)" : "zones \(sorted.first! + 1)–\(sorted.last! + 1)"
        return names.count == sorted.count && sorted.count == 1 ? "\(names[0]) (\(numbers))" : numbers
    }

    func describe(_ rule: AppRule) -> String {
        let layout = Layout.byID(rule.layoutID)
        let zones = Set(rule.zones)
        return "\(rule.appName) → \(layout.map { Self.describe(zones: zones, in: $0) + " of " + $0.name } ?? "zones \(rule.zones.map { "\($0 + 1)" }.joined(separator: ","))")"
    }
}

// MARK: - New windows

@MainActor
enum NewWindows {
    /// A window that didn't exist a moment ago: a preset may be waiting for it, or its app has a rule.
    static func appeared(_ id: CGWindowID, pid: pid_t) {
        // Let the app finish placing its own window first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            MainActor.assumeIsolated { place(id, pid: pid) }
        }
    }

    private static func place(_ id: CGWindowID, pid: pid_t) {
        guard Accessibility.isTrusted, let space = Spaces.space(ofWindow: id), let info = Spaces.info(for: space),
              info.isDesktop, let screen = Spaces.screen(for: info), Spaces.current(on: screen)?.id == space,
              let w = DesktopWindows.list(on: screen).first(where: { $0.id == id }) else { return }
        if Presets.shared.placeNewWindow(w, on: screen) { return }
        _ = AppRules.shared.placeNewWindow(w, on: screen)
    }
}

extension AXWindow {
    func minimize() { element.set(kAXMinimizedAttribute, true) }
}
