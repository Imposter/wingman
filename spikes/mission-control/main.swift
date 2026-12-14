// Wingman Mission Control spike.
// Tests: (1) which overlay window configs render above Mission Control, (2) detecting Mission Control,
// (3) reading Space thumbnails through Accessibility, (4) seeing drags inside Mission Control,
// (5) detecting a window that was dragged to another Space natively.
// Log: ~/Library/Logs/WingmanSpike.log
import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IONBF, 0)
let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WingmanSpike.log")
try? Data().write(to: logURL)
let logHandle = try! FileHandle(forWritingTo: logURL)
func log(_ s: String) {
    let line = "\(String(format: "%.2f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 10000))) \(s)\n"
    logHandle.write(Data(line.utf8)); print(line, terminator: "")
}

// MARK: SkyLight
let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)!
func sym<T>(_ n: String, _ t: T.Type) -> T { unsafeBitCast(dlsym(sky, n)!, to: t) }
let cid = sym("SLSMainConnectionID", (@convention(c) () -> Int32).self)()
let copySpacesForWindows = sym("SLSCopySpacesForWindows", (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
let copyManagedDisplaySpaces = sym("SLSCopyManagedDisplaySpaces", (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)

func currentSpaces() -> String {
    let arr = copyManagedDisplaySpaces(cid)?.takeRetainedValue() as? [[String: Any]] ?? []
    return arr.map { d in
        let ids = (d["Spaces"] as? [[String: Any]] ?? []).compactMap { $0["ManagedSpaceID"] as? Int }
        let cur = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int ?? -1
        return "\((d["Display Identifier"] as? String ?? "?").prefix(8)): \(ids) current=\(cur)"
    }.joined(separator: " | ")
}

// MARK: 1. Overlay candidates
struct Candidate { let label: String; let level: NSWindow.Level; let behavior: NSWindow.CollectionBehavior; let color: NSColor }
let candidates: [Candidate] = [
    .init(label: "A  statusBar + stationary", level: .statusBar, behavior: [.canJoinAllSpaces, .stationary, .ignoresCycle], color: .systemRed),
    .init(label: "B  screenSaver + stationary", level: .screenSaver, behavior: [.canJoinAllSpaces, .stationary, .ignoresCycle], color: .systemOrange),
    .init(label: "C  assistiveTechHigh + stationary", level: NSWindow.Level(Int(CGWindowLevelForKey(.assistiveTechHighWindow))), behavior: [.canJoinAllSpaces, .stationary, .ignoresCycle], color: .systemGreen),
    .init(label: "D  popUpMenu, not stationary", level: .popUpMenu, behavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle], color: .systemBlue),
    .init(label: "E  maximum + stationary", level: NSWindow.Level(Int(CGWindowLevelForKey(.maximumWindow)) - 1), behavior: [.canJoinAllSpaces, .stationary, .ignoresCycle], color: .systemPurple),
]
var panels: [NSPanel] = []
func showCandidates() {
    guard let screen = NSScreen.main else { return }
    let w: CGFloat = 300, h: CGFloat = 34, gap: CGFloat = 8
    for (i, c) in candidates.enumerated() {
        let frame = CGRect(x: screen.frame.midX - w / 2, y: screen.frame.minY + 120 + CGFloat(i) * (h + gap), width: w, height: h)
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = c.level; p.collectionBehavior = c.behavior
        p.ignoresMouseEvents = true; p.isOpaque = false; p.backgroundColor = c.color.withAlphaComponent(0.85); p.hasShadow = true
        let t = NSTextField(labelWithString: c.label)
        t.font = .boldSystemFont(ofSize: 15); t.textColor = .white; t.frame = CGRect(x: 12, y: 7, width: w - 24, height: 20)
        p.contentView?.addSubview(t)
        p.orderFrontRegardless(); panels.append(p)
        log("overlay \(c.label.prefix(1)) windowNumber=\(p.windowNumber) level=\(c.level.rawValue)")
    }
}

// MARK: 2. Mission Control detection (no permission needed)
var lastSystemWindows = ""
var missionControlOpen = false
var baselineIDs: Set<Int>? = nil   // system windows that are always there (the Dock keeps a full-screen window)
func pollSystemWindows() {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let sys = info.filter { ["Dock", "WindowManager"].contains($0[kCGWindowOwnerName as String] as? String ?? "") }
    let desc = sys.map { w -> String in
        let b = w[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
        return "\(w[kCGWindowOwnerName as String]!)#\(w[kCGWindowNumber as String]!) L\(w[kCGWindowLayer as String]!) @\(Int(b["X"] ?? 0)),\(Int(b["Y"] ?? 0)) \(Int(b["Width"] ?? 0))x\(Int(b["Height"] ?? 0)) '\(w[kCGWindowName as String] as? String ?? "")'"
    }.sorted().joined(separator: "; ")
    if desc != lastSystemWindows {
        lastSystemWindows = desc
        log("system windows: \(desc)")
        // Our overlays: are they still on screen while MC is up?
        let ours = info.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == getpid() }.map { "#\($0[kCGWindowNumber as String]!)" }
        log("our on-screen windows: \(ours)")
        let ids = Set(sys.compactMap { $0[kCGWindowNumber as String] as? Int })
        if baselineIDs == nil { baselineIDs = ids; log("baseline system windows: \(ids.sorted())"); return }
        let added = sys.filter { !baselineIDs!.contains($0[kCGWindowNumber as String] as? Int ?? 0) }
        if !added.isEmpty { log("NEW system windows vs baseline: \(added.map { "\($0[kCGWindowOwnerName as String]!)#\($0[kCGWindowNumber as String]!) L\($0[kCGWindowLayer as String]!)" })") }
        let open = added.contains { ((($0[kCGWindowBounds as String] as? [String: CGFloat])?["Width"]) ?? 0) > 600 }
        if open != missionControlOpen {
            missionControlOpen = open
            log("MISSION CONTROL \(open ? "OPEN (guess)" : "CLOSED (guess)")")
            if open { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dumpAX() } }
        }
    }
}

// MARK: 3. Accessibility tree of Mission Control
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}
func dump(_ e: AXUIElement, depth: Int, budget: inout Int) {
    guard depth < 10, budget > 0 else { return }
    budget -= 1
    let role = attr(e, kAXRoleAttribute) as? String ?? "?"
    let sub = attr(e, kAXSubroleAttribute) as? String ?? ""
    let ident = attr(e, kAXIdentifierAttribute) as? String ?? ""
    let title = (attr(e, kAXTitleAttribute) as? String) ?? (attr(e, kAXDescriptionAttribute) as? String) ?? ""
    let f = frame(e).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? ""
    var actions: CFArray?; AXUIElementCopyActionNames(e, &actions)
    log(String(repeating: "  ", count: depth) + "\(role) \(sub) id=\(ident) '\(title)' [\(f)] actions=\((actions as? [String]) ?? [])")
    for c in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { dump(c, depth: depth + 1, budget: &budget) }
}
func dumpAX() {
    for name in ["com.apple.WindowManager", "com.apple.dock"] {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: name).first else { continue }
        log("AX tree of \(name) (pid \(app.processIdentifier)):")
        var budget = 400
        dump(AXUIElementCreateApplication(app.processIdentifier), depth: 0, budget: &budget)
    }
}

// MARK: 4. Mouse events during Mission Control (listen-only tap)
var dragCount = 0
func installTap() {
    let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue) | (1 << CGEventType.leftMouseDragged.rawValue)
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                      eventsOfInterest: CGEventMask(mask), callback: { _, type, event, _ in
        let p = event.location
        switch type {
        case .leftMouseDown: dragCount = 0; log("mouse down \(Int(p.x)),\(Int(p.y)) MC=\(missionControlOpen)")
        case .leftMouseDragged: dragCount += 1; if dragCount % 15 == 1 { log("  dragging \(Int(p.x)),\(Int(p.y)) MC=\(missionControlOpen)") }
        case .leftMouseUp: log("mouse up \(Int(p.x)),\(Int(p.y)) after \(dragCount) drag events MC=\(missionControlOpen)")
        default: break
        }
        return Unmanaged.passUnretained(event)
    }, userInfo: nil) else { log("event tap FAILED (needs Accessibility / Input Monitoring)"); return }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    log("event tap installed")
}

// MARK: 5. Window → Space tracking
var windowSpaces: [UInt32: [Int]] = [:]
func pollWindowSpaces() {
    let info = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in info where (w[kCGWindowLayer as String] as? Int) == 0 {
        guard let id = w[kCGWindowNumber as String] as? UInt32,
              let b = w[kCGWindowBounds as String] as? [String: CGFloat], (b["Width"] ?? 0) > 150, (b["Height"] ?? 0) > 150 else { continue }
        let s = ((copySpacesForWindows(cid, 0x7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue() as? [NSNumber]) ?? []).map(\.intValue)
        if let old = windowSpaces[id], old != s {
            log("WINDOW MOVED SPACE: #\(id) \(w[kCGWindowOwnerName as String] ?? "?") \(old) → \(s)")
        }
        windowSpaces[id] = s
    }
}

// MARK: App
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        log("AX trusted: \(trusted)")
        if !trusted { log("NOT TRUSTED: grant Accessibility, then quit and reopen this app") }
        log("spaces: \(currentSpaces())")
        showCandidates()
        installTap()
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in pollSystemWindows() }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in pollWindowSpaces() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            log("ACTIVE SPACE CHANGED: \(currentSpaces())")
        }
        log("ready. Press Ctrl+Up, look at the colored bars, drag a window to another desktop, then quit from the menu-bar icon.")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "WM spike"
        let menu = NSMenu()
        menu.addItem(withTitle: "Dump Mission Control AX now (in 3 s)", action: #selector(dumpLater), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
    var statusItem: NSStatusItem?
    @objc func dumpLater() { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { dumpAX() } }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
