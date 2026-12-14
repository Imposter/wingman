import AppKit
import ApplicationServices

/// A window of another app, reached through the Accessibility API.
struct AXWindow {
    let element: AXUIElement
    let pid: pid_t

    // MARK: Finding windows

    /// The focused window of the frontmost app.
    static func focused() -> AXWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return nil }
        let appElement = AXUIElement.application(app.processIdentifier)
        guard let window: AXUIElement = appElement.value(kAXFocusedWindowAttribute) else { return nil }
        return AXWindow(element: window, pid: app.processIdentifier)
    }

    /// The app's windows on the Spaces that are currently showing (AX doesn't list the others).
    static func windows(of pid: pid_t) -> [AXWindow] {
        let appElement = AXUIElement.application(pid)
        let list: [AXUIElement] = appElement.value(kAXWindowsAttribute) ?? []
        return list.map { AXWindow(element: $0, pid: pid) }
    }

    // MARK: Attributes

    var windowID: CGWindowID? { element.windowID }
    var title: String { element.value(kAXTitleAttribute) ?? "" }
    var subrole: String { element.value(kAXSubroleAttribute) ?? "" }
    var isMinimized: Bool { element.value(kAXMinimizedAttribute) ?? false }
    var isFullScreen: Bool { element.value("AXFullScreen") ?? false }
    var isResizable: Bool { element.isSettable(kAXSizeAttribute) }
    var isMovable: Bool { element.isSettable(kAXPositionAttribute) }

    /// A normal, movable window: not a sheet, dialog, palette, minimized or full-screen window.
    var isManageable: Bool {
        isMovable && !isMinimized && !isFullScreen && subrole == (kAXStandardWindowSubrole as String)
    }

    /// Frame in AX coordinates (top-left origin).
    var frame: CGRect? {
        guard let p: CGPoint = element.point(kAXPositionAttribute),
              let s: CGSize = element.size(kAXSizeAttribute) else { return nil }
        return CGRect(origin: p, size: s)
    }

    func setPosition(_ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, v) }
    }

    func setSize(_ s: CGSize) {
        var s = s
        if let v = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, v) }
    }

    func raise() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }
}

// MARK: - AXUIElement helpers

private typealias GetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

/// `_AXUIElementGetWindow` maps an AX window to its CGWindowID. It's private but has been stable for
/// over a decade; it's looked up at runtime so a missing symbol degrades instead of crashing.
private let getWindowFn: GetWindowFn? = {
    guard let handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW),
          let sym = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
    return unsafeBitCast(sym, to: GetWindowFn.self)
}()

extension AXUIElement {
    static func application(_ pid: pid_t) -> AXUIElement {
        let element = AXUIElementCreateApplication(pid)
        // A hung app would otherwise block us for the 6-second default.
        AXUIElementSetMessagingTimeout(element, 0.5)
        return element
    }

    func value<T>(_ attribute: String) -> T? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &v) == .success else { return nil }
        return v as? T
    }

    func point(_ attribute: String) -> CGPoint? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    func size(_ attribute: String) -> CGSize? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }

    func isSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success && settable.boolValue
    }

    func set(_ attribute: String, _ value: Bool) {
        AXUIElementSetAttributeValue(self, attribute as CFString, (value ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }

    var windowID: CGWindowID? {
        guard let getWindowFn else { return nil }
        var id: CGWindowID = 0
        return getWindowFn(self, &id) == .success && id != 0 ? id : nil
    }
}

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that leads to Privacy & Security → Accessibility.
    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
