import AppKit

/// Read-only access to macOS Spaces through SkyLight (private, but these read calls work with SIP on).
/// Wingman never moves windows between Spaces itself: the user does that natively (Mission Control,
/// dragging against a screen edge, ⌃← / ⌃→ while holding a title bar) and Wingman reacts.
enum SkyLight {
    private typealias MainConnectionFn = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias CopySpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func load<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle, let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: type)
    }

    private static let mainConnection = load("SLSMainConnectionID", MainConnectionFn.self)
    private static let copyManagedDisplaySpacesFn = load("SLSCopyManagedDisplaySpaces", CopyManagedDisplaySpacesFn.self)
    private static let copySpacesForWindowsFn = load("SLSCopySpacesForWindows", CopySpacesForWindowsFn.self)
    private static let cid: Int32 = mainConnection?() ?? 0

    static var isAvailable: Bool { mainConnection != nil && copyManagedDisplaySpacesFn != nil && copySpacesForWindowsFn != nil }

    static func managedDisplaySpaces() -> [[String: Any]] {
        (copyManagedDisplaySpacesFn?(cid)?.takeRetainedValue() as? [[String: Any]]) ?? []
    }

    /// The Spaces a window is on (current, other and visible ones: mask 0x7).
    static func spaces(forWindow id: CGWindowID) -> [UInt64] {
        guard let copySpacesForWindowsFn else { return [] }
        let ids = [NSNumber(value: id)] as CFArray
        return ((copySpacesForWindowsFn(cid, 0x7, ids)?.takeRetainedValue() as? [NSNumber]) ?? []).map(\.uint64Value)
    }
}

struct SpaceInfo: Equatable {
    let id: UInt64
    let uuid: String
    /// 1-based position among the display's desktops, as Mission Control numbers them.
    let index: Int
    /// SkyLight's display identifier: the display UUID, or "Main" when "Displays have separate Spaces" is off.
    let displayIdentifier: String
    let isCurrent: Bool
    /// type 0 = a normal desktop; full-screen apps and tiled Spaces have other types.
    let type: Int

    var isDesktop: Bool { type == 0 }

    /// A key that survives reboots, for remembering per-Space settings.
    var storageKey: String { uuid.isEmpty ? "\(displayIdentifier)#\(id)" : uuid }

    var displayName: String { isDesktop ? "Desktop \(index)" : "Full Screen \(index)" }
}

enum Spaces {
    /// All Spaces, grouped by display identifier.
    static func all() -> [String: [SpaceInfo]] {
        var result: [String: [SpaceInfo]] = [:]
        for display in SkyLight.managedDisplaySpaces() {
            let identifier = display["Display Identifier"] as? String ?? "Main"
            let current = ((display["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? NSNumber)?.uint64Value
            var desktopIndex = 0
            var otherIndex = 0
            let spaces = (display["Spaces"] as? [[String: Any]] ?? []).compactMap { s -> SpaceInfo? in
                guard let id = (s["ManagedSpaceID"] as? NSNumber)?.uint64Value else { return nil }
                let type = (s["type"] as? NSNumber)?.intValue ?? 0
                if type == 0 { desktopIndex += 1 } else { otherIndex += 1 }
                return SpaceInfo(id: id, uuid: s["uuid"] as? String ?? "",
                                 index: type == 0 ? desktopIndex : otherIndex,
                                 displayIdentifier: identifier, isCurrent: id == current, type: type)
            }
            result[identifier] = spaces
        }
        return result
    }

    static func identifier(for screen: NSScreen, in all: [String: [SpaceInfo]]) -> String? {
        if all[screen.uuidString] != nil { return screen.uuidString }
        if all["Main"] != nil { return "Main" }
        return all.keys.first { $0.caseInsensitiveCompare(screen.uuidString) == .orderedSame }
    }

    /// The Space showing on a screen right now.
    static func current(on screen: NSScreen) -> SpaceInfo? {
        let all = all()
        guard let id = identifier(for: screen, in: all) else { return nil }
        return all[id]?.first(where: \.isCurrent)
    }

    static func info(for spaceID: UInt64) -> SpaceInfo? {
        all().values.joined().first { $0.id == spaceID }
    }

    /// The screen a Space belongs to.
    static func screen(for space: SpaceInfo) -> NSScreen? {
        if space.displayIdentifier == "Main" { return NSScreen.screens.first }
        return NSScreen.screens.first { $0.uuidString.caseInsensitiveCompare(space.displayIdentifier) == .orderedSame }
    }

    /// The Space a window lives on, if it's on exactly one.
    static func space(ofWindow id: CGWindowID) -> UInt64? {
        let s = SkyLight.spaces(forWindow: id)
        return s.count == 1 ? s[0] : nil
    }

    /// Key for per-Space settings on a screen; falls back to the screen when SkyLight isn't available.
    static func storageKey(for screen: NSScreen) -> String {
        current(on: screen)?.storageKey ?? "screen:\(screen.uuidString)"
    }
}

/// Mission Control puts up a full-screen WindowManager window at layer 19 while it's open.
enum MissionControl {
    static var isOpen: Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains { w in
            (w[kCGWindowOwnerName as String] as? String) == "WindowManager"
                && (w[kCGWindowLayer as String] as? Int) == 19
        }
    }
}
