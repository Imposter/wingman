import AppKit

@MainActor
final class Settings {
    static let shared = Settings()
    private let defaults = UserDefaults.standard

    /// Space between windows and around the screen edge, in points.
    var gap: CGFloat {
        get { defaults.object(forKey: "gap") == nil ? 8 : CGFloat(defaults.double(forKey: "gap")) }
        set { defaults.set(Double(newValue), forKey: "gap") }
    }

    /// Snap a window into its new Space's layout when you move it there.
    var snapOnArrival: Bool {
        get { defaults.object(forKey: "snapOnArrival") == nil ? true : defaults.bool(forKey: "snapOnArrival") }
        set { defaults.set(newValue, forKey: "snapOnArrival") }
    }

    /// Hold ⇧ while dragging a window to drop it into a zone.
    /// Dragging a snapped window away gives it back the size it had before it was snapped.
    var restoreOnDragOut: Bool {
        get { defaults.object(forKey: "restoreOnDragOut") == nil ? true : defaults.bool(forKey: "restoreOnDragOut") }
        set { defaults.set(newValue, forKey: "restoreOnDragOut") }
    }

    var dragSnap: Bool {
        get { defaults.object(forKey: "dragSnap") == nil ? true : defaults.bool(forKey: "dragSnap") }
        set { defaults.set(newValue, forKey: "dragSnap") }
    }

    /// Snapping a window onto a zone another window fills makes the two trade places.
    var swapOnSnap: Bool {
        get { defaults.object(forKey: "swapOnSnap") == nil ? true : defaults.bool(forKey: "swapOnSnap") }
        set { defaults.set(newValue, forKey: "swapOnSnap") }
    }

    /// Draw each desktop's zones on its Mission Control thumbnail.
    var missionControlZones: Bool {
        get { defaults.object(forKey: "missionControlZones") == nil ? true : defaults.bool(forKey: "missionControlZones") }
        set { defaults.set(newValue, forKey: "missionControlZones") }
    }

    /// Layout ID per Space (keyed by SpaceInfo.storageKey).
    private var spaceLayouts: [String: String] {
        get { defaults.dictionary(forKey: "spaceLayouts") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "spaceLayouts") }
    }

    func layout(forSpaceKey key: String, screen: NSScreen) -> Layout {
        if let id = spaceLayouts[key], let layout = Layout.byID(id) { return layout }
        return Layout.defaultLayout(forAspect: screen.aspect)
    }

    /// The layout of the Space currently showing on a screen.
    func layout(for screen: NSScreen) -> Layout {
        layout(forSpaceKey: Spaces.storageKey(for: screen), screen: screen)
    }

    func setLayout(_ layout: Layout, forSpaceKey key: String) {
        var map = spaceLayouts
        map[key] = layout.id
        spaceLayouts = map
    }

    // MARK: Desktop names

    private var spaceNames: [String: String] {
        get { defaults.dictionary(forKey: "spaceNames") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "spaceNames") }
    }

    /// The name you gave a desktop, if any.
    func customName(of space: SpaceInfo) -> String? { spaceNames[space.storageKey] }

    /// The name you gave a desktop, or "Desktop 2".
    func name(of space: SpaceInfo) -> String { customName(of: space) ?? space.displayName }

    func setName(_ name: String?, of space: SpaceInfo) {
        var map = spaceNames
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        map[space.storageKey] = trimmed.isEmpty ? nil : trimmed
        spaceNames = map
    }
}
