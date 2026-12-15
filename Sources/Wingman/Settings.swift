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

    /// When the fill board offers this desktop's other windows after a snap.
    var fillAssist: FillAssist.Mode {
        get { defaults.string(forKey: "fillAssist").flatMap(FillAssist.Mode.init) ?? .firstSnap }
        set { defaults.set(newValue.rawValue, forKey: "fillAssist") }
    }

    /// Show window pictures on the fill board (needs Screen Recording) instead of app icons.
    var fillAssistThumbnails: Bool {
        get { defaults.bool(forKey: "fillAssistThumbnails") }
        set { defaults.set(newValue, forKey: "fillAssistThumbnails") }
    }

    /// Whether dragging a window shows the zones only while ⇧ is held, or always (⇧ then moves it freely).
    enum DragActivation: String, CaseIterable {
        case holdShift = "shift", always
        var title: String {
            switch self {
            case .holdShift: "While holding ⇧"
            case .always: "Always (hold ⇧ to move freely)"
            }
        }
    }

    var dragActivation: DragActivation {
        get { defaults.string(forKey: "dragActivation").flatMap(DragActivation.init) ?? .holdShift }
        set { defaults.set(newValue.rawValue, forKey: "dragActivation") }
    }

    // MARK: Appearance

    /// Which design Wingman draws in. Automatic picks Liquid Glass on macOS 26 and later, Classic before.
    enum InterfaceStyle: String, CaseIterable {
        case automatic, liquidGlass = "glass", classic
        var title: String {
            switch self {
            case .automatic: "Automatic"
            case .liquidGlass: "Liquid Glass"
            case .classic: "Classic"
            }
        }
    }

    var interfaceStyle: InterfaceStyle {
        get { defaults.string(forKey: "interfaceStyle").flatMap(InterfaceStyle.init) ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: "interfaceStyle") }
    }

    /// Liquid Glass zones: clear (windows behind show through and bend at the edges), or frosted like the
    /// system's standard glass, which follows the Clear / Tinted choice in System Settings.
    enum ZoneGlass: String, CaseIterable {
        case clear, frosted
        var title: String { self == .clear ? "Clear" : "Frosted (follows System Settings)" }
    }

    var zoneGlass: ZoneGlass {
        get { defaults.string(forKey: "zoneGlass").flatMap(ZoneGlass.init) ?? .clear }
        set { defaults.set(newValue.rawValue, forKey: "zoneGlass") }
    }

    /// The colour of lit zones and selections: the system accent colour, or one of your own.
    enum Highlight: String, CaseIterable {
        case accent, custom
        var title: String { self == .accent ? "Accent colour" : "Custom" }
    }

    var highlight: Highlight {
        get { defaults.string(forKey: "highlight").flatMap(Highlight.init) ?? .accent }
        set { defaults.set(newValue.rawValue, forKey: "highlight") }
    }

    /// The custom highlight colour, as sRGB "#rrggbb".
    var customHighlight: NSColor {
        get { defaults.string(forKey: "customHighlight").flatMap(NSColor.init(hex:)) ?? .systemTeal }
        set { defaults.set(newValue.hex, forKey: "customHighlight") }
    }

    /// How much the fill board and layout editor darken the screen behind them, 0 to 0.6.
    var dimming: Double {
        get { defaults.object(forKey: "dimming") == nil ? 0 : min(max(defaults.double(forKey: "dimming"), 0), 0.6) }
        set { defaults.set(newValue, forKey: "dimming") }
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

/// macOS's own window tiling (System Settings → Desktop & Dock → Windows), which reacts to the same
/// drags as Wingman's zones. Read only: Wingman never changes these, it sends you to System Settings.
enum MacTiling {
    private static let domain = "com.apple.WindowManager" as CFString

    /// An unset switch is on: that's the macOS default.
    private static func isOn(_ key: String) -> Bool {
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(key as CFString, domain) else { return true }
        return (value as? Bool) ?? ((value as? Int).map { $0 != 0 } ?? true)
    }

    /// "Drag windows to left or right edge of screen to tile".
    static var edgeDrag: Bool { isOn("EnableTilingByEdgeDrag") }
    /// "Drag windows to menu bar to fill screen".
    static var topDrag: Bool { isOn("EnableTopTilingByEdgeDrag") }

    /// The switches that would fight with zones shown on every drag, as System Settings names them.
    static var conflicting: [String] {
        var names: [String] = []
        if edgeDrag { names.append("Drag windows to screen edges to tile") }
        if topDrag { names.append("Drag windows to menu bar to fill screen") }
        return names
    }

    @MainActor
    static func openSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!
        NSWorkspace.shared.open(url)
    }
}

extension NSColor {
    /// A colour from sRGB "#rrggbb".
    convenience init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                  blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02x%02x%02x", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}
