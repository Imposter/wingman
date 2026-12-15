import AppKit

/// A listen-only tap on mouse events. It never changes or swallows events: Wingman only watches
/// drags (dragging a window into zones, dragging in Mission Control). Needs the Accessibility permission.
/// A second tap sees key presses, but it's only switched on while a window is being dragged, and only Esc
/// is looked at, to cancel the drag's snap.
@MainActor
final class EventTap {
    static let shared = EventTap()
    private var tap: CFMachPort?
    private var keyTap: CFMachPort?

    func start() {
        guard tap == nil else { return }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .flagsChanged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: { _, type, event, _ in
            // The tap's run-loop source is on the main run loop.
            MainActor.assumeIsolated { EventTap.shared.handle(type, event) }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            trace("couldn't create the mouse event tap (Accessibility not granted?)")
            return
        }
        self.tap = tap
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        trace("mouse event tap installed")
    }

    /// Switches the key tap on for the length of a drag.
    func listenForEscape(_ on: Bool) {
        if on, keyTap == nil {
            let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            keyTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                       eventsOfInterest: mask, callback: { _, type, event, _ in
                MainActor.assumeIsolated { EventTap.shared.handleKey(type, event) }
                return Unmanaged.passUnretained(event)
            }, userInfo: nil)
            if let keyTap {
                CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, keyTap, 0), .commonModes)
            }
        }
        if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: on) }
    }

    private func handleKey(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout:
            if let keyTap { CGEvent.tapEnable(tap: keyTap, enable: true) }
        case .keyDown where event.getIntegerValueField(.keyboardEventKeycode) == 53: // Esc
            DragSnap.shared.escape()
        default:
            break
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .leftMouseDown:
            let inMissionControl = MissionControl.isOpen
            MissionControlOverlay.shared.mouseDown(at: event.location, missionControlOpen: inMissionControl)
            DragSnap.shared.mouseDown(at: event.location, missionControlOpen: inMissionControl)
        case .leftMouseDragged:
            MissionControlOverlay.shared.mouseDragged(to: event.location)
            DragSnap.shared.mouseDragged(to: event.location, flags: event.flags)
        case .leftMouseUp:
            MissionControlOverlay.shared.mouseUp(at: event.location)
            DragSnap.shared.mouseUp(at: event.location)
        case .flagsChanged:
            DragSnap.shared.flagsChanged(event.flags)
        default:
            break
        }
    }
}
